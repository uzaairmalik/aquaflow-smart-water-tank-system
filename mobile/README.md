# Mobile Application

The AquaFlow Flutter mobile application is developed and maintained
by Syed Faraz Ahmad Shah (SP23-BCS-062) in its own repository. It
provides live tank level and water-quality readings, pump control,
alerts and history, and FCM push notifications.

The application source is not duplicated in this repository. For the
portal submission, the release executable (APK) is attached to the
GitHub Release **v1.0.0** of this repository together with its
SHA-256 checksum.

Notes for an accurate reading of the application:

- Pump confirmation in the application is based on telemetry: the
  ESP32 reports the new pump state in its next reading. That is
  state evidence, not a command acknowledgement. The backend
  exposes `ack_status`, `acked_at`, and `executed_pump_status`
  fields for true relay acknowledgement display.
- No credentials may be hardcoded in the application; backend URL
  and keys are supplied at build time (for example with
  `--dart-define`).
