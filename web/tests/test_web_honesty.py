"""Website honesty fixes (2026-12-30 live-audit + damped-persistence
consumer contract). No live backend: fetch_from_backend is monkeypatched
with canned payloads; no pump/settings/alert mutation is exercised.
"""
import os
import sys
import tempfile
from datetime import datetime, timedelta, UTC

_TMP = tempfile.mkdtemp(prefix='aquaflow-web-test-')
os.environ.setdefault('SECRET_KEY', 'test-only-secret-key')
os.environ.setdefault('AQUAFLOW_USERS_FILE', os.path.join(_TMP, 'users.json'))
os.environ.setdefault('AQUAFLOW_REVOKED_TOKENS_FILE', os.path.join(_TMP, 'revoked.json'))
os.environ['AQUAFLOW_COOKIE_SECURE'] = '0'
os.environ['BACKEND_URL'] = 'http://127.0.0.1:9'
os.environ.pop('WEB_API_KEY', None)
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import pytest  # noqa: E402
import app as app_module  # noqa: E402
import models  # noqa: E402

app_module.app.config['TESTING'] = True
if not models.User.get_by_username('webtester'):
    models.User.create('webtester', 'webtester@example.com', 'test-only-password')


@pytest.fixture()
def client(monkeypatch):
    app_module._last_good_dashboard['payload'] = None
    app_module._last_good_predictions['payload'] = None
    app_module._last_good_history.clear()
    app_module.command_history.clear()
    c = app_module.app.test_client()
    token = c.post('/api/auth/login', json={
        'email': 'webtester@example.com',
        'password': 'test-only-password'}).get_json()['token']
    c.environ_base['HTTP_AUTHORIZATION'] = f'Bearer {token}'
    return c


def _iso(dt):
    return dt.astimezone(UTC).isoformat()


def _dashboard(level=89.5, tds=0, age_seconds=13 * 86400):
    ts = datetime.now(UTC) - timedelta(seconds=age_seconds)
    return {'latest': {
        'id': 99, 'timestamp': _iso(ts), 'water_level': level,
        'tds': tds, 'turbidity': 0.6, 'temperature': 11.6,
        'pump_status': 0, 'anomaly_flag': 1, 'anomaly_score': None},
        'system_status': 'stale', 'ml_online': True,
        'forecast_online': True, 'forecast_method': 'damped_persistence'}


def _predictions(stale=True):
    return {
        'current_level': 45.4, 'current_temperature': 23.3,
        'forecast': [{'hour': 1, 'predicted_level': 44.8}],
        'quality_forecast_54s': [{'hour': 1, 'predicted_level': 44.8}],
        'forecast_method': 'damped_persistence', 'forecast_k': 0.70,
        'forecast_is_live': not stale,
        'forecast_status': 'stale_not_live' if stale else 'live',
        'stale': stale,
        'next_step_forecast': {'predicted_level': 44.8},
        'anomaly_detected': True, 'anomaly_score': None,
        'anomaly_score_status': 'unavailable_model_missing',
        'isolation_forest_status': 'unavailable_model_missing',
        'depletion_estimate_status': 'unavailable_next_step_forecast_only',
        'shadow_forecast': {'status': 'disabled', 'is_live_forecast': False},
        'prediction_model_name': 'Damped Persistence (k=0.70)',
        'model_metrics': {'rmse': 0.217, 'skill_vs_persistence': 0.584,
                          'mae': None, 'r2_score': None,
                          'model_version': 'damped-persistence-k0.70'},
    }


def _mock_backend(monkeypatch, dashboard=None, predictions=None,
                  history=None, commands=None, alerts=None, health=None):
    def fake(endpoint, params=None, timeout=None, cache_ttl=None,
             force=False, noncritical=False):
        return {'/api/dashboard': dashboard,
                '/api/predictions': predictions,
                '/api/readings/history': history,
                '/api/commands': commands,
                '/api/alerts': alerts,
                '/api/health': health}.get(endpoint)
    monkeypatch.setattr(app_module, 'fetch_from_backend', fake)
    monkeypatch.setattr(app_module, '_backend_dismissed_synthetic_keys',
                        lambda: set())


# ── quality fault degradation ────────────────────────────────────────
def test_quality_tds_zero_is_sensor_fault_not_excellent():
    q = app_module.assess_water_quality(0, 0.6, 11.6)
    assert q['quality_score'] is None
    assert q['quality_status'] == 'sensor_fault'
    assert 'tds_zero_fault' in q['sensor_faults']


def test_quality_normal_reading_scores_with_disclosure():
    q = app_module.assess_water_quality(200, 0.4, 22)
    assert q['quality_score'] >= 85
    assert 'SEN0189' in q['quality_disclosure']


def test_current_tds_zero_suppresses_score(client, monkeypatch):
    _mock_backend(monkeypatch, dashboard=_dashboard())
    data = client.get('/api/web/current').get_json()
    assert data['sensors']['quality_score'] is None
    assert data['quality_status'] == 'sensor_fault'
    assert data['esp32_online'] is False
    assert data['stale'] is True
    assert data['anomaly_score'] is None
    assert data['isolation_forest_status'] == 'unavailable_or_not_reported'


def test_current_ml_online_is_damped_not_lstm(client, monkeypatch):
    # Dashboard fails; health says forecast online but no LSTM loaded.
    _mock_backend(monkeypatch, dashboard=None, health={
        'db_connected': True, 'forecast_online': True, 'ml_online': True,
        'lstm_loaded': False, 'models_loaded': False,
        'isolation_forest_status': 'unavailable_model_missing'})
    data = client.get('/api/web/current').get_json()
    assert data['connections']['ml_online'] is True
    assert data['connections']['shadow_ml_online'] is False
    assert data['connections']['isolation_forest_status'] == \
        'unavailable_model_missing'


# ── predictions contract ─────────────────────────────────────────────
def test_predictions_passthrough_and_single_level(client, monkeypatch):
    _mock_backend(monkeypatch, dashboard=_dashboard(),
                  predictions=_predictions(stale=True))
    data = client.get('/api/web/predictions').get_json()
    assert data['forecast_is_live'] is False
    assert data['forecast_status'] == 'stale_not_live'
    assert data['forecast_method'] == 'damped_persistence'
    assert data['forecast_k'] == 0.70
    assert data['next_step_forecast']['predicted_level'] == 44.8
    assert data['anomaly_score_status'] == 'unavailable_model_missing'
    assert data['isolation_forest_status'] == 'unavailable_model_missing'
    assert data['depletion_estimate_status'].startswith('unavailable')
    assert data['shadow_forecast']['status'] == 'disabled'
    assert data['model_metrics']['rmse'] == 0.217
    assert data['model_metrics']['skill_vs_persistence'] == 0.584
    assert data['anomaly_model']['online'] is False
    assert data['prediction_model']['online'] is False
    # Single current level = latest reading; forecast input labelled.
    assert data['current_level'] == 89.5
    assert data['forecast_input_level'] == 45.4
    assert data['level_mismatch'] is True
    assert 'older reading' in data['level_mismatch_note']
    assert len(data['forecast']) == 1


def test_predictions_backend_stale_truth_when_dashboard_fails(client, monkeypatch):
    _mock_backend(monkeypatch, dashboard=None,
                  predictions=_predictions(stale=True))
    data = client.get('/api/web/predictions').get_json()
    assert data['stale'] is True
    assert data['forecast_is_live'] is False
    assert data['data_source'] == 'stale'


def test_canonical_fallback_is_historical_not_live():
    payload = app_module._canonical_predictions_payload()
    assert payload['forecast_is_live'] is False
    assert payload['forecast_status'] == 'historical_snapshot_not_live'
    assert 'not deployed' in payload['prediction_model']['name']
    assert payload['anomaly_model']['online'] is False


# ── history dedupe / MAE / anomaly rate ──────────────────────────────
def test_history_dedupes_and_reports_mae_unavailable(client, monkeypatch):
    base = datetime.now(UTC) - timedelta(days=13)
    rows = [
        {'id': 1, 'timestamp': _iso(base), 'water_level': 50, 'tds': 300,
         'turbidity': 1, 'temperature': 20, 'pump_status': 0,
         'anomaly_flag': 1, 'anomaly_score': -0.2},
        {'id': 2, 'timestamp': _iso(base), 'water_level': 51, 'tds': 300,
         'turbidity': 1, 'temperature': 20, 'pump_status': 0,
         'anomaly_flag': 0, 'anomaly_score': 0.1},
        {'id': 3, 'timestamp': _iso(base + timedelta(minutes=1)),
         'water_level': 52, 'tds': 300, 'turbidity': 1, 'temperature': 20,
         'pump_status': 1, 'anomaly_flag': 1, 'anomaly_score': None},
    ]
    _mock_backend(monkeypatch, history={'readings': rows})
    data = client.get('/api/web/history?days=7').get_json()
    assert data['data_points'] == 2
    assert data['duplicates_removed'] == 1
    assert data['readings'][0]['id'] == 2  # highest id wins
    assert data['anomaly_count'] == 1
    assert data['anomaly_rate'] == 0.5
    assert data['forecast_mae'] is None
    assert data['forecast_mae_status'] == 'not_available_mixed_provenance'
    assert data['stale'] is True
    assert data['data_source'] == 'stale'


# ── commands expiry / alerts summary ─────────────────────────────────
def test_old_accepted_command_is_expired_not_confirmed(client, monkeypatch):
    old = datetime.now(UTC) - timedelta(days=13)
    _mock_backend(monkeypatch, commands=[{
        'id': 5, 'command': 'ON', 'source': 'web', 'status': 'accepted',
        'timestamp': _iso(old), 'response_time_ms': 0}])
    data = client.get('/api/web/commands').get_json()
    cmd = data['commands'][0]
    assert cmd['status'] == 'expired'
    assert cmd['expired'] is True
    assert cmd['device_confirmed'] is False
    assert cmd['ack_status'] == 'relay_not_confirmed'


def test_alerts_summary_and_age(client, monkeypatch):
    old = datetime.now(UTC) - timedelta(days=13)
    _mock_backend(monkeypatch, dashboard=_dashboard(tds=200), alerts=[
        {'id': 1, 'message': 'Critical level', 'severity': 'critical',
         'timestamp': _iso(old), 'is_read': False},
        {'id': 2, 'message': 'TDS high', 'severity': 'warning',
         'timestamp': _iso(old), 'is_read': False}])
    data = client.get('/api/web/alerts').get_json()
    assert data['summary']['unread'] == data['unread']
    assert data['summary']['by_severity'].get('critical') == 1
    assert data['summary']['oldest_age_seconds'] > 12 * 86400
    assert all(a['age_seconds'] > 12 * 86400 for a in data['alerts'])
    assert data['last_reading_date'] is None


# ── static copy guards ───────────────────────────────────────────────
def test_no_live_lstm_or_illustrative_claims_in_portal():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    banned = ['ML-powered predictions (LSTM', 'FastAPI',
              'illustrative demo', '6 steps · ~54s',
              'Short-term LSTM forecast',
              'Expected level (step +6 of 6)',
              'ONNX artifact the API serves',
              '(08 Oct 2026; sensor offline since)',
              'LSTM (ONNX) shadow/research only', 'GRU + Random Forest', 'below 40%']
    for sub in ('templates', 'static/js', 'showcase'):
        for dirpath, _dirs, files in os.walk(os.path.join(root, sub)):
            for name in files:
                text = open(os.path.join(dirpath, name),
                            encoding='utf-8', errors='ignore').read()
                for phrase in banned:
                    assert phrase not in text, f'{phrase} in {name}'
    readme = open(os.path.join(root, 'README.md'), encoding='utf-8').read()
    assert 'damped persistence' in readme
    assert 'ONNX LSTM → Linear Regression fallback' not in readme


def test_final_live_defect_guards():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    app = open(os.path.join(root, 'app.py'), encoding='utf-8').read()
    assert "'name': 'Damped persistence (k=0.70)'" in app
    assert "merged['lowLevelThreshold'] = 20" in app
    hist = open(os.path.join(root, 'static/js/history.js'), encoding='utf-8').read()
    assert 'HIST_FETCH_TIMEOUT_MS = 100000' in hist
    alerts = open(os.path.join(root, 'static/js/alerts.js'), encoding='utf-8').read()
    assert 'unread of ${total} total alerts' in alerts
