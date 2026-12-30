"""Backend/session security batch 2026-12-19.

Covers: CSRF on session POST/DELETE routes, login rate limit (web +
API), bearer-token revocation, demo-account removal, closed
registration wording, dynamic overview badges, settings double-submit
guard. No live backend is contacted: BACKEND_URL points at a dead
port and the command/alert backend calls are monkeypatched, so no
pump command can be sent by this suite.
"""
import os
import re
import sys
import tempfile
import time

_TMP = tempfile.mkdtemp(prefix='aquaflow-test-')
os.environ['SECRET_KEY'] = 'test-only-secret-key'
os.environ['AQUAFLOW_USERS_FILE'] = os.path.join(_TMP, 'users.json')
os.environ['AQUAFLOW_REVOKED_TOKENS_FILE'] = os.path.join(_TMP, 'revoked.json')
os.environ['AQUAFLOW_COOKIE_SECURE'] = '0'
os.environ['AQUAFLOW_ALLOW_REGISTRATION'] = '0'
os.environ['BACKEND_URL'] = 'http://127.0.0.1:9'
os.environ.pop('WEB_API_KEY', None)

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import pytest  # noqa: E402

import app as app_module  # noqa: E402
import models  # noqa: E402

app_module.app.config['TESTING'] = True

USERNAME = 'tester'
EMAIL = 'tester@example.com'
PASSWORD = 'correct-horse-test-1'
if not models.User.get_by_username(USERNAME):
    models.User.create(USERNAME, EMAIL, PASSWORD)


@pytest.fixture(autouse=True)
def reset_state(tmp_path, monkeypatch):
    app_module._login_attempts.clear()
    app_module._settings_idempotency.clear()
    app_module._settings_last_save.clear()
    with app_module._revoked_tokens_lock:
        app_module._revoked_tokens.clear()
        app_module._revoked_tokens_mtime = None
    revoked_file = os.environ['AQUAFLOW_REVOKED_TOKENS_FILE']
    if os.path.exists(revoked_file):
        os.remove(revoked_file)
    monkeypatch.setattr(models, 'SETTINGS_FILE', str(tmp_path / 'settings.json'))
    app_module._backend_health['last_success'] = None
    app_module._backend_health['last_success_mono'] = None
    app_module._last_good_dashboard['payload'] = None
    yield


@pytest.fixture()
def client():
    return app_module.app.test_client()


def _form_csrf(html):
    match = re.search(r'name="csrf_token"[^>]*value="([^"]+)"', html)
    assert match, 'login form has no CSRF hidden field'
    return match.group(1)


def _meta_csrf(html):
    match = re.search(r'name="csrf-token" content="([^"]+)"', html)
    assert match, 'page has no csrf-token meta tag'
    return match.group(1)


def login_web(client):
    """Log in through the real form; return the session CSRF token."""
    page = client.get('/login')
    assert page.status_code == 200
    resp = client.post('/login', data={
        'username': USERNAME, 'password': PASSWORD,
        'csrf_token': _form_csrf(page.get_data(as_text=True)),
    })
    assert resp.status_code == 302, resp.get_data(as_text=True)[:500]
    dashboard = client.get('/dashboard')
    assert dashboard.status_code == 200
    return _meta_csrf(dashboard.get_data(as_text=True))


def api_token(client):
    resp = client.post('/api/auth/login',
                       json={'email': EMAIL, 'password': PASSWORD})
    assert resp.status_code == 200, resp.get_data(as_text=True)
    return resp.get_json()['token']


# ── 1. CSRF ──────────────────────────────────────────────────────────────

def test_login_form_requires_csrf_token(client):
    resp = client.post('/login', data={'username': USERNAME, 'password': PASSWORD})
    assert resp.status_code == 200  # form re-rendered, not logged in
    assert client.get('/dashboard').status_code == 302


def test_settings_post_requires_csrf(client):
    token = login_web(client)
    assert client.post('/api/web/settings', json={'tdsThreshold': 500}).status_code == 403
    assert client.post('/api/web/settings', json={'tdsThreshold': 500},
                       headers={'X-CSRFToken': 'wrong'}).status_code == 403
    ok = client.post('/api/web/settings', json={'tdsThreshold': 500},
                     headers={'X-CSRFToken': token})
    assert ok.status_code == 200 and ok.get_json()['success'] is True


def test_command_post_requires_csrf_and_never_reaches_backend_without_it(client, monkeypatch):
    sent = []
    monkeypatch.setattr(app_module, 'send_to_backend',
                        lambda *a, **k: sent.append(a) or {'success': True, 'command_id': 7})
    token = login_web(client)
    assert client.post('/api/web/command', json={'command': 'OFF'}).status_code == 403
    assert sent == []  # blocked before any backend/pump dispatch
    ok = client.post('/api/web/command', json={'command': 'OFF'},
                     headers={'X-CSRFToken': token})
    assert ok.status_code == 200 and len(sent) == 1


def test_alerts_mutations_require_csrf(client, monkeypatch):
    monkeypatch.setattr(app_module, '_get_synthetic_alerts', lambda *a, **k: [])
    monkeypatch.setattr(app_module, '_backend_write', lambda *a, **k: {'marked': 0, 'deleted': 0})
    monkeypatch.setattr(app_module, '_persist_synthetic_dismissal_async', lambda key: None)
    token = login_web(client)
    headers = {'X-CSRFToken': token}
    assert client.post('/api/web/alerts/read-all').status_code == 403
    assert client.post('/api/web/alerts/read-all', headers=headers).status_code == 200
    assert client.post('/api/web/alerts/9001/read', json={}).status_code == 403
    assert client.post('/api/web/alerts/9001/read', json={}, headers=headers).status_code == 200
    assert client.delete('/api/web/alerts/9001').status_code == 403
    assert client.delete('/api/web/alerts/9001', headers=headers).status_code == 200
    assert client.delete('/api/web/alerts/clear-read').status_code == 403
    assert client.delete('/api/web/alerts/clear-read', headers=headers).status_code == 200


def test_fcm_token_post_requires_csrf_for_session(client):
    token = login_web(client)
    assert client.post('/api/web/fcm-token', json={'token': 'x'}).status_code == 403
    ok = client.post('/api/web/fcm-token', json={'token': 'x'},
                     headers={'X-CSRFToken': token})
    assert ok.status_code == 200


def test_logout_is_post_only_and_csrf_protected(client):
    token = login_web(client)
    assert client.get('/logout').status_code == 405
    assert client.post('/logout').status_code == 403
    assert client.get('/dashboard').status_code == 200  # still logged in
    resp = client.post('/logout', data={'csrf_token': token})
    assert resp.status_code == 302
    assert client.get('/dashboard').status_code == 302  # now logged out


def test_bearer_auth_is_csrf_exempt(client):
    token = api_token(client)
    resp = client.post('/api/web/settings', json={'tdsThreshold': 510},
                       headers={'Authorization': f'Bearer {token}'})
    assert resp.status_code == 200


def test_invalid_bearer_does_not_bypass_csrf(client):
    login_web(client)  # session cookie present
    resp = client.post('/api/web/settings', json={'tdsThreshold': 510},
                       headers={'Authorization': 'Bearer not-a-real-token'})
    assert resp.status_code == 403


# ── 2. Login rate limit ──────────────────────────────────────────────────

def test_api_login_rate_limit(client):
    for _ in range(app_module.LOGIN_MAX_FAILURES):
        resp = client.post('/api/auth/login',
                           json={'email': EMAIL, 'password': 'wrong'})
        assert resp.status_code == 401
    # Even the correct password is refused during the lockout.
    resp = client.post('/api/auth/login',
                       json={'email': EMAIL, 'password': PASSWORD})
    assert resp.status_code == 429
    assert int(resp.headers['Retry-After']) > 0
    assert 'Too many failed login attempts' in resp.get_json()['message']


def test_web_login_rate_limit(client):
    page = client.get('/login')
    form_token = _form_csrf(page.get_data(as_text=True))
    for _ in range(app_module.LOGIN_MAX_FAILURES):
        resp = client.post('/login', data={
            'username': USERNAME, 'password': 'wrong', 'csrf_token': form_token})
        assert resp.status_code == 200
    resp = client.post('/login', data={
        'username': USERNAME, 'password': PASSWORD, 'csrf_token': form_token})
    assert resp.status_code == 429
    assert 'Too many failed login attempts' in resp.get_data(as_text=True)


def test_successful_login_clears_failure_count(client):
    for _ in range(app_module.LOGIN_MAX_FAILURES - 1):
        client.post('/api/auth/login', json={'email': EMAIL, 'password': 'wrong'})
    assert client.post('/api/auth/login',
                       json={'email': EMAIL, 'password': PASSWORD}).status_code == 200
    for _ in range(app_module.LOGIN_MAX_FAILURES - 1):
        resp = client.post('/api/auth/login',
                           json={'email': EMAIL, 'password': 'wrong'})
        assert resp.status_code == 401  # not locked: counter was cleared


# ── 3. Bearer-token revocation ───────────────────────────────────────────

def test_logout_revokes_bearer_token(client):
    token = api_token(client)
    headers = {'Authorization': f'Bearer {token}'}
    assert client.get('/api/auth/me', headers=headers).status_code == 200
    resp = client.post('/api/auth/logout', headers=headers)
    assert resp.status_code == 200 and resp.get_json()['revoked'] is True
    assert client.get('/api/auth/me', headers=headers).status_code == 401
    # Revoked token no longer authorises the web API either.
    assert client.get('/api/web/settings', headers=headers).status_code == 401
    # A fresh login still works and is a different token.
    fresh = api_token(client)
    assert fresh != token
    assert client.get('/api/auth/me',
                      headers={'Authorization': f'Bearer {fresh}'}).status_code == 200


def test_legacy_token_without_jti_can_be_revoked(client):
    user = models.User.get_by_username(USERNAME)
    legacy = app_module._auth_serializer().dumps({'user_id': str(user.id)})
    headers = {'Authorization': f'Bearer {legacy}'}
    assert client.get('/api/auth/me', headers=headers).status_code == 200
    client.post('/api/auth/logout', headers=headers)
    assert client.get('/api/auth/me', headers=headers).status_code == 401


def test_revocation_survives_memory_clear(client):
    token = api_token(client)
    headers = {'Authorization': f'Bearer {token}'}
    client.post('/api/auth/logout', headers=headers)
    # Simulate a restart: drop the in-memory copy, keep the file.
    with app_module._revoked_tokens_lock:
        app_module._revoked_tokens.clear()
        app_module._revoked_tokens_mtime = None
    assert client.get('/api/auth/me', headers=headers).status_code == 401


# ── 4. Demo admin removal ────────────────────────────────────────────────

def test_no_demo_account_is_auto_created(tmp_path, monkeypatch):
    monkeypatch.setattr(models, 'USERS_FILE', str(tmp_path / 'missing-users.json'))
    assert models.load_users() == []
    assert not (tmp_path / 'missing-users.json').exists()


def test_demo_code_paths_removed_from_source():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    for name in ('models.py', 'app.py'):
        source = open(os.path.join(root, name), encoding='utf-8').read()
        assert 'AQUAFLOW_DEMO_USER' not in source, name
        assert 'demo_enabled' not in source, name
        assert 'default_admin' not in source, name


# ── 5. Closed registration wording ───────────────────────────────────────

def test_login_page_says_registration_closed(client):
    html = client.get('/login').get_data(as_text=True)
    assert 'Registration is closed' in html
    assert 'Create an account' not in html


def test_overview_page_has_no_signup_links(client, monkeypatch):
    monkeypatch.setattr(app_module, 'fetch_from_backend', lambda *a, **k: None)
    login_web(client)
    html = client.get('/overview').get_data(as_text=True)
    assert 'Sign Up' not in html
    assert 'Create Account' not in html
    # Logged-out rendering (the branch that used to show sign-up links)
    # now states registration is closed instead.
    from flask import render_template
    current = {'sensors': {'water_level': 0, 'quality_score': 0, 'tds_ppm': 0,
                           'turbidity_ntu': 0, 'temperature_c': 0, 'pump_state': False},
               'ml': {'status': 'Normal', 'prediction': 'Within envelope'},
               'connections': {'cloud_online': False}}
    with app_module.app.test_request_context('/overview'):
        anon_html = render_template('index.html', title='System Overview',
                                    settings={}, current=current)
    assert 'Sign Up' not in anon_html
    assert 'Create Account' not in anon_html
    assert 'Registration closed' in anon_html


def test_register_route_redirects_when_closed(client):
    resp = client.get('/register')
    assert resp.status_code == 302
    assert '/login' in resp.headers['Location']


# ── 6. Overview badges/date dynamic ──────────────────────────────────────

def test_system_overview_badges_are_dynamic_and_honest(client):
    login_web(client)
    html = client.get('/system-overview').get_data(as_text=True)
    assert 'Backend status is being refreshed' in html
    assert 'Last known reading:' in html
    assert '9,594 real sensor readings' not in html
    assert 'Sep 2026 export' in html

    app_module._backend_health['last_success'] = app_module.now_pkt().isoformat()
    app_module._backend_health['last_success_mono'] = time.monotonic()
    html = client.get('/system-overview').get_data(as_text=True)
    assert 'Backend answered recently' in html


# ── 7. Settings double-submit guard ──────────────────────────────────────

def test_settings_idempotency_key_replays_without_resaving(client, monkeypatch):
    saves = []
    original_save = models.Settings.save

    def counting_save(data):
        saves.append(dict(data))
        original_save(data)

    monkeypatch.setattr(models.Settings, 'save', staticmethod(counting_save))
    token = login_web(client)
    headers = {'X-CSRFToken': token, 'Idempotency-Key': 'test-key-1'}
    first = client.post('/api/web/settings', json={'tdsThreshold': 520}, headers=headers)
    second = client.post('/api/web/settings', json={'tdsThreshold': 520}, headers=headers)
    assert first.status_code == second.status_code == 200
    assert second.get_json().get('idempotent_replay') is True
    assert len(saves) == 1
    # Same key, different payload: a client bug, refused.
    conflict = client.post('/api/web/settings', json={'tdsThreshold': 530}, headers=headers)
    assert conflict.status_code == 409
    assert len(saves) == 1


def test_settings_identical_double_submit_deduped(client, monkeypatch):
    saves = []
    original_save = models.Settings.save

    def counting_save(data):
        saves.append(dict(data))
        original_save(data)

    monkeypatch.setattr(models.Settings, 'save', staticmethod(counting_save))
    token = login_web(client)
    headers = {'X-CSRFToken': token}
    first = client.post('/api/web/settings', json={'tdsThreshold': 540}, headers=headers)
    second = client.post('/api/web/settings', json={'tdsThreshold': 540}, headers=headers)
    assert first.status_code == second.status_code == 200
    assert second.get_json().get('duplicate') is True
    assert len(saves) == 1
    # A genuinely different save right after still goes through.
    third = client.post('/api/web/settings', json={'tdsThreshold': 550}, headers=headers)
    assert third.status_code == 200 and len(saves) == 2
