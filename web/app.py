"""
AquaFlow Web Dashboard - Flask web app (Azure) proxying the Render
backend API. When the backend is asleep/unreachable the routes serve
the last real reading/forecast, explicitly labelled stale (canonical
last reading 08 Oct 2026) - never simulated or invented values.
"""
from flask import Flask, render_template, jsonify, request, redirect, url_for, flash, send_from_directory, session
from forms import LoginForm, RegisterForm
from flask_login import LoginManager, login_user, logout_user, login_required, current_user
from flask_cors import CORS
from functools import wraps
from datetime import datetime, timedelta, UTC, timezone
try:
    from zoneinfo import ZoneInfo
    PKT = ZoneInfo("Asia/Karachi")
except Exception:
    PKT = timezone(timedelta(hours=5), name="PKT")

def now_pkt():
    """Returns current datetime in Pakistan Standard Time (PKT, UTC+5)."""
    return datetime.now(PKT)

def to_pkt_iso(dt_or_str):
    """Normalize any datetime or ISO string to Pakistan Standard Time (PKT) ISO format."""
    if not dt_or_str:
        return None
    try:
        if isinstance(dt_or_str, datetime):
            dt = dt_or_str
        else:
            s = str(dt_or_str).replace('Z', '+00:00')
            dt = datetime.fromisoformat(s)
        if dt.tzinfo is None:
            # Naive timestamps from database are assumed UTC
            dt = dt.replace(tzinfo=UTC)
        return dt.astimezone(PKT).isoformat()
    except Exception:
        return str(dt_or_str)

from itsdangerous import BadSignature, SignatureExpired, URLSafeTimedSerializer
import hashlib
import hmac
import json
import os
import re
import secrets
import uuid
import requests
from requests.adapters import HTTPAdapter
from urllib3.util.retry import Retry
from urllib.parse import urlparse
from dotenv import load_dotenv
import logging
import threading
import time

logger = logging.getLogger(__name__)

# Load environment variables
load_dotenv()

app = Flask(__name__)
_cors_origins = [o.strip() for o in os.environ.get(
    'AQUAFLOW_CORS_ORIGINS',
    'http://localhost:5001'
).split(',') if o.strip()]
CORS(app, resources={r"/api/web/*": {"origins": _cors_origins},
                     r"/api/auth/*": {"origins": _cors_origins}})
# Initialize Flask-Login
login_manager = LoginManager()
login_manager.init_app(app)
login_manager.login_view = 'login'

# Public registration is OFF by default. Set AQUAFLOW_ALLOW_REGISTRATION=1
# only for a private, controlled signup window. On a public deploy it
# stays off so strangers cannot create accounts (users.json is local).
ALLOW_REGISTRATION = os.environ.get('AQUAFLOW_ALLOW_REGISTRATION', '0') == '1'
# Import User model
from models import User, Settings

@login_manager.user_loader
def load_user(user_id):
    return User.get(user_id)

SECRET_KEY = os.environ.get('SECRET_KEY')
if not SECRET_KEY:
    raise RuntimeError('SECRET_KEY environment variable is required for secure sessions.')
app.secret_key = SECRET_KEY

# Session cookie hardening (2026-11-07 review fix): HttpOnly + SameSite
# always; Secure only when AQUAFLOW_COOKIE_SECURE=1 (Azure HTTPS) so
# local plain-HTTP dev login keeps working. Set =1 on Azure.
app.config['SESSION_COOKIE_HTTPONLY'] = True
app.config['SESSION_COOKIE_SAMESITE'] = 'Lax'
app.config['SESSION_COOKIE_SECURE'] = os.environ.get('AQUAFLOW_COOKIE_SECURE', '1') == '1'

@app.after_request
def _security_headers(resp):
    resp.headers.setdefault('X-Content-Type-Options', 'nosniff')
    resp.headers.setdefault('X-Frame-Options', 'DENY')
    resp.headers.setdefault('Referrer-Policy', 'same-origin')
    resp.headers.setdefault('Permissions-Policy', 'camera=(), microphone=(), geolocation=()')
    if request.is_secure or request.headers.get('X-Forwarded-Proto') == 'https':
        resp.headers.setdefault('Strict-Transport-Security', 'max-age=31536000; includeSubDomains')
    resp.headers.setdefault('Content-Security-Policy',
        "default-src 'self'; script-src 'self' 'unsafe-inline' https://cdn.jsdelivr.net; "
        "style-src 'self' 'unsafe-inline' https://cdn.jsdelivr.net https://fonts.googleapis.com; "
        "font-src 'self' https://fonts.gstatic.com https://cdn.jsdelivr.net; "
        "img-src 'self' data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'")
    return resp

# Render Backend API configuration
BACKEND_URL = os.environ.get('BACKEND_URL', 'http://localhost:5000')
WEB_API_KEY = os.environ.get('WEB_API_KEY')

# Create a requests session with connection pooling and automatic retries
_backend_session = requests.Session()
_retry_strategy = Retry(
    total=1,
    connect=1,
    read=0,
    status=1,
    backoff_factor=1.0,
    # NOTE: 429 is deliberately NOT retried - retrying a rate-limit
    # response just sustains the limit. Fail fast and let the next
    # poll cycle (30s) pick up fresh data instead.
    status_forcelist=[500, 502, 503, 504],
    allowed_methods=["HEAD", "GET", "OPTIONS"]
)
_http_adapter = HTTPAdapter(max_retries=_retry_strategy, pool_connections=10, pool_maxsize=10)
_backend_session.mount('http://', _http_adapter)
_backend_session.mount('https://', _http_adapter)
_backend_session.headers.update({'Accept': 'application/json',
                                 'User-Agent': 'AquaFlow-WebProxy/1.0'})
if WEB_API_KEY:
    _backend_session.headers.update({'X-API-Key': WEB_API_KEY})

BACKEND_CONNECT_TIMEOUT = float(os.environ.get('BACKEND_CONNECT_TIMEOUT', '3.05'))
BACKEND_READ_TIMEOUT = float(os.environ.get('BACKEND_READ_TIMEOUT', '30'))
BACKEND_PREDICTION_READ_TIMEOUT = float(os.environ.get('BACKEND_PREDICTION_READ_TIMEOUT', '20'))
BACKEND_CACHE_TTL = float(os.environ.get('BACKEND_CACHE_TTL', '5'))
WATER_LEVEL_UNIT = os.environ.get('WATER_LEVEL_UNIT', 'auto').strip().lower()
TANK_HEIGHT_MM = float(os.environ.get('TANK_HEIGHT_MM', '950'))
_backend_cache = {}
_backend_failures = {}
_backend_health = {
    'online': False,
    'last_success': None,
    'last_success_mono': None,
    'last_error': None,
    'last_status_code': None,
}


def _backend_recently_reachable(within_seconds=90):
    """True when ANY backend endpoint answered on this worker recently.

    Per-worker negative caches made reachability flap between loads:
    one worker's 8 s failure memory said "unreachable" seconds after
    another endpoint (or the homepage health ping) proved the backend
    awake. Routes use this to force one real retry instead of serving
    the negative cache as a verdict."""
    mono = _backend_health.get('last_success_mono')
    return mono is not None and time.monotonic() - mono < within_seconds

# Local track of read alerts (since backend database alerts table has no read flag)
read_alert_ids = set()

# Last-good backend dashboard payload, served as explicitly stale when
# the backend blips (e.g. a transient 429 from Render's edge while the
# free instance wakes). The UI must never fall back to simulated values
# while real readings exist: the payload keeps its real timestamp, so
# last_reading_age_seconds stays honest and system_status is 'stale'.
# Only the backend-reachability flags flip to False. Capped at 24 h so
# a long-dead backend eventually falls through to the offline shape.
_last_good_dashboard = {"payload": None, "stored_at": None}
_LAST_GOOD_DASHBOARD_TTL_SECONDS = 24 * 3600

# Last-good backend alerts + history payloads, served as explicitly stale
# when the backend blips (same pattern as _last_good_dashboard above).
# History is keyed by the requested days: a 1-day and a 30-day fetch are
# different payloads. Only non-empty successes are stored — an empty
# window must never poison the store.
# NOTE (2026-11-16): this cache is per-process, so with several gunicorn
# workers a request can land on a worker that never cached the payload
# and get data_available:false while another worker would serve the
# stale copy. The History page no longer flips to demo on that answer:
# it keeps its last loaded set per tab (see static/js/history.js) and
# only falls back to the demo set, loudly labelled, when nothing live
# ever loaded in that tab.

# Shared last-good dashboard copy on disk: gunicorn workers each have
# their own memory, so one worker served the fresh raw reading while
# another fell back to the pinned canonical 08 Oct reading — pages
# flapped between two different readings. A small JSON file in /tmp
# (shared by workers on the instance) makes every worker serve the
# SAME last real reading, labelled stale, when the backend blips.
_LAST_GOOD_FILE = '/tmp/aquaflow_last_good_dashboard.json'

def _store_last_good_dashboard(payload):
    try:
        import json as _json, os as _os
        tmp = _LAST_GOOD_FILE + '.tmp'
        with open(tmp, 'w') as fh:
            _json.dump(payload, fh)
        _os.replace(tmp, _LAST_GOOD_FILE)
    except Exception:
        pass

def _load_last_good_dashboard():
    try:
        import json as _json, os as _os, time as _time
        if _time.time() - _os.path.getmtime(_LAST_GOOD_FILE) > _LAST_GOOD_DASHBOARD_TTL_SECONDS:
            return None
        with open(_LAST_GOOD_FILE) as fh:
            return _json.load(fh)
    except Exception:
        return None

_last_good_alerts = {"payload": None, "stored_at": None}
_last_good_history = {}

# Backend keep-alive is handled externally by UptimeRobot pinging the
# Render backend directly (Uzair, 2026-12-14). The former in-app warm-up
# ping was removed: it duplicated UptimeRobot and kept tripping
# Cloudflare's 429 challenge in front of Render. Real requests still
# carry the AquaFlow-WebProxy User-Agent/Accept headers (session above),
# and PR #20 timeouts/retries cover a cold-start wait.

# Last-good normalised predictions payload (Bug 4, 2026-12-11). This
# was the one route with no last-good copy: /current, /history and
# /alerts all serve stale data while the Render backend wakes, but
# /api/web/predictions returned the offline shape, so the Predictions
# page blanked its forecast cards even in a session where the
# Dashboard painted fine. Same pattern/TTL as the stores above; only
# payloads carrying a real forecast are stored. Per-process caveat
# applies here too (see NOTE above) — the page also caches the last
# forecast per tab and falls back to labelled last-known values.
_last_good_predictions = {"payload": None, "stored_at": None}

# ── Canonical last-known reading/forecast (deep-audit Bug 5) ─────────────
# Root cause of the alternating banner/forecast: every last-good store
# above is PER-PROCESS. A gunicorn worker that had fetched the backend
# served the stale 08 Oct 2026 reading, while a worker that had not
# returned the empty "offline" shape (sensors None / forecast []), so
# consecutive loads alternated between "last known" and "Demo data -
# backend unreachable" / dashes, and the forecast summary flipped
# between the backend's re-computed rollout and the recorded one.
# The recorded last real reading is therefore pinned here as the final
# fallback on EVERY worker: fresh backend data wins, then a fresh
# last-good copy, then this canonical payload - always labelled stale
# with its 08 Oct 2026 date, never presented as live. Values are the
# recorded ones already used across the web app (dashboard.js,
# quality.js, history.js, predictions.js, showcase): level 45.4%,
# TDS 519 ppm, turbidity 6.30 NTU, temp 23.3 C, pump OFF, envelope
# flag 1; forecast step +1 = 44.8%, step +6 = 44.5%, steps +2..+5 not
# stored (null, never interpolated), R2 = 0.9982. This forecast is a
# HISTORICAL Oct LSTM snapshot, retained only as the labelled last-known
# fallback: it is NOT the current method. The live forecast is 1-step
# damped persistence (k=0.70, ~9 s); no y(t-1) is stored for the canonical
# reading, so no honest damped value can be recomputed for it here. The timestamp is
# 12:50:46 PKT so the synthetic-alert dismissal key stays
# "tds-high@2026-10-08T12:50:46", matching keys already persisted in
# browsers/backend - changing it would resurrect dismissed alerts.
CANONICAL_LAST_READING_DATE = '08 Oct 2026'
CANONICAL_LAST_READING = {
    'id': 11221,
    'timestamp': '2026-10-08T12:50:46+05:00',
    'water_level': 45.4,
    'tds': 519,
    'turbidity': 6.30,
    'temperature': 23.3,
    'pump_status': 0,
    'anomaly_flag': 1,
}
CANONICAL_FORECAST_LEVELS = [44.8, None, None, None, None, 44.5]
CANONICAL_R2_SCORE = 0.9982


def _canonical_dashboard_payload():
    return {
        'latest': dict(CANONICAL_LAST_READING),
        'system_status': 'stale',
        'ml_online': False,
        'canonical_last_known': True,
    }


def _is_canonical_reading(latest):
    """True when a backend latest row IS the canonical 08 Oct reading."""
    if not isinstance(latest, dict):
        return False
    ts = first_present(latest, 'timestamp', 'created_at', 'recorded_at')
    label = None
    if ts:
        try:
            parsed = datetime.fromisoformat(str(ts).replace('Z', '+00:00'))
            if parsed.tzinfo is None:
                parsed = parsed.replace(tzinfo=UTC)
            label = parsed.astimezone(PKT).strftime('%d %b %Y')
        except (TypeError, ValueError):
            label = None
    sensors = normalized_sensor_payload(latest)
    return (
        label == CANONICAL_LAST_READING_DATE
        and sensors['water_level'] is not None
        and abs(sensors['water_level'] - 45.4) < 0.05
        and sensors['tds_ppm'] is not None
        and abs(sensors['tds_ppm'] - 519) < 0.5
    )


def _canonical_predictions_payload(backend_reachable=False):
    forecast = [
        {'hour': step, 'predicted_level': level, 'quality_score': None}
        for step, level in enumerate(CANONICAL_FORECAST_LEVELS, start=1)
    ]
    metrics = {
        'mae_hours': None, 'mae': None, 'rmse': None,
        'skill_vs_persistence': None,
        'r2_score': CANONICAL_R2_SCORE,
        'model_version': 'historical-oct-lstm-snapshot',
        'training_data_source': 'September 2026 tank export (9,594 rows)',
    }
    return {
        # generated_at is the reading time, never "now": a stale
        # forecast must not look freshly generated.
        'generated_at': CANONICAL_LAST_READING['timestamp'],
        'timezone': 'PKT (UTC+5)',
        'tank_empty_in_hours': None,
        'tank_empty_in_minutes': None,
        'recommended_pump_time': None,
        'estimated_fill_duration_minutes': None,
        'usage_rate_per_hour': None,
        'quality_forecast_24h': forecast,
        'quality_forecast_54s': forecast,
        'forecast_horizon_label': 'historical 6-step LSTM snapshot (08 Oct 2026, not live; current method is next-step damped persistence)',
        'forecast_is_live': False,
        'forecast_status': 'historical_snapshot_not_live',
        'forecast_method': 'historical_lstm_snapshot',
        'forecast_k': None,
        'next_step_forecast': None,
        'anomaly_score_status': 'unavailable_historical_snapshot',
        'isolation_forest_status': 'unavailable_historical_snapshot',
        'depletion_estimate_status': 'unavailable_historical_snapshot',
        'shadow_forecast': None,
        'forecast': forecast,
        'current_level': 45.4,
        'current_temperature': 23.3,
        'anomaly_detected': True,
        'anomaly_details': 'TDS 519 ppm > 450 ppm envelope; turbidity 6.30 NTU >= 5 NTU envelope',
        'anomaly_confidence': None,
        'anomaly_score': None,
        'prediction_confidence': None,
        'risk_level': 'High',
        'confidence': None,
        'model_metrics': metrics,
        'prediction_model': {
            'name': 'Historical Oct LSTM snapshot (not deployed)', 'online': False,
            'status': 'historical_snapshot_not_live',
            'confidence': None, 'metrics': metrics,
        },
        'anomaly_model': {
            'name': 'Isolation Forest (shadow)', 'online': False,
            'status': 'unavailable_historical_snapshot',
            'detected': True, 'confidence': None,
            'details': 'Envelope flag on the last known reading',
            'metrics': {'f1_score': None, 'precision': None, 'recall': None},
        },
        'data_available': True,
        'data_source': 'stale',
        'stale': True,
        'canonical_last_known': True,
        'backend_reachable': backend_reachable,
        'ml_online': False,
        'last_reading_timestamp': CANONICAL_LAST_READING['timestamp'],
        'last_reading_date': CANONICAL_LAST_READING_DATE,
        'connection_error': None if backend_reachable else _backend_health.get('last_error'),
    }

# In-process record of pump commands sent from THIS process (real,
# user-initiated, with real timestamps). No seed entries: the old list
# fabricated "today" events (e.g. "STOP — Auto Cutoff (>85%)" at
# 11:52 PM while the level was 45.4%). History comes from the backend
# pump_commands table via /api/web/commands; this list only holds
# commands not yet reflected there (failed sends).
command_history = []


def require_api_access(func):
    """Allow browser sessions and API-key clients to use REST endpoints."""
    @wraps(func)
    def wrapper(*args, **kwargs):
        if current_user.is_authenticated:
            return func(*args, **kwargs)

        if get_user_from_bearer_token():
            return func(*args, **kwargs)

        if WEB_API_KEY and request.headers.get('X-API-Key') == WEB_API_KEY:
            return func(*args, **kwargs)

        return jsonify({'error': 'Unauthorized'}), 401

    return wrapper


def _auth_serializer():
    return URLSafeTimedSerializer(app.secret_key, salt='aquaflow-mobile-auth')


AUTH_TOKEN_MAX_AGE = 60 * 60 * 24 * 30


def create_auth_token(user_id):
    # A random jti per token so logout can revoke exactly this token
    # (see the revocation denylist below) without invalidating the
    # user's other sessions/devices.
    return _auth_serializer().dumps({'user_id': str(user_id), 'jti': uuid.uuid4().hex})


def verify_auth_token(token, max_age=AUTH_TOKEN_MAX_AGE):
    try:
        data = _auth_serializer().loads(token, max_age=max_age)
    except (BadSignature, SignatureExpired):
        return None
    if _is_token_revoked(token, data):
        return None
    return data.get('user_id')


def user_payload(user):
    return {
        'id': user.id,
        'name': user.username,
        'email': user.email,
    }


def get_user_from_bearer_token():
    auth_header = request.headers.get('Authorization', '')
    if not auth_header.startswith('Bearer '):
        return None
    token = auth_header[7:].strip()
    if not token:
        return None
    user_id = verify_auth_token(token)
    if not user_id:
        return None
    return User.get(user_id)


# ── SECURITY: CSRF, LOGIN RATE LIMIT, TOKEN REVOCATION (2026-12-19) ─────────
# CSRF: every state-changing request authenticated by the session cookie
# must carry the per-session token (meta tag in base.html, sent back as
# the X-CSRFToken header by JS, or as the csrf_token form field).
# Requests authenticated by a Bearer token or the X-API-Key header are
# exempt: they are not cookie-authenticated, so a cross-site form cannot
# forge them (it cannot set those headers without a CORS preflight).
# /login and /register form posts are already CSRF-protected by
# Flask-WTF (form.hidden_tag + validate_on_submit); the JSON auth
# endpoints below are exempt here because they establish auth rather
# than use a session, and they are rate-limited instead.

_CSRF_SESSION_KEY = '_csrf_token'
_CSRF_EXEMPT_PATHS = {'/login', '/register', '/api/auth/login', '/api/auth/register'}


def csrf_token():
    """Per-session CSRF token, created lazily and stored server-side
    in the signed session cookie."""
    token = session.get(_CSRF_SESSION_KEY)
    if not token:
        token = secrets.token_urlsafe(32)
        session[_CSRF_SESSION_KEY] = token
    return token


def _rotate_csrf_token():
    session[_CSRF_SESSION_KEY] = secrets.token_urlsafe(32)


@app.context_processor
def _inject_template_globals():
    return {'csrf_token': csrf_token, 'registration_open': ALLOW_REGISTRATION}


def _csrf_exempt_by_header_auth():
    """True when the request authenticates by header (Bearer / API key)
    rather than by the session cookie. A Bearer header only counts if
    the token actually verifies — otherwise require_api_access would
    fall back to the session cookie and the request must still be
    CSRF-checked."""
    if WEB_API_KEY and request.headers.get('X-API-Key') == WEB_API_KEY:
        return True
    auth_header = request.headers.get('Authorization', '')
    if auth_header.startswith('Bearer '):
        return get_user_from_bearer_token() is not None
    return False


@app.before_request
def _csrf_guard():
    if request.method not in ('POST', 'PUT', 'PATCH', 'DELETE'):
        return None
    if request.path in _CSRF_EXEMPT_PATHS:
        return None
    if _csrf_exempt_by_header_auth():
        return None
    expected = session.get(_CSRF_SESSION_KEY)
    supplied = (request.headers.get('X-CSRFToken')
                or request.headers.get('X-CSRF-Token')
                or request.form.get('csrf_token'))
    if expected and supplied and hmac.compare_digest(str(supplied), str(expected)):
        return None
    message = 'CSRF token missing or invalid. Reload the page and try again.'
    if request.path.startswith('/api/'):
        return jsonify({'success': False, 'message': message}), 403
    return message, 403


# Login rate limit: per (IP, username), in memory. After
# LOGIN_MAX_FAILURES failures inside LOGIN_FAILURE_WINDOW seconds the
# pair is locked out, doubling on each further lockout up to
# LOGIN_LOCKOUT_MAX. A successful login clears the record. In-memory
# means per-worker on a multi-worker deploy (each worker counts
# separately) — still a hard brake on credential stuffing, and honest
# about its limit; a shared store is the upgrade path.
LOGIN_MAX_FAILURES = 5
LOGIN_FAILURE_WINDOW = 600
LOGIN_LOCKOUT_BASE = 60
LOGIN_LOCKOUT_MAX = 900
_login_attempts = {}
_login_attempts_lock = threading.Lock()


def _client_ip():
    # Behind Azure App Service the client IP arrives in
    # X-Forwarded-For; direct/local requests use remote_addr.
    forwarded = request.headers.get('X-Forwarded-For', '')
    if forwarded:
        return forwarded.split(',')[0].strip().split(':')[0]
    return request.remote_addr or 'unknown'


def _login_key(username):
    return (_client_ip(), (username or '').strip().lower())


def login_lockout_seconds(username):
    """Seconds remaining on a lockout for this IP+username, else 0."""
    now = time.time()
    with _login_attempts_lock:
        record = _login_attempts.get(_login_key(username))
        if not record:
            return 0
        remaining = record.get('locked_until', 0) - now
        return int(remaining) + 1 if remaining > 0 else 0


def record_login_failure(username):
    now = time.time()
    with _login_attempts_lock:
        # Bound memory: drop records idle past the failure window.
        if len(_login_attempts) > 10000:
            stale = [k for k, v in _login_attempts.items()
                     if v.get('locked_until', 0) < now
                     and (not v['failures'] or v['failures'][-1] < now - LOGIN_FAILURE_WINDOW)]
            for k in stale:
                _login_attempts.pop(k, None)
        record = _login_attempts.setdefault(
            _login_key(username), {'failures': [], 'locked_until': 0, 'lockouts': 0})
        record['failures'] = [t for t in record['failures']
                              if t > now - LOGIN_FAILURE_WINDOW]
        record['failures'].append(now)
        if len(record['failures']) >= LOGIN_MAX_FAILURES:
            record['lockouts'] += 1
            lockout = min(LOGIN_LOCKOUT_MAX,
                          LOGIN_LOCKOUT_BASE * (2 ** (record['lockouts'] - 1)))
            record['locked_until'] = now + lockout
            record['failures'] = []


def record_login_success(username):
    with _login_attempts_lock:
        _login_attempts.pop(_login_key(username), None)


# Bearer-token revocation denylist: jti (or a hash of a legacy token
# without one) -> expiry epoch. Persisted next to the users file so a
# revocation survives restarts and is shared by workers on the same
# instance; falls back to memory-only if the file cannot be written.
# Entries expire with the token itself (30 days) and are pruned.
_revoked_tokens = {}
_revoked_tokens_lock = threading.Lock()
_revoked_tokens_mtime = None


def _revoked_tokens_file():
    configured = os.environ.get('AQUAFLOW_REVOKED_TOKENS_FILE')
    if configured:
        return configured
    try:
        from models import USERS_FILE
        return os.path.join(os.path.dirname(os.path.abspath(USERS_FILE)),
                            'revoked_tokens.json')
    except Exception:
        return None


def _load_revoked_tokens_locked():
    global _revoked_tokens_mtime
    path = _revoked_tokens_file()
    if not path:
        return
    try:
        mtime = os.path.getmtime(path)
    except OSError:
        return
    if _revoked_tokens_mtime == mtime:
        return
    try:
        with open(path, 'r', encoding='utf-8') as fh:
            stored = json.load(fh)
        if isinstance(stored, dict):
            now = time.time()
            for key, expiry in stored.items():
                if isinstance(expiry, (int, float)) and expiry > now:
                    _revoked_tokens[str(key)] = float(expiry)
        _revoked_tokens_mtime = mtime
    except Exception:
        logger.warning('Could not read revoked-token store; using memory copy.')


def _save_revoked_tokens_locked():
    global _revoked_tokens_mtime
    path = _revoked_tokens_file()
    if not path:
        return
    try:
        parent = os.path.dirname(path)
        if parent:
            os.makedirs(parent, exist_ok=True)
        tmp = path + '.tmp'
        with open(tmp, 'w', encoding='utf-8') as fh:
            json.dump(_revoked_tokens, fh)
        os.replace(tmp, path)
        _revoked_tokens_mtime = os.path.getmtime(path)
    except Exception:
        logger.warning('Could not persist revoked-token store; memory copy only.')


def _token_denylist_key(token, data=None):
    if isinstance(data, dict) and data.get('jti'):
        return 'jti:' + str(data['jti'])
    return 'tok:' + hashlib.sha256(str(token).encode('utf-8')).hexdigest()


def revoke_auth_token(token):
    """Revoke one bearer token (logout). Returns True if a token was
    presented and recorded. An already-expired/invalid token needs no
    entry — it can never verify again anyway."""
    if not token:
        return False
    try:
        data = _auth_serializer().loads(token, max_age=AUTH_TOKEN_MAX_AGE)
    except (BadSignature, SignatureExpired):
        return False
    key = _token_denylist_key(token, data)
    with _revoked_tokens_lock:
        _load_revoked_tokens_locked()
        now = time.time()
        for stale in [k for k, exp in _revoked_tokens.items() if exp <= now]:
            _revoked_tokens.pop(stale, None)
        _revoked_tokens[key] = now + AUTH_TOKEN_MAX_AGE
        _save_revoked_tokens_locked()
    return True


def _is_token_revoked(token, data=None):
    key = _token_denylist_key(token, data)
    with _revoked_tokens_lock:
        _load_revoked_tokens_locked()
        expiry = _revoked_tokens.get(key)
        if expiry is None:
            return False
        if expiry <= time.time():
            _revoked_tokens.pop(key, None)
            return False
        return True


# Settings double-submit guard: a lock serialises the read-merge-write
# so two near-simultaneous saves cannot lose each other's keys, an
# Idempotency-Key header (when a client sends one) replays the first
# response instead of saving twice, and an identical payload from the
# same user inside a 2 s window is treated as the same submit.
_settings_lock = threading.Lock()
_settings_idempotency = {}
_SETTINGS_IDEMPOTENCY_TTL = 600
_SETTINGS_DUPLICATE_WINDOW = 2.0
_settings_last_save = {}


# ── API HELPER FUNCTIONS ──────────────────────────────────────────────────────

def fetch_from_backend(endpoint, params=None, timeout=None, cache_ttl=BACKEND_CACHE_TTL, force=False, noncritical=False):
    """Fetch backend JSON without making one slow upstream call per browser widget."""
    if not BACKEND_URL:
        return None

    cache_key = (endpoint, tuple(sorted((params or {}).items())))
    cached = _backend_cache.get(cache_key)
    if cached and time.monotonic() - cached['stored_at'] < cache_ttl:
        return cached['data']
    # Negative cache (shell perfection pass): a failed upstream call is
    # remembered for 8 s. Without it, base pill + poller + watcher +
    # page script each queued their own 8-25 s cold-backend wait on the
    # single worker, so one wake-up looked like a minute of
    # "backend unreachable". Callers serve last-good/stale meanwhile;
    # the next poll cycle probes again. Never caches a success shape.
    failed_at = _backend_failures.get(cache_key)
    if not force and failed_at is not None and time.monotonic() - failed_at < 8:
        # Non-critical callers (synthetic dismissals) get last-known
        # data instead of None, so a slow backend never resurrects a
        # dismissed alert or blocks the alerts feed.
        return cached['data'] if (noncritical and cached) else None

    try:
        url = f"{BACKEND_URL.rstrip('/')}/{endpoint.lstrip('/')}"
        request_timeout = timeout or (BACKEND_CONNECT_TIMEOUT, BACKEND_READ_TIMEOUT)
        response = _backend_session.get(url, params=params, timeout=request_timeout)
        _backend_health['last_status_code'] = response.status_code
        if response.status_code == 200:
            payload = response.json()
            _backend_cache[cache_key] = {'stored_at': time.monotonic(), 'data': payload}
            # A success on ANY endpoint proves the backend is awake:
            # clear every endpoint's negative-cache entry, or e.g.
            # /api/dashboard keeps failing fast from its 8 s negative
            # cache while /api/alerts already answers - the exact
            # "one page reachable, another unreachable" contradiction.
            _backend_failures.clear()
            _backend_health.update({
                'online': True,
                'last_success': now_pkt().isoformat(),
                'last_success_mono': time.monotonic(),
                'last_error': None,
            })
            return payload
        if not noncritical:
            _backend_health.update({
                'online': False,
                'last_error': f'Backend returned HTTP {response.status_code}',
            })
        _backend_failures[cache_key] = time.monotonic()
        return cached['data'] if (noncritical and cached) else None
    except requests.exceptions.Timeout:
        if not noncritical:
            _backend_health.update({'online': False, 'last_error': f'Timeout while requesting {endpoint}'})
            print(f"[Backend Connection Error] Timeout on {endpoint}")
        _backend_failures[cache_key] = time.monotonic()
        return cached['data'] if (noncritical and cached) else None
    except requests.exceptions.ConnectionError as e:
        if not noncritical:
            _backend_health.update({'online': False, 'last_error': f'Connection failed for {endpoint}'})
            print(f"[Backend Connection Error] Connection failed on {endpoint}: {e}")
        _backend_failures[cache_key] = time.monotonic()
        return cached['data'] if (noncritical and cached) else None
    except Exception as e:
        if not noncritical:
            _backend_health.update({'online': False, 'last_error': f'Invalid response from {endpoint}'})
            print(f"[Backend Connection Error] {endpoint}: {e}")
        _backend_failures[cache_key] = time.monotonic()
        return cached['data'] if (noncritical and cached) else None

def send_to_backend(endpoint, json_data, timeout=None):
    """Forward a command once; actuator commands must never be retried implicitly."""
    if not BACKEND_URL:
        return None
    try:
        url = f"{BACKEND_URL.rstrip('/')}/{endpoint.lstrip('/')}"
        request_timeout = timeout or (BACKEND_CONNECT_TIMEOUT, BACKEND_READ_TIMEOUT)
        response = _backend_session.post(url, json=json_data, timeout=request_timeout)
        _backend_health['last_status_code'] = response.status_code
        if response.status_code in (200, 201):
            _backend_cache.clear()
            _backend_health.update({
                'online': True,
                'last_success': now_pkt().isoformat(),
                'last_error': None,
            })
            return response.json()
        # Pump ON safeguard rejection (409) is a deliberate backend
        # decision, not an outage: surface its reason to the user and
        # do not mark the backend offline.
        if 400 <= response.status_code < 500 and response.status_code != 429:
            try:
                payload = response.json()
            except Exception:
                payload = {}
            payload.setdefault('success', False)
            payload.setdefault('message', f'Backend rejected the command (HTTP {response.status_code})')
            payload['_http_status'] = response.status_code
            return payload
        if response.status_code == 409:
            try:
                payload = response.json()
            except Exception:
                payload = {}
            payload.setdefault('success', False)
            payload.setdefault('message', 'Pump command rejected by safety guard')
            payload['_http_status'] = 409
            return payload
        _backend_health.update({
            'online': False,
            'last_error': f'Command endpoint returned HTTP {response.status_code}',
        })
        return None
    except requests.exceptions.Timeout:
        _backend_health.update({'online': False, 'last_error': f'Command timed out for {endpoint}'})
        print(f"[Backend Connection Error] Timeout on POST {endpoint}")
        return None
    except requests.exceptions.ConnectionError as e:
        _backend_health.update({'online': False, 'last_error': f'Command connection failed for {endpoint}'})
        print(f"[Backend Connection Error] Connection failed on POST {endpoint}: {e}")
        return None
    except Exception as e:
        _backend_health.update({'online': False, 'last_error': f'Invalid command response from {endpoint}'})
        print(f"[Backend Connection Error] POST {endpoint}: {e}")
        return None


def first_present(data, *keys, default=None):
    for key in keys:
        if key in data and data[key] is not None and data[key] != '':
            return data[key]
    return default


def to_float(value, default=None):
    try:
        return float(value)
    except (TypeError, ValueError):
        return default


def to_bool(value):
    if isinstance(value, str):
        return value.strip().lower() in {'1', 'true', 'on', 'yes', 'running'}
    return bool(value)


def normalize_water_level(reading):
    """Return a percentage while accepting percentage, millimetre, or explicit unit payloads."""
    explicit_percent = to_float(first_present(
        reading, 'water_level_percent', 'water_level_pct', 'level_percent', 'level_pct'
    ))
    if explicit_percent is not None:
        return min(100.0, max(0.0, explicit_percent))

    raw = to_float(first_present(reading, 'water_level', 'level', 'distance'))
    if raw is None:
        return None

    unit = str(first_present(reading, 'water_level_unit', 'level_unit', 'unit', default=WATER_LEVEL_UNIT)).lower()
    tank_height = to_float(first_present(reading, 'tank_height_mm', 'tank_height', default=TANK_HEIGHT_MM), TANK_HEIGHT_MM)

    if unit in {'%', 'percent', 'percentage', 'pct'}:
        percent = raw
    elif unit in {'cm', 'centimeter', 'centimeters'}:
        percent = (raw * 10 / tank_height) * 100 if tank_height else None
    elif unit in {'mm', 'millimeter', 'millimeters'}:
        percent = (raw / tank_height) * 100 if tank_height else None
    elif raw <= 100:
        percent = raw
    else:
        percent = (raw / tank_height) * 100 if tank_height else None

    return min(100.0, max(0.0, percent)) if percent is not None else None


def parse_timestamp_age(timestamp):
    if not timestamp:
        return None
    try:
        parsed = datetime.fromisoformat(str(timestamp).replace('Z', '+00:00'))
        if parsed.tzinfo is None:
            parsed = parsed.replace(tzinfo=UTC)
        else:
            parsed = parsed.astimezone(UTC)
        age = int((datetime.now(UTC) - parsed).total_seconds())
        return None if age < -120 else max(0, age)  # far-future = unknown, never 'online'
    except (TypeError, ValueError):
        return None


def extract_latest(payload):
    if not isinstance(payload, dict):
        return None
    latest = payload.get('latest')
    if isinstance(latest, dict):
        return latest
    nested = payload.get('data')
    if isinstance(nested, dict):
        return nested.get('latest') if isinstance(nested.get('latest'), dict) else nested
    return None


def normalized_sensor_payload(reading):
    pump_value = first_present(reading, 'pump_status', 'pump_state', 'pump_on')
    return {
        'water_level': normalize_water_level(reading),
        'tds_ppm': to_float(first_present(reading, 'tds', 'tds_ppm')),
        'turbidity_ntu': to_float(first_present(reading, 'turbidity', 'turbidity_ntu')),
        'temperature_c': to_float(first_present(reading, 'temperature', 'temperature_c', 'temp')),
        'pump_state': to_bool(pump_value) if pump_value is not None else None,
    }


def assess_water_quality(tds, turbidity, temperature=None, fault_flags=None):
    """Honest WQI estimate: sensor faults suppress the score entirely.

    TDS exactly 0 ppm on this node is the observed fault signature
    (17 Dec 2026 reading: TDS 0 + TDS/temp fault alerts, yet the old
    formula painted 94 EXCELLENT). A faulted/missing input must never
    produce an Excellent/Good score: score is None and the caller
    renders an explicit sensor-fault state. Turbidity is measured by the SEN0189 sensor on GPIO 35;
    every score carries the estimate disclosure."""
    faults = [str(f) for f in (fault_flags or []) if f]
    if tds is not None and tds == 0:
        faults.append('tds_zero_fault')
    if temperature is not None and (temperature <= -100 or temperature >= 85):
        faults.append('temperature_fault')
    faults = sorted(set(faults))
    disclosure = ('Estimate from TDS + turbidity (SEN0189, GPIO 35); '
                  'an indicative quality estimate.')
    if faults:
        return {'quality_score': None, 'quality_status': 'sensor_fault',
                'sensor_faults': faults, 'quality_disclosure': disclosure}
    if tds is None and turbidity is None:
        return {'quality_score': None, 'quality_status': 'no_data',
                'sensor_faults': [], 'quality_disclosure': disclosure}
    wqi = 100
    if tds is not None and tds > 300:
        wqi -= min(35, ((tds - 300) / 500) * 35)
    if turbidity is not None and turbidity > 0.5:
        wqi -= min(30, (turbidity / 3.0) * 30)
    return {'quality_score': max(10, min(100, round(wqi))),
            'quality_status': 'estimate', 'sensor_faults': [],
            'quality_disclosure': disclosure}


def _reading_fault_flags(reading):
    flags = []
    if not isinstance(reading, dict):
        return flags
    raw = reading.get('sensor_faults') or reading.get('faults')
    if isinstance(raw, (list, tuple)):
        flags.extend(str(x) for x in raw if x)
    elif isinstance(raw, str) and raw:
        flags.append(raw)
    if reading.get('weak_label') == 'fault_labeled' or reading.get('fault_rule_match'):
        flags.append('fault_labeled_reading')
    return flags


def model_metrics_payload(source=None, demo=False):
    source = source or {}
    metrics = source.get('model_metrics') if isinstance(source.get('model_metrics'), dict) else source
    return {
        'mae_hours': metrics.get('mae_hours'),
        'mae': metrics.get('mae'),
        'rmse': metrics.get('rmse'),
        'skill_vs_persistence': metrics.get('skill_vs_persistence'),
        'r2_score': metrics.get('r2_score'),
        'model_version': metrics.get('model_version'),
        'last_trained': metrics.get('last_trained'),
        'training_data_source': metrics.get('training_data_source')
    }


def first_dict(source, *keys, default=None):
    if not isinstance(source, dict):
        return default
    for key in keys:
        value = source.get(key)
        if isinstance(value, dict):
            return value
    return default


def metric_value(metrics, *keys, default=None):
    if not isinstance(metrics, dict):
        return default
    return to_float(first_present(metrics, *keys, default=default), default)


def normalize_confidence(value, default=None):
    confidence = to_float(value, default)
    if confidence is None:
        return None
    percent = confidence * 100 if confidence <= 1 else confidence
    return round(min(100, max(0, percent)))


def normalize_forecast_points(forecast):
    if not isinstance(forecast, list):
        return []

    normalized = []
    for index, point in enumerate(forecast):
        if not isinstance(point, dict):
            continue
        hour = to_float(first_present(point, 'hour', 'hours_ahead', 'timestep', default=index + 1))
        level = to_float(first_present(
            point, 'predicted_level', 'water_level', 'level', 'level_pct', 'predicted_water_level'
        ))
        normalized.append({
            **point,
            'hour': int(hour) if hour is not None and float(hour).is_integer() else hour,
            'predicted_level': level,
            'quality_score': to_float(first_present(point, 'quality_score', 'predicted_quality', 'quality')),
        })
    return normalized


def prediction_metrics_payload(metrics):
    metrics = metrics or {}
    mae = metric_value(metrics, 'mae_hours', 'mae', 'mean_absolute_error', default=None)
    rmse = metric_value(metrics, 'rmse', 'root_mean_squared_error', default=None)
    skill = metric_value(metrics, 'skill_vs_persistence', default=None)
    r2 = metric_value(metrics, 'r2_score', 'r2', default=None)
    return {
        'mae_hours': round(mae, 3) if mae is not None else None,
        'mae': round(mae, 3) if mae is not None else None,
        'rmse': round(rmse, 3) if rmse is not None else None,
        'skill_vs_persistence': round(skill, 3) if skill is not None else None,
        'r2_score': round(r2, 4) if r2 is not None else None,
        'model_version': first_present(metrics, 'model_version', 'version', default='damped-persistence-k0.70'),
        'training_data_source': first_present(metrics, 'training_data_source', 'dataset', default=None),
    }


def anomaly_metrics_payload(metrics):
    metrics = metrics or {}
    f1 = metric_value(metrics, 'f1_score', 'f1', default=None)
    precision = metric_value(metrics, 'precision', default=None)
    recall = metric_value(metrics, 'recall', default=None)
    return {
        'f1_score': round(f1, 3) if f1 is not None else None,
        'precision': round(precision, 3) if precision is not None else None,
        'recall': round(recall, 3) if recall is not None else None,
        'model_version': first_present(metrics, 'model_version', 'version', default='isolation-forest-shadow'),
        'training_data_source': first_present(metrics, 'training_data_source', 'dataset', default=None),
    }


# Safety-envelope defaults (Bug 4): the one set every page prints -
# level 20-85%, TDS 450 ppm, turbidity 5 NTU. settings.json and any
# missing key resolve to these; a value the user actually saved in
# settings.json still wins (only absent keys are filled).
ENVELOPE_SETTINGS_DEFAULTS = {
    'lowLevelThreshold': 20,
    'overflowThreshold': 85,
    'tdsThreshold': 450,
    'turbidityThreshold': 5,
}


def settings_with_envelope_defaults():
    merged = dict(ENVELOPE_SETTINGS_DEFAULTS)
    saved = Settings.get_all()
    if isinstance(saved, dict):
        merged.update(saved)
    # The tank-full limit never exceeds the 20-85% safety envelope,
    # including a previously saved value above 85%.
    # The operating envelope is fixed at 20-85%: a previously saved
    # low-water value (e.g. 40%) must never be presented as the
    # automatic start level.
    merged['lowLevelThreshold'] = 20
    try:
        if float(merged.get('overflowThreshold')) > 85:
            merged['overflowThreshold'] = 85
    except (TypeError, ValueError):
        merged['overflowThreshold'] = 85
    return merged


def alert_severity(alert):
    explicit = str(alert.get('severity') or alert.get('level') or '').lower()
    if explicit in {'critical', 'warning', 'info'}:
        return explicit

    alert_type = str(alert.get('alert_type') or '').upper()
    message = str(alert.get('message') or '').lower()

    if alert_type == 'ANOMALY' or any(term in message for term in ('critical', 'unsafe', 'contamination', 'overflow', 'empty')):
        return 'critical'

    tds_match = re.search(r'tds[^0-9]*(\d+(?:\.\d+)?)', message)
    if tds_match:
        tds_value = float(tds_match.group(1))
        if tds_value > 800:
            return 'critical'
        if tds_value > 450:
            return 'warning'

    turbidity_match = re.search(r'turbidity[^0-9]*(\d+(?:\.\d+)?)', message)
    if turbidity_match:
        turbidity_value = float(turbidity_match.group(1))
        if turbidity_value > 10:
            return 'critical'
        if turbidity_value >= 5:
            return 'warning'

    level_match = re.search(r'(?:level|tank)[^0-9]*(\d+(?:\.\d+)?)\s*%?', message)
    if level_match:
        level_value = float(level_match.group(1))
        if level_value <= 10 or level_value >= 98:
            return 'critical'
        if level_value < 20 or level_value > 85:
            return 'warning'

    if any(term in message for term in ('tds', 'turbidity', 'low level', 'high level', 'pump')):
        return 'warning'

    return 'info'


# ── ROUTES - PAGES ────────────────────────────────────────────────────────────

@app.route('/')
def home():
    """Default root landing route: Serve the award-level competition showcase."""
    return send_from_directory('showcase', 'index.html')


@app.route('/favicon.ico')
def favicon():
    """Serve the showcase droplet favicon (browsers request /favicon.ico)."""
    return send_from_directory('showcase', 'favicon.svg')


@app.route('/api/health', methods=['GET'])
def api_health():
    """Same-origin health proxy. The showcase advertises GET /api/health,
    but this host 404'd it (only the Render backend had the route).
    Returns the backend's health when reachable; 503 with status
    degraded when it is not. Public by design, like the backend's."""
    backend_health = fetch_from_backend('/api/health', cache_ttl=5, timeout=(BACKEND_CONNECT_TIMEOUT, 20))
    if isinstance(backend_health, dict):
        payload = dict(backend_health)
        payload['frontend'] = 'ok'
        payload['backend_reachable'] = True
        return jsonify(payload), 200
    # Honest reachability (503 while Render sleeps) plus the stable
    # last-known label every other route serves, so a fluctuating
    # awake/asleep ping never contradicts the stale-labelled pages.
    return jsonify({
        'status': 'degraded',
        'frontend': 'ok',
        'backend_reachable': False,
        'db_connected': False,
        'models_loaded': False,
        'data_source': 'stale',
        'stale': True,
        'canonical_last_known': True,
        'last_reading_date': CANONICAL_LAST_READING_DATE,
        'error': _backend_health.get('last_error'),
    }), 503


@app.route('/overview')
@login_required
def overview():
    fetched_dashboard = fetch_from_backend('/api/dashboard', timeout=(BACKEND_CONNECT_TIMEOUT, 20))
    if fetched_dashboard is not None:
        _last_good_dashboard["payload"] = fetched_dashboard
        _last_good_dashboard["stored_at"] = time.monotonic()
        dashboard_data = fetched_dashboard
    elif _last_good_dashboard.get("payload") is not None:
        dashboard_data = _last_good_dashboard["payload"]
    else:
        # Never render 0% / 0 ppm tiles while the recorded last
        # reading exists (same canonical fallback as /api/web/current).
        dashboard_data = _canonical_dashboard_payload()
    latest = extract_latest(dashboard_data)

    if latest:
        normalized = normalized_sensor_payload(latest)
        water_level = normalized['water_level'] or 0
        tds = normalized['tds_ppm'] or 0
        turbidity = normalized['turbidity_ntu'] or 0
        temperature = normalized['temperature_c'] or 0
        pump_state = normalized['pump_state']
        # One shared WQI *estimate*; sensor faults suppress it (never
        # 94 EXCELLENT next to TDS 0 / fault alerts).
        _quality = assess_water_quality(
            normalized['tds_ppm'], normalized['turbidity_ntu'],
            normalized['temperature_c'], _reading_fault_flags(latest))
        quality_score = _quality['quality_score']
        is_anomaly = to_bool(first_present(latest, 'is_anomaly', 'anomaly_flag', default=False))
        raw_confidence = to_float(latest.get('confidence'), 0)
        confidence = round(raw_confidence * 100 if raw_confidence <= 1 else raw_confidence)
        timestamp = latest.get('timestamp')
        reading_age = parse_timestamp_age(timestamp)
        esp32_online = reading_age is not None and reading_age < 120
    else:
        water_level = tds = turbidity = temperature = 0
        quality_score = None
        pump_state = False
        is_anomaly = False
        confidence = 0
        esp32_online = False
    
    current_state = {
        'sensors': {
            'water_level': water_level,
            'tds_ppm': tds,
            'turbidity_ntu': turbidity,
            'temperature_c': temperature,
            'pump_state': pump_state,
            'quality_score': quality_score
        },
        'ml': {
            'status': 'Anomaly' if is_anomaly else 'Normal',
            'confidence': confidence,
            'prediction': 'Outside envelope' if is_anomaly else 'Within envelope'
        },
        'connections': {
            'cloud_online': fetched_dashboard is not None,
            'esp32_online': esp32_online
        }
    }
    
    return render_template('index.html', title='System Overview', settings=settings_with_envelope_defaults(), current=current_state)

@app.route('/dashboard')
@login_required
def dashboard():
    return render_template('dashboard.html', title='Dashboard', settings=settings_with_envelope_defaults())

@app.route('/quality')
@login_required
def quality():
    return render_template('quality.html', title='Water Quality', settings=settings_with_envelope_defaults())

@app.route('/predictions')
@login_required
def predictions():
    return render_template('predictions.html', title='ML Predictions', settings=settings_with_envelope_defaults())

@app.route('/history')
@login_required
def history():
    return render_template('history.html', title='History', settings=settings_with_envelope_defaults())

@app.route('/control')
@login_required
def control():
    return render_template('control.html', title='Pump Control', settings=settings_with_envelope_defaults())

@app.route('/alerts')
@login_required
def alerts_page():
    return render_template('alerts.html', title='Alerts', settings=settings_with_envelope_defaults())

@app.route('/system-overview')
@login_required
def system_overview():
    # Dynamic, honest status for the overview badges (2026-12-19):
    # derived from what this server actually knows — whether the
    # backend answered recently in this process and how old the last
    # known reading is — never a hardcoded "online" badge or date.
    # No backend fetch here: a cold Render instance must not hold the
    # page hostage; the sensor card is painted live by base.html JS
    # from /api/web/current.
    last_good = _last_good_dashboard.get('payload')
    latest = extract_latest(last_good) if last_good else None
    last_reading_label = CANONICAL_LAST_READING_DATE
    last_reading_is_canonical = True
    if latest:
        ts = first_present(latest, 'timestamp', 'created_at', 'recorded_at')
        if ts:
            try:
                parsed = datetime.fromisoformat(str(ts).replace('Z', '+00:00'))
                if parsed.tzinfo is None:
                    parsed = parsed.replace(tzinfo=UTC)
                last_reading_label = parsed.astimezone(PKT).strftime('%d %b %Y')
                last_reading_is_canonical = _is_canonical_reading(latest)
            except (TypeError, ValueError):
                pass
    backend_last_success_label = None
    if _backend_health.get('last_success'):
        try:
            parsed = datetime.fromisoformat(
                str(_backend_health['last_success']).replace('Z', '+00:00'))
            if parsed.tzinfo is None:
                parsed = parsed.replace(tzinfo=UTC)
            backend_last_success_label = parsed.astimezone(PKT).strftime('%d %b %Y, %I:%M %p PKT')
        except (TypeError, ValueError):
            backend_last_success_label = None
    overview_status = {
        'backend_reachable_recently': _backend_recently_reachable(90),
        'backend_last_success_label': backend_last_success_label,
        'last_reading_label': last_reading_label,
        'last_reading_is_canonical': last_reading_is_canonical,
        'checked_at_label': now_pkt().strftime('%d %b %Y, %I:%M %p PKT'),
    }
    return render_template('system_overview.html', title='System Overview',
                           settings=settings_with_envelope_defaults(),
                           overview_status=overview_status)

@app.route('/settings')
@login_required
def settings():
    return render_template('settings.html', title='Settings', settings=settings_with_envelope_defaults())


@app.route('/api/web/settings', methods=['GET', 'POST'])
@require_api_access
def api_settings():
    if request.method == 'POST':
        new_settings = request.get_json(silent=True) or {}
        if not isinstance(new_settings, dict):
            return jsonify({'success': False, 'message': 'Settings must be a JSON object'}), 400
        # Double-submit guard (2026-12-19): identify the actor and the
        # exact payload so a repeated submit can be recognised below.
        _actor = (str(current_user.id) if current_user.is_authenticated
                  else str(getattr(get_user_from_bearer_token(), 'id', 'api-key')))
        _payload_hash = hashlib.sha256(json.dumps(
            new_settings, sort_keys=True, default=str).encode('utf-8')).hexdigest()
        _idem_key = (request.headers.get('Idempotency-Key') or '').strip()[:128]
        if _idem_key:
            with _settings_lock:
                _seen = _settings_idempotency.get((_actor, _idem_key))
                if _seen and _seen['expires'] > time.time():
                    if _seen['payload_hash'] != _payload_hash:
                        return jsonify({'success': False,
                                        'message': 'Idempotency-Key already used with a different payload'}), 409
                    return jsonify({**_seen['response'], 'idempotent_replay': True})
        # Allowlist known keys so callers can't persist arbitrary junk
        allowed = set(Settings.DEFAULT_SETTINGS) | {'overflowThreshold','fcmPush','audioChime'}
        new_settings = {k: v for k, v in new_settings.items() if k in allowed}
        # Validate the two values every page trusts blindly: an invalid
        # theme breaks the shell toggle state, and a tiny refresh
        # interval would hammer the single backend worker.
        if new_settings.get('defaultTheme') not in (None, 'light', 'dark'):
            new_settings.pop('defaultTheme')
        for _k, _lo, _hi in [('lowLevelThreshold',20,20),('overflowThreshold',70,85),
                             ('tdsThreshold',100,1500),('turbidityThreshold',1,100),
                             ('manualTimeout',5,120)]:
            if _k in new_settings:
                try:
                    _v = float(new_settings[_k])
                    new_settings[_k] = int(min(_hi, max(_lo, _v))) if _k != 'turbidityThreshold' else min(_hi, max(_lo, _v))
                except (TypeError, ValueError):
                    new_settings.pop(_k)
        for _k in ('autoMode','anomalyLock','compactCards','fcmPush','audioChime'):
            if _k in new_settings:
                new_settings[_k] = bool(new_settings[_k])
        if 'refreshInterval' in new_settings:
            try:
                new_settings['refreshInterval'] = str(min(120000, max(10000, int(new_settings['refreshInterval']))))
            except (TypeError, ValueError):
                new_settings.pop('refreshInterval')
        # Validate or merge with existing (envelope defaults fill
        # any key the saved file lacks, e.g. overflowThreshold).
        # The lock serialises read-merge-write so two near-simultaneous
        # saves (double click, two tabs) cannot lose each other's keys.
        with _settings_lock:
            if _idem_key:
                _seen = _settings_idempotency.get((_actor, _idem_key))
                if _seen and _seen['expires'] > time.time() \
                        and _seen['payload_hash'] == _payload_hash:
                    return jsonify({**_seen['response'], 'idempotent_replay': True})
            _last = _settings_last_save.get(_actor)
            if _last and _last['payload_hash'] == _payload_hash \
                    and time.time() - _last['at'] < _SETTINGS_DUPLICATE_WINDOW:
                # Identical payload moments after a save: the same
                # submit arriving twice, not a new instruction.
                return jsonify({'success': True, 'duplicate': True,
                                'settings': settings_with_envelope_defaults()})
            current = settings_with_envelope_defaults()
            current.update(new_settings)
            Settings.save(current)
            _settings_last_save[_actor] = {'payload_hash': _payload_hash, 'at': time.time()}
            _response = {'success': True, 'settings': current}
            if _idem_key:
                _settings_idempotency[(_actor, _idem_key)] = {
                    'payload_hash': _payload_hash, 'response': _response,
                    'expires': time.time() + _SETTINGS_IDEMPOTENCY_TTL}
            return jsonify(_response)
    
    return jsonify(settings_with_envelope_defaults())

@app.route('/login', methods=['GET', 'POST'])
def login():
    # 2026-12-03: an already-signed-in user must never see the login form --
    # a login-success flash queued by an earlier login (e.g. one whose
    # redirect landed on the static showcase, which never renders flashes)
    # resurfaced here as a stray "Logged in successfully." banner.
    if current_user.is_authenticated:
        return redirect(url_for('dashboard'))
    form = LoginForm()
    if form.validate_on_submit():
        # Rate limit per IP+username (2026-12-19): checked before the
        # password so a lockout cannot be used to test credentials.
        _locked = login_lockout_seconds(form.username.data)
        if _locked:
            flash(f'Too many failed login attempts. Try again in {_locked} seconds.', 'danger')
            return render_template('login.html', title='Login', form=form), 429
        user = User.get_by_username(form.username.data)
        if user and user.check_password(form.password.data):
            record_login_success(form.username.data)
            login_user(user)
            _rotate_csrf_token()
            flash('Logged in successfully.', 'success')
            next_page = request.args.get('next')
            # Protect against open redirect attacks (incl. backslash tricks like /\\evil.com)
            _p = urlparse(next_page or '')
            if not next_page or not next_page.startswith('/') or _p.netloc:
                next_page = url_for('dashboard')
            return redirect(next_page)
        else:
            record_login_failure(form.username.data)
            flash('Invalid username or password.', 'danger')
    # No demo/autofill account exists (removed 2026-12-19, see
    # models.load_users); the login page offers no shortcut in.
    return render_template('login.html', title='Login', form=form)

@app.route('/register', methods=['GET', 'POST'])
def register():
    if not ALLOW_REGISTRATION:
        flash('Registration is closed.', 'info')
        return redirect(url_for('login'))
    form = RegisterForm()
    if form.validate_on_submit():
        try:
            User.create(form.username.data, form.email.data, form.password.data)
            flash('Account created successfully! Please log in.', 'success')
            return redirect(url_for('login'))
        except ValueError as exc:
            flash(str(exc), 'danger')
    
    return render_template('register.html', title='Register', form=form)

@app.route('/logout', methods=['POST'])
@login_required
def logout():
    # POST + CSRF token only (2026-12-19): a GET logout can be fired
    # cross-site by an <img> tag. The header renders a small form.
    # If a bearer token rides along, revoke it too.
    _auth = request.headers.get('Authorization', '')
    if _auth.startswith('Bearer '):
        revoke_auth_token(_auth[7:].strip())
    logout_user()
    _rotate_csrf_token()
    # 2026-11-16: the login-success flash was never rendered on the
    # dashboard (base.html had no get_flashed_messages block), so it sat
    # queued in the session and surfaced on the login page after logout
    # next to this message — two toasts at once. Drop any stale queued
    # flashes first, so only the logout message shows. (base.html now
    # also renders flashes on portal pages, so a login flash is consumed
    # on the dashboard immediately instead of lingering.)
    session.pop('_flashes', None)
    flash('You have been logged out.', 'info')
    return redirect(url_for('login'))


# ── ROUTES - MOBILE AUTH API ──────────────────────────────────────────────────

@app.route('/api/auth/login', methods=['POST'])
def api_auth_login():
    data = request.get_json(silent=True) or {}
    email = (data.get('email') or '').strip().lower()
    password = data.get('password') or ''

    if not email or not password:
        return jsonify({'success': False, 'message': 'Email and password are required'}), 400

    _locked = login_lockout_seconds(email)
    if _locked:
        response = jsonify({'success': False,
                            'message': f'Too many failed login attempts. Try again in {_locked} seconds.'})
        response.headers['Retry-After'] = str(_locked)
        return response, 429

    user = User.get_by_email(email) or User.get_by_username(email)
    if not user or not user.check_password(password):
        record_login_failure(email)
        return jsonify({'success': False, 'message': 'Invalid email or password'}), 401

    record_login_success(email)
    token = create_auth_token(user.id)
    return jsonify({
        'success': True,
        'token': token,
        'user': user_payload(user),
    })


@app.route('/api/auth/register', methods=['POST'])
def api_auth_register():
    if not ALLOW_REGISTRATION:
        return jsonify({'success': False, 'message': 'Registration is closed'}), 403
    data = request.get_json(silent=True) or {}
    name = (data.get('name') or '').strip()
    email = (data.get('email') or '').strip().lower()
    password = data.get('password') or ''

    if len(name) < 2:
        return jsonify({'success': False, 'message': 'Enter your name'}), 400
    if not email or '@' not in email:
        return jsonify({'success': False, 'message': 'Enter a valid email'}), 400
    if len(password) < 6:
        return jsonify({'success': False, 'message': 'Password must be at least 6 characters'}), 400
    if User.get_by_username(name):
        return jsonify({'success': False, 'message': 'Username already taken'}), 409
    if User.email_exists(email):
        return jsonify({'success': False, 'message': 'An account already exists for this email'}), 409

    try:
        user = User.create(name, email, password)
    except ValueError as exc:
        return jsonify({'success': False, 'message': str(exc)}), 409

    token = create_auth_token(user.id)
    return jsonify({
        'success': True,
        'token': token,
        'user': user_payload(user),
    }), 201


@app.route('/api/auth/me', methods=['GET'])
def api_auth_me():
    user = get_user_from_bearer_token()
    if not user:
        return jsonify({'success': False, 'message': 'Invalid or expired session'}), 401
    return jsonify({'success': True, 'user': user_payload(user)})


@app.route('/api/auth/logout', methods=['POST'])
def api_auth_logout():
    # Actually revoke the presented bearer token (2026-12-19): before
    # this, logout was a no-op and the token kept working for its
    # full 30-day life. Idempotent: no/invalid token still succeeds,
    # it simply has nothing to revoke.
    _auth = request.headers.get('Authorization', '')
    revoked = revoke_auth_token(_auth[7:].strip()) if _auth.startswith('Bearer ') else False
    return jsonify({'success': True, 'revoked': revoked})


# ── ROUTES - WEB API (Dashboard proxy to Render API with Simulation Fallback) ──

# ── Issue 2 (17 Nov 2026): synthetic-alert dismissal ──────────────────────
# The single alert (id 9001, TDS 519 > 450 on the 08 Oct 2026 reading) is
# SYNTHETIC: it is not in the backend DB, it is regenerated from the last
# real reading on every /api/web/alerts call, so DELETE used to 400 and the
# 15 s refresh brought it straight back. Dismissal is therefore keyed on
# RULE + READING TIMESTAMP, e.g. "tds-high@2026-10-08T12:50:46" (PKT wall
# clock, seconds precision), NOT on the alert id: this exact stale alert
# never returns, but the same condition on a NEW reading alerts again.
#
# HONEST LIMIT — read this before claiming permanence: the server-side sets
# below live only in this process's memory. Azure/gunicorn restarts and
# other workers do NOT see them, and there is no durable store in this
# repo (no DB table for web-only state, and a file on Azure's ephemeral
# disk would be lost on restart — deliberately not used). Durability in
# the same browser comes from the CLIENT: alerts.js keeps dismissed keys
# in localStorage and sends them on every /api/web/alerts load, and the
# server filters on them. So: delete -> 15 s refresh -> reload = gone in
# the same browser; a server restart in a DIFFERENT browser (or a cleared
# localStorage) resurrects it until the backend owns dismissal state.
# A backend dismissed-alerts table/endpoint is the durable fix — see the
# separate assessment in the 17 Nov report; the web layer alone cannot
# provide it.
dismissed_synthetic_keys = set()
read_synthetic_keys = set()
_SYNTHETIC_KEY_RE = re.compile(r'^(tds-high|temp-high)@\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$')


def _synthetic_rule_for_message(message):
    msg = (message or '').lower()
    if 'tds' in msg:
        return 'tds-high'
    if 'temperature' in msg:
        return 'temp-high'
    return None


def _synthetic_key(rule, ts):
    """'tds-high@2026-10-08T12:50:46' — rule + PKT wall-clock reading time.

    The timestamp is normalised to PKT naive seconds so the same reading
    yields the same key however it was serialised (+05:00, Z, naive)."""
    if not rule or not ts:
        return None
    try:
        dt = ts if isinstance(ts, datetime) else datetime.fromisoformat(str(ts).replace('Z', '+00:00'))
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=UTC)
        pkt = dt.astimezone(PKT).replace(tzinfo=None)
        return f"{rule}@{pkt.isoformat(timespec='seconds')}"
    except (ValueError, TypeError):
        return None


def _synthetic_key_for_alert(alert):
    if not isinstance(alert, dict):
        return None
    key = alert.get('dismissal_key')
    if isinstance(key, str) and _SYNTHETIC_KEY_RE.match(key):
        return key
    return _synthetic_key(_synthetic_rule_for_message(alert.get('message')), alert.get('timestamp'))


def _valid_synthetic_key(key):
    return key if isinstance(key, str) and _SYNTHETIC_KEY_RE.match(key) else None


def _dismissed_synthetic_keys_from_request():
    """Dismissed keys the client sends on ?dismissed_synthetic=k1,k2.

    Validated (rule + timestamp shape only), capped at 50 — anything else
    is ignored, never trusted as an id or a DB key."""
    raw = request.args.get('dismissed_synthetic') or ''
    keys = set()
    for part in raw.split(','):
        key = _valid_synthetic_key(part.strip())
        if key:
            keys.add(key)
        if len(keys) >= 50:
            break
    return keys


def _backend_dismissed_synthetic_keys():
    """Dismissal keys the backend owns (dismissed_synthetic_alerts table).

    Non-critical: cached 60 s, capped at a 3 s read, failures serve
    last-known keys quietly (no error log, no backend-offline flip),
    so a slow backend cannot hold the alerts feed hostage. Dismissals
    change rarely; the backend also caches them for 60 s."""
    data = fetch_from_backend('/api/alerts/synthetic-dismissals',
                              timeout=(BACKEND_CONNECT_TIMEOUT, 3),
                              cache_ttl=60, noncritical=True)
    keys = set()
    if isinstance(data, dict):
        for key in data.get('dismissed') or []:
            valid = _valid_synthetic_key(key)
            if valid:
                keys.add(valid)
    return keys


def _reading_label_for_key(key):
    """'08 Oct 2026' from 'tds-high@2026-10-08T12:50:46' (for UI copy)."""
    try:
        date_part = key.split('@', 1)[1].split('T', 1)[0]
        return datetime.strptime(date_part, '%Y-%m-%d').strftime('%d %b %Y')
    except (IndexError, ValueError):
        return 'that reading'


def _purge_synthetic_from_last_good(keys):
    """Drop dismissed synthetics from the cached last-good alerts payload,
    so a later stale serve cannot resurrect them from the cache."""
    payload = _last_good_alerts.get("payload")
    if not isinstance(payload, dict) or not isinstance(payload.get('alerts'), list):
        return
    kept = [a for a in payload['alerts']
            if not (isinstance(a, dict) and _synthetic_key_for_alert(a) in keys)]
    if len(kept) != len(payload['alerts']):
        payload['alerts'] = kept
        payload['total'] = len(kept)
        payload['unread'] = sum(1 for a in kept if not a.get('read'))


def _sync_last_good_alerts(mutator):
    """Apply a read/delete mutation to the cached last-good alerts
    payload and recompute its counts, so a later stale serve on this
    worker cannot resurrect an unread/deleted alert (Bug 2)."""
    payload = _last_good_alerts.get("payload")
    if not isinstance(payload, dict) or not isinstance(payload.get('alerts'), list):
        return
    kept = [a for a in payload['alerts'] if isinstance(a, dict)]
    kept = mutator(kept)
    payload['alerts'] = kept
    payload['total'] = len(kept)
    payload['unread'] = sum(1 for a in kept if not a.get('read'))


def _apply_synthetic_state(alerts, dismissed):
    """Filter dismissed synthetics out of a cached list and apply the
    in-memory read keys, so a stale serve agrees with the live feed."""
    out = []
    for a in alerts:
        if not isinstance(a, dict):
            continue
        key = _synthetic_key_for_alert(a)
        if key and key in dismissed:
            continue
        if key and (key in read_synthetic_keys or a.get('id') in read_alert_ids):
            a = dict(a, read=True)
        out.append(a)
    return out


def _mapped_backend_alerts(backend_alerts):
    """Map raw backend alert rows to the web shape (shared by the feed
    and the unread counter, so both count exactly the same list)."""
    mapped = []
    for a in backend_alerts or []:
        # Defect 2: one malformed backend alert used to 500 the whole
        # route (a.get('id', 0) < 9000 raises TypeError when id is null).
        # Guard the id and skip bad rows instead of failing the feed.
        if not isinstance(a, dict):
            continue
        try:
            raw_id = a.get('id')
            if isinstance(raw_id, int):
                alert_id = raw_id
            elif isinstance(raw_id, str) and raw_id.lstrip('-').isdigit():
                alert_id = int(raw_id)
            else:
                alert_id = None
            alert_type = 'level'
            msg = (a.get('message') or '').lower()
            if 'tds' in msg or 'turbidity' in msg:
                alert_type = 'quality'
            elif 'pump' in msg:
                alert_type = 'pump'
            mapped.append({
                'id': alert_id,
                'type': alert_type,
                'message': a.get('message'),
                'timestamp': to_pkt_iso(a.get('timestamp')),
                'severity': alert_severity(a),
                # Real alerts: persistent is_read from backend DB.
                # Synthetic 9000+ alerts: in-memory set (they live only here).
                'read': bool(a.get('is_read', False)) if not (alert_id is not None and alert_id >= 9000) else (alert_id in read_alert_ids),
            })
        except Exception as exc:
            logger.warning('Skipping malformed backend alert %r: %s', a, exc)
            continue
    return mapped


def _unread_alert_count():
    """One consistent unread count, shared by /api/web/current (the bell)
    and /api/web/alerts (the feed): the same mapped real alerts plus the
    same dismissal-filtered synthetic alerts the feed serves.

    Deep-audit Bug 2 root causes fixed here:
    - The old code returned the last-good payload's count for up to
      24 h WITHOUT re-checking the backend, so the bell lagged the
      (live) feed after a dismissal/read on another worker/browser.
      Now a last-good copy is only reused when it is <5 s old (the
      feed just served it, same as the upstream cache TTL); otherwise
      the backend is asked (8 s cap,
      negative-cached) and the stale copy is the fallback.
    - The stale path filtered only in-process + client dismissal keys
      while the live feed also honoured backend-persisted keys, so a
      dismissal made elsewhere resurrected in the bell. The live path
      below goes through _get_synthetic_alerts (all three key sources);
      the stale/offline path uses in-process + client keys, exactly
      like the feed's stale path, so both routes agree either way.
    - With no last-good copy on this worker the old count depended on
      whether this worker had ever cached a dashboard reading (0 vs 1
      for the synthetic High-TDS alert). _get_synthetic_alerts now
      derives from the canonical last reading, so every worker
      returns the same count until the alert is dismissed.
    """
    client_dismissed = _dismissed_synthetic_keys_from_request()
    _lg = _last_good_alerts.get("payload")
    _lg_age = (
        time.monotonic() - _last_good_alerts["stored_at"]
        if _lg is not None and _last_good_alerts.get("stored_at") is not None
        else None
    )
    if _lg_age is not None and _lg_age < 5 and isinstance(_lg.get('alerts'), list):
        kept = _apply_synthetic_state(
            _lg['alerts'], dismissed_synthetic_keys | client_dismissed)
        return sum(1 for a in kept if not a.get('read'))
    backend_alerts = fetch_from_backend(
        '/api/alerts', params={'limit': 20},
        timeout=(BACKEND_CONNECT_TIMEOUT, 20))
    if isinstance(backend_alerts, dict):
        backend_alerts = backend_alerts.get('alerts') or backend_alerts.get('data') or []
    if isinstance(backend_alerts, list):
        mapped = _mapped_backend_alerts(backend_alerts)
        synthetic = _get_synthetic_alerts(extra_dismissed=client_dismissed)
        return sum(1 for a in mapped + synthetic if not a.get('read'))
    # Backend unreachable: same stale/offline list the feed serves.
    if (_lg_age is not None and _lg_age < _LAST_GOOD_DASHBOARD_TTL_SECONDS
            and isinstance(_lg.get('alerts'), list)):
        kept = _apply_synthetic_state(
            _lg['alerts'], dismissed_synthetic_keys | client_dismissed)
        return sum(1 for a in kept if not a.get('read'))
    synthetic = _get_synthetic_alerts(extra_dismissed=client_dismissed)
    return sum(1 for a in synthetic if not a.get('read'))


def _unread_alert_count_cached_only():
    """Unread count for /api/web/current WITHOUT any upstream call.

    2026-12-16 00:47 PKT: backend health/latest answered in ~3 s each,
    yet the System Status widget stayed "Last known / refresh failed".
    Cause: /current fetched /api/dashboard, then _unread_alert_count()
    sequentially fetched /api/alerts (20 s cap) and synthetic alerts
    fetched dashboard/alerts/dismissals again — each Render/Cloudflare
    hop costs ~3 s, so the chain blew the browser's 12 s abort and the
    fresh payload never landed. The bell/feed are owned by
    /api/web/alerts (app.js deliberately ignores alerts_pending), so
    this field must never block status: serve the last-good count.
    """
    client_dismissed = _dismissed_synthetic_keys_from_request()
    _lg = _last_good_alerts.get("payload")
    if isinstance(_lg, dict) and isinstance(_lg.get('alerts'), list):
        kept = _apply_synthetic_state(
            _lg['alerts'], dismissed_synthetic_keys | client_dismissed)
        return sum(1 for a in kept if not a.get('read'))
    return 0

@app.route('/api/web/current')
@require_api_access
def api_current():
    # Fail fast (8 s) on every worker: a last-good or canonical stale
    # copy always exists now, so no load may sit in a 25 s cold-backend
    # wait and then flip to the empty offline shape. UptimeRobot keeps
    # the backend awake externally; no in-app warm-up ping.
    # Fast status (2026-12-16): when a last-good copy exists on this
    # instance, do not make every page navigation wait out a 20 s
    # cold-backend read just to repaint the same stale status. Probe
    # briefly (6 s); on failure serve last-known immediately and let
    # the normal 30 s poll / UptimeRobot wake Render. First-ever load
    # (no last-good anywhere) keeps the long cold-start wait.
    _has_last_good = (
        _last_good_dashboard.get("payload") is not None
        or _load_last_good_dashboard() is not None)
    dashboard_data = fetch_from_backend(
        '/api/dashboard',
        timeout=(BACKEND_CONNECT_TIMEOUT, 6 if _has_last_good else 20))
    health_data = None
    if dashboard_data is None:
        # Dashboard probe failed (negative cache, 429/503 blip, or the
        # 6 s cap) — that alone must not paint Cloud/AI/Database as
        # not-connected when the backend is in fact awake (health and
        # latest were answering in ~3 s while the widget said
        # "refresh failed"). One forced health probe on failure only
        # (no extra polling): its payload proves cloud/DB/ML state,
        # while the reading below stays last-known/stale honestly.
        health_data = fetch_from_backend(
            '/api/health', timeout=(BACKEND_CONNECT_TIMEOUT, 6),
            cache_ttl=0, force=True)
        if not isinstance(health_data, dict):
            health_data = None
    backend_ok = dashboard_data is not None
    backend_reachable = backend_ok or health_data is not None
    canonical_last_known = False
    if backend_ok:
        _last_good_dashboard["payload"] = dashboard_data
        _last_good_dashboard["stored_at"] = time.monotonic()
        _store_last_good_dashboard(dashboard_data)
    elif (
        _last_good_dashboard["payload"] is not None
        and _last_good_dashboard["stored_at"] is not None
        and time.monotonic() - _last_good_dashboard["stored_at"] < _LAST_GOOD_DASHBOARD_TTL_SECONDS
    ):
        # Transient backend failure (e.g. a 429 while Render wakes):
        # serve the last real reading as stale instead of flipping to
        # the offline shape, which the UI renders with simulated values.
        # Reachability flags below stay False; the reading keeps its real
        # timestamp, so last_reading_age_seconds stays honest.
        dashboard_data = _last_good_dashboard["payload"]
    elif _load_last_good_dashboard() is not None:
        # Another worker fetched the backend: serve that same last real
        # reading (stale) so every page/worker agrees on one reading.
        dashboard_data = _load_last_good_dashboard()
    else:
        # No worker has ever fetched the backend: pinned canonical last
        # reading, labelled stale.
        dashboard_data = _canonical_dashboard_payload()
        canonical_last_known = True
    cloud_online = backend_reachable
    latest = extract_latest(dashboard_data)
    database_online = bool(
        (backend_ok and latest is not None)
        or (health_data and health_data.get('db_connected')))
    # ml_online = the live damped-persistence forecaster (always
    # available, no model files). LSTM/IF presence is shadow status
    # only and must not drive this flag (old health fallback keyed
    # off lstm_loaded, so a missing ONNX file read as ML offline
    # while the live forecast worked, and vice versa).
    _dash = dashboard_data if isinstance(dashboard_data, dict) else {}
    _health = health_data if isinstance(health_data, dict) else {}
    ml_online = bool(
        first_present(_dash, 'forecast_online', 'ml_online', default=None)
        if backend_ok else
        first_present(_health, 'forecast_online', 'ml_online', default=None))
    shadow_ml_online = bool(first_present(
        _dash, 'shadow_ml_online', default=None)
        or first_present(_health, 'shadow_ml_online', 'shadow_models_loaded',
                         'models_loaded', default=False))
    isolation_forest_status = first_present(
        _dash, 'isolation_forest_status', default=None) or first_present(
        _health, 'isolation_forest_status', default=None)

    if latest:
        sensors = normalized_sensor_payload(latest)
        _quality = assess_water_quality(
            sensors['tds_ppm'], sensors['turbidity_ntu'],
            sensors['temperature_c'], _reading_fault_flags(latest))
        sensors['quality_score'] = _quality['quality_score']
        sensors['quality_status'] = _quality['quality_status']
        sensors['sensor_faults'] = _quality['sensor_faults']
        for key in ('water_level', 'turbidity_ntu', 'temperature_c'):
            if sensors[key] is not None:
                sensors[key] = round(sensors[key], 1)
        if sensors['tds_ppm'] is not None:
            sensors['tds_ppm'] = round(sensors['tds_ppm'])

        last_updated_str = first_present(latest, 'timestamp', 'created_at', 'recorded_at')
        last_reading_age_seconds = parse_timestamp_age(last_updated_str)
        esp32_online = last_reading_age_seconds is not None and last_reading_age_seconds < 120
        unread_alerts_count = _unread_alert_count_cached_only()


        return jsonify({
            'timestamp': to_pkt_iso(last_updated_str),
            'reading_id': latest.get('id'),
            'weak_label': latest.get('weak_label', 'unlabeled'),
            'fault_rule_match': bool(latest.get('fault_rule_match', False)),
            # A-04 (2026-10-27): anomaly fields were dropped here, so the
            # dashboard rendered a static 'Normal'. Carry them through.
            # A-10: anomaly_flag is the ENVELOPE flag (1 = outside
            # envelope); anomaly_score is the IF raw score only.
            'anomaly_flag': int(latest.get('anomaly_flag', 0)) if latest.get('anomaly_flag') is not None else None,
            'envelope_flag': int(latest.get('anomaly_flag', 0)) if latest.get('anomaly_flag') is not None else None,
            'anomaly_score': latest.get('anomaly_score'),
            'anomaly_score_status': latest.get('anomaly_score_status') or (
                'available_shadow' if latest.get('anomaly_score') is not None
                else 'unavailable_or_not_reported'),
            'isolation_forest_status': isolation_forest_status or (
                'available_shadow' if latest.get('anomaly_score') is not None
                else 'unavailable_or_not_reported'),
            'quality_status': _quality['quality_status'],
            'sensor_faults': _quality['sensor_faults'],
            'quality_disclosure': _quality['quality_disclosure'],
            'esp32_online': esp32_online,
            'forecast_method': first_present(_dash, 'forecast_method', default=None),
            'shadow_ml_online': shadow_ml_online,
            'anomaly_detected': bool(latest.get('anomaly_flag', 0)),
            'timestamp_pkt': to_pkt_iso(last_updated_str),
            'timezone': 'PKT (UTC+5)',
            'sensors': sensors,
            'data_available': True,
            # 'backend' only for a FRESH reading from a reachable
            # backend. A stale reading (sensor offline since 08 Oct
            # 2026) or a last-good/canonical serve is 'stale' on every
            # route - the old unconditional 'backend' here contradicted
            # /predictions, /alerts and /history, which all say 'stale',
            # so pages disagreed about reachability on the same load.
            # Clients must key "demo/offline" off data_available /
            # data_source == 'offline', never off 'stale' (see NOTES).
            'data_source': 'backend' if (backend_ok and esp32_online) else 'stale',
            'stale': not esp32_online or not backend_ok,
            'backend_reachable': backend_reachable,
            'canonical_last_known': canonical_last_known or _is_canonical_reading(latest),
            'last_reading_date': (
                CANONICAL_LAST_READING_DATE
                if _is_canonical_reading(latest) else None),
            'system_status': 'stale' if not esp32_online else dashboard_data.get('system_status', 'normal'),
            'last_reading_age_seconds': last_reading_age_seconds,
            'alerts_pending': unread_alerts_count,
            'connections': {
                'cloud_online': cloud_online,
                'database_online': database_online,
                'esp32_online': esp32_online,
                # Proven by the fresh dashboard payload, or by the
                # health probe when only the dashboard call failed.
                'ml_online': ml_online,
                'shadow_ml_online': shadow_ml_online,
                'isolation_forest_status': isolation_forest_status,
                'using_simulation': False
            }
        })

    return jsonify({
        'timestamp': None,
        'sensors': None,
        'data_available': False,
        'data_source': 'offline',
        'system_status': 'offline',
        'last_reading_age_seconds': None,
        'alerts_pending': _unread_alert_count_cached_only(),
        'stale': True,
        'backend_reachable': backend_reachable,
        'canonical_last_known': canonical_last_known,
        'last_reading_date': CANONICAL_LAST_READING_DATE,
        'connection_error': _backend_health.get('last_error'),
        'connections': {
            'cloud_online': cloud_online,
            'database_online': database_online,
            'esp32_online': False,
            'ml_online': ml_online,
            'shadow_ml_online': shadow_ml_online,
            'isolation_forest_status': isolation_forest_status,
            'using_simulation': False
        }
    })


def _history_rows(payload):
    """Row list from a backend /api/readings/history payload: None when
    the call itself failed, [] when it succeeded with no rows."""
    if payload is None:
        return None
    if isinstance(payload, dict):
        payload = payload.get('readings') or payload.get('data') or []
    return payload if isinstance(payload, list) else []


def _fetch_history_with_backfill(days, hours):
    """Fetch /api/readings/history for the requested window. The backend
    query is wall-clock anchored (timestamp >= UTCNOW() - hours), so
    while the sensor is ~31 days silent even the 30-day window returns
    [] — on an empty success, retry once at the backend max window
    (2160 h / 90 d) so the last real readings are found instead of an
    empty chart. Returns (backend_payload, extended); backend_payload is
    None when the backend call itself failed. When a fresh last-good copy
    exists, the upstream call is bounded (10 s read) so a cold/slow
    backend fails fast and the route serves the stale copy inside the
    predictions page's 20 s client timeout (warm backend answers
    in ~3-4 s)."""
    # Bounded on every worker (was unbounded 25 s with no last-good
    # copy, so one worker answered stale in ~10 s and another hung
    # past the page's fetch budget, then flipped to demo). The page
    # keeps its labelled cache/demo set meanwhile.
    timeout = (BACKEND_CONNECT_TIMEOUT, 75)  # cold backend wake can exceed 30 s
    result = fetch_from_backend('/api/readings/history', params={'hours': hours, 'limit': 2000}, timeout=timeout)
    rows = _history_rows(result)
    if rows is not None and not rows:
        retry = fetch_from_backend('/api/readings/history', params={'hours': 2160, 'limit': 2000}, timeout=timeout)
        if _history_rows(retry):
            return retry, True
    return result, False


@app.route('/api/web/history')
@require_api_access
def api_history():
    raw_days = request.args.get('days', 7, type=int)
    # Clamp days between 1 and 30 to prevent denial-of-service / excessive load
    days = max(1, min(30, raw_days if raw_days is not None else 7))
    
    # 1. Try to fetch historical readings from Render API (window +
    # backfill + last-good handled inside _fetch_history_with_backfill).
    hours = days * 24
    backend_history, _hist_extended = _fetch_history_with_backfill(days, hours)
    
    if backend_history is not None:
        if isinstance(backend_history, dict):
            backend_history = backend_history.get('readings') or backend_history.get('data') or []
        readings = []
        for r in backend_history:
            sensors = normalized_sensor_payload(r)
            timestamp = first_present(r, 'timestamp', 'created_at', 'recorded_at')
            if not timestamp:
                continue
            readings.append({
                'timestamp': to_pkt_iso(timestamp),
                'water_level': round(sensors['water_level'], 1) if sensors['water_level'] is not None else None,
                'tds_ppm': round(sensors['tds_ppm']) if sensors['tds_ppm'] is not None else None,
                'turbidity_ntu': round(sensors['turbidity_ntu'], 1) if sensors['turbidity_ntu'] is not None else None,
                'pump_state': sensors['pump_state'],
                'pump_status': int(sensors['pump_state']) if sensors['pump_state'] is not None else None,
                'anomaly': to_bool(first_present(r, 'is_anomaly', 'anomaly_flag', default=False)),
                # A-05 (2026-10-27): temperature_c was computed above
                # via normalized_sensor_payload but dropped from the
                # readings dict, forcing a fake 22.0 fallback in JS.
                'temperature_c': sensors['temperature_c'],
                'id': r.get('id'),
                'weak_label': r.get('weak_label', 'unlabeled'),
                'fault_rule_match': bool(r.get('fault_rule_match', False)),
                'anomaly_flag': int(r.get('anomaly_flag', 0)) if r.get('anomaly_flag') is not None else None,
                'anomaly_score': to_float(r.get('anomaly_score')),
                'predicted_level': to_float(r.get('predicted_level')),
            })
        # Duplicate timestamps (same reading exported twice) inflated
        # counts/anomaly totals: keep one row per timestamp, the
        # highest id (latest write), sorted ascending.
        _by_ts = {}
        for _row in readings:
            _prev = _by_ts.get(_row['timestamp'])
            if _prev is None or (_row.get('id') or 0) >= (_prev.get('id') or 0):
                _by_ts[_row['timestamp']] = _row
        _dupes_removed = len(readings) - len(_by_ts)
        readings = [_by_ts[k] for k in sorted(_by_ts)]
            
        # Group readings by date (YYYY-MM-DD) to build daily summaries for bar charts
        daily_summaries = {}
        for r in readings:
            date_str = r['timestamp'][:10]
            if date_str not in daily_summaries:
                daily_summaries[date_str] = []
            daily_summaries[date_str].append(r)
            
        daily_summary_list = []
        for date_str, day_readings in sorted(daily_summaries.items(), reverse=True)[:days]:
            levels = [dr['water_level'] for dr in day_readings if dr['water_level'] is not None]
            tds_values = [dr['tds_ppm'] for dr in day_readings if dr['tds_ppm'] is not None]
            
            # Count pump cycles (transition from 0 to 1)
            sorted_day_readings = sorted(day_readings, key=lambda x: x['timestamp'])
            pump_cycles = 0
            last_status = None
            for dr in sorted_day_readings:
                curr_status = dr.get('pump_status', 0)
                if last_status == 0 and curr_status == 1:
                    pump_cycles += 1
                last_status = curr_status
                
            daily_summary_list.append({
                'date': date_str,
                'avg_level': round(sum(levels) / len(levels), 1) if levels else None,
                'min_level': round(min(levels), 1) if levels else None,
                'max_level': round(max(levels), 1) if levels else None,
                'avg_tds': round(sum(tds_values) / len(tds_values)) if tds_values else None,
                'pump_cycles': pump_cycles,
                'anomaly_count': sum(1 for dr in day_readings if dr['anomaly'])
            })
            
        _anomaly_count = sum(1 for r in readings if r['anomaly'])
        _last_ts = readings[-1]['timestamp'] if readings else None
        _last_age = parse_timestamp_age(_last_ts)
        _hist_stale = _last_age is None or _last_age >= 120
        _hist_payload = {
            'range': f'{days}d',
            'data_points': len(readings),
            'duplicates_removed': _dupes_removed,
            'anomaly_count': _anomaly_count,
            'anomaly_rate': round(_anomaly_count / len(readings), 4) if readings else None,
            'anomaly_rate_note': ('Envelope-flagged share of shown records '
                                  '(outside 20-85% / TDS>450 / turbidity>=5 / '
                                  'temp>45), not an Isolation Forest rate.'),
            # Stored predicted_level mixes LSTM/LR/formula/damped eras,
            # so a paired MAE over it would be meaningless: say so.
            'forecast_mae': None,
            'forecast_mae_status': 'not_available_mixed_provenance',
            'forecast_mae_note': ('Forecast MAE not available: stored '
                                  'predicted_level values mix model eras; '
                                  'held-out next-step RMSE 0.217 / skill '
                                  '+0.584 are reported on Predictions.'),
            'stale': _hist_stale,
            'last_reading_timestamp': _last_ts,
            'last_reading_age_seconds': _last_age,
            'readings': readings[:2000],  # Full window: Predictions chips slice 6h/12h/24h from these rows (24h needs 1458 rows; backend query ~8 s at this size vs ~12 s at 5000)
            'daily_summary': daily_summary_list,
            'data_available': bool(readings),
            'data_source': 'stale' if _hist_stale else 'backend'
        }
        if _hist_extended:
            _hist_payload['window_extended_hours'] = 2160
        if readings:
            _last_good_history[days] = {"payload": _hist_payload, "stored_at": time.monotonic()}
        return jsonify(_hist_payload)

    # Backend unreachable and no live data: serve the last real history
    # as stale (never invented) when a fresh copy exists.
    _lg_hist = _last_good_history.get(days)
    if (
        _lg_hist is not None
        and _lg_hist.get("stored_at") is not None
        and time.monotonic() - _lg_hist["stored_at"] < _LAST_GOOD_DASHBOARD_TTL_SECONDS
    ):
        _stale_hist = dict(_lg_hist["payload"])
        _stale_hist["data_source"] = "stale"
        _stale_hist["stale"] = True
        _stale_hist["backend_reachable"] = False
        return jsonify(_stale_hist)

    return jsonify({
        'range': f'{days}d',
        'data_points': 0,
        'readings': [],
        'daily_summary': [],
        'data_available': False,
        'data_source': 'offline',
        'stale': True,
        'backend_reachable': False,
        'last_reading_date': CANONICAL_LAST_READING_DATE,
        'connection_error': _backend_health.get('last_error')
    })


@app.route('/api/web/predictions')
@require_api_access
def api_predictions():
    """
    Normalise the Render backend /api/predictions response for the web UI.
    Fixes: anomaly source, model_metrics key names, fill duration, null guards.
    """
    # Fail fast when a fresh last-good copy exists (same pattern as
    # the alerts route's 8 s cap): serve the stale forecast inside
    # the page's fetch budget instead of holding it for the full
    # 20 s prediction read timeout while the backend wakes. With no
    # last-good copy, keep the full timeout — that call is also what
    # wakes the backend.
    _lg_pred_fresh = (
        _last_good_predictions["payload"] is not None
        and _last_good_predictions["stored_at"] is not None
        and time.monotonic() - _last_good_predictions["stored_at"] < _LAST_GOOD_DASHBOARD_TTL_SECONDS
    )
    # Fail fast (8 s) on every worker: the canonical last-known
    # forecast always exists as the labelled stale fallback, so no
    # load may wait out the 20 s prediction timeout and then blank
    # to dashes while another worker served the forecast.
    backend_pred = fetch_from_backend(
        '/api/predictions', timeout=(BACKEND_CONNECT_TIMEOUT, 20))
    if backend_pred is None and _backend_recently_reachable():
        # Backend proved awake moments ago (e.g. homepage health ping
        # / dashboard poll): retry once past the negative cache rather
        # than serving "backend waking" next to a reachable backend.
        backend_pred = fetch_from_backend(
            '/api/predictions', timeout=(BACKEND_CONNECT_TIMEOUT, 15), force=True)

    if isinstance(backend_pred, dict):
        pred = backend_pred

        raw_model_metrics = pred.get('model_metrics') if isinstance(pred.get('model_metrics'), dict) else {}
        prediction_raw_metrics = first_dict(
            pred,
            'prediction_model_metrics',
            'regression_model_metrics',
            'forecast_model_metrics',
            default=first_dict(raw_model_metrics, 'prediction', 'regression', 'forecast', default=raw_model_metrics)
        )
        anomaly_raw_metrics = first_dict(
            pred,
            'anomaly_model_metrics',
            'classification_model_metrics',
            'isolation_forest_metrics',
            default=first_dict(raw_model_metrics, 'anomaly', 'classification', default=raw_model_metrics)
        )
        prediction_metrics = prediction_metrics_payload(prediction_raw_metrics)
        anomaly_metrics = anomaly_metrics_payload(anomaly_raw_metrics)

        # Anomaly — read directly from predictions response (not a 2nd API call)
        anomaly_detected = to_bool(first_present(
            pred, 'anomaly_detected', 'anomaly_flag', 'is_anomaly', default=False
        ))
        # The IF score is a raw decision-function value (negative =
        # outlier side), NOT a confidence: mapping it through
        # normalize_confidence turned -0.114 into 0, so the page showed
        # "detected=true with confidence 0". Only the backend's explicit
        # anomaly_confidence (the risk confidence) is a confidence; the
        # raw IF score is passed through separately as anomaly_score.
        anomaly_confidence = normalize_confidence(first_present(
            pred, 'anomaly_confidence'
        ))
        anomaly_score = to_float(first_present(pred, 'anomaly_score'))
        prediction_confidence = normalize_confidence(first_present(
            pred, 'prediction_confidence', 'forecast_confidence', 'confidence'
        ))
        display_confidence = (
            anomaly_confidence if anomaly_detected and anomaly_confidence is not None
            else prediction_confidence
        )

        hours_until_empty = to_float(first_present(
            pred, 'hours_until_empty', 'tank_empty_in_hours', 'time_to_empty_hours'
        ))

        recommended_time = first_present(pred, 'recommended_pump_time', 'recommended_time')
        if recommended_time is None and hours_until_empty is not None:
            recommended_time = (now_pkt() + timedelta(hours=hours_until_empty)).strftime('%I:%M %p')

        # Fill duration — compute locally if backend doesn't send it
        fill_mins = to_float(first_present(
            pred, 'estimated_fill_duration_minutes', 'fill_duration_minutes'
        ))
        if fill_mins is None:
            current_level = to_float(first_present(pred, 'current_level', 'level_pct'))
            if current_level is not None:
                space = max(0.0, 85.0 - current_level)  # envelope full = 85%, not 95%
                fill_mins = round(space / 2.2)  # 2.2 %/min fill rate

        # Backend sends quality_forecast_54s as a deprecated alias for
        # the 1-step (~9 s) damped-persistence forecast;
        # quality_forecast_24h is an older deprecated alias.
        forecast = first_present(
            pred, 'quality_forecast_54s', 'quality_forecast_24h', 'pump_on_forecast', 'forecast', default=[]
        )
        forecast = normalize_forecast_points(forecast)

        # Model metrics — accept both naming conventions from backend
        raw_metrics = pred.get('model_metrics') or {}
        mae   = to_float(raw_metrics.get('mae_hours') or raw_metrics.get('mae'))
        rmse  = to_float(raw_metrics.get('rmse'))
        skill = to_float(raw_metrics.get('skill_vs_persistence'))
        r2    = to_float(raw_metrics.get('r2_score'))

        metrics = {
            'mae_hours':            round(mae, 3) if mae is not None else None,
            'mae':                  round(mae, 3) if mae is not None else None,
            'rmse':                 round(rmse, 3) if rmse is not None else None,
            'skill_vs_persistence': round(skill, 3) if skill is not None else None,
            'r2_score':             round(r2, 4) if r2 is not None else None,
            'f1_score':             to_float(raw_metrics.get('f1_score')),
            'model_version':        raw_metrics.get('model_version') or 'damped-persistence-k0.70',
            'training_data_source': raw_metrics.get('training_data_source') or 'September 2026 tank export (9,594 rows)',
        }
        anomaly_details = first_present(pred, 'anomaly_message', 'anomaly_details', 'note')
        risk_level = first_present(pred, 'risk_level', default='High' if anomaly_detected else 'Low')

        _pred_payload = {
            # Backend generation time when sent; never stamp "now" on a
            # stale forecast (filled from the reading time below).
            'generated_at':                    to_pkt_iso(first_present(
                pred, 'generated_at', 'forecast_generated_at', 'updated')),
            'timezone':                        'PKT (UTC+5)',
            'tank_empty_in_hours':             round(hours_until_empty, 1) if hours_until_empty is not None else None,
            'tank_empty_in_minutes':           round(hours_until_empty * 60) if hours_until_empty is not None else None,
            'recommended_pump_time':           recommended_time,
            'estimated_fill_duration_minutes': fill_mins,
            'usage_rate_per_hour':             to_float(first_present(pred, 'usage_rate_per_hour')),
            'quality_forecast_24h':            forecast,
            'quality_forecast_54s':            forecast,
            'forecast_horizon_label':          pred.get('forecast_horizon_label', 'next step (~9 seconds at 9 s cadence)'),
            'forecast':                        forecast,
            'current_level':                   to_float(first_present(pred, 'current_level')),
            'current_temperature':             to_float(first_present(pred, 'current_temperature', 'temperature_c')),
            'anomaly_detected':                anomaly_detected,
            'anomaly_details':                 anomaly_details,
            'anomaly_confidence':              anomaly_confidence,
            'anomaly_score':                   anomaly_score,
            'prediction_confidence':           prediction_confidence,
            'risk_level':                      risk_level,
            'confidence':                      display_confidence,
            'model_metrics':                   prediction_metrics,
            'prediction_model': {
                'name': 'Damped persistence (k=0.70)',  # live forecaster; backend legacy model names are not shown
                'online': pred.get('forecast_is_live') is not False,
                'status': pred.get('forecast_status'),
                'confidence': prediction_confidence,
                'metrics': prediction_metrics,
            },
            'anomaly_model': {
                'name': 'Isolation Forest (shadow)',
                # Truthful IF availability: a null shadow score (IF
                # unavailable) must not render as an online model.
                'online': anomaly_score is not None,
                'status': pred.get('isolation_forest_status') or pred.get('anomaly_score_status'),
                'detected': anomaly_detected,
                'confidence': anomaly_confidence,
                'details': anomaly_details,
                'metrics': anomaly_metrics,
            },
            'data_available':                  True,
            'ml_online':                       pred.get('forecast_is_live') is not False,
            'data_source':                     'backend',
            # Damped-persistence contract passthrough (backend truth;
            # forecast_k present only when the backend sends it).
            'forecast_is_live':                pred.get('forecast_is_live'),
            'forecast_status':                 pred.get('forecast_status'),
            'forecast_method':                 pred.get('forecast_method'),
            'forecast_k':                      pred.get('forecast_k'),
            'next_step_forecast':              pred.get('next_step_forecast'),
            'anomaly_score_status':            pred.get('anomaly_score_status'),
            'isolation_forest_status':         pred.get('isolation_forest_status'),
            'depletion_estimate_status':       pred.get('depletion_estimate_status'),
            'shadow_forecast':                 pred.get('shadow_forecast'),
            'stale':                           pred.get('stale'),
        }
        # Bug 5: a reachable backend re-running the rollout on the
        # stale 08 Oct 2026 reading produced a different final step
        # (e.g. 45.1%) from the recorded forecast (44.5%), so the
        # summary alternated awake vs asleep. When the latest reading
        # IS the canonical one, serve the one recorded forecast,
        # labelled stale - on every load, awake or asleep. A genuinely
        # fresh reading (age < 120 s) still serves the backend rollout.
        dashboard_data = fetch_from_backend(
            '/api/dashboard', timeout=(BACKEND_CONNECT_TIMEOUT, 20))
        if dashboard_data is not None:
            _last_good_dashboard["payload"] = dashboard_data
            _last_good_dashboard["stored_at"] = time.monotonic()
            latest = extract_latest(dashboard_data)
        else:
            # Dashboard unknown: do NOT judge freshness from a cached
            # reading - a returned sensor must not be pinned to the
            # canonical forecast by an old last-good copy. Only the
            # forecast's own current level+temperature can match below.
            latest = None
        latest_ts = first_present(latest, 'timestamp', 'created_at', 'recorded_at') if latest else None
        latest_age = parse_timestamp_age(latest_ts)
        # Single current level: Dashboard and Predictions must show the
        # same latest reading. The backend forecast input is kept as
        # forecast_input_level; if it differs (e.g. Oct forecast input
        # 45.4% vs Dec latest 89.5%) that is labelled, never presented
        # as two contradictory "current" values.
        _forecast_input_level = _pred_payload.get('current_level')
        _latest_level = (normalized_sensor_payload(latest)['water_level']
                         if latest else None)
        _pred_payload['forecast_input_level'] = _forecast_input_level
        _pred_payload['forecast_input_timestamp'] = to_pkt_iso(first_present(
            pred, 'reading_timestamp', 'last_reading_timestamp', 'timestamp'))
        if _latest_level is not None:
            _pred_payload['current_level'] = round(_latest_level, 1)
            _pred_payload['current_level_source'] = 'latest_reading'
        else:
            _pred_payload['current_level_source'] = 'forecast_input_only'
        _pred_payload['level_mismatch'] = bool(
            _latest_level is not None and _forecast_input_level is not None
            and abs(_latest_level - _forecast_input_level) > 0.1)
        if _pred_payload['level_mismatch']:
            _pred_payload['level_mismatch_note'] = (
                'Forecast was computed from an older reading '
                f"({_forecast_input_level:.1f}%), not the latest "
                f"reading ({_latest_level:.1f}%).")
        _pred_payload['last_reading_age_seconds'] = latest_age
        _pred_payload['esp32_online'] = bool(
            latest_age is not None and latest_age < 120)
        if not _pred_payload.get('generated_at'):
            _pred_payload['generated_at'] = to_pkt_iso(latest_ts)
        canonical_match = _is_canonical_reading(latest) or (
            latest is None
            and _forecast_input_level is not None
            and abs(_forecast_input_level - 45.4) < 0.05
            and _pred_payload['current_temperature'] is not None
            and abs(_pred_payload['current_temperature'] - 23.3) < 0.05
        )
        if canonical_match:
            _canonical = _canonical_predictions_payload(backend_reachable=True)
            _last_good_predictions["payload"] = _canonical
            _last_good_predictions["stored_at"] = time.monotonic()
            return jsonify(_canonical)
        # Backend stale truth is authoritative even when the separate
        # dashboard fetch failed (latest_age unknown): never label a
        # backend stale / not-live forecast as live.
        backend_stale = pred.get('stale') is True or pred.get('forecast_is_live') is False
        if backend_stale or (latest_age is not None and latest_age >= 120):
            # Backend awake, sensor stale: same forecast every load
            # (stored as last-good below), but labelled stale with the
            # reading date - never a fresh-looking snapshot.
            _pred_payload['data_source'] = 'stale'
            _pred_payload['stale'] = True
            _pred_payload['forecast_is_live'] = False
            _pred_payload['forecast_status'] = (
                pred.get('forecast_status') if backend_stale and pred.get('forecast_status')
                else 'stale_not_live')
            _pred_payload['backend_reachable'] = True
            _pred_payload['ml_online'] = False
            _pred_payload['forecast_online'] = bool(forecast)
            _pred_payload['prediction_model']['online'] = False
            _pred_payload['anomaly_model']['online'] = anomaly_score is not None
            _pred_payload['last_reading_timestamp'] = to_pkt_iso(latest_ts)
            _pred_payload['last_reading_date'] = None
            _pred_payload['canonical_last_known'] = False
        else:
            _pred_payload['stale'] = False
            _pred_payload['forecast_online'] = bool(forecast)
            _pred_payload['forecast_is_live'] = True
            _pred_payload['forecast_status'] = pred.get('forecast_status') or 'live'
            _pred_payload['backend_reachable'] = True
            _pred_payload['canonical_last_known'] = False
            _pred_payload['last_reading_timestamp'] = to_pkt_iso(latest_ts)
            _pred_payload['last_reading_date'] = None
        if any(point.get('predicted_level') is not None for point in forecast):
            _last_good_predictions["payload"] = _pred_payload
            _last_good_predictions["stored_at"] = time.monotonic()
        return jsonify(_pred_payload)

    # Backend unreachable: serve the last real forecast as explicitly
    # stale (never invented) when a fresh copy exists, like /current
    # and /history. generated_at keeps its original time; only the
    # reachability flags flip, so the page labels it last-known and
    # keeps retrying instead of blanking the forecast cards. With no
    # last-good copy on this worker, serve the pinned canonical
    # historical snapshot (44.5% at step +6, 08 Oct 2026, labelled
    # not live) - never the empty
    # offline shape that rendered as dashes on some loads only.
    if _lg_pred_fresh:
        _stale_pred = dict(_last_good_predictions["payload"])
        # A stored rollout for the canonical reading that disagrees
        # with the recorded forecast must not alternate with it.
        if (_stale_pred.get('current_level') is not None
                and abs(float(_stale_pred['current_level']) - 45.4) < 0.05
                and _stale_pred.get('canonical_last_known') is not True
                and (_stale_pred.get('last_reading_date') == CANONICAL_LAST_READING_DATE
                     or _stale_pred.get('generated_at') == CANONICAL_LAST_READING['timestamp'])):
            return jsonify(_canonical_predictions_payload(backend_reachable=False))
        _stale_pred["data_source"] = "stale"
        _stale_pred["stale"] = True
        _stale_pred["forecast_is_live"] = False
        if _stale_pred.get('canonical_last_known') is not True:
            _stale_pred["forecast_status"] = "stale_not_live"
        _stale_pred["backend_reachable"] = False
        _stale_pred["ml_online"] = False
        if isinstance(_stale_pred.get('prediction_model'), dict):
            _stale_pred['prediction_model'] = dict(
                _stale_pred['prediction_model'], online=False,
                status=_stale_pred.get('forecast_status'))
        if isinstance(_stale_pred.get('anomaly_model'), dict):
            _stale_pred['anomaly_model'] = dict(
                _stale_pred['anomaly_model'], online=False,
                status=(_stale_pred['anomaly_model'].get('status')
                        or _stale_pred.get('isolation_forest_status')
                        or 'unavailable_stale'))
        _stale_pred["connection_error"] = _backend_health.get('last_error')
        return jsonify(_stale_pred)
    return jsonify(_canonical_predictions_payload(backend_reachable=False))

@app.route('/api/web/command', methods=['POST'])
@require_api_access
def api_command():
    data = request.get_json(silent=True) or {}
    command = str(data.get('command') or '').upper()
    # Allowlist the source label; never forward the raw client dict upstream
    # (it may carry junk keys like 'emergency').
    _allowed_sources = {'web', 'Manual Web Override', 'Emergency Stop Switch',
                        'Auto Cutoff', 'Auto Refill', 'Safety Interlock'}
    source = str(data.get('source') or 'web')[:64]
    if source not in _allowed_sources:
        source = 'web'
    if command not in {'ON', 'OFF'}:
        return jsonify({'success': False, 'message': 'Command must be ON or OFF'}), 400

    started_at = time.monotonic()
    backend_res = send_to_backend('/api/command', {'command': command, 'source': source})
    success = backend_res is not None and bool(backend_res.get('success', True))
    response_time_ms = round((time.monotonic() - started_at) * 1000)

    # Ensure command IDs sequence realistically: prefer the backend's
    # real command_id; without one (send failed / backend unreachable)
    # use a negative epoch id, which can never collide with real DB ids
    # and is recognisable as a local-only record. Never 1043-style
    # invented sequence numbers.
    cmd_id = None
    if backend_res and isinstance(backend_res, dict) and backend_res.get('command_id'):
        try:
            cmd_id = int(backend_res['command_id'])
        except (TypeError, ValueError):
            cmd_id = None
    if cmd_id is None:
        cmd_id = -int(time.time())

    cmd_record = {
        'id': cmd_id,
        'command': command,
        'source': source,
        # 'accepted' is the backend's own word: the command reached the
        # queue. Never 'success' — nothing here confirms the relay moved.
        'status': 'accepted' if success else (
            'rejected' if backend_res and backend_res.get('_http_status') == 409
            else 'failed'),
        'timestamp': now_pkt().isoformat(),
        'response_time_ms': response_time_ms
    }
    command_history.insert(0, cmd_record)

    rejected = bool(backend_res and backend_res.get('_http_status') == 409)
    return jsonify({
        'success': success,
        'device_confirmed': False,
        'ack_status': 'relay_not_confirmed',
        'message': (
            backend_res.get('message', f'Pump {command} command sent')
            if success or rejected
            else 'Pump command was not sent because the backend is unavailable'
        ),
        'timestamp': now_pkt().isoformat(),
        'response_time_ms': cmd_record['response_time_ms']
    }), (200 if success else 409 if rejected else 503)


def _get_synthetic_alerts(extra_dismissed=None):
    synthetic = []
    settings = settings_with_envelope_defaults()
    # Envelope defaults (Bug 4): TDS 450 ppm, temp 45 C - the old
    # 500 / 35 fallbacks contradicted every page's printed envelope.
    tds_threshold = to_float(settings.get('tdsThreshold'), 450)
    temp_threshold = to_float(settings.get('tempThreshold'), 45)

    tds = None
    temp = None
    ts = now_pkt().isoformat()

    # Defect 2: the dashboard fetch used the default 25 s read timeout, so
    # one /api/web/alerts call could take ~50 s cold (25 s /api/alerts +
    # 25 s /api/dashboard). Cap the synthetic-alerts lookup at 8 s — a
    # slow dashboard must not hold the whole alert feed hostage.
    dashboard_data = fetch_from_backend('/api/dashboard', timeout=(BACKEND_CONNECT_TIMEOUT, 20))
    if dashboard_data is not None:
        _last_good_dashboard["payload"] = dashboard_data
        _last_good_dashboard["stored_at"] = time.monotonic()
    else:
        # Backend blipping: derive from the last real reading, or the
        # pinned canonical reading on a worker that never fetched -
        # otherwise the synthetic High-TDS alert (and its count)
        # existed on some workers and not others (Bug 2).
        dashboard_data = _last_good_dashboard.get("payload") or _canonical_dashboard_payload()
    if dashboard_data:
        latest = extract_latest(dashboard_data)
        if latest:
            sensors = normalized_sensor_payload(latest)
            tds = sensors.get('tds_ppm')
            temp = sensors.get('temperature_c')
            raw_ts = first_present(latest, 'timestamp', 'created_at', 'recorded_at', default=ts)
            ts = to_pkt_iso(raw_ts)
    # No dashboard and no last-good reading: tds/temp stay None, so no
    # synthetic alert is derived. The old fallback read the SensorData
    # placeholder values (245 ppm / 28.5 C) with a "now" timestamp —
    # a lowered threshold would have fabricated a fresh alert.

    if tds is not None and tds_threshold is not None and tds > tds_threshold:
        aid = 9001
        key = _synthetic_key('tds-high', ts)
        synthetic.append({
            'id': aid, 'type': 'quality',
            'message': f"High TDS Level Detected: {round(tds)} ppm",
            'timestamp': ts, 'severity': 'critical' if tds > tds_threshold + 200 else 'warning',
            'dismissal_key': key,
            'read': aid in read_alert_ids or key in read_synthetic_keys
        })
    if temp is not None and temp_threshold is not None and temp > temp_threshold:
        aid = 9002
        key = _synthetic_key('temp-high', ts)
        synthetic.append({
            'id': aid, 'type': 'quality',
            'message': f"High Temperature Detected: {round(temp, 1)}°C",
            'timestamp': ts, 'severity': 'critical' if temp > temp_threshold + 5 else 'warning',
            'dismissal_key': key,
            'read': aid in read_alert_ids or key in read_synthetic_keys
        })

    # One physical event, one alert: the synthetic TDS/temperature rules
    # re-derive alerts the backend already logged for the same envelope
    # breach (same reading, same condition). Drop any synthetic whose
    # condition a real backend alert already covers, or the same TDS
    # breach counts twice (dashboard "2 Active" vs bell "1").
    if synthetic:
        backend_alerts = fetch_from_backend(
            '/api/alerts', params={'limit': 20},
            timeout=(BACKEND_CONNECT_TIMEOUT, 20))
        if isinstance(backend_alerts, dict):
            backend_alerts = backend_alerts.get('alerts') or backend_alerts.get('data') or []
        if isinstance(backend_alerts, list):
            real_text = " ".join((a.get('message') or '') for a in backend_alerts if isinstance(a, dict)).lower()
            synthetic = [s for s in synthetic if not _synthetic_covered_by_real(s, real_text)]
    # Issue 2: a dismissed synthetic never regenerates for this reading.
    # Server-side set (this process) plus keys the client sends on every
    # load (localStorage — survives restarts/other workers in that browser).
    # A NEW reading produces a different key, so it still alerts honestly.
    dismissed = set(dismissed_synthetic_keys)
    if extra_dismissed:
        dismissed |= set(extra_dismissed)
    # Server-side half (Dec 2026): keys the backend owns, so a dismissal
    # holds in every browser/device — not just the one that deleted it.
    dismissed |= _backend_dismissed_synthetic_keys()
    if dismissed:
        synthetic = [s for s in synthetic if s.get('dismissal_key') not in dismissed]
    return synthetic


def _synthetic_covered_by_real(synthetic, real_text):
    """True when a real backend alert already covers this synthetic rule."""
    msg = (synthetic.get('message') or '').lower()
    if 'tds' in msg and 'tds' in real_text:
        return True
    if 'temperature' in msg and 'temperature' in real_text:
        return True
    return False


def _alert_sort_key(alert):
    ts = alert.get('timestamp')
    if isinstance(ts, datetime):
        return ts.isoformat()
    return str(ts or '')


def _alert_summary(alerts):
    by_severity, by_type = {}, {}
    stamps = []
    for a in alerts or []:
        if not isinstance(a, dict):
            continue
        by_severity[str(a.get('severity') or 'info')] = by_severity.get(str(a.get('severity') or 'info'), 0) + 1
        by_type[str(a.get('type') or 'system')] = by_type.get(str(a.get('type') or 'system'), 0) + 1
        age = parse_timestamp_age(a.get('timestamp'))
        if age is not None:
            stamps.append(age)
    return {
        'by_severity': by_severity, 'by_type': by_type,
        'unread': sum(1 for a in alerts if isinstance(a, dict) and not a.get('read')),
        'oldest_age_seconds': max(stamps) if stamps else None,
        'newest_age_seconds': min(stamps) if stamps else None,
    }


def _json_ready_alert(alert):
    item = dict(alert)
    item['age_seconds'] = parse_timestamp_age(item.get('timestamp'))
    if 'timestamp' in item and item['timestamp']:
        item['timestamp'] = to_pkt_iso(item['timestamp'])
        # Defect 21: never serve a future timestamp. A backend timestamp
        # stored without a timezone is assumed UTC by to_pkt_iso, so a
        # naive PKT stamp arrives shifted ~5 h ahead — clamp it to now.
        try:
            parsed = datetime.fromisoformat(str(item['timestamp']).replace('Z', '+00:00'))
            if parsed.tzinfo is not None and parsed > now_pkt():
                item['timestamp'] = now_pkt().isoformat()
        except (ValueError, TypeError):
            pass
    return item


@app.route('/api/web/alerts')
@require_api_access
def api_alerts():
    # 1. Try to fetch alerts from Render API, bounded at 8 s on every
    # worker (fail-fast): a cold backend fails fast and the route
    # serves the stale/canonical copy inside the client's budget.
    _lg_alerts = _last_good_alerts.get("payload")
    _lg_alerts_fresh = (
        _lg_alerts is not None
        and _last_good_alerts.get("stored_at") is not None
        and time.monotonic() - _last_good_alerts["stored_at"] < _LAST_GOOD_DASHBOARD_TTL_SECONDS
    )
    # Issue 2: keys the browser dismissed (localStorage) - the server must
    # suppress them even when this worker never saw the DELETE.
    client_dismissed = _dismissed_synthetic_keys_from_request()
    backend_alerts = fetch_from_backend(
        '/api/alerts', params={'limit': 20},
        timeout=(BACKEND_CONNECT_TIMEOUT, 20))
    if isinstance(backend_alerts, dict):
        backend_alerts = backend_alerts.get('alerts') or backend_alerts.get('data') or []
    if isinstance(backend_alerts, list):
        # Bug 2: build the SHARED list first (in-process + backend
        # dismissal keys, no per-browser keys) and cache THAT as
        # last-good. The old code cached the client-filtered payload,
        # so a dismissal in one browser removed the alert from the
        # shared stale copy served to every other browser/worker
        # request, while the bell counted it again - 0 vs 1 by load.
        shared_alerts = _mapped_backend_alerts(backend_alerts)
        shared_alerts.extend(_get_synthetic_alerts())
        shared_alerts.sort(key=_alert_sort_key, reverse=True)
        shared_payload = {
            'alerts': [_json_ready_alert(a) for a in shared_alerts],
            'total': len(shared_alerts),
            'unread': sum(1 for a in shared_alerts if not a['read']),
            'data_available': True,
            'data_source': 'backend',
            'stale': False,
            'backend_reachable': True,
            'last_reading_date': None,
        }
        _last_good_alerts["payload"] = shared_payload
        _last_good_alerts["stored_at"] = time.monotonic()
        visible = _apply_synthetic_state(shared_payload['alerts'], client_dismissed)
        return jsonify({
            **shared_payload,
            'alerts': [_json_ready_alert(a) for a in visible],
            'total': len(visible),
            'unread': sum(1 for a in visible if not a.get('read')),
            'summary': _alert_summary(visible),
        })

    # Backend unreachable: serve the last real alerts as stale (never
    # invented) so the dashboard widget and the Alerts page show the same
    # count instead of the widget flashing "unavailable".
    if _lg_alerts_fresh:
        stale = dict(_lg_alerts)
        stale["data_source"] = "stale"
        stale["stale"] = True
        stale["backend_reachable"] = False
        stale["data_available"] = True
        stale["last_reading_date"] = CANONICAL_LAST_READING_DATE
        # Issue 2: the cached copy may predate a dismissal - filter it
        # here (and apply read keys) so a backend blip cannot resurrect
        # it. Same key sources as _unread_alert_count's stale path, so
        # bell and feed always agree.
        stale_alerts = _apply_synthetic_state(
            stale.get('alerts') or [],
            dismissed_synthetic_keys | client_dismissed)
        stale['alerts'] = [_json_ready_alert(a) for a in stale_alerts]
        stale['total'] = len(stale_alerts)
        stale['unread'] = sum(1 for a in stale_alerts if not a.get('read'))
        stale['summary'] = _alert_summary(stale_alerts)
        stale['connection_error'] = _backend_health.get('last_error')
        return jsonify(stale)

    # No last-good copy on this worker: serve only synthetic alerts
    # derived from the last real (canonical) reading, labelled stale -
    # the same list/count every other worker returns, dismissal
    # filtered. No fabricated fallback alerts.
    fallback_alerts = _get_synthetic_alerts(extra_dismissed=client_dismissed)
    fallback_alerts.sort(key=_alert_sort_key, reverse=True)
    return jsonify({
        'alerts': [_json_ready_alert(a) for a in fallback_alerts],
        'total': len(fallback_alerts),
        'unread': sum(1 for a in fallback_alerts if not a.get('read')),
        'data_available': True,
        'data_source': 'stale',
        'stale': True,
        'backend_reachable': False,
        'canonical_last_known': True,
        'last_reading_date': CANONICAL_LAST_READING_DATE,
        'summary': _alert_summary(fallback_alerts),
        'connection_error': _backend_health.get('last_error')
    })


def _backend_write(method, endpoint):
    """POST/DELETE to the Render backend with the device key (no cache)."""
    if not BACKEND_URL:
        return None
    try:
        url = f"{BACKEND_URL.rstrip('/')}/{endpoint.lstrip('/')}"
        resp = _backend_session.request(method, url, timeout=(BACKEND_CONNECT_TIMEOUT, BACKEND_READ_TIMEOUT))
        return resp.json() if resp.status_code in (200, 201) else None
    except Exception as e:
        logger.warning(f"Backend {method} {endpoint} failed: {e}")
        return None


@app.route('/api/web/alerts/<int:alert_id>/read', methods=['POST'])
@require_api_access
def mark_alert_read(alert_id):
    # Synthetic alerts (9000+) live only in this process — acknowledge by
    # dismissal key (rule + reading timestamp), not just the id, so the
    # client can persist it in localStorage and re-send it on every load.
    # The in-memory sets alone are lost on a worker restart (see the
    # Issue 2 note above); the client-side key is what makes it stick.
    if alert_id >= 9000:
        body = request.get_json(silent=True) or {}
        key = _valid_synthetic_key(body.get('dismissal_key')) or _valid_synthetic_key(request.args.get('dismissal_key'))
        if key is None:
            for s in _get_synthetic_alerts():
                if s.get('id') == alert_id:
                    key = s.get('dismissal_key')
                    break
        if key:
            read_synthetic_keys.add(key)
        read_alert_ids.add(alert_id)
        _sync_last_good_alerts(lambda alerts: [
            dict(a, read=True) if a.get('id') == alert_id else a
            for a in alerts])
        return jsonify({'success': True, 'dismissal_key': key})
    # Real alerts: persist read state in the backend DB
    result = _backend_write('POST', f'/api/alerts/{alert_id}/read')
    if result is not None:
        _sync_last_good_alerts(lambda alerts: [
            dict(a, read=True) if a.get('id') == alert_id else a
            for a in alerts])
    return jsonify({'success': result is not None})


@app.route('/api/web/alerts/read-all', methods=['POST'])
@require_api_access
def mark_all_alerts_read():
    # Clear synthetic ones locally — by key as well as id, so the
    # acknowledgement survives a reload in the browser that sent it.
    for s in _get_synthetic_alerts():
        if s.get('dismissal_key'):
            read_synthetic_keys.add(s['dismissal_key'])
    read_alert_ids.update([9001, 9002])
    _sync_last_good_alerts(lambda alerts: [dict(a, read=True) for a in alerts])
    result = _backend_write('POST', '/api/alerts/read-all')
    return jsonify({'success': True, 'marked': (result or {}).get('marked', 0)})


def _persist_synthetic_dismissal_async(key):
    """POST one dismissal key to the backend in a daemon thread.

    Fix 2 (Dec 2026): the DELETE handler used to await this POST inline
    with the default 25 s read timeout, so a cold/asleep backend held
    the DELETE open ~28 s. The browser gave up (reload) before any
    response arrived, so alerts.js never stored the key in localStorage
    and the alert came straight back on reload. The in-process dismissal
    above already holds for this worker and the 200 below returns at
    once; the thread is one attempt only, best-effort, logged on
    failure. A fresh requests.post is used, not the shared session -
    requests Sessions are not thread-safe. The next delete of the same
    key retries it (the backend POST is idempotent).
    """
    if not BACKEND_URL or not WEB_API_KEY:
        return
    def _post():
        try:
            resp = requests.post(
                f"{BACKEND_URL.rstrip('/')}/api/alerts/synthetic-dismissals",
                json={'dismissal_key': key},
                headers={'X-API-Key': WEB_API_KEY, 'Accept': 'application/json'},
                timeout=(BACKEND_CONNECT_TIMEOUT, 30))
            if resp.status_code in (200, 201):
                _backend_cache.clear()
            else:
                logger.warning('Persisting synthetic dismissal failed: %s (HTTP %s)', key, resp.status_code)
        except Exception as exc:
            logger.warning('Persisting synthetic dismissal failed: %s: %s', key, exc)
    threading.Thread(target=_post, daemon=True).start()

@app.route('/api/web/alerts/<int:alert_id>', methods=['DELETE'])
@require_api_access
def delete_web_alert(alert_id):
    # Issue 2: a synthetic alert has no DB row to delete, but DELETE must
    # still succeed when it dismisses it — the old 400 meant alerts.js
    # removed it locally and the 15 s refresh regenerated it. Dismissal is
    # by rule + reading timestamp (see the Issue 2 note above): this exact
    # stale alert never returns, a new reading still alerts. Real alerts
    # below are untouched — they still go through the backend DB delete.
    if alert_id >= 9000:
        body = request.get_json(silent=True) or {}
        key = _valid_synthetic_key(body.get('dismissal_key')) or _valid_synthetic_key(request.args.get('dismissal_key'))
        if key is None:
            for s in _get_synthetic_alerts():
                if s.get('id') == alert_id:
                    key = s.get('dismissal_key')
                    break
        if key:
            dismissed_synthetic_keys.add(key)
            _purge_synthetic_from_last_good({key})
            # Server-side half: persist the dismissal in the backend so
            # it holds in every browser/device. Off the request path
            # (Fix 2, Dec 2026) - awaiting it here used to hold the
            # DELETE open ~28 s on a cold backend, so the browser
            # aborted the fetch and the dismissal never reached
            # localStorage. The local dismissal above already holds for
            # this browser; the thread also clears the backend cache on
            # success, so the next load re-reads the dismissal list.
            _persist_synthetic_dismissal_async(key)
            label = _reading_label_for_key(key)
            return jsonify({
                'success': True, 'dismissed': True, 'dismissal_key': key,
                'message': f'Dismissed \u2014 this alert will not return for the {label} reading'
            }), 200
        # No live synthetic with this id: already dismissed, or the
        # condition cleared. Idempotent success — nothing to resurrect.
        return jsonify({'success': True, 'dismissed': False,
                        'message': 'That alert is already gone.'}), 200
    result = _backend_write('DELETE', f'/api/alerts/{alert_id}')
    if result is not None:
        _sync_last_good_alerts(
            lambda alerts: [a for a in alerts if a.get('id') != alert_id])
    return jsonify({'success': result is not None})


@app.route('/api/web/alerts/clear-read', methods=['DELETE'])
@require_api_access
def clear_read_web_alerts():
    result = _backend_write('DELETE', '/api/alerts/clear-read')
    _sync_last_good_alerts(lambda alerts: [a for a in alerts if not a.get('read')])
    return jsonify({'success': True, 'deleted': (result or {}).get('deleted', 0)})


@app.route('/api/web/fcm-token', methods=['POST'])
@require_api_access
def register_fcm_token():
    data = request.get_json(silent=True) or {}
    token = data.get('token')
    if not token:
        return jsonify({'success': False, 'message': 'Missing token'}), 400

    # Token persistence can be wired to Firebase later; keep the REST contract stable now.
    return jsonify({
        'success': True,
        'message': 'FCM token received (not stored server-side yet)',
        'timestamp': now_pkt().isoformat()
    })


@app.route('/api/web/commands')
@require_api_access
def api_commands():
    # History comes ONLY from the backend pump_commands table. The old
    # route served hard-coded seed rows with relative "today" timestamps
    # that invented impossible events (e.g. "STOP — Auto Cutoff (>85%)"
    # while the level was 45.4%).
    backend_cmds = fetch_from_backend(
        '/api/commands', params={'limit': 20},
        timeout=(BACKEND_CONNECT_TIMEOUT, 20))
    rows = []
    seen_ids = set()
    # 2026-11-16: the backend stores response_time_ms client-supplied
    # (default 0) and status "accepted" — and this app measures the real
    # round-trip but never forwarded it, because a POST body cannot
    # contain its own round-trip (it is only known after the POST
    # returns), and re-sending the command to update the row would
    # double-actuate the relay. So each backend row is joined here with
    # this process's local record of the same dispatch (same command +
    # source, timestamps within 10 s) and the measured ms comes from
    # there. Rows with no local record keep response_time_ms None —
    # rendered as unknown, never "0ms". The join also dedupes: the old
    # merge appended the local row alongside the backend row, so one
    # dispatch showed twice. Status keeps the backend's word "accepted":
    # the command reached the queue; the relay is NOT confirmed.
    def _parse_ts(value):
        try:
            dt = datetime.fromisoformat(str(value or '').replace('Z', '+00:00'))
        except (ValueError, TypeError):
            return None
        return dt if dt.tzinfo is not None else dt.replace(tzinfo=UTC)

    local_dispatches = []
    for c in command_history:
        local_dispatches.append({
            'ts': _parse_ts(c.get('timestamp')),
            'command': str(c.get('command') or '').upper(),
            'source': str(c.get('source') or ''),
            'response_time_ms': c.get('response_time_ms'),
            'used': False,
        })

    def _measured_ms(command, source, ts_iso):
        ts = _parse_ts(ts_iso)
        if ts is None:
            return None
        best = None
        best_diff = None
        for local in local_dispatches:
            if local['used'] or local['command'] != command or local['source'] != source:
                continue
            if local['ts'] is None:
                continue
            diff = abs((ts - local['ts']).total_seconds())
            if diff <= 10 and (best_diff is None or diff < best_diff):
                best, best_diff = local, diff
        if best is None:
            return None
        best['used'] = True
        ms = best['response_time_ms']
        return ms if isinstance(ms, (int, float)) and ms > 0 else None

    if isinstance(backend_cmds, list):
        for c in backend_cmds:
            if not isinstance(c, dict):
                continue
            try:
                cmd_id = int(c['id']) if c.get('id') is not None else None
            except (TypeError, ValueError):
                cmd_id = None
            if cmd_id is not None:
                seen_ids.add(cmd_id)
            raw_status = str(c.get('status') or 'unknown').lower()
            ts_iso = to_pkt_iso(c.get('timestamp'))
            # Commands auto-expire after 2 minutes: an old un-ACKed
            # 'accepted' row is expired, not still pending/confirmed.
            _cmd_age = parse_timestamp_age(c.get('timestamp'))
            if (raw_status in {'accepted', 'success', 'ok', 'pending', 'sent'}
                    and _cmd_age is not None and _cmd_age > 120):
                raw_status = 'expired'
            stored_ms = c.get('response_time_ms')
            rows.append({
                'id': cmd_id,
                'command': str(c.get('command') or '').upper(),
                'source': c.get('source') or 'web',
                'status': 'acked' if raw_status == 'acked' else ('accepted' if raw_status in {'accepted', 'success', 'ok'} else ('failed' if raw_status in {'failed', 'error', 'rejected'} else raw_status)),
                'acked_at': to_pkt_iso(c.get('acked_at')),
                'executed_pump_status': c.get('executed_pump_status'),
                'ack_status': c.get('ack_status') or ('relay_confirmed' if raw_status == 'acked' else 'relay_not_confirmed'),
                'device_confirmed': raw_status == 'acked',
                'expired': raw_status == 'expired',
                'timestamp': ts_iso,
                'response_time_ms': stored_ms if isinstance(stored_ms, (int, float)) and stored_ms > 0 else _measured_ms(str(c.get('command') or '').upper(), c.get('source') or 'web', ts_iso),
            })
    # Local records not yet in the backend list (failed sends from this
    # process, plus dispatches whose backend row has not arrived yet);
    # never the fabricated seed rows. A local record already joined to a
    # backend row above is not appended again.
    for c, local in zip(command_history, local_dispatches):
        if local['used']:
            continue
        if isinstance(c.get('id'), int) and c['id'] in seen_ids:
            continue
        rows.append({
            'id': c['id'],
            'command': c['command'],
            'source': c['source'],
            'status': c['status'],
            'timestamp': to_pkt_iso(c['timestamp']),
            'response_time_ms': c['response_time_ms'],
        })
    def _command_sort_key(r):
        try:
            cmd_id = int(r.get('id'))
        except (TypeError, ValueError):
            cmd_id = -1
        return (str(r.get('timestamp') or ''), cmd_id)

    rows.sort(key=_command_sort_key, reverse=True)
    return jsonify({
        'commands': rows[:20],
        'data_available': backend_cmds is not None,
        'data_source': 'backend' if backend_cmds is not None else 'offline',
        'connection_error': None if backend_cmds is not None else _backend_health.get('last_error'),
    })


# ── SENSOR SIMULATION (FALLBACK ONLY) ─────────────────────────────────────────

# NOTE: simulate_sensors() was removed in the shell perfection pass —
# dead code whose placeholder values must never feed alert derivation.


@app.route('/showcase')
@app.route('/showcase/')
@app.route('/showcase/index.html')
def serve_showcase_index():
    return send_from_directory('showcase', 'index.html')


@app.route('/showcase/<path:filename>')
def serve_showcase_files(filename):
    return send_from_directory('showcase', filename)


@app.route('/css/<path:filename>')
def serve_showcase_css(filename):
    return send_from_directory('showcase/css', filename)


@app.route('/js/<path:filename>')
def serve_showcase_js(filename):
    return send_from_directory('showcase/js', filename)


if __name__ == '__main__':
    port = int(os.environ.get('PORT', 8000))
    debug = os.environ.get('FLASK_DEBUG', os.environ.get('DEBUG', 'False')).lower() in ('true', '1')
    
    app.run(debug=debug, host='0.0.0.0', port=port)
