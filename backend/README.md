# AquaFlow Backend API

Flask API for the AquaFlow household water-tank monitor. It receives ESP32
sensor readings, stores them in TiDB Cloud (MySQL-compatible; Aiven was the
historical database for an earlier export only), serves dashboard/prediction
data, dispatches pump commands, records relay acknowledgements, and
dispatches Firebase Cloud Messaging (FCM) alerts.

## Setup

```bash
cd backend
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env   # then fill in your own values
python app.py          # or: gunicorn app:app
```

Known gap in this snapshot: the `lstm_predictor` module and the model
files it loads from a `models/` directory (`lr_model_hw.pkl`,
`iso_model_hw.pkl`, `scaler_hw.pkl`) are not in this snapshot. Both the
import and the scikit-learn pickle loading are guarded, so the backend
starts and serves readings, commands, and alerts without them; ML
prediction endpoints report the models as offline (`ml_online: false`)
until the module and model files are supplied from the ML section of
the project.

## Environment variables

See `.env.example`. All secrets come from the environment; none are
hardcoded. Key variables: `DB_HOST`, `DB_PORT`, `DB_USER`, `DB_PASSWORD`,
`DB_NAME`, `DB_SSL_CA` / `DB_SSL_DISABLED` (TiDB connection),
`DEVICE_API_KEY` (shared key the ESP32 sends as `X-API-Key`),
`FIREBASE_SERVICE_ACCOUNT` or `FIREBASE_SERVICE_ACCOUNT_JSON` (FCM
dispatch), and `PORT`.

## Endpoints

| Route | Purpose |
|---|---|
| `GET /`, `GET /api/health`, `GET /health` | Status / health check |
| `POST /api/ingest`, `POST /api/sensor-data` | ESP32 reading ingest (API key) |
| `GET /api/readings/latest`, `GET /api/readings/history`, `GET /api/readings/<id>` | Readings |
| `GET /api/dashboard` | Aggregated dashboard payload |
| `GET /api/alerts`, `POST /api/alerts/<id>/read`, `POST /api/alerts/read-all`, `DELETE /api/alerts/<id>`, `POST /api/alerts/clear-read` | Alerts |
| `GET/POST /api/alerts/synthetic-dismissals` | Synthetic-alert dismissals |
| `GET /api/labels`, `GET /api/predictions` | ML labels / predictions |
| `POST /api/command`, `GET /api/commands` | Issue / list pump commands |
| `POST /api/commands/<id>/ack`, `POST /api/commands/ack` | Relay acknowledgement from the device |
| `POST /api/commands/expire-stale` | Expire stale commands |
| `POST /api/fcm-token`, `POST /api/notifications/register` | Register an FCM token |

## Honest status

- **Relay ACK:** the acknowledgement endpoints above are implemented and
  live, and command records carry `ack_status` fields. However, a real
  hardware acknowledgement has **not** been demonstrated: in live use,
  commands were dispatched and the motor switched, but no ACK ever arrived
  from the ESP32 firmware. Do not describe relay confirmation as
  demonstrated.
- **FCM:** the backend dispatches FCM messages only. Handset delivery has
  not been demonstrated.
- **Pump safety limits:** commands are constrained to the 20-85% tank-level
  band in the backend (ON is rejected at or above 85%, on stale readings
  older than 120 s, or with no reading; OFF is always allowed; commands
  auto-expire after 2 minutes).
- **Database:** production is TiDB Cloud. References to Aiven in comments
  or payloads describe the historical September 2026 training export, not
  the live database.
