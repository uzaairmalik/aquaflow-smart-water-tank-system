# AquaFlow Setup Guide

This guide covers running each part of AquaFlow from this repository.
Use your own credentials everywhere; never commit real secrets. Every
component reads its configuration from environment variables or local
placeholders only.

## 1. Backend (Flask API)

```bash
cd backend
python -m venv .venv
# activate the virtual environment, then:
pip install -r requirements.txt
cp .env.example .env   # then fill in YOUR OWN values in .env
python app.py
```

Configuration variables (placeholders in `.env.example`):

| Variable | Purpose |
| --- | --- |
| `DB_HOST`, `DB_PORT`, `DB_USER`, `DB_PASSWORD`, `DB_NAME` | Your MySQL/TiDB database connection |
| `DB_SSL_CA` | Path to the CA certificate, if your provider requires TLS |
| `DEVICE_API_KEY` | Shared key the ESP32 firmware sends as `X-Device-Key` |
| `FIREBASE_SERVICE_ACCOUNT_JSON` | Firebase service-account JSON (single line), for FCM dispatch |
| `PORT` | Port to listen on (default 5000) |

The production deployment runs on Render with TiDB Cloud
(MySQL-compatible) as the database; environment variables are set in
the Render dashboard, never in code. The free tier sleeps when idle,
so the first request after a pause can be slow.

Verify the backend is up:

```bash
curl http://localhost:5000/api/health
```

## 2. Web dashboard

Serve or open the web dashboard from the `web` folder and point it at
your backend base URL. The dashboard reads `/api/dashboard`,
`/api/readings/history`, `/api/alerts`, and `/api/predictions`, and
sends pump actions to `POST /api/command`. Before a demonstration,
wake the backend 30–45 minutes ahead and keep a single browser tab
open.

## 3. Mobile app (Flutter)

```bash
cd mobile
flutter pub get
flutter run \
  --dart-define=AQUAFLOW_API_BASE_URL=https://your-backend.example.com/api \
  --dart-define=AQUAFLOW_API_KEY=<your-api-key>
```

Supply your backend base URL and API key at build time as shown
above (see `mobile/README.md`); no credentials are committed. The app
registers its Firebase Cloud Messaging token with
`POST /api/fcm-token`. In v2.0.3, pump confirmation is shown as
confirmed only when the backend reports a relay acknowledgement
(`ack_status`); a pump change seen only in live readings is labelled
separately and is not a relay acknowledgement.

## 4. Firmware (ESP32)

1. Install the Arduino IDE with the ESP32 board core and the
   ArduinoJson, OneWire, and DallasTemperature libraries.
2. Open `iot/AquaFlow-ESP32.ino`.
3. In your local copy only, replace the three `REPLACE_ME`
   placeholders (`WIFI_SSID`, `WIFI_PASSWORD`, `DEVICE_KEY`); the
   device key must match the backend `DEVICE_API_KEY`. Never commit
   real values.
4. Check `SENSOR_URL` and `COMMAND_URL` point at your backend.
5. Wire the hardware as listed in
   [../iot/README.md](../iot/README.md)
   (relay on GPIO 32, active-LOW) and re-measure the tank calibration
   constants for your tank.
6. Upload the sketch and watch the serial monitor at 115200 baud.

### Safety for the first pump test

- A person must be present at the hardware.
- Visually check the tank and confirm the relay wiring.
- Send OFF as the first command. Never test with ON first; only
  switch ON when the pump can be stopped by hand immediately.
- Confirm the backend records the device acknowledgement
  (`ack_status`) for the command before describing pump confirmation
  as relay-confirmed. This end-to-end ACK test is still pending for
  the project hardware (see [testing-summary.md](testing-summary.md)).

## 5. Machine learning

The ML training pack (notebooks and scripts) is in the `ml` folder.
Run the notebooks top to bottom (Run All) in Google Colab or a local
Jupyter environment. The backend serves ONNX LSTM forecasts with a
Linear Regression fallback when model artifacts are present (see
`backend/models/README.md`); damped persistence is an offline
benchmark result, not live code. External and synthetic datasets in the pack are labelled as
such and are not AquaFlow measurements. Never send simulated data to
the live backend: it could switch a real pump on.

## Troubleshooting

- **Slow first request / 503:** the backend free tier was asleep;
  wait for the cold start and retry once. Avoid rapid repeated
  polling, which can trigger rate limiting (429).
- **Commands not executing:** check the device key matches, the
  command is younger than 120 seconds, and the latest reading is
  fresh (ON is rejected on stale readings and at or above 85%).
- **No ACK recorded:** confirm the flashed sketch is the current
  `AquaFlow-ESP32.ino` with `sendCommandAck()`, and watch the serial
  monitor for the ACK HTTP status.
