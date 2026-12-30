import os
import re
import hmac
import time
import hashlib
import json
import math
import pickle
import threading
import warnings
import numpy as np
from flask import Flask, request, jsonify
from flask_cors import CORS
from mysql.connector import pooling
from datetime import datetime, timedelta
import logging
from dotenv import load_dotenv

load_dotenv()

# Scaler/IsolationForest were fitted with feature names; we pass numpy
# arrays in the verified trained column order (build_anomaly_features),
# so sklearn's per-request feature-name warning is log noise only.
warnings.filterwarnings(
    "ignore", message="X does not have valid feature names.*",
    category=UserWarning)

def _env_flag(env, name):
    """True only for explicit 1/true/yes/on values (default off)."""
    return str(env.get(name, "")).strip().lower() in {
        "1", "true", "yes", "on"}


# Browser access is restricted to the deployed dashboard origin and
# local development origins. Native clients (ESP32, mobile app) and
# the dashboard's server-side proxy are not subject to CORS. Override
# with AQUAFLOW_CORS_ORIGINS (comma-separated) when the dashboard
# origin changes; do not restore a wildcard origin in production.
DEFAULT_CORS_ORIGINS = [
    "https://aquaflow-web-h7e2baakhhd7b9d7.westus3-01.azurewebsites.net",
    "http://localhost:5000",
    "http://127.0.0.1:5000",
    "http://localhost:8000",
    "http://127.0.0.1:8000",
]


def cors_origins(env=None):
    """Configured CORS origins, or the restricted default list."""
    env = os.environ if env is None else env
    raw = str(env.get("AQUAFLOW_CORS_ORIGINS", "")).strip()
    if raw:
        return [origin.strip() for origin in raw.split(",")
                if origin.strip()]
    return list(DEFAULT_CORS_ORIGINS)


READ_AUTH_ENV_VAR = "AQUAFLOW_REQUIRE_READ_AUTH"


def read_auth_required(env=None):
    """Whether read endpoints require the device key.

    Default off for compatibility with the supervised demonstration
    clients. The web proxy and the mobile app already send the key,
    so production deployments should set
    AQUAFLOW_REQUIRE_READ_AUTH=true after confirming that the key is
    configured in both clients.
    """
    env = os.environ if env is None else env
    return _env_flag(env, READ_AUTH_ENV_VAR)


app = Flask(__name__)
CORS(app, origins=cors_origins())
# Safe hardening (2026-12-19): cap request bodies (largest legit payload
# is an FCM registration, well under 1 KB) and never cache API responses.
app.config["MAX_CONTENT_LENGTH"] = 64 * 1024


@app.errorhandler(404)
def _json_404(_e):
    return jsonify({"error": "Not found"}), 404


@app.errorhandler(405)
def _json_405(_e):
    return jsonify({"error": "Method not allowed"}), 405


@app.errorhandler(413)
def _json_413(_e):
    return jsonify({"error": "Request body too large"}), 413


@app.after_request
def _security_headers(resp):
    resp.headers["Cache-Control"] = "no-store"
    resp.headers["X-Content-Type-Options"] = "nosniff"
    return resp

# ── Alert Cooldown Configuration ──────────────────────────────
# Tracks last notification timestamp per category to eliminate notification spam
ALERT_COOLDOWNS = {}
ALERT_COOLDOWN_SECONDS = 300  # 5-minute cooldown window

# ── Prototype Operating Envelope (Layer 2: flexible rules, no retrain) ──
# Characterized normal bounds for the SMALL-CAN prototype. Per IoT hardware
# constraints: below 20% level the ultrasonic misreads and the mini-pump
# dry-runs; demo temps can reach 45C in summer. Container changed?
# Edit these 4 numbers here - 30 seconds, no model retraining.
PROTOTYPE_ENVELOPE = {
    "level_min": 20.0,   # %  - pump low-cutoff for small can
    "level_max": 85.0,   # %
    "temp_max": 45.0,    # C  - prototype summer bound
    "tds_max": 450.0,    # ppm
    "turbidity_max": 5.0 # NTU
}

def is_within_envelope(data) -> bool:
    """True when the reading is inside the prototype's normal operating bounds."""
    e = PROTOTYPE_ENVELOPE
    return (e["level_min"] <= float(data["water_level"]) <= e["level_max"]
            and float(data["temperature"]) <= e["temp_max"]
            and float(data["tds"]) <= e["tds_max"]
            and float(data["turbidity"]) < e["turbidity_max"])


# ── Live forecasting: damped persistence (audited, 2026-12-25 ML pack) ──
# Domestic short-horizon evidence: damped persistence RMSE 0.217,
# skill +0.584 vs persistence; LR skill -53.31 and LSTM failed on the
# same domestic protocol, so LSTM/LR are shadow/research only and must
# never be the primary live forecast. Formula (ml/train_aquaflow_ml.py):
#   next_level = level + k * level_delta_1,  level_delta_1 = level - prev
# k=0.70 was selected on validation for the next-step (~9 s) horizon.
# level_delta_1 is defined within a session only (gap > 60 s = new
# session, delta 0), so callers must pass previous_level=None across gaps.
DAMPED_PERSISTENCE_K = 0.70
FORECAST_STEP_SECONDS = 9
FORECAST_SESSION_GAP_SECONDS = 60
FORECAST_STALE_AFTER_SECONDS = 120


def clamp_level(level) -> float:
    return max(0.0, min(100.0, float(level)))


def damped_persistence_forecast(current_level, previous_level=None,
                                k=DAMPED_PERSISTENCE_K) -> float:
    """Next-step (~9 s) damped-persistence forecast, clamped to 0-100.

    Missing/short history degrades to plain persistence (delta 0);
    this never depends on model files and never raises for None input
    history. Non-finite previous level is treated as missing.
    """
    current = float(current_level)
    if not math.isfinite(current):
        raise ValueError("current_level must be finite")
    if previous_level is None:
        return clamp_level(current)
    try:
        previous = float(previous_level)
    except (TypeError, ValueError):
        return clamp_level(current)
    if not math.isfinite(previous):
        return clamp_level(current)
    return clamp_level(current + float(k) * (current - previous))


def forecast_is_stale(reading_age_seconds) -> bool:
    """True when a forecast must not be presented as live.

    Unknown age is treated as stale (fail-honest, not fail-live).
    """
    if reading_age_seconds is None:
        return True
    try:
        return float(reading_age_seconds) > FORECAST_STALE_AFTER_SECONDS
    except (TypeError, ValueError):
        return True


def isolation_forest_status(iso, iso_scaler) -> str:
    return ("available_shadow" if (iso is not None and iso_scaler is not None)
            else "unavailable_model_missing")


SHADOW_FORECAST_ENV_VAR = "AQUAFLOW_SHADOW_FORECAST"


def shadow_forecast_enabled(env=None) -> bool:
    """True only if shadow LSTM/LR computation is explicitly enabled.

    Default OFF in production: shadow computation adds per-request
    latency and its output is research-only (never the live forecast),
    so it runs only when AQUAFLOW_SHADOW_FORECAST is 1/true/yes/on
    (case-insensitive). Model loading / presence reporting is not
    gated; only the per-request LSTM/LR computation is. Isolation
    Forest scoring is unaffected by this gate.
    """
    environ = os.environ if env is None else env
    return str(environ.get(SHADOW_FORECAST_ENV_VAR, "")).strip().lower() in {
        "1", "true", "yes", "on"
    }


def disabled_shadow_forecast() -> dict:
    """Consistent shadow_forecast shape when the gate is off."""
    return {"status": "disabled", "is_live_forecast": False}


# Historical weak-label provenance only: reading-ID ranges from the
# September-October 2026 export that were manually identified as
# sensor-fault episodes for offline labelling. These ranges are not a
# general fault-detection rule and must not be presented as one.
FAULT_EPISODE_ID_RANGES = [
    (10193, 10259),
    (10262, 10276),
    (10298, 10298),
    (10300, 10301),
    (10304, 10304),
    (10310, 10310),
    (10317, 10317),
    (10319, 10319),
    (10323, 10324),
    (10340, 10340),
    (10350, 10350),
    (10354, 10354),
    (10356, 10360),
    (10371, 10481),
    (10484, 10485),
    (10491, 10492),
    (10494, 10524),
    (10529, 10535),
    (10537, 10537),
    (10544, 10544),
    (10548, 10562),
    (10564, 10565),
    (10579, 10596),
    (10598, 10616),
    (10619, 10619),
    (10623, 10623),
    (10625, 10625),
    (10629, 10629),
    (10633, 10635),
    (10649, 10649),
    (10653, 10657),
    (10662, 10662),
    (10664, 10664),
    (10666, 10668),
    (10670, 10672),
    (10677, 10677),
    (10764, 10774),
    (10913, 10922),
    (11016, 11025),
]

FAULT_DATES = {"2026-10-07", "2026-10-08"}


def _in_fault_ranges(reading_id):
    return any(a <= reading_id <= b for a, b in FAULT_EPISODE_ID_RANGES)


def _fault_rule_match(row):
    ts = str(row.get("timestamp", ""))[:10]
    return (
        ts in FAULT_DATES
        and float(row.get("water_level", 0)) == 0
        and (float(row.get("tds", 0)) == 0 or float(row.get("turbidity", 0)) == 0)
    )


def _clean_reference_match(row):
    ts = str(row.get("timestamp", ""))[:10]
    return (
        ts not in FAULT_DATES
        and 20 <= float(row.get("water_level", 0)) <= 85
        and 0 < float(row.get("tds", 0)) <= 450
        and 0 < float(row.get("turbidity", 0)) < 5
        and 0 <= float(row.get("temperature", 0)) <= 45
    )


def weak_label_for(row):
    """Return (weak_label, fault_rule_match) without touching the DB."""
    if _in_fault_ranges(int(row.get("id", 0))):
        return "fault_labeled", _fault_rule_match(row)
    if _clean_reference_match(row):
        return "clean_reference", False
    return "unlabeled", _fault_rule_match(row)

_ALERT_LOCK = threading.Lock()


def is_alert_allowed(category: str):
    """Reserve the alert cooldown for a category.

    Returns the reservation timestamp (truthy) when the cooldown has
    elapsed, otherwise False. If the alert cannot be stored, the
    caller must release the reservation with
    release_alert_cooldown() so a failed write does not suppress the
    next legitimate alert for five minutes.
    """
    with _ALERT_LOCK:
        now = time.time()
        last_sent = ALERT_COOLDOWNS.get(category, 0)
        if now - last_sent >= ALERT_COOLDOWN_SECONDS:
            ALERT_COOLDOWNS[category] = now
            return now
        return False


def release_alert_cooldown(category: str, reserved_at) -> None:
    """Undo a cooldown reservation made by is_alert_allowed().

    Only the reservation that is still current is released, so a
    newer reservation for the same category is never cleared.
    """
    if not reserved_at:
        return
    with _ALERT_LOCK:
        if ALERT_COOLDOWNS.get(category) == reserved_at:
            del ALERT_COOLDOWNS[category]


from concurrent.futures import ThreadPoolExecutor
_fcm_pool = ThreadPoolExecutor(max_workers=1, thread_name_prefix="fcm")
_FB_INIT_LOCK = threading.Lock()

def _send_fcm_async(*args, **kwargs):
    """Fire-and-forget FCM via a single bounded worker: slow push never blocks
    ingest, and threads can't starve the DB pool."""
    _fcm_pool.submit(send_fcm_notification, *args, **kwargs)


def _server_error(e, context="request"):
    """Log the real error, return a generic message (never leak internals)."""
    logger.error(f"{context} failed: {e}", exc_info=True)
    return jsonify({"error": "Internal server error"}), 500


def _get_int_param(name, default, minimum=1, maximum=5000):
    """Parse an integer query param defensively: None on garbage, clamped otherwise."""
    try:
        v = int(request.args.get(name, default))
    except (TypeError, ValueError):
        return None
    return min(max(v, minimum), maximum)


def _json_object_body():
    """Parsed JSON body if it is an object, else None. A missing body
    also returns None; callers that accept an empty body treat None as
    {} only when the raw body was absent/empty — use _body_is_bad()."""
    data = request.get_json(silent=True)
    return data if isinstance(data, dict) else None


def _body_is_non_object():
    """True when a JSON body was sent but is not an object (list/str/
    number/bool): those must 400, never crash a handler into a 500."""
    data = request.get_json(silent=True)
    return data is not None and not isinstance(data, dict)


def _parse_emergency(value):
    """Emergency flag: only explicit truthy values count. The string
    'false' (and '0'/'no'/'off') must NOT be truthy."""
    if isinstance(value, bool):
        return 1 if value else 0
    if isinstance(value, str):
        return 1 if value.strip().lower() in ("true", "1", "yes", "on") else 0
    if isinstance(value, int):
        return 1 if value == 1 else 0
    return 0


def _ack_mismatch(row):
    """True when an acked command's executed pump state differs from
    what was commanded (ON->1, OFF->0)."""
    if not row or row.get("status") != "acked":
        return False
    executed = row.get("executed_pump_status")
    if executed is None:
        return False
    expected = 1 if str(row.get("command", "")).upper() == "ON" else 0
    try:
        return int(executed) != expected
    except (TypeError, ValueError):
        return False


logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)

DEVICE_API_KEY = os.environ.get("DEVICE_API_KEY")

def verify_device_access(req):
    """
    Validate device or caller authorization key.
    Callers must provide either X-Device-Key or X-API-Key header or
    device_key in query/body.
    FAIL-CLOSED (2026-10-27, audit A-07): if DEVICE_API_KEY is not set,
    access is DENIED. Uzair confirmed on 2026-10-27 that the key is set
    on Render and that ESP32 firmware and the Flutter app send it.
    If ingest/FCM registration breaks, check those three places first
    and roll back this commit before leaving ingest broken.
    """
    if not DEVICE_API_KEY:
        return False
    key = req.headers.get("X-Device-Key") or req.headers.get("X-API-Key")
    if not key and req.is_json:
        body = req.get_json(silent=True)
        if isinstance(body, dict):
            key = body.get("device_key")
    # NOTE: query-param keys intentionally NOT accepted — they leak into
    # server access logs, proxies, and ESP32 debug output.
    if not isinstance(key, str) or not key:
        return False
    return hmac.compare_digest(key, DEVICE_API_KEY)


# Read endpoints expose household telemetry and alert history. They
# remain open by default for the supervised demonstration, and are
# protected by the same device key when
# AQUAFLOW_REQUIRE_READ_AUTH=true (see read_auth_required()).
READ_ENDPOINT_PATHS = {
    "/api/readings/latest",
    "/api/readings/history",
    "/api/dashboard",
    "/api/predictions",
    "/api/alerts",
    "/api/labels",
    "/api/alerts/synthetic-dismissals",
}


@app.before_request
def _guard_read_endpoints():
    if (request.method == "GET"
            and request.path in READ_ENDPOINT_PATHS
            and read_auth_required()
            and not verify_device_access(request)):
        return jsonify({
            "error": "Unauthorized: Invalid or missing "
                     "X-Device-Key / X-API-Key"}), 401
    return None


# ── Per-Device Ingest Rate Limit ─────────────────────────────────────
# The ESP32 posts one reading every 9 s. A faulty or rogue device that
# posts in a tight loop could flood MySQL with writes, so each caller
# gets at most 1 ingest per second. In-memory is fine: Render runs a
# single gunicorn gthread worker, so one process owns all ingest calls.
# Entries older than 60 s are pruned on every check, so the dict cannot
# grow unboundedly. The raw device key is never stored — only a short
# hash of it, so the secret does not sit in the limiter state.
INGEST_MIN_INTERVAL_SECONDS = 1.0
INGEST_RATE_LIMIT_WINDOW_SECONDS = 60.0
_ingest_last_seen = {}
_ingest_last_seen_lock = threading.Lock()


def _ingest_caller_id(req, payload=None):
    """Identify the ingest caller: device-key header first, then the
    payload device_id, then the client IP as a last resort."""
    key = req.headers.get("X-Device-Key") or req.headers.get("X-API-Key")
    if key:
        digest = hashlib.sha256(key.encode("utf-8")).hexdigest()[:16]
        return "key:" + digest
    if payload and isinstance(payload, dict):
        device_id = payload.get("device_id")
        if device_id:
            return "device:" + str(device_id)
    return "ip:" + (req.remote_addr or "unknown")


def ingest_rate_limited(caller_id, now=None):
    """True when this caller posted too recently (< 1 s ago). The
    last-seen timestamp is updated only for allowed calls, so a blocked
    caller is not penalised beyond the 1 s floor."""
    now = time.time() if now is None else now
    with _ingest_last_seen_lock:
        cutoff = now - INGEST_RATE_LIMIT_WINDOW_SECONDS
        for k in [k for k, t in _ingest_last_seen.items() if t < cutoff]:
            del _ingest_last_seen[k]
        last = _ingest_last_seen.get(caller_id)
        if last is not None and now - last < INGEST_MIN_INTERVAL_SECONDS:
            return True
        _ingest_last_seen[caller_id] = now
        return False


def safe_close(cur=None, conn=None):
    """Safely close MySQL cursor/connection without crashing Flask responses."""
    if cur:
        try:
            cur.close()
        except Exception:
            pass

    if conn:
        try:
            conn.close()
        except Exception:
            pass

# ── FCM Notification Sender ───────────────────────────────────
def send_fcm_notification(title, body, notification_type="general", extra_data=None):
    """
    Sends a push notification to all registered FCM tokens.

    The Flutter app uses the data["type"] value to decide which tab to open.
    Supported useful types from the mobile app include:
      - quality_warning
      - quality_critical
      - pump_auto_on
      - pump_on
      - level_critical
      - level_empty_2h
      - tank_full
    """
    conn = None
    cur = None

    try:
        import firebase_admin
        from firebase_admin import credentials, messaging

        with _FB_INIT_LOCK:
            if not firebase_admin._apps:
                raw_json_env = os.environ.get("FIREBASE_SERVICE_ACCOUNT_JSON")
                if raw_json_env:
                    try:
                        cred_dict = json.loads(raw_json_env)
                        cred = credentials.Certificate(cred_dict)
                        firebase_admin.initialize_app(cred)
                    except Exception as fb_err:
                        logger.warning(f"Failed to parse FIREBASE_SERVICE_ACCOUNT_JSON: {fb_err}")
                        return {"success": False, "sent": 0, "failed": 0,
                                "message": "FCM credentials are invalid"}
                else:
                    # No default credential filename: service-account
                    # material must be supplied through the environment,
                    # never assumed to exist in the repository.
                    service_account_path = os.environ.get(
                        "FIREBASE_SERVICE_ACCOUNT", "")
                    if service_account_path and os.path.exists(
                            service_account_path):
                        cred = credentials.Certificate(service_account_path)
                        firebase_admin.initialize_app(cred)
                    else:
                        logger.warning(
                            "Firebase credentials are not configured. "
                            "FCM dispatch is disabled.")
                        return {"success": False, "sent": 0, "failed": 0,
                                "message": "FCM credentials are not "
                                           "configured"}

        conn = get_db()
        cur = conn.cursor(dictionary=True)
        cur.execute("""
            SELECT token
            FROM fcm_tokens
            WHERE token IS NOT NULL
              AND token <> ''
        """)
        rows = cur.fetchall()

        if not rows:
            logger.info("No FCM tokens found")
            return {"success": False, "sent": 0, "failed": 0,
                    "message": "No FCM tokens found"}

        data_payload = {
            "type": str(notification_type),
            "title": str(title),
            "body": str(body),
        }
        if extra_data:
            data_payload.update({k: str(v) for k, v in extra_data.items()})

        sent_count = 0
        failed_count = 0

        for row in rows:
            token = row.get("token")
            if not token:
                continue

            message = messaging.Message(
                notification=messaging.Notification(
                    title=str(title),
                    body=str(body)
                ),
                data=data_payload,
                token=token
            )

            try:
                messaging.send(message)
                sent_count += 1
            except Exception as e:
                failed_count += 1
                error_text = str(e)
                logger.warning(f"Failed to send FCM: {error_text}")

                # Remove invalid/expired tokens so future sends do not keep failing.
                if (
                    "not a valid FCM registration token" in error_text
                    or "Registration token is not a valid FCM registration token" in error_text
                    or "Requested entity was not found" in error_text
                    or "UNREGISTERED" in error_text
                ):
                    cleanup_conn = None
                    cleanup_cur = None
                    try:
                        cleanup_conn = get_db()
                        cleanup_cur = cleanup_conn.cursor()
                        cleanup_cur.execute(
                            "DELETE FROM fcm_tokens WHERE token = %s",
                            (token,)
                        )
                        cleanup_conn.commit()
                        logger.info("Removed invalid FCM token from database")
                    except Exception as cleanup_error:
                        logger.warning(f"Failed to remove invalid FCM token: {cleanup_error}")
                    finally:
                        safe_close(cleanup_cur, cleanup_conn)

        logger.info(f"FCM sent: {sent_count}, failed: {failed_count}")
        # Success means at least one handset token accepted the
        # message at the FCM service. Reporting success when every
        # send failed would overstate delivery evidence.
        return {"success": sent_count > 0, "sent": sent_count,
                "failed": failed_count}

    except Exception as e:
        logger.error(f"FCM notification error: {e}")
        return {"success": False, "sent": 0, "failed": 0,
                "error": str(e)}

    finally:
        safe_close(cur, conn)

# ── Root ─────────────────────────────────────────────────────
@app.route("/")
def home():
    return jsonify({
        "message": "AquaFlow Backend API is running",
        "health_check": "/api/health",
        "dashboard": "/api/dashboard"
    })


# ── Model Loading ─────────────────────────────────────────────
BASE_DIR = os.path.dirname(os.path.abspath(__file__))
MODELS_DIR = os.path.join(BASE_DIR, "models")

def load_models():
    """Load shadow/research models independently.

    Live forecasting is damped persistence and needs no model files, so
    a missing pickle must only disable that shadow component (reported
    explicitly), never forecasting or the other shadow models.
    """
    loaded = {}
    for name, filename, expected_features in (
        ("lr_model", "lr_model_hw.pkl", 4),
        ("iso_model", "iso_model_hw.pkl", 5),
        ("scaler", "scaler_hw.pkl", 5),
    ):
        try:
            with warnings.catch_warnings():
                warnings.simplefilter("ignore")
                with open(os.path.join(MODELS_DIR, filename), "rb") as f:
                    model = pickle.load(f)
            assert getattr(model, "n_features_in_", expected_features) == expected_features, \
                f"{name} expects {expected_features} features"
            loaded[name] = model
            logger.info(f"Shadow model loaded: {name}")
        except Exception as e:
            logger.warning(f"Shadow model unavailable ({name}): {e}")
            loaded[name] = None
    return loaded["lr_model"], loaded["iso_model"], loaded["scaler"]

lr_model, iso_model, scaler = load_models()

try:
    from lstm_predictor import LSTMPredictor
    lstm_predictor = LSTMPredictor(MODELS_DIR)
except Exception as e:
    # The LSTM module and model files are not part of this repository
    # snapshot. LSTM is shadow/research only; live forecasting is
    # damped persistence and does not depend on these files.
    logger.warning(f"LSTM predictor unavailable, continuing without it: {e}")

    class _UnavailableLSTMPredictor:
        is_loaded = False
        metrics = {}

        def predict_next(self, *args, **kwargs):
            return None

        def forecast_horizon(self, *args, **kwargs):
            return None

    lstm_predictor = _UnavailableLSTMPredictor()


# ── MySQL Pool ────────────────────────────────────────────────
def env_bool(name: str, default: bool = False) -> bool:
    return os.environ.get(name, str(default)).strip().lower() in {
        "1", "true", "yes", "on"
    }


DB_CONFIG = {
    "host": os.environ.get("DB_HOST", "localhost"),
    "port": int(os.environ.get("DB_PORT", 3306)),
    "user": os.environ.get("DB_USER", "root"),
    "password": os.environ.get("DB_PASSWORD", ""),
    "database": os.environ.get("DB_NAME", "aquaflow"),
    "connection_timeout": int(os.environ.get("DB_CONNECTION_TIMEOUT", 30)),
    "autocommit": True,
    "use_pure": True,
}

if env_bool("DB_SSL_DISABLED", False):
    DB_CONFIG["ssl_disabled"] = True
elif os.environ.get("DB_SSL_CA"):
    DB_CONFIG["ssl_ca"] = os.environ["DB_SSL_CA"]
else:
    DB_CONFIG["ssl_disabled"] = False


DB_POOL_SIZE = int(os.environ.get("DB_POOL_SIZE", 5))
connection_pool = None


def create_connection_pool():
    global connection_pool
    try:
        connection_pool = pooling.MySQLConnectionPool(
            pool_name="aquaflow_pool",
            pool_size=DB_POOL_SIZE,
            pool_reset_session=True,
            **DB_CONFIG
        )
        logger.info("✅ MySQL pool created")
    except Exception as e:
        connection_pool = None
        logger.error(f"❌ MySQL pool failed: {e}")

    return connection_pool


create_connection_pool()


def get_db():
    global connection_pool

    if connection_pool is None:
        create_connection_pool()

    if connection_pool is None:
        raise RuntimeError("Database connection pool not available")

    try:
        conn = connection_pool.get_connection()
        if not conn.is_connected():
            conn.reconnect(attempts=2, delay=1)
        return conn

    except Exception as e:
        logger.warning(f"MySQL connection failed, rebuilding pool: {e}")
        create_connection_pool()
        if connection_pool is None:
            raise RuntimeError("Database connection pool not available")
        try:
            conn = connection_pool.get_connection()
        except Exception as e2:
            raise RuntimeError(f"Database reconnect failed after pool rebuild: {e2}")
        if not conn.is_connected():
            conn.reconnect(attempts=2, delay=1)

        return conn


def check_db_connection():
    conn = None
    cur = None
    try:
        conn = get_db()
        cur = conn.cursor()
        cur.execute("SELECT 1")
        cur.fetchone()
        return True
    except Exception as e:
        logger.warning(f"DB health check failed: {e}")
        return False
    finally:
        safe_close(cur, conn)


def ensure_index(cur, table_name, index_name, columns):
    cur.execute("""
        SELECT COUNT(1)
        FROM information_schema.statistics
        WHERE table_schema = DATABASE()
          AND table_name = %s
          AND index_name = %s
    """, (table_name, index_name))

    exists = cur.fetchone()[0] > 0

    if not exists:
        cur.execute(f"CREATE INDEX {index_name} ON {table_name} ({columns})")


def ensure_column(cur, table_name, column_name, definition):
    cur.execute("""
        SELECT COUNT(1)
        FROM information_schema.columns
        WHERE table_schema = DATABASE()
          AND table_name = %s
          AND column_name = %s
    """, (table_name, column_name))

    exists = cur.fetchone()[0] > 0

    if not exists:
        cur.execute(f"ALTER TABLE {table_name} ADD COLUMN {column_name} {definition}")


def drop_column_if_exists(cur, table_name, column_name):
    cur.execute("""
        SELECT COUNT(1)
        FROM information_schema.columns
        WHERE table_schema = DATABASE()
          AND table_name = %s
          AND column_name = %s
    """, (table_name, column_name))

    exists = cur.fetchone()[0] > 0

    if exists:
        cur.execute(f"ALTER TABLE {table_name} DROP COLUMN {column_name}")
        logger.info(f"Dropped legacy column {column_name} from {table_name}")


# ── DB Init ───────────────────────────────────────────────────
def init_db():
    conn = None
    cur = None

    try:
        conn = get_db()
        cur = conn.cursor()

        cur.execute("""
            CREATE TABLE IF NOT EXISTS sensor_readings (
                id INT AUTO_INCREMENT PRIMARY KEY,
                device_id VARCHAR(100) NULL,
                timestamp DATETIME DEFAULT CURRENT_TIMESTAMP,
                water_level FLOAT,
                tds FLOAT,
                turbidity FLOAT,
                temperature FLOAT,
                pump_status TINYINT(1),
                anomaly_flag TINYINT(1),
                anomaly_score FLOAT DEFAULT 0,
                predicted_level FLOAT
            )
        """)

        drop_column_if_exists(cur, "sensor_readings", "flow_rate")
        ensure_column(cur, "sensor_readings", "temperature", "FLOAT NULL")
        ensure_column(cur, "sensor_readings", "predicted_level", "FLOAT NULL")
        ensure_column(cur, "sensor_readings", "anomaly_flag", "TINYINT(1) DEFAULT 0")
        ensure_column(cur, "sensor_readings", "anomaly_score", "FLOAT DEFAULT 0")
        ensure_column(cur, "sensor_readings", "device_id",
                      "VARCHAR(100) NULL")

        cur.execute("""
            CREATE TABLE IF NOT EXISTS alerts (
                id INT AUTO_INCREMENT PRIMARY KEY,
                timestamp DATETIME DEFAULT CURRENT_TIMESTAMP,
                alert_type VARCHAR(50),
                message TEXT,
                reading_id INT,
                is_read BOOLEAN DEFAULT FALSE,
                FOREIGN KEY (reading_id) REFERENCES sensor_readings(id)
                    ON DELETE SET NULL
            )
        """)

        # Issue 2 (17 Nov 2026, OPTIONAL backend half): durable store for
        # dismissed synthetic alerts. The web app regenerates synthetics
        # from the last reading, so only a server-owned record makes a
        # dismissal survive restarts, other workers AND other browsers.
        # Key format (shared with AquaFlowWeb app.py): rule + PKT reading
        # time, e.g. "tds-high@2026-10-08T12:50:46". A new reading gets a
        # new key, so it still alerts. No FK: synthetics have no DB row.
        cur.execute("""
            CREATE TABLE IF NOT EXISTS dismissed_synthetic_alerts (
                dismissal_key VARCHAR(64) PRIMARY KEY,
                dismissed_at DATETIME DEFAULT CURRENT_TIMESTAMP
            )
        """)

        cur.execute("""
            CREATE TABLE IF NOT EXISTS pump_commands (
                id INT AUTO_INCREMENT PRIMARY KEY,
                timestamp DATETIME DEFAULT CURRENT_TIMESTAMP,
                command VARCHAR(10) NOT NULL,
                source VARCHAR(50),
                emergency TINYINT(1) DEFAULT 0,
                status VARCHAR(20) DEFAULT 'accepted',
                response_time_ms INT,
                acked_at DATETIME NULL,
                executed_pump_status TINYINT(1) NULL
            )
        """)

        cur.execute("""
            CREATE TABLE IF NOT EXISTS fcm_tokens (
                id INT AUTO_INCREMENT PRIMARY KEY,
                token VARCHAR(512) NOT NULL UNIQUE,
                device_id VARCHAR(100),
                platform VARCHAR(30),
                last_seen DATETIME DEFAULT CURRENT_TIMESTAMP,
                created_at DATETIME DEFAULT CURRENT_TIMESTAMP
            )
        """)

        # Widen pre-existing token columns: registration tokens can
        # exceed 255 characters, and a truncated insert must never be
        # reported to the client as a server error.
        cur.execute("""
            SELECT CHARACTER_MAXIMUM_LENGTH
            FROM information_schema.columns
            WHERE table_schema = DATABASE()
              AND table_name = 'fcm_tokens'
              AND column_name = 'token'
        """)
        token_width_row = cur.fetchone()
        if token_width_row and token_width_row[0] is not None \
                and int(token_width_row[0]) < 512:
            cur.execute(
                "ALTER TABLE fcm_tokens "
                "MODIFY COLUMN token VARCHAR(512) NOT NULL")
            logger.info("Migrated fcm_tokens.token to VARCHAR(512)")

        ensure_index(cur, "sensor_readings", "idx_sensor_timestamp", "timestamp")
        ensure_index(cur, "sensor_readings", "idx_sensor_anomaly", "anomaly_flag")
        ensure_index(cur, "alerts", "idx_alert_timestamp", "timestamp")
        ensure_column(cur, "pump_commands", "acked_at", "DATETIME NULL")
        ensure_column(cur, "pump_commands", "executed_pump_status", "TINYINT(1) NULL")
        ensure_index(cur, "pump_commands", "idx_command_timestamp", "timestamp")

        conn.commit()
        logger.info("✅ DB tables ready")

    except Exception as e:
        logger.error(f"❌ DB init failed: {e}")

    finally:
        safe_close(cur, conn)


def _ensure_alert_columns():
    """Add is_read to pre-existing alerts tables (safe migration)."""
    conn = None
    cur = None
    try:
        conn = get_db()
        cur = conn.cursor()
        cur.execute("SHOW COLUMNS FROM alerts LIKE 'is_read'")
        if not cur.fetchone():
            cur.execute("ALTER TABLE alerts ADD COLUMN is_read BOOLEAN DEFAULT FALSE")
            conn.commit()
            logger.info("Migrated alerts table: added is_read column")
    except Exception as e:
        logger.warning(f"Alert column migration skipped: {e}")
    finally:
        safe_close(cur, conn)


with app.app_context():
    init_db()
    _ensure_alert_columns()


# ── Feature Builders ──────────────────────────────────────────
#
# Verified against pkl metadata (sklearn feature_names_in_ + n_features_in_):
#
#   lr_model_hw.pkl  → LinearRegression, 4 features, NO scaler applied
#                       column order: level_pct | tds_raw | pump | temperature_c
#
#   scaler_hw.pkl    → StandardScaler,  5 features
#   iso_model_hw.pkl → IsolationForest, 5 features (scaler must be applied first)
#                       column order: level_pct | tds_raw | turbidity_v | temperature_c | pump
#
# Field mapping (ESP32 → internal dict → model column):
#   level_pct     ← water_level   (0–100 %)
#   tds_raw       ← tds           (raw ADC / ppm)
#   turbidity_v   ← turbidity     (NTU)
#   temperature_c ← temperature   (°C)
#   pump          ← pump_status   (0 or 1)

def build_anomaly_features(row):
    """
    Build the 5-feature vector for scaler → IsolationForest.

    Trained column order (scaler.feature_names_in_):
        [level_pct, tds_raw, turbidity_v, temperature_c, pump]

    The result must be passed through scaler.transform() before iso_model.predict().
    """
    feat = np.array([[
        float(row.get("water_level", 0)),   # col 0: level_pct
        float(row.get("tds", 0)),            # col 1: tds_raw
        float(row.get("turbidity", 0)),      # col 2: turbidity_v
        float(row.get("temperature", 0)),    # col 3: temperature_c
        float(row.get("pump_status", 0)),    # col 4: pump
    ]])
    assert feat.shape == (1, 5), f"build_anomaly_features: expected (1,5) got {feat.shape}"
    return feat


def build_lr_features(row):
    """
    Build the 4-feature vector for LinearRegression (no scaler needed).

    Trained column order (lr_model.feature_names_in_):
        [level_pct, tds_raw, pump, temperature_c]

    Note: pump (col 2) comes BEFORE temperature_c (col 3).
    """
    feat = np.array([[
        float(row.get("water_level", 0)),   # col 0: level_pct
        float(row.get("tds", 0)),            # col 1: tds_raw
        float(row.get("pump_status", 0)),    # col 2: pump
        float(row.get("temperature", 0)),    # col 3: temperature_c
    ]])
    assert feat.shape == (1, 4), f"build_lr_features: expected (1,4) got {feat.shape}"
    return feat


# ── ESP32 Conversion ──────────────────────────────────────────
def validate_esp32_payload(payload):
    if not isinstance(payload, dict):
        return None, "JSON body must be an object"

    # Every sensor field is required. Missing fields previously
    # defaulted to zero, so an empty payload was stored as an
    # all-zero reading instead of being rejected.
    required_aliases = {
        "level_pct": ("level_pct", "water_level"),
        "tds_raw": ("tds_raw", "tds"),
        "turbidity_v": ("turbidity_v", "turbidity"),
        "temp_c": ("temp_c", "temperature_c", "temperature"),
        "pump": ("pump", "pump_status"),
    }
    missing = [name for name, aliases in required_aliases.items()
               if all(payload.get(alias) is None for alias in aliases)]
    if missing:
        return None, ("Missing required sensor fields: "
                      + ", ".join(missing))

    # Booleans are not numbers here: float(True)==1.0 would silently
    # turn a malformed payload into a plausible reading.
    numeric_fields = (
        payload.get("level_pct", payload.get("water_level", 0)),
        payload.get("tds_raw", payload.get("tds", 0)),
        payload.get("turbidity_v", payload.get("turbidity", 0)),
        payload.get("temp_c", payload.get("temperature_c", payload.get("temperature", 0))),
    )
    if any(isinstance(v, bool) for v in numeric_fields):
        return None, "Sensor fields must be numeric, not boolean"
    pump_raw = payload.get("pump", payload.get("pump_status", 0))
    if type(pump_raw) is not int or pump_raw not in (0, 1):
        return None, "pump must be exactly 0 or 1"

    try:
        cleaned = {
            "device_id": str(
                payload.get("device_id", "esp32_01"))[:100],
            "level_pct": float(numeric_fields[0]),
            "tds_raw": float(numeric_fields[1]),
            "turbidity_v": float(numeric_fields[2]),
            "temp_c": float(numeric_fields[3]),
            "pump": pump_raw,
        }

    except (TypeError, ValueError):
        return None, "Sensor fields must be numeric"

    for _k in ("level_pct", "tds_raw", "turbidity_v", "temp_c"):
        if not math.isfinite(cleaned[_k]):
            return None, f"{_k} must be a finite number"

    if not 0 <= cleaned["level_pct"] <= 100:
        return None, "level_pct must be between 0 and 100"

    if not 0 <= cleaned["tds_raw"] <= 2000:
        return None, "tds_raw must be between 0 and 2000"

    if not -20 <= cleaned["temp_c"] <= 80:
        return None, "temp_c must be between -20 and 80"

    if not 0 <= cleaned["turbidity_v"] <= 20:
        return None, "turbidity_v must be between 0 and 20"

    if cleaned["pump"] not in (0, 1):
        return None, "pump must be 0 or 1"

    return cleaned, None


def convert_esp32(payload):
    return {
        "water_level": float(payload.get("level_pct", 0)),
        "tds": float(payload.get("tds_raw", 0)),
        "turbidity": max(0, float(payload.get("turbidity_v", 0))),
        "temperature": float(payload.get("temp_c", 0)),
        "pump_status": int(payload.get("pump", 0)),
    }


# ── Routes ────────────────────────────────────────────────────
@app.route("/api/health", methods=["GET"])
@app.route("/health", methods=["GET"])
def health():
    db_ok = check_db_connection()
    db_timezone = None
    if db_ok:
        # Report the database session timezone so deployment checks
        # can verify stored timestamps against the clients'
        # UTC-based display conversion instead of assuming it.
        tz_conn = None
        tz_cur = None
        try:
            tz_conn = get_db()
            tz_cur = tz_conn.cursor()
            tz_cur.execute("SELECT @@session.time_zone")
            tz_row = tz_cur.fetchone()
            db_timezone = tz_row[0] if tz_row else None
        except Exception as tz_error:
            logger.warning(f"DB timezone check failed: {tz_error}")
        finally:
            safe_close(tz_cur, tz_conn)
    shadow_models_ok = (lstm_predictor.is_loaded or lr_model is not None) and iso_model is not None and scaler is not None
    shadow_enabled = shadow_forecast_enabled()

    return jsonify({
        "status": "ok" if db_ok else "degraded",
        "db_connected": db_ok,
        "db_session_timezone": db_timezone,
        "read_auth_required": read_auth_required(),
        "cors_restricted": True,
        "forecast_method": "damped_persistence",
        "forecast_k": DAMPED_PERSISTENCE_K,
        "forecast_horizon_seconds": FORECAST_STEP_SECONDS,
        "forecast_online": True,
        "models_loaded": shadow_models_ok,
        "shadow_models_loaded": shadow_models_ok,
        "shadow_forecast_enabled": shadow_enabled,
        "shadow_forecast_status": ("enabled_shadow_research"
                                   if shadow_enabled else "disabled"),
        "isolation_forest_status": isolation_forest_status(iso_model, scaler),
        "lstm_loaded": lstm_predictor.is_loaded,
        "lstm_role": "shadow_research_not_live",
        "lstm_metrics": lstm_predictor.metrics if lstm_predictor.is_loaded else None,
        # A-01 (2026-10-27): the served lstm_metrics are a LEGACY
        # training-file score (Sep 28-30, 9,594-row export). They are
        # NOT a current multi-seed evaluation and must not be quoted
        # as the deployed model's current claim without this label.
        "lstm_metrics_provenance": "Legacy Sep 28-30 training-file score (9,594-row export); unverified as a current claim. See audit A-01.",
        "flow_rate_removed": True,
        "temperature_enabled": True,
        "timestamp": datetime.utcnow().isoformat()
        # NOTE: always 200 — this is a liveness probe. DB outages report as
        # "degraded" in the body; a 503 here would make Render restart a healthy
        # process during a brief database blip (restart cascade).
    }), 200


@app.route("/api/ingest", methods=["POST"])
@app.route("/api/sensor-data", methods=["POST"])
def ingest():
    conn = None
    cur = None
    reserved_cooldowns = []
    pending_notifications = []

    try:
        if not verify_device_access(request):
            return jsonify({"error": "Unauthorized: Invalid or missing X-Device-Key / X-API-Key"}), 401

        raw = request.get_json(silent=True)
        if raw is None:
            return jsonify({"error": "No JSON body"}), 400

        # Per-device rate limit (1 req/s): a faulty/rogue device posting
        # in a tight loop must not flood MySQL. 429 + Retry-After: 1.
        if ingest_rate_limited(_ingest_caller_id(request, raw)):
            resp = jsonify({"error": "Too many requests: slow down"})
            resp.headers["Retry-After"] = "1"
            return resp, 429

        raw, validation_error = validate_esp32_payload(raw)
        if validation_error:
            return jsonify({"error": validation_error}), 400

        data = convert_esp32(raw)

        # Layer 2 (rules): the envelope owns the deployed flag. Inside the
        # prototype's characterized bounds -> guaranteed normal (0), so 20%
        # level / 45C can never raise a false red alert. Outside -> anomaly (1).
        envelope_ok = is_within_envelope(data)
        anomaly_flag = 0 if envelope_ok else 1

        # Layer 3 (ML): Isolation Forest still scores every reading; its raw
        # score is stored in anomaly_score for analysis and viva demo
        # ("model raw output vs deployed decision"). Deliberately NOT commented
        # out - it remains a shadow ML component of the pipeline.
        # Missing shadow model => explicit null + status, never silent 0
        # (0 is a plausible Isolation Forest decision score).
        anomaly_score = None
        anomaly_score_status = isolation_forest_status(iso_model, scaler)
        shadow_enabled = shadow_forecast_enabled()
        shadow_forecast = ({"status": "unavailable",
                            "is_live_forecast": False}
                           if shadow_enabled else disabled_shadow_forecast())

        conn = get_db()
        cur = conn.cursor()

        if iso_model and scaler:
            try:
                features_iso = build_anomaly_features(data)
                scaled_iso = scaler.transform(features_iso)
                if hasattr(iso_model, "decision_function"):
                    anomaly_score = float(iso_model.decision_function(scaled_iso)[0])
                else:
                    anomaly_score_status = "unavailable_no_decision_function"
            except Exception as e:
                # Shadow scoring must never sink the reading.
                logger.warning(f"Isolation Forest shadow scoring failed: {e}")
                anomaly_score = None
                anomaly_score_status = "unavailable_scoring_error"

        # Primary live forecast: damped persistence (audited). Previous
        # level only counts within the same session (gap <= 60 s, as in
        # training); across a gap/short history this is plain persistence.
        previous_level = None
        try:
            cur.execute("""
                SELECT water_level,
                       TIMESTAMPDIFF(SECOND, timestamp, NOW())
                           AS reading_age_seconds
                FROM sensor_readings
                ORDER BY timestamp DESC, id DESC
                LIMIT 1
            """)
            prev_row = cur.fetchone()
            if prev_row and prev_row[1] is not None and \
                    float(prev_row[1]) <= FORECAST_SESSION_GAP_SECONDS:
                previous_level = prev_row[0]
        except Exception as e:
            logger.warning(f"Previous-level lookup failed, using persistence: {e}")
            previous_level = None

        predicted_level = damped_persistence_forecast(
            data["water_level"], previous_level)

        # Optional shadow/research forecast: only when explicitly
        # enabled (AQUAFLOW_SHADOW_FORECAST, default off) and already
        # loaded. When the gate is off no LSTM/LR computation runs at
        # all. Never stored as predicted_level, never the live
        # forecast: LSTM/LR failed vs persistence on domestic data.
        if shadow_enabled:
            try:
                if lstm_predictor.is_loaded:
                    shadow_level = lstm_predictor.predict_next(data, cur=cur)
                    if shadow_level is not None:
                        shadow_forecast = {
                            "status": "available_shadow",
                            "method": "lstm_onnx_shadow_research",
                            "predicted_level": round(clamp_level(shadow_level), 2),
                            "is_live_forecast": False,
                        }
                elif lr_model:
                    shadow_level = float(lr_model.predict(build_lr_features(data))[0])
                    shadow_forecast = {
                        "status": "available_shadow",
                        "method": "linear_regression_shadow_research",
                        "predicted_level": round(clamp_level(shadow_level), 2),
                        "is_live_forecast": False,
                    }
            except Exception as e:
                logger.warning(f"Shadow forecast failed (ignored): {e}")
                shadow_forecast = {"status": "unavailable",
                                   "is_live_forecast": False}

        cur.execute("""
            INSERT INTO sensor_readings
                (device_id, water_level, tds, turbidity, temperature,
                 pump_status, anomaly_flag, anomaly_score,
                 predicted_level)
            VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s)
        """, (
            raw["device_id"],
            data["water_level"],
            data["tds"],
            data["turbidity"],
            data["temperature"],
            data["pump_status"],
            anomaly_flag,
            anomaly_score,
            predicted_level
        ))

        reading_id = cur.lastrowid

        current_tds = float(data.get("tds", 0))
        current_level = float(data.get("water_level", 0))
        current_turbidity = float(data.get("turbidity", 0))

        if anomaly_flag and (reserved_anomaly := is_alert_allowed("ANOMALY")):
            reserved_cooldowns.append(("ANOMALY", reserved_anomaly))
            alert_message = (
                f"Anomaly detected — level {current_level:.1f}%, "
                f"temp {data['temperature']:.1f}°C"
            )

            cur.execute("""
                INSERT INTO alerts (alert_type, message, reading_id)
                VALUES (%s, %s, %s)
            """, ("ANOMALY", alert_message, reading_id))

            pending_notifications.append(dict(
                title="🚨 AquaFlow Alert",
                body=alert_message,
                notification_type="level_critical",
                extra_data={
                    "reading_id": reading_id,
                    "alert_type": "ANOMALY",
                    "water_level": round(current_level, 2),
                    "temperature": round(data["temperature"], 2)
                }
            ))

        # Alert thresholds derive from PROTOTYPE_ENVELOPE (single source of truth):
        # an alert fires exactly when the reading leaves the normal envelope,
        # so "anomaly" and "*_alert" can never contradict each other.
        if current_tds > PROTOTYPE_ENVELOPE["tds_max"] and (reserved_tds_high := is_alert_allowed("TDS_HIGH")):
            reserved_cooldowns.append(("TDS_HIGH", reserved_tds_high))
            alert_message = f"High TDS detected — {current_tds:.1f} ppm"

            cur.execute("""
                INSERT INTO alerts (alert_type, message, reading_id)
                VALUES (%s, %s, %s)
            """, ("TDS_HIGH", alert_message, reading_id))

            pending_notifications.append(dict(
                title="🚨 Contaminated Water Alert",
                body=alert_message,
                notification_type="quality_critical",
                extra_data={
                    "reading_id": reading_id,
                    "alert_type": "TDS_HIGH",
                    "tds": round(current_tds, 2)
                }
            ))

        if current_turbidity >= PROTOTYPE_ENVELOPE["turbidity_max"] and (reserved_turbidity_high := is_alert_allowed("TURBIDITY_HIGH")):
            reserved_cooldowns.append(("TURBIDITY_HIGH", reserved_turbidity_high))
            alert_message = f"High turbidity detected — {current_turbidity:.2f} NTU"

            cur.execute("""
                INSERT INTO alerts (alert_type, message, reading_id)
                VALUES (%s, %s, %s)
            """, ("TURBIDITY_HIGH", alert_message, reading_id))

            pending_notifications.append(dict(
                title="🚨 Water Quality Alert",
                body=alert_message,
                notification_type="quality_warning",
                extra_data={
                    "reading_id": reading_id,
                    "alert_type": "TURBIDITY_HIGH",
                    "turbidity": round(current_turbidity, 2)
                }
            ))

        conn.commit()

        # Push notifications are dispatched only after the reading
        # and its alerts have been stored, so a storage failure can
        # never announce an alert that does not exist.
        for notification in pending_notifications:
            _send_fcm_async(**notification)

        return jsonify({
            "status": "ok",
            "reading_id": reading_id,
            "device_id": raw["device_id"],
            "anomaly": bool(anomaly_flag),
            "anomaly_score": round(anomaly_score, 4) if anomaly_score is not None else None,
            "anomaly_score_status": anomaly_score_status,
            "isolation_forest_status": anomaly_score_status,
            "within_envelope": bool(envelope_ok),
            "predicted_level": round(predicted_level, 2),
            "forecast_method": "damped_persistence",
            "forecast_k": DAMPED_PERSISTENCE_K,
            "forecast_horizon_seconds": FORECAST_STEP_SECONDS,
            "forecast_is_live": True,
            "shadow_forecast": shadow_forecast,
            "shadow_forecast_enabled": shadow_enabled,
            "shadow_forecast_status": shadow_forecast["status"],
            "tds_alert": current_tds > PROTOTYPE_ENVELOPE["tds_max"],
            "turbidity_alert": current_turbidity >= PROTOTYPE_ENVELOPE["turbidity_max"],
            "converted_data": {
                "water_level": round(current_level, 2),
                "tds": round(current_tds, 2),
                "turbidity": round(current_turbidity, 2),
                "temperature": round(data["temperature"], 2),
                "pump_status": data["pump_status"]
            }
        }), 201

    except Exception as e:
        for category, reserved_at in reserved_cooldowns:
            release_alert_cooldown(category, reserved_at)
        logger.error(f"Ingest error: {e}")
        return _server_error(e)

    finally:
        safe_close(cur, conn)

@app.route("/api/readings/latest", methods=["GET"])
def latest_reading():
    conn = None
    cur = None

    try:
        conn = get_db()
        cur = conn.cursor(dictionary=True)

        cur.execute("""
            SELECT id, device_id, timestamp, water_level, tds, turbidity,
                   temperature, pump_status, anomaly_flag, anomaly_score,
                   predicted_level
            FROM sensor_readings
            ORDER BY timestamp DESC, id DESC
            LIMIT 1
        """)

        row = cur.fetchone()

        if row and row.get("timestamp"):
            row["timestamp"] = row["timestamp"].isoformat()
        if row:
            label, rule_match = weak_label_for(row)
            row["weak_label"] = label
            row["fault_rule_match"] = rule_match

        return jsonify(row or {})

    except Exception as e:
        return _server_error(e)

    finally:
        safe_close(cur, conn)

@app.route("/api/alerts", methods=["GET"])
def alerts():
    conn = None
    cur = None

    try:
        limit = _get_int_param("limit", 20)
        if limit is None:
            return jsonify({"error": "limit must be an integer"}), 400

        conn = get_db()
        cur = conn.cursor(dictionary=True)

        cur.execute("""
            SELECT a.*, r.water_level, r.tds, r.turbidity, r.temperature
            FROM alerts a
            LEFT JOIN sensor_readings r ON a.reading_id = r.id
            ORDER BY a.timestamp DESC, a.id DESC
            LIMIT %s
        """, (limit,))

        rows = cur.fetchall()

        for row in rows:
            if row.get("timestamp"):
                row["timestamp"] = row["timestamp"].isoformat()
            # NOTE: no ack_status/acked_at here — those belong to
            # pump_commands (GET /api/commands), not alerts. The old
            # copy-paste always reported relay_not_confirmed.

        return jsonify(rows)

    except Exception as e:
        return _server_error(e)

    finally:
        safe_close(cur, conn)


@app.route("/api/alerts/<int:alert_id>/read", methods=["POST"])
def mark_alert_read(alert_id):
    """Mark a single alert as read (persistent)."""
    if not verify_device_access(request):
        return jsonify({"error": "Unauthorized"}), 401
    conn = None
    cur = None
    try:
        conn = get_db()
        cur = conn.cursor()
        cur.execute("UPDATE alerts SET is_read = TRUE WHERE id = %s", (alert_id,))
        conn.commit()
        return jsonify({"success": True}), 200
    except Exception as e:
        return _server_error(e, "mark_alert_read")
    finally:
        safe_close(cur, conn)


@app.route("/api/alerts/read-all", methods=["POST"])
def mark_all_alerts_read():
    """Mark every unread alert as read."""
    if not verify_device_access(request):
        return jsonify({"error": "Unauthorized"}), 401
    conn = None
    cur = None
    try:
        conn = get_db()
        cur = conn.cursor()
        cur.execute("UPDATE alerts SET is_read = TRUE WHERE is_read = FALSE")
        updated = cur.rowcount
        conn.commit()
        return jsonify({"success": True, "marked": updated}), 200
    except Exception as e:
        return _server_error(e, "mark_all_alerts_read")
    finally:
        safe_close(cur, conn)


@app.route("/api/alerts/<int:alert_id>", methods=["DELETE"])
def delete_alert(alert_id):
    """Delete a single alert."""
    if not verify_device_access(request):
        return jsonify({"error": "Unauthorized"}), 401
    conn = None
    cur = None
    try:
        conn = get_db()
        cur = conn.cursor()
        cur.execute("DELETE FROM alerts WHERE id = %s", (alert_id,))
        conn.commit()
        return jsonify({"success": True}), 200
    except Exception as e:
        return _server_error(e, "delete_alert")
    finally:
        safe_close(cur, conn)


@app.route("/api/alerts/clear-read", methods=["DELETE"])
def clear_read_alerts():
    """Delete all read alerts (keeps unread ones)."""
    if not verify_device_access(request):
        return jsonify({"error": "Unauthorized"}), 401
    conn = None
    cur = None
    try:
        conn = get_db()
        cur = conn.cursor()
        cur.execute("DELETE FROM alerts WHERE is_read = TRUE")
        deleted = cur.rowcount
        conn.commit()
        return jsonify({"success": True, "deleted": deleted}), 200
    except Exception as e:
        return _server_error(e, "clear_read_alerts")
    finally:
        safe_close(cur, conn)


_SYNTHETIC_KEY_RE = re.compile(r"^(tds-high|temp-high)@\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}$")

# Dismissals change rarely but the web proxy polls them with every alerts
# refresh; a TiDB round-trip per poll timed out (10 s) whenever the
# backend/DB was busy. Serve from a 60 s in-memory cache; POST below
# updates it immediately so a fresh dismissal is never hidden by cache.
_DISMISSALS_CACHE = {"keys": None, "stored_at": 0.0}
_DISMISSALS_CACHE_TTL = 60


@app.route("/api/alerts/synthetic-dismissals", methods=["GET"])
def list_synthetic_dismissals():
    """Dismissed synthetic-alert keys (for AquaFlowWeb to suppress on
    regeneration). Device-key auth, same as the other alert endpoints."""
    if not verify_device_access(request):
        return jsonify({"error": "Unauthorized"}), 401
    cached = _DISMISSALS_CACHE["keys"]
    if cached is not None and time.monotonic() - _DISMISSALS_CACHE["stored_at"] < _DISMISSALS_CACHE_TTL:
        return jsonify({"dismissed": list(cached)}), 200
    conn = None
    cur = None
    try:
        conn = get_db()
        cur = conn.cursor(dictionary=True)
        cur.execute(
            "SELECT dismissal_key FROM dismissed_synthetic_alerts "
            "ORDER BY dismissed_at DESC LIMIT 500")
        keys = [r["dismissal_key"] for r in cur.fetchall()]
        _DISMISSALS_CACHE.update(keys=keys, stored_at=time.monotonic())
        return jsonify({"dismissed": keys}), 200
    except Exception as e:
        if cached is not None:
            # Stale dismissals beat an error: worst case a dismissed
            # synthetic reappears until the next successful read.
            return jsonify({"dismissed": list(cached)}), 200
        return _server_error(e, "list_synthetic_dismissals")
    finally:
        safe_close(cur, conn)


@app.route("/api/alerts/synthetic-dismissals", methods=["POST"])
def dismiss_synthetic_alert():
    """Persist one synthetic dismissal. Body: {"dismissal_key": ...}.
    Idempotent: dismissing the same key twice still returns success."""
    if not verify_device_access(request):
        return jsonify({"error": "Unauthorized"}), 401
    if _body_is_non_object():
        return jsonify({"success": False, "error": "JSON body must be an object"}), 400
    key = (_json_object_body() or {}).get("dismissal_key")
    if not isinstance(key, str) or not _SYNTHETIC_KEY_RE.match(key):
        return jsonify({"success": False, "error": "dismissal_key must look like tds-high@2026-10-08T12:50:46"}), 400
    conn = None
    cur = None
    try:
        conn = get_db()
        cur = conn.cursor()
        cur.execute(
            "INSERT IGNORE INTO dismissed_synthetic_alerts (dismissal_key) VALUES (%s)",
            (key,),
        )
        conn.commit()
        if _DISMISSALS_CACHE["keys"] is not None and key not in _DISMISSALS_CACHE["keys"]:
            _DISMISSALS_CACHE["keys"] = [key] + list(_DISMISSALS_CACHE["keys"])
            _DISMISSALS_CACHE["stored_at"] = time.monotonic()
        return jsonify({"success": True, "dismissal_key": key}), 200
    except Exception as e:
        return _server_error(e, "dismiss_synthetic_alert")
    finally:
        safe_close(cur, conn)


@app.route("/api/readings/history", methods=["GET"])
def history():
    conn = None
    cur = None

    try:
        hours = _get_int_param("hours", 24, minimum=1, maximum=24*90)
        limit = _get_int_param("limit", 500, minimum=1, maximum=5000)
        if hours is None or limit is None:
            return jsonify({"error": "hours/limit must be integers"}), 400
        conn = get_db()
        cur = conn.cursor(dictionary=True)

        # The window is evaluated in database time so it always
        # matches the stored timestamps, whatever the database
        # session timezone is configured to.
        cur.execute("""
            SELECT id, device_id, timestamp, water_level, tds, turbidity,
                   temperature, pump_status, anomaly_flag, anomaly_score,
                   predicted_level
            FROM sensor_readings
            WHERE timestamp >= NOW() - INTERVAL %s HOUR
            ORDER BY timestamp DESC, id DESC
            LIMIT %s
        """, (hours, limit))

        rows = cur.fetchall()

        for row in rows:
            if row.get("timestamp"):
                row["timestamp"] = row["timestamp"].isoformat()
            label, rule_match = weak_label_for(row)
            row["weak_label"] = label
            row["fault_rule_match"] = rule_match

        return jsonify(rows)

    except Exception as e:
        return _server_error(e)

    finally:
        safe_close(cur, conn)


@app.route("/api/labels", methods=["GET"])
def labels():
    """Read-only weak labels for a reading or an ID range.

    Query: ?id=10194  OR  ?from_id=10193&to_id=10259
    (to_id - from_id is clamped to 5000, like /api/readings/history.)
    No INSERT/UPDATE/DELETE, no auth change: this route has the same
    access model as /api/readings/history in this backend copy.
    """
    conn = None
    cur = None
    try:
        # NOTE (deploy fix, 2026-10-27): _get_int_param clamps to maximum=5000
        # by default, which turned ?id=10194 into id 5000. Reading ids go to
        # 11221, so raise the clamp here; the 5000-row range clamp below stays.
        single = _get_int_param("id", None, maximum=100000)
        from_id = _get_int_param("from_id", None, maximum=100000)
        to_id = _get_int_param("to_id", None, maximum=100000)
        if single is None and (from_id is None or to_id is None):
            return jsonify({"error": "supply ?id= or ?from_id=&to_id="}), 400
        if single is not None:
            from_id, to_id = single, single
        if to_id - from_id > 5000:
            to_id = from_id + 5000
        conn = get_db()
        cur = conn.cursor(dictionary=True)
        cur.execute("""
            SELECT id, device_id, timestamp, water_level, tds, turbidity,
                   temperature, pump_status, anomaly_flag, anomaly_score,
                   predicted_level
            FROM sensor_readings
            WHERE id BETWEEN %s AND %s
            ORDER BY id ASC
        """, (from_id, to_id))
        rows = cur.fetchall()
        out = []
        for row in rows:
            if row.get("timestamp"):
                row["timestamp"] = row["timestamp"].isoformat()
            label, rule_match = weak_label_for(row)
            row["weak_label"] = label
            row["fault_rule_match"] = rule_match
            # A-10 (2026-10-27): anomaly_flag is the ENVELOPE flag
            # (1 = outside envelope), NOT an Isolation Forest prediction.
            # IF output is anomaly_score only. envelope_flag is the
            # correct name; if_flag is a deprecated alias, kept for
            # one deploy for existing consumers.
            row["envelope_flag"] = row.pop("anomaly_flag", 0)
            row["if_flag"] = row["envelope_flag"]
            out.append(row)
        return jsonify(out)
    except Exception as e:
        return _server_error(e)
    finally:
        safe_close(cur, conn)


def heuristic_quality_score(tds, turbidity):
    """Heuristic water-quality score, or (None, status) on fault.

    A TDS reading of zero indicates a disconnected or faulted probe
    in this deployment, not perfect water, so no score is reported.
    The score itself is an uncalibrated heuristic, not a calibrated
    water-quality index.
    """
    try:
        tds_value = float(tds)
        turbidity_value = float(turbidity)
    except (TypeError, ValueError):
        return None, "unavailable_invalid_reading"
    if not math.isfinite(tds_value) or not math.isfinite(turbidity_value):
        return None, "unavailable_invalid_reading"
    if tds_value <= 0:
        return None, "unavailable_sensor_fault_suspected"
    score = max(0, min(100, 100 - (tds_value / 10)
                       - (turbidity_value * 3)))
    return round(score, 1), "heuristic_uncalibrated"


@app.route("/api/predictions", methods=["GET"])
def predictions():
    """
    Water level forecast + anomaly status.

    Primary live forecast is damped persistence, next step only
    (~9 s, k=0.70) -- the audited domestic winner (RMSE 0.217,
    skill +0.584 vs persistence). LSTM/LR failed vs persistence
    domestically and are returned only as shadow/research fields
    when AQUAFLOW_SHADOW_FORECAST enables them (default off) and
    they are already loaded. Damped persistence does not condition on
    pump state, so pump_on/pump_off arrays carry the same next-step
    level (kept for response-shape compatibility, labelled honestly);
    no 6-step scenario or depletion extrapolation is claimed.
    Stale readings (>120 s, or unknown age) are labelled not-live.
    """
    conn = None
    cur = None

    try:
        conn = get_db()
        cur = conn.cursor(dictionary=True)

        cur.execute("""
            SELECT id, water_level, tds, turbidity, temperature,
                   pump_status, anomaly_flag, anomaly_score, timestamp,
                   TIMESTAMPDIFF(SECOND, timestamp, NOW())
                       AS reading_age_seconds
            FROM sensor_readings
            ORDER BY timestamp DESC, id DESC
            LIMIT 1
        """)

        row = cur.fetchone()

        shadow_enabled = shadow_forecast_enabled()
        shadow_forecast = ({"status": "unavailable",
                            "is_live_forecast": False}
                           if shadow_enabled else disabled_shadow_forecast())

        if not row:
            return jsonify({
                "data_available": False,
                "ml_online": False,
                "forecast_online": False,
                "forecast_method": "damped_persistence",
                "forecast_k": DAMPED_PERSISTENCE_K,
                "forecast_horizon_seconds": FORECAST_STEP_SECONDS,
                "shadow_forecast": shadow_forecast,
                "shadow_forecast_enabled": shadow_enabled,
                "shadow_forecast_status": shadow_forecast["status"],
                "error": "No sensor readings in database yet."
            }), 404

        # No 503 for missing model files: the live forecaster needs none.
        cur.execute("""
            SELECT water_level, temperature, tds, turbidity, pump_status,
                   timestamp
            FROM sensor_readings
            ORDER BY timestamp DESC, id DESC
            LIMIT 10
        """)
        recent_rows = cur.fetchall()
        recent_rows = list(reversed(recent_rows)) if recent_rows else [row]

        current_level = float(row["water_level"] or 0)
        current_tds   = float(row["tds"]         or 0)
        current_turb  = float(row.get("turbidity") or 0)
        current_temp  = float(row["temperature"]  or 0)
        anomaly_detected = bool(row.get("anomaly_flag", 0))
        # Preserve null (not scored / model missing); never coerce to 0.
        anomaly_score = row.get("anomaly_score")
        if anomaly_score is not None:
            anomaly_score = float(anomaly_score)
        if_status = isolation_forest_status(iso_model, scaler)
        anomaly_score_status = (
            "available_shadow_stored" if anomaly_score is not None
            else "unavailable_not_scored_or_model_missing")

        reading_age = row.get("reading_age_seconds")
        stale = forecast_is_stale(reading_age)
        forecast_is_live = not stale

        # Previous level only within the same session (gap <= 60 s).
        previous_level = None
        if len(recent_rows) >= 2:
            prev_row, last_row = recent_rows[-2], recent_rows[-1]
            try:
                gap = (last_row["timestamp"] - prev_row["timestamp"]).total_seconds()
            except Exception:
                gap = None
            if gap is not None and 0 <= gap <= FORECAST_SESSION_GAP_SECONDS:
                previous_level = prev_row.get("water_level")

        next_level = damped_persistence_forecast(current_level, previous_level)

        reading_ts = row.get("timestamp")
        if isinstance(reading_ts, datetime):
            forecast_ts = reading_ts + timedelta(seconds=FORECAST_STEP_SECONDS)
        else:
            forecast_ts = datetime.utcnow() + timedelta(seconds=FORECAST_STEP_SECONDS)
        quality, quality_status = heuristic_quality_score(
            current_tds, current_turb)

        def _next_step(pump_state):
            # Same level for both pump labels: damped persistence is not
            # pump-conditioned. pump_assumed is kept only for compat.
            return [{
                "step":            1,
                "timestamp":       forecast_ts.isoformat(),
                "predicted_level": round(next_level, 2),
                "pump_assumed":    pump_state,
                "pump_conditioned": False,
                "method":          "damped_persistence",
                "is_live":         forecast_is_live,
                "quality_score":   quality,
            }]

        pump_on_forecast  = _next_step(pump_state=1)
        pump_off_forecast = _next_step(pump_state=0)
        live_forecast = (pump_on_forecast
                         if int(row.get("pump_status") or 0) == 1
                         else pump_off_forecast)

        # Next-step-only forecast cannot support depletion extrapolation.
        usage_rate_per_hour, hours_until_empty = None, None
        recommended_pump_time = None

        # Optional shadow/research forecast: only when explicitly
        # enabled (AQUAFLOW_SHADOW_FORECAST, default off) and already
        # loaded. When the gate is off no LSTM/LR computation runs.
        if shadow_enabled:
            try:
                if lstm_predictor.is_loaded:
                    shadow_levels = lstm_predictor.forecast_horizon(
                        recent_rows, pump_state=int(row.get("pump_status") or 0),
                        steps=6)
                    if shadow_levels:
                        shadow_forecast = {
                            "status": "available_shadow",
                            "method": "lstm_onnx_shadow_research",
                            "is_live_forecast": False,
                            "predicted_levels": [
                                round(clamp_level(v), 2) for v in shadow_levels],
                            "note": "Research only: LSTM failed vs persistence "
                                    "on domestic data; not the live forecast.",
                        }
                elif lr_model:
                    state = {
                        "water_level": current_level,
                        "tds":         current_tds,
                        "turbidity":   current_turb,
                        "temperature": current_temp,
                        "pump_status": int(row.get("pump_status") or 0),
                    }
                    shadow_forecast = {
                        "status": "available_shadow",
                        "method": "linear_regression_shadow_research",
                        "is_live_forecast": False,
                        "predicted_level": round(
                            clamp_level(float(lr_model.predict(
                                build_lr_features(state))[0])), 2),
                        "note": "Research only: LR skill -53.31 vs persistence "
                                "on domestic data; not the live forecast.",
                    }
            except Exception as e:
                logger.warning(f"Shadow forecast failed (ignored): {e}")
                shadow_forecast = {"status": "unavailable",
                                   "is_live_forecast": False}

        # Fill duration heuristic (unchanged): space to 85% cutoff / 2.2%/min.
        space_to_fill = max(0, 85 - current_level)
        estimated_fill_minutes = round(space_to_fill / 2.2) if space_to_fill > 0 else 0

        # Heuristic risk band, NOT a calibrated probability.
        if anomaly_detected:
            risk_level, confidence = "High", 88
        else:
            risk_level, confidence = "Low", 94

        anomaly_message = (
            "Anomaly detected — check sensors or water quality."
            if anomaly_detected
            else "No anomaly detected. All readings within normal limits."
        )

        return jsonify({
            "data_available":  True,
            "ml_online":       True,
            "forecast_online": True,
            "shadow_ml_online": bool(lstm_predictor.is_loaded or lr_model),
            "forecast_method": "damped_persistence",
            "forecast_k":      DAMPED_PERSISTENCE_K,
            "forecast_is_live": forecast_is_live,
            "forecast_status": "live" if forecast_is_live else "stale_not_live",
            "next_step_forecast": {
                "method": "damped_persistence",
                "k": DAMPED_PERSISTENCE_K,
                "horizon_seconds": FORECAST_STEP_SECONDS,
                "predicted_level": round(next_level, 2),
                "timestamp": forecast_ts.isoformat(),
                "is_live": forecast_is_live,
            },
            "shadow_forecast": shadow_forecast,
            "shadow_forecast_enabled": shadow_enabled,
            "shadow_forecast_status": shadow_forecast["status"],

            "anomaly_detected":   anomaly_detected,
            "anomaly_score":      round(anomaly_score, 4) if anomaly_score is not None else None,
            "anomaly_score_status": anomaly_score_status,
            "isolation_forest_status": if_status,
            "envelope_flag":      int(anomaly_detected),
            "anomaly_confidence": confidence if anomaly_detected else None,
            "current_prediction": "Anomaly" if anomaly_detected else "Normal",
            "prediction":         "Anomaly" if anomaly_detected else "Normal",
            "anomaly_message":    anomaly_message,

            "current_level":       round(current_level, 2),
            "current_temperature": round(current_temp, 2),

            "hours_until_empty":   hours_until_empty,
            "tank_empty_in_hours": hours_until_empty,
            "usage_rate_per_hour": usage_rate_per_hour,
            "depletion_estimate_status": "unavailable_next_step_forecast_only",

            "recommended_pump_time":           recommended_pump_time,
            "estimated_fill_duration_minutes": estimated_fill_minutes,

            "risk_level": risk_level,
            "confidence": confidence,
            "confidence_type": "heuristic_risk_band_not_probability",
            "quality_score": quality,
            "quality_score_status": quality_status,
            "quality_score_type": "heuristic_uncalibrated",
            "estimated_fill_rate_pct_per_min": 2.2,
            "estimated_fill_status":
                "heuristic_assumed_rate_not_measured",
            "fill_target_level_pct": 85,
            "reading_id": row.get("id"),
            "reading_timestamp": reading_ts.isoformat()
                if isinstance(reading_ts, datetime) else None,
            "reading_age_seconds": reading_age,
            "stale": stale,

            "prediction_model_name": "Damped Persistence (k=0.70)",
            "forecast_model_name":   "Damped Persistence (k=0.70)",

            "model_metrics": {
                "mae":                  None,
                "mae_hours":            None,
                "rmse":                 0.217,
                "r2_score":             None,
                "f1_score":             None,
                "skill_vs_persistence": 0.584,
                "model_version":        "damped-persistence-k0.70",
                "training_data_source": "Audited ML pack 2026-12-25: Sep 28-30 domestic export (9,594 readings, mixed-era/partly formula-derived); k selected on validation, held-out sessions 4-6.",
                "metrics_provenance": "Next-step (~9 s) held-out RMSE 0.217 level points, skill +0.584 vs persistence. LSTM/LR shadow metrics are legacy/research and not quoted as live claims.",
            },

            "forecast":             live_forecast,
            "pump_on_forecast":     pump_on_forecast,
            "pump_off_forecast":    pump_off_forecast,
            "forecast_step_seconds": FORECAST_STEP_SECONDS,
            "forecast_horizon_seconds": FORECAST_STEP_SECONDS,
            "forecast_horizon_label": "next step (~9 seconds at 9 s cadence)",
            # Deprecated aliases kept for existing consumers; values are
            # now the next-step forecast, not 54 s / 24 h forecasts.
            "quality_forecast_54s": live_forecast,
            "quality_forecast_24h": live_forecast,

            "updated": datetime.utcnow().isoformat(),
        })

    except Exception as e:
        return _server_error(e, "predictions")

    finally:
        safe_close(cur, conn)


@app.route("/api/dashboard", methods=["GET"])
def dashboard():
    conn = None
    cur = None

    try:
        conn = get_db()
        cur = conn.cursor(dictionary=True)

        cur.execute("""
            SELECT id, device_id, timestamp, water_level, tds, turbidity,
                   temperature, pump_status, anomaly_flag, anomaly_score,
                   predicted_level
            FROM sensor_readings
            ORDER BY timestamp DESC, id DESC
            LIMIT 1
        """)

        latest = cur.fetchone()

        cur.execute("""
            SELECT COUNT(*) AS cnt
            FROM sensor_readings
            WHERE anomaly_flag = 1
              AND timestamp >= NOW() - INTERVAL 24 HOUR
        """)

        anomalies_24h = cur.fetchone()["cnt"]

        cur.execute("SELECT COUNT(*) AS cnt FROM sensor_readings")
        total = cur.fetchone()["cnt"]

        if latest and latest.get("timestamp"):
            latest["timestamp"] = latest["timestamp"].isoformat()
        if latest:
            label, rule_match = weak_label_for(latest)
            latest["weak_label"] = label
            latest["fault_rule_match"] = rule_match

        shadow_enabled = shadow_forecast_enabled()
        return jsonify({
            "latest": latest,
            "anomalies_24h": anomalies_24h,
            "total_readings": total,
            "ml_online": True,
            "forecast_method": "damped_persistence",
            "forecast_online": True,
            "shadow_ml_online": bool(lstm_predictor.is_loaded or lr_model),
            "shadow_forecast_enabled": shadow_enabled,
            "shadow_forecast_status": ("enabled_shadow_research"
                                       if shadow_enabled else "disabled"),
            "isolation_forest_status": isolation_forest_status(iso_model, scaler),
            "lstm_online": lstm_predictor.is_loaded,
            "lstm_role": "shadow_research_not_live",
            "db_connected": True,
            "temperature_enabled": True,
            "flow_rate_removed": True,
            "system_status": "warning" if anomalies_24h > 5 else "normal"
        })

    except Exception as e:
        return _server_error(e)

    finally:
        safe_close(cur, conn)



# Pump ON safeguards (2026-12-14, Uzair approved): ON is the dangerous
# direction, so it requires a fresh reading and a not-full tank. OFF is
# always allowed. Accepted commands auto-expire after 2 minutes so a
# command can never fire late when the ESP32 reconnects.
PUMP_ON_MAX_READING_AGE_SECONDS = 120
PUMP_ON_MAX_LEVEL_PCT = 85.0
PUMP_COMMAND_AUTO_EXPIRE_MINUTES = 2

# Pump command arbitration is serialised within the process. The
# deployment runs a single Gunicorn worker, so this lock prevents
# concurrent ON commands from both passing the pending-command check
# and prevents an acknowledgement from racing command expiry. A
# multi-instance deployment would additionally require transactional
# arbitration in the database.
_PUMP_COMMAND_LOCK = threading.Lock()


def _auto_expire_old_commands(cur):
    """Expire accepted commands older than the auto-expire window."""
    cur.execute("""
        UPDATE pump_commands
        SET status = 'expired'
        WHERE status = 'accepted'
          AND timestamp < NOW() - INTERVAL %s MINUTE
    """, (PUMP_COMMAND_AUTO_EXPIRE_MINUTES,))
    return cur.rowcount


def _cancel_pending_on_commands(cur):
    """OFF priority (2026-12-17): a manual OFF supersedes every still-
    pending accepted ON, so an earlier web/app ON can never fire after
    the OFF when the ESP32 next polls. Uses the existing 'expired'
    status vocabulary (no schema change; firmware must act only on
    status='accepted'), so web/app history rendering is unchanged."""
    cur.execute("""
        UPDATE pump_commands
        SET status = 'expired'
        WHERE status = 'accepted'
          AND command = 'ON'
    """)
    return cur.rowcount


def _pump_on_rejection(latest, pending_on_id=None):
    """Pure ON decision table. Returns (error, message, extra) or None
    when ON may be accepted. Order is deliberate: no/stale/full first
    (existing safeguards), then duplicate-ON arbitration -- if the
    ESP32 already reports pump_status=1 (e.g. local auto-fill below
    20%) a web/app ON is a duplicate, not an override; likewise a
    still-pending accepted ON must not stack. OFF never reaches here:
    OFF is always allowed. This is cloud-side arbitration only; it
    cannot stop ESP32 local auto logic re-starting the pump after a
    manual OFF -- that mode lock must live in firmware."""
    if latest is None:
        return ("pump_on_rejected_no_reading",
                "Pump ON rejected: no sensor reading available. "
                "OFF is always allowed.", {})
    age = latest.get("age_seconds")
    if age is None or age > PUMP_ON_MAX_READING_AGE_SECONDS:
        return ("pump_on_rejected_stale_reading",
                "Pump ON rejected: latest sensor reading is stale "
                f"({age}s old, limit "
                f"{PUMP_ON_MAX_READING_AGE_SECONDS}s). "
                "OFF is always allowed.",
                {"reading_age_seconds": age})
    level = latest.get("water_level")
    try:
        level_value = float(level)
    except (TypeError, ValueError):
        level_value = None
    if level_value is None or level_value >= PUMP_ON_MAX_LEVEL_PCT:
        return ("pump_on_rejected_tank_full",
                "Pump ON rejected: water level is "
                f"{level}% (limit {PUMP_ON_MAX_LEVEL_PCT:.0f}%). "
                "OFF is always allowed.",
                {"water_level": level})
    try:
        already_on = int(latest.get("pump_status") or 0) == 1
    except (TypeError, ValueError):
        already_on = False
    if already_on:
        return ("pump_on_rejected_already_on",
                "Pump ON rejected: pump is already ON (latest reading "
                "pump_status=1, e.g. ESP32 local auto-fill). "
                "OFF is always allowed.",
                {"water_level": level, "pump_status": 1})
    if pending_on_id is not None:
        return ("pump_on_rejected_pending_on",
                "Pump ON rejected: an ON command is already pending "
                f"(command_id {pending_on_id}). "
                "OFF is always allowed and cancels it.",
                {"pending_command_id": pending_on_id})
    return None


@app.route("/api/command", methods=["POST"])
def pump_command():
    conn = None
    cur = None
    lock_acquired = False

    try:
        if not verify_device_access(request):
            return jsonify({"error": "Unauthorized: Invalid or missing X-Device-Key / X-API-Key"}), 401

        if _body_is_non_object():
            return jsonify({"success": False,
                            "message": "JSON body must be an object"}), 400
        data = _json_object_body() or {}
        raw_command = data.get("command", "")
        command = raw_command.strip().upper() if isinstance(raw_command, str) else ""

        if command not in ("ON", "OFF"):
            return jsonify({
                "success": False,
                "message": "Command must be ON or OFF"
            }), 400

        # source column is VARCHAR(50); record who asked (web/app/api)
        # without letting an over-long value fail the insert.
        source = (str(data.get("source", "api")).strip() or "api")[:50]
        emergency = _parse_emergency(data.get("emergency"))
        _rtm = data.get("response_time_ms", 0)
        try:
            response_time_ms = 0 if isinstance(_rtm, bool) else int(float(_rtm or 0))
        except (TypeError, ValueError):
            response_time_ms = 0

        _PUMP_COMMAND_LOCK.acquire()
        lock_acquired = True
        conn = get_db()
        cur = conn.cursor(dictionary=True)

        # Auto-expire first: stale accepted commands must never run late.
        _auto_expire_old_commands(cur)
        conn.commit()

        cancelled_pending_on = 0
        if command == "OFF":
            # OFF priority: expire any pending ON first, under the
            # arbitration lock with the OFF insert below, so the
            # ESP32 can
            # never see an actionable ON newer than this OFF decision.
            # OFF itself is never rejected (no reading/stale/full/
            # already-off checks).
            cancelled_pending_on = _cancel_pending_on_commands(cur)
        else:  # ON
            cur.execute("""
                SELECT water_level, pump_status,
                       TIMESTAMPDIFF(SECOND, timestamp, NOW()) AS age_seconds
                FROM sensor_readings
                ORDER BY timestamp DESC, id DESC
                LIMIT 1
            """)
            latest = cur.fetchone()
            cur.execute("""
                SELECT id FROM pump_commands
                WHERE status = 'accepted' AND command = 'ON'
                ORDER BY timestamp DESC, id DESC
                LIMIT 1
            """)
            pending = cur.fetchone()
            rejection = _pump_on_rejection(
                latest, pending.get("id") if pending else None)
            if rejection is not None:
                error, message, extra = rejection
                return jsonify({
                    "success": False,
                    "error": error,
                    "message": message,
                    **extra,
                }), 409

        cur.execute("""
            INSERT INTO pump_commands
                (command, source, emergency, status, response_time_ms)
            VALUES (%s, %s, %s, %s, %s)
        """, (
            command,
            source,
            emergency,
            "accepted",
            response_time_ms
        ))

        command_id = cur.lastrowid
        conn.commit()

        # Response shape unchanged (success/message/command_id/
        # timestamp); cancelled_pending_on is an additive extra.
        # 'accepted' = stored for ESP32 poll, NOT relay-confirmed.
        return jsonify({
            "success": True,
            "message": f"Pump {command} command accepted",
            "command_id": command_id,
            "timestamp": datetime.utcnow().isoformat(),
            "cancelled_pending_on": cancelled_pending_on
        }), 201

    except Exception as e:
        logger.error(f"Pump command error: {e}")
        return _server_error(e)

    finally:
        safe_close(cur, conn)
        if lock_acquired:
            _PUMP_COMMAND_LOCK.release()


@app.route("/api/commands", methods=["GET"])
def pump_commands():
    conn = None
    cur = None

    try:
        # A-07 (2026-10-27): pump-command history is device-gated, like
        # ingest/command. ESP32 callers must send X-Device-Key.
        if not verify_device_access(request):
            return jsonify({"error": "Unauthorized: Invalid or missing X-Device-Key / X-API-Key"}), 401
        limit = _get_int_param("limit", 20)
        if limit is None:
            return jsonify({"error": "limit must be an integer"}), 400

        conn = get_db()
        cur = conn.cursor(dictionary=True)

        _auto_expire_old_commands(cur)
        conn.commit()

        cur.execute("""
            SELECT *
            FROM pump_commands
            ORDER BY timestamp DESC, id DESC
            LIMIT %s
        """, (limit,))

        rows = cur.fetchall()

        for row in rows:
            if row.get("timestamp"):
                row["timestamp"] = row["timestamp"].isoformat()
            if row.get("acked_at"):
                row["acked_at"] = row["acked_at"].isoformat()
            row["ack_mismatch"] = _ack_mismatch(row)
            row["ack_status"] = (
                "relay_mismatch" if row["ack_mismatch"]
                else "relay_confirmed" if row.get("status") == "acked"
                else "relay_not_confirmed")
            # ESP32 poll: act only on newest status='accepted' row,
            # remember its id, then POST /api/commands/<id>/ack.

        return jsonify(rows)

    except Exception as e:
        return _server_error(e)

    finally:
        safe_close(cur, conn)




def _ack_decision(row, executed):
    """Pure ACK decision table. Returns (http, error, message)."""
    if row is None:
        return (404, "command_not_found", "Command not found.")
    if executed not in (0, 1):
        return (400, "invalid_pump_status",
                "pump_status must be 0 or 1.")
    if row.get("status") == "acked":
        return (200, None, "Already acknowledged (idempotent).")
    if row.get("status") != "accepted":
        return (409, "command_not_ackable",
                f"Command status is {row.get('status')}; only a fresh "
                "accepted command can be acknowledged.")
    return (200, None, "Relay acknowledgement recorded.")


@app.route("/api/commands/<int:command_id>/ack", methods=["POST"])
@app.route("/api/commands/ack", methods=["POST"])
def ack_pump_command(command_id=None):
    """Relay ACK from ESP32 after it actuates the relay.

    Device-key gated. Body: {"command_id": 123, "pump_status": 0|1}
    (command_id in body only for /api/commands/ack). Idempotent:
    repeat ACK returns the stored acked_at unchanged. Only fresh
    status='accepted' commands ack; expired ones return 409 so a
    late ACK can never resurrect a stale command.
    """
    conn = None
    cur = None
    lock_acquired = False
    try:
        if not verify_device_access(request):
            return jsonify({"error": "Unauthorized: Invalid or missing X-Device-Key / X-API-Key"}), 401
        if _body_is_non_object():
            return jsonify({"success": False,
                            "error": "invalid_body",
                            "message": "JSON body must be an object."}), 400
        data = _json_object_body() or {}
        if command_id is None:
            if type(data.get("command_id")) is not int:
                return jsonify({"success": False,
                                "error": "command_id_required",
                                "message": "command_id must be an integer."}), 400
            command_id = data["command_id"]
        raw = data.get("pump_status", data.get("executed_pump_status"))
        # Exactly int 0/1: bool/float/str are rejected, never coerced
        # (int(1.9)==1 and int(True)==1 hid malformed firmware payloads).
        executed = raw if type(raw) is int and raw in (0, 1) else None
        _PUMP_COMMAND_LOCK.acquire()
        lock_acquired = True
        conn = get_db()
        cur = conn.cursor(dictionary=True)
        _auto_expire_old_commands(cur)
        conn.commit()
        cur.execute("SELECT * FROM pump_commands WHERE id = %s",
                    (command_id,))
        row = cur.fetchone()
        http, error, message = _ack_decision(row, executed)
        if error:
            return jsonify({"success": False, "error": error,
                            "message": message,
                            "command_id": command_id}), http
        if row.get("status") != "acked":
            cur.execute("""
                UPDATE pump_commands
                SET status = 'acked', acked_at = NOW(),
                    executed_pump_status = %s
                WHERE id = %s AND status = 'accepted'
            """, (executed, command_id))
            conn.commit()
            updated = cur.rowcount
            cur.execute("SELECT * FROM pump_commands WHERE id = %s",
                        (command_id,))
            row = cur.fetchone()
            if updated == 0:
                # The command changed state concurrently (expired or
                # acknowledged first). Re-decide from the stored row
                # instead of reporting a confirmation that this
                # request did not record.
                http, error, message = _ack_decision(row, executed)
                if error:
                    return jsonify({"success": False, "error": error,
                                    "message": message,
                                    "command_id": command_id}), http
        mismatch = _ack_mismatch(row)
        return jsonify({
            "success": True, "message": message,
            "command_id": command_id, "status": "acked",
            "ack_status": "relay_mismatch" if mismatch else "relay_confirmed",
            "ack_mismatch": mismatch,
            "executed_pump_status": row.get("executed_pump_status"),
            "acked_at": row["acked_at"].isoformat()
                if row.get("acked_at") else None,
        }), 200
    except Exception as e:
        logger.error(f"Pump ACK error: {e}")
        return _server_error(e)
    finally:
        safe_close(cur, conn)
        if lock_acquired:
            _PUMP_COMMAND_LOCK.release()


@app.route("/api/commands/expire-stale", methods=["POST"])
def expire_stale_commands():
    """Expire stale accepted pump commands so they can never run late.

    Device-key gated like POST /api/command. Body (optional):
    {"older_than_minutes": 10} -- only commands older than this expire.
    Safety cleanup 2026-12-14: old accepted rows must not fire when the
    ESP32 powers up after being offline.
    """
    conn = None
    cur = None
    try:
        if not verify_device_access(request):
            return jsonify({"error": "Unauthorized: Invalid or missing X-Device-Key / X-API-Key"}), 401
        if _body_is_non_object():
            return jsonify({"success": False, "message": "JSON body must be an object"}), 400
        data = _json_object_body() or {}
        _mins = data.get("older_than_minutes", 10)
        try:
            if isinstance(_mins, (bool, float)):
                raise ValueError("not an integer")
            minutes = int(_mins)
        except (TypeError, ValueError):
            return jsonify({"success": False, "message": "older_than_minutes must be an integer"}), 400
        if minutes < 1 or minutes > 10080:
            return jsonify({"success": False, "message": "older_than_minutes must be 1..10080"}), 400
        conn = get_db()
        cur = conn.cursor()
        cur.execute("""
            UPDATE pump_commands
            SET status = 'expired'
            WHERE status = 'accepted'
              AND timestamp < NOW() - INTERVAL %s MINUTE
        """, (minutes,))
        expired = cur.rowcount
        conn.commit()
        return jsonify({"success": True, "expired": expired,
                        "older_than_minutes": minutes})
    except Exception as e:
        return _server_error(e)
    finally:
        safe_close(cur, conn)


@app.route("/api/readings/<int:reading_id>", methods=["DELETE"])
def delete_zero_reading(reading_id):
    """Delete one all-zero test reading (empty ingest probe artifact).

    Device-key gated. Refuses to delete any row with real sensor values,
    so this can never remove genuine telemetry.
    """
    conn = None
    cur = None
    try:
        if not verify_device_access(request):
            return jsonify({"error": "Unauthorized: Invalid or missing X-Device-Key / X-API-Key"}), 401
        conn = get_db()
        cur = conn.cursor()
        cur.execute("""
            DELETE FROM sensor_readings
            WHERE id = %s
              AND water_level = 0 AND tds = 0
              AND turbidity = 0 AND temperature = 0
        """, (reading_id,))
        deleted = cur.rowcount
        conn.commit()
        if deleted == 0:
            return jsonify({"success": False,
                            "message": "No all-zero reading with that id"}), 404
        return jsonify({"success": True, "deleted": deleted, "id": reading_id})
    except Exception as e:
        return _server_error(e)
    finally:
        safe_close(cur, conn)


@app.route("/api/fcm-token", methods=["POST"])
@app.route("/api/notifications/register", methods=["POST"])
def register_fcm_token():
    conn = None
    cur = None

    try:
        # A-07 (2026-10-27): device-key gate enabled. Uzair confirmed
        # the Flutter app sends the key for fcm-token registration.
        if not verify_device_access(request):
            return jsonify({"error": "Unauthorized: Invalid or missing X-Device-Key / X-API-Key"}), 401
        if _body_is_non_object():
            return jsonify({"success": False,
                            "message": "JSON body must be an object"}), 400
        data = _json_object_body() or {}

        _raw_token = (data.get("token") or data.get("fcm_token")
                      or data.get("firebase_token")
                      or data.get("device_token") or "")
        token = _raw_token.strip() if isinstance(_raw_token, str) else ""

        if not token:
            return jsonify({
                "success": False,
                "message": "token is required"
            }), 400
        if len(token) > 512:
            return jsonify({
                "success": False,
                "message": "token too long"
            }), 400

        device_id = (str(data.get("device_id", "")).strip() or None)
        if device_id:
            device_id = device_id[:100]
        platform = (str(data.get("platform", "")).strip().lower() or None)
        if platform:
            platform = platform[:30]

        conn = get_db()
        cur = conn.cursor()

        cur.execute("""
            INSERT INTO fcm_tokens (token, device_id, platform, last_seen)
            VALUES (%s, %s, %s, CURRENT_TIMESTAMP)
            ON DUPLICATE KEY UPDATE
                device_id = VALUES(device_id),
                platform = VALUES(platform),
                last_seen = CURRENT_TIMESTAMP
        """, (token, device_id, platform))

        conn.commit()

        return jsonify({
            "success": True,
            "message": "FCM token registered"
        }), 201

    except Exception as e:
        logger.error(f"FCM token registration error: {e}")
        return _server_error(e)

    finally:
        safe_close(cur, conn)


# ── Main ──────────────────────────────────────────────────────
if __name__ == "__main__":
    port = int(os.environ.get("PORT", 5000))
    app.run(host="0.0.0.0", port=port, debug=False)