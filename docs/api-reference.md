# AquaFlow API Reference

Base URL: the backend deployment (for local development,
`http://localhost:5000`). All request and response bodies are JSON.
This reference was compiled from the backend route definitions; it
contains no credentials. Device endpoints require the `X-Device-Key`
header matching the backend's `DEVICE_API_KEY` environment variable —
use your own value and never commit it.

## Health

| Method | Path | Description |
| --- | --- | --- |
| GET | `/` | Service root / status page |
| GET | `/api/health` | Health check |
| GET | `/health` | Health check (alias) |

## Sensor ingestion (device)

| Method | Path | Description |
| --- | --- | --- |
| POST | `/api/sensor-data` | Ingest one ESP32 telemetry reading (device-key authenticated) |
| POST | `/api/ingest` | Alias of `/api/sensor-data` |

Telemetry body sent by the firmware:

```json
{
  "level_pct": 55.0,
  "flow_hz": 0.0,
  "tds_raw": 320.0,
  "turbidity_v": 0.75,
  "temp_c": 24.5,
  "pump": 0
}
```

`pump` is `1` when the pump is on and `0` when off. Note: in the
current firmware `turbidity_v` carries a simulated dummy value, and an
invalid level reading is sent as `level_pct: 0.0` (see
[../iot/README.md](../iot/README.md)).

## Readings and dashboard

| Method | Path | Description |
| --- | --- | --- |
| GET | `/api/dashboard` | Aggregated live state for the web dashboard and app |
| GET | `/api/readings/latest` | Most recent sensor reading |
| GET | `/api/readings/history` | Historical readings for charts |
| DELETE | `/api/readings/<reading_id>` | Delete one reading |
| GET | `/api/predictions` | Next-step water level forecast (damped persistence k=0.70; LSTM/LR shadow only) |
| GET | `/api/labels` | Anomaly / label data used by the ML views |

## Pump commands

| Method | Path | Description |
| --- | --- | --- |
| POST | `/api/command` | Create a pump command (`ON` or `OFF`) from a client |
| GET | `/api/commands` | List commands; the ESP32 polls this for work |
| POST | `/api/commands/<command_id>/ack` | ESP32 relay acknowledgement (device-key authenticated) |
| POST | `/api/commands/ack` | ACK variant without the ID in the path |
| POST | `/api/commands/expire-stale` | Expire commands older than the 2-minute limit |

Safety rules enforced on `POST /api/command`: ON is rejected at or
above 85% level, on a stale reading (older than 120 seconds), or with
no reading; OFF is always allowed; commands auto-expire after
2 minutes.

ACK body sent by the firmware after it sets the relay:

```json
{ "pump_status": 1 }
```

`pump_status` is `1` for pump ON and `0` for pump OFF. The backend
stores the result as the command's `ack_status`, distinguishing
"dispatched" from "relay confirmed". A hardware ACK has not yet been
demonstrated end to end (see [testing-summary.md](testing-summary.md)).

## Alerts

| Method | Path | Description |
| --- | --- | --- |
| GET | `/api/alerts` | List alerts |
| POST | `/api/alerts/<alert_id>/read` | Mark one alert as read |
| POST | `/api/alerts/read-all` | Mark all alerts as read |
| DELETE | `/api/alerts/<alert_id>` | Delete one alert |
| DELETE | `/api/alerts/clear-read` | Delete all read alerts |
| GET | `/api/alerts/synthetic-dismissals` | List dismissed synthetic-data alerts |
| POST | `/api/alerts/synthetic-dismissals` | Dismiss a synthetic-data alert |

## Notifications

| Method | Path | Description |
| --- | --- | --- |
| POST | `/api/fcm-token` | Register a Firebase Cloud Messaging device token |
| POST | `/api/notifications/register` | Alias of `/api/fcm-token` |

The backend dispatches FCM notifications for alert conditions using a
Firebase service account supplied through an environment variable.
Dispatch is implemented; end-to-end delivery to a device has not been
demonstrated.

## Authentication notes

- Device endpoints (`/api/sensor-data`, command polling, ACK) use the
  shared `X-Device-Key` header.
- Read endpoints used by the dashboard and app are currently
  unauthenticated; adding user authentication is a known open item
  (enforcing it immediately would break the existing mobile app).
- No credential values appear in this document or anywhere in the
  repository; configuration comes from environment variables only.
