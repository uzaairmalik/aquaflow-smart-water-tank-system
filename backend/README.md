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
system overview and honest limitations.

## Setup

```bash
cd backend
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env   # then fill in your own values
python app.py          # or: gunicorn app:app
```

> `lstm_predictor.py` and pinned dependencies (including
> `onnxruntime`) are included. The binary model artifacts it loads
> from `models/` (ONNX LSTM, `lr_model_hw.pkl`, `iso_model_hw.pkl`,
> scalers) are added separately — see
> [`models/README.md`](models/README.md). Imports and pickle loading
> are guarded, so without the artifacts the backend still serves
> readings, commands and alerts, but ML is reported offline
> (`ml_online: false`) and `GET /api/predictions` returns HTTP 503.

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
| `PORT` | Listen port (default 5000 in the example) |

Never commit a filled-in `.env` or a service-account file.

## How ingestion works

1. The ESP32 posts a reading to `POST /api/sensor-data` (or
   `/api/ingest`) with the device key. Payloads are strictly validated
   (types, ranges, finite values, pump state) and rate-limited.
2. A deterministic **safety envelope** (level 20–85%, temperature
   ≤ 45 °C, TDS ≤ 450 ppm, turbidity < 5 NTU) owns the stored
   `anomaly_flag` and generates threshold alerts with cooldowns.
3. **Isolation Forest** scores the reading into `anomaly_score` in
   shadow/log-only mode when its artifact is present. It never owns
   the user-facing flag, and no detection accuracy is claimed for it
   (the domestic data has no ground-truth labels).
4. A forecast value is written with the reading using the forecasting
   chain below, when model artifacts are present.
5. Alerts are dispatched asynchronously via FCM to registered tokens,
   with invalid-token pruning. Dispatch is implemented; handset
   delivery has not been demonstrated.

## Forecasting as implemented

The code in `app.py` implements this chain, in order:

1. **ONNX LSTM** (`lstm_predictor.py`, sequence length 10) when the
   module and `models/` artifacts are present — including a 6-step
   (~54-second) pump-ON/OFF scenario rollout on
   `GET /api/predictions`.
2. **Linear Regression fallback** when only the scikit-learn artifacts
   are present.
3. **HTTP 503** when no artifacts are present (the state of a fresh
   clone of this snapshot).

There is no damped-persistence implementation in this backend. Damped
persistence (skill +0.584 at the next-step horizon) is the best
**offline benchmark** result on held-out domestic sessions, where
persistence beat both Linear Regression (skill −53.31) and the LSTM
(unstable across seeds). See [`../ml/README.md`](../ml/README.md) and
the ML summary in the [repository README](../README.md) before quoting
forecast quality. Legacy metrics stored with older artifacts are
labelled as legacy training-file scores, not current claims.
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
| `GET /api/readings/latest`, `GET /api/readings/history` | Readings | — |
| `DELETE /api/readings/<id>` | Delete a reading | Device key |
| `GET /api/dashboard` | Aggregated dashboard payload | — |
| `GET /api/alerts` | List alerts | — |
| `POST /api/alerts/<id>/read`, `POST /api/alerts/read-all`, `DELETE /api/alerts/<id>`, `POST /api/alerts/clear-read` | Alert mutations | Device key |
| `GET/POST /api/alerts/synthetic-dismissals` | Synthetic-alert dismissals | Device key (POST) |
| `GET /api/labels`, `GET /api/predictions` | ML labels / predictions | — |
| `POST /api/command`, `GET /api/commands` | Issue / list pump commands | Device key |
| `POST /api/commands/<id>/ack`, `POST /api/commands/ack` | Relay acknowledgement from the device | Device key |
| `POST /api/commands/expire-stale` | Expire stale commands | Device key |
| `POST /api/fcm-token`, `POST /api/notifications/register` | Register an FCM token | Device key |

**Security note:** read endpoints (latest/history/dashboard/
predictions/alerts/labels) are currently unauthenticated. That was
acceptable for a supervised project demo; add authentication and
per-device credentials before any wider deployment. The shared device
key is a demo-grade secret, not per-device identity.

Data model (created/migrated on startup): `sensor_readings`,
`alerts`, `dismissed_synthetic_alerts`, `pump_commands`, `fcm_tokens`.

## Deployment

Deployed during the project on **Render** (Flask + Gunicorn, health
check `/api/health`; free-tier cold starts are possible) with **TiDB
Cloud** as the database and **Firebase** for FCM dispatch. All
configuration is supplied through host environment variables. The
ESP32 node was offline at the final audit (last recorded reading
17 December 2026), so a deployed instance may serve last-known,
stale-labelled data until the node is reconnected.

## Testing

No backend test suite is included in this repository snapshot, so
backend test counts in project documents are not reproducible from
this repository alone; restoring a runnable suite is an open item in
[`../SUBMISSION_CHECKLIST.md`](../SUBMISSION_CHECKLIST.md). Note that
live-API checks against a deployed backend can toggle the pump — never
run pump-affecting checks unless a person is at the hardware, the tank
is checked, wiring is confirmed, and the first command is OFF.

## Honest status

- **Relay ACK:** endpoints and `ack_status` recording are implemented,
  but a real hardware acknowledgement has **not** been demonstrated
  end to end. Do not describe relay confirmation as demonstrated.
- **FCM:** dispatch only; handset delivery has not been demonstrated.
- **Forecasting:** implemented chain is ONNX LSTM → Linear Regression
  → 503, subject to the model-artifact gap above; offline domestic
  evidence favours persistence/damped persistence at short horizon.
- **Database:** production is TiDB Cloud. Aiven references describe
  the historical September 2026 training export, not the live
  database.
