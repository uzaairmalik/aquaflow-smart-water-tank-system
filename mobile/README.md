# Mobile Application

The AquaFlow Flutter mobile application is developed by
**Syed Faraz Ahmad Shah (SP23-BCS-062)**. It provides live tank
level and water-quality readings, pump control, alerts, history,
quality and prediction screens, and FCM push notifications.

## Source layout

- `lib/` — Dart source: screens, widgets, providers, services,
  models, and configuration.
- `android/` and `ios/` — platform projects.
- `test/` — widget tests.
- `pubspec.yaml` — dependencies and application metadata.

## Configuration

No credentials are hardcoded in this source. The backend address
and API key are supplied at build time:

```bash
flutter run \
  --dart-define=AQUAFLOW_API_BASE_URL=https://your-backend.example.com/api/web \
  --dart-define=AQUAFLOW_API_KEY=your-key-here
```

For Firebase Cloud Messaging, place your own `google-services.json`
in `android/app/` locally. That file is intentionally not committed
to this repository.

## Build

```bash
flutter pub get
flutter build apk --release \
  --dart-define=AQUAFLOW_API_BASE_URL=https://your-backend.example.com/api/web \
  --dart-define=AQUAFLOW_API_KEY=your-key-here
```

The signed release APK is distributed through the GitHub Release
**v1.0.0** of this repository together with its SHA-256 checksum.

## Accuracy note

Pump confirmation in the application is based on telemetry: the
ESP32 reports the new pump state in its next reading. That is state
evidence, not a command acknowledgement. The backend exposes
`ack_status`, `acked_at`, and `executed_pump_status` fields for
true relay acknowledgement display.
