# AquaFlow Backend API

Flask REST API for the AquaFlow household water-tank monitor. It
receives ESP32 sensor readings, stores them in TiDB Cloud
(MySQL-compatible; Aiven was the historical database for an earlier
export only), applies envelope alerting and anomaly scoring, serves
dashboard/prediction data, arbitrates pump commands with safety
guards, records relay acknowledgements, and dispatches Firebase Cloud
Messaging (FCM) alerts.

Part of the AquaFlow Final Year Project (COMSATS University Islamabad,
Abbottabad Campus). Backend, web, ML and deployment: Uzair Malik
(SP23-BCS-065). See the [repository README](../README.md) for the
system overview and demonstrated capabilities.

## Setup

```bash
cd backend
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env   # then fill in your own values
python app.py          # or: gunicorn app:app
```

> The live forecast is damped persistence (k = 0.70) implemented in
> `app.py`; it needs no model files. `lstm_predictor.py` and the
> binary artifacts under `models/` are optional shadow/research
> components only — see [`models/README.md`](models/README.md).
> Without them, shadow fields are absent/null with explicit status
> and predictions still return 200.

## Environment variables

See [`.env.example`](.env.example). All secrets come from the
environment; none are hardcoded, and device-key checks fail closed if
the key is unset.

| Variable | Purpose |
| --- | --- |
| `DB_HOST`, `DB_PORT`, `DB_USER`, `DB_PASSWORD`, `DB_NAME` | TiDB Cloud (MySQL-compatible) connection |
| `DB_SSL_CA` / `DB_SSL_DISABLED` | Database TLS configuration |
| `DB_POOL_SIZE`, `DB_CONNECTION_TIMEOUT` | Connection pool tuning |
| `DEVICE_API_KEY` | Shared key sent by the ESP32, web dashboard and app as `X-Device-Key` / `X-API-Key` |
| `FIREBASE_SERVICE_ACCOUNT` or `FIREBASE_SERVICE_ACCOUNT_JSON` | Firebase service account for FCM dispatch (file path or JSON; supply outside Git) |
| `AQUAFLOW_SHADOW_FORECAST` | Optional shadow/research LSTM and Linear Regression forecasts; default off |
| `AQUAFLOW_REQUIRE_READ_AUTH` | Require the device key for read endpoints as well as mutations; default off for the supervised demonstration |
| `AQUAFLOW_CORS_ORIGINS` | Comma-separated browser origins allowed by CORS; empty uses the restricted default list |
| `PORT` | Listen port (default 5000 in the example) |

Never commit a filled-in `.env` or a service-account file.

## How ingestion works

1. The ESP32 posts a reading to `POST /api/sensor-data` (or
   `/api/ingest`) with the device key. Every sensor field is
   required; payloads are strictly validated (types, ranges, finite
   values, pump state) and rate-limited. The reporting `device_id`
   is stored with the reading.
2. A deterministic **safety envelope** (level 20–85%, temperature
   ≤ 45 °C, TDS ≤ 450 ppm, turbidity < 5 NTU) owns the stored
   `anomaly_flag` and generates threshold alerts with cooldowns.
3. **Isolation Forest** scores the reading into `anomaly_score` in
   shadow/log-only mode when its artifact is present. It never owns
   the user-facing flag, and no detection accuracy is claimed for it
   (the domestic data has no ground-truth labels).
4. A damped-persistence next-step forecast is written with the
   reading (see below); shadow models never overwrite it.
5. Alerts are stored before asynchronous FCM dispatch to registered
   tokens, with invalid-token pruning. Dispatch reports success only
   when at least one token accepts the message at the FCM service;
   delivery of notifications to a physical handset was demonstrated.

## Forecasting as implemented

Live forecast: **damped persistence**, k = 0.70, one next step
(~9 s): `level + 0.70 × (level − previous level)` within the same
session (gap ≤ 60 s), otherwise plain persistence; clamped 0–100.
No model files are required. Stale readings (>120 s) return
`forecast_is_live: false`. Depletion fields are `null` with an
explicit unavailable status.

ONNX LSTM / Linear Regression, when artifacts are present, are
computed only as `shadow_forecast` with `is_live_forecast: false`.
Isolation Forest is shadow/log-only; missing artifact →
`anomaly_score: null` plus `anomaly_score_status`, never silent 0.
Offline evidence: damped persistence skill +0.584 (RMSE 0.217) on
held-out domestic sessions; LR −53.31, LSTM unstable. See
[`../ml/README.md`](../ml/README.md).
Heuristic risk/confidence values in prediction payloads are explicitly
not probabilities, and stale forecasts are flagged as stale.

## Pump safety and relay acknowledgement

- Pump **ON** is rejected at or above 85% level, on readings stale by
  more than 120 seconds, when no reading exists, or when another ON
  command is already pending (HTTP 409 with a reason).
- **OFF is always allowed** and cancels a pending ON.
- Accepted commands auto-expire after 2 minutes; expired commands
  cannot be acknowledged (HTTP 409).
- The device acknowledges via `POST /api/commands/<id>/ack`; ACK
  handling is idempotent and records `ack_status` as
  `relay_confirmed`, `relay_mismatch` or `relay_not_confirmed`, with
  `acked_at` and `executed_pump_status`.
- Machine learning never controls the pump; only these rules do.

## Endpoints

| Route | Purpose | Auth |
| --- | --- | --- |
| `GET /`, `GET /api/health`, `GET /health` | Status / health check | — |
| `POST /api/ingest`, `POST /api/sensor-data` | ESP32 reading ingest | Device key |
| `GET /api/readings/latest`, `GET /api/readings/history` | Readings | See security note |
| `DELETE /api/readings/<id>` | Delete a reading | Device key |
| `GET /api/dashboard` | Aggregated dashboard payload | See security note |
| `GET /api/alerts` | List alerts | See security note |
| `POST /api/alerts/<id>/read`, `POST /api/alerts/read-all`, `DELETE /api/alerts/<id>`, `POST /api/alerts/clear-read` | Alert mutations | Device key |
| `GET/POST /api/alerts/synthetic-dismissals` | Synthetic-alert dismissals | Device key for POST; see security note for GET |
| `GET /api/labels`, `GET /api/predictions` | ML labels / predictions | See security note |
| `POST /api/command`, `GET /api/commands` | Issue / list pump commands | Device key |
| `POST /api/commands/<id>/ack`, `POST /api/commands/ack` | Relay acknowledgement from the device | Device key |
| `POST /api/commands/expire-stale` | Expire stale commands | Device key |
| `POST /api/fcm-token`, `POST /api/notifications/register` | Register an FCM token | Device key |

**Security note:** mutation endpoints require the shared device key
and fail closed when it is unset. Browser access is restricted to
the deployed dashboard origin and local development origins
(`AQUAFLOW_CORS_ORIGINS` overrides the list). Read endpoints remain
open by default for the supervised demonstration; set
`AQUAFLOW_REQUIRE_READ_AUTH=true` to require the device key for
reads as well, after confirming that the web proxy and mobile app
both send it. The shared device key is a demonstration-grade
secret, not per-device identity; per-device credentials are
required before any wider deployment.

Data model (created/migrated on startup): `sensor_readings`,
`alerts`, `dismissed_synthetic_alerts`, `pump_commands`, `fcm_tokens`.

## Deployment

Deployed during the project on **Render** (Flask + Gunicorn, health
check `/api/health`; free-tier cold starts are possible) with **TiDB
Cloud** as the database and **Firebase** for FCM dispatch. All
configuration is supplied through host environment variables. The
ESP32 node was operated online during the project and is currently
switched off; the API serves the recorded deployment data with clear
live/stale labelling.

## Testing

Unit tests in `tests/` cover the live forecast, shadow gating,
ingest validation, alert cooldowns, CORS and read-auth
configuration, and the heuristic quality score. They require no
database:

```bash
python -m unittest discover -s tests -v
```

Note that live-API checks against a deployed backend can toggle the
pump — never run pump-affecting checks unless a person is at the
hardware, the tank is checked, wiring is confirmed, and the first
command is OFF.

## Honest status

- **Relay ACK:** endpoints and `ack_status` recording are implemented,
  but a real hardware acknowledgement has **not** been demonstrated
  end to end. Do not describe relay confirmation as demonstrated.
- **FCM:** dispatch only; delivery of notifications to a physical handset was demonstrated.
- **Forecasting:** live damped persistence (k = 0.70, next-step);
  LSTM/LR shadow/research only; unit tests in `tests/`.
- **Database:** production is TiDB Cloud. Aiven references describe
  the historical September 2026 training export, not the live
  database.
