# AquaFlow Architecture

AquaFlow is a smart water tank monitoring and pump control system built
as a Final Year Project at COMSATS University Islamabad, Abbottabad
Campus. It measures tank water level and water quality, shows them on a
web dashboard and a Flutter mobile app, raises alerts, forecasts the
water level, and lets the user switch the pump on or off remotely with
safety limits.

## Tiers

The system follows a four-tier design (see
[diagrams/architecture.png](diagrams/architecture.png)):

1. **Sensing tier — ESP32 node.** An ESP32 reads an ultrasonic level
   sensor, a TDS sensor, and a DS18B20 temperature sensor, drives the
   pump through an active-LOW relay on GPIO 32, and talks to the
   backend over HTTPS. It posts telemetry every 15 seconds, polls for
   pump commands every 15 seconds, and reports a relay acknowledgement
   after executing a command. See
   [../iot/README.md](../iot/README.md).
2. **Backend tier — Flask API.** A Python Flask service receives sensor
   readings, stores them, applies pump safety rules, manages alerts,
   serves history and predictions, and dispatches Firebase Cloud
   Messaging (FCM) notifications. It is deployed on Render; the free
   tier sleeps when idle, so the first request after a pause can be
   slow (cold start).
3. **Data tier — TiDB Cloud.** Readings, predictions, alerts, and pump
   commands are stored in TiDB Cloud, a MySQL-compatible database.
   (An earlier Aiven MySQL instance is historical only; production is
   TiDB Cloud with the same schema.)
4. **Presentation tier — web dashboard and Flutter app.** The web
   dashboard and the Flutter mobile app show live level and water
   quality, history charts, alerts, the level forecast, and pump
   controls with command status, including relay acknowledgement
   status when the device reports it.

## Data flow

1. The ESP32 posts telemetry to `POST /api/sensor-data`
   (device-key authenticated).
2. The backend stores the reading, evaluates alert conditions, and
   updates the forecast.
3. The web dashboard and app read `GET /api/dashboard`,
   `GET /api/readings/latest`, and `GET /api/readings/history`.
4. A pump action in a client posts to `POST /api/command`. The backend
   applies the safety rules below and stores the command as dispatched.
5. The ESP32 polls `GET /api/commands`, executes the newest accepted,
   unexpired command, and posts the result to
   `POST /api/commands/<id>/ack` with `{"pump_status": 1}` or
   `{"pump_status": 0}`. The backend records this as `ack_status`.
6. Alert conditions trigger FCM notification dispatch to registered
   app tokens (`POST /api/fcm-token`).

## Pump safety rules (backend)

- Pump limits are 20–85% water level.
- An ON command is rejected at or above 85% level, when the latest
  reading is stale (older than 120 seconds), or when there is no
  reading at all.
- An OFF command is always allowed.
- Commands auto-expire after 2 minutes; the firmware also ignores
  commands older than 120 seconds and never replays an executed
  command after a reboot.

## Forecasting

The backend forecast endpoint serves an ONNX LSTM model with a
Linear Regression fallback (HTTP 503 when model artifacts are
absent). Offline evaluation found a retrained two-layer LSTM
unstable on this dataset and damped persistence the strongest
short-horizon benchmark; that benchmark is not implemented in the
backend and is reported as an offline result only. Forecasts are
advisory; pump control uses threshold/safety rules, never ML.
Forecast quality is reported as RMSE and skill score, never as an
"accuracy percentage". See the ML section of the repository for the
training pack and honest results.

## Honest status notes

- Relay ACK support is implemented in firmware, backend, and web, but
  a hardware ACK has not yet been demonstrated end to end; until then
  pump confirmation is dispatch-only.
- FCM is implemented as notification dispatch from the backend;
  end-to-end delivery to a device has not been demonstrated.
- Turbidity in the current firmware is a simulated dummy value, not a
  sensor measurement.
- The firmware's local auto-OFF threshold is 80%, while the backend,
  web dashboard, and thesis use 85%; alignment is still pending.

## Diagrams

All design diagrams are indexed in
[diagrams/README.md](diagrams/README.md): architecture, use case,
package, deployment, activity, class, sequence, entity-relationship,
and circuit diagrams.
