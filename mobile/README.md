# Mobile Application

The AquaFlow Flutter mobile application (version 2.0.3, build 15)
is developed by **Syed Faraz Ahmad Shah (SP23-BCS-062)**. It
provides live tank level and water-quality readings, pump control,
alerts, history, quality and prediction screens, and FCM push
notifications.

## Source layout

- `lib/` — Dart source: screens, widgets, providers, services,
  models, and configuration.
- `android/` and `ios/` — platform projects.
- `assets/` — application icon and logo.
- `firebase/` — Firestore security rules.
- `test/` — unit and widget tests.
- `pubspec.yaml` — dependencies and application metadata.

## Configuration

No credentials are committed in this source. Supply the backend
address, API key, and administrator email at build time:

```bash
flutter run \
  --dart-define=AQUAFLOW_API_BASE_URL=https://your-backend.example.com/api \
  --dart-define=AQUAFLOW_API_KEY=YOUR_API_KEY \
  --dart-define=AQUAFLOW_ADMIN_EMAIL=admin@example.com
```

For Firebase, place your own `google-services.json` in
`android/app/` locally. That file is intentionally not committed
to this repository.

## Build

```bash
flutter pub get
flutter build apk --release \
  --dart-define=AQUAFLOW_API_BASE_URL=https://your-backend.example.com/api \
  --dart-define=AQUAFLOW_API_KEY=YOUR_API_KEY
```

The release APKs (v2.0.3, 64-bit and 32-bit) are provided in
[`../executables/`](../executables/) together with their SHA-256
checksums in `../executables/SHA256SUMS.txt`.

## Operating envelope and forecasting

The application applies the system-wide operating envelope:
tank level 20–85%, TDS alert threshold 450 ppm and turbidity alert
threshold 5 NTU, consistent with the backend, web dashboard and
firmware. The live level forecast served by the backend (Flask API
on Render, with TiDB Cloud storage and Firebase services) is
damped persistence (k = 0.70, next step); LSTM, Linear Regression
and Isolation Forest operate in shadow/research mode only.

## Relay acknowledgement

Pump confirmation is shown as confirmed only when the backend
reports a relay acknowledgement (`ack_status`, `acked_at`, and
`executed_pump_status` from the ESP32). A pump change seen only in
live readings is labelled separately as seen in live readings, not
as a relay acknowledgement.
