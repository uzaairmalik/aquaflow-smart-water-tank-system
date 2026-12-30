# AquaFlow Testing Summary

This summary reports what was actually tested and what remains
unproven. Results are stated as they were observed; nothing here
claims a test passed that was not run.

## Automated tests (19 December 2026)

| Suite | Result |
| --- | --- |
| Backend tests | 86 / 86 passed |
| Web dashboard tests | 22 / 22 passed |

These suites cover the backend API behaviour (including pump safety
limits: ON rejected at or above 85% level, on stale readings older
than 120 seconds, or with no reading; OFF always allowed; commands
auto-expiring after 2 minutes) and the web dashboard behaviour,
including relay acknowledgement status display.

## Demonstrated behaviour

- Sensor telemetry ingestion from the ESP32 into the backend and
  database, with live values shown on the web dashboard.
- Pump command dispatch from the dashboard through the backend to the
  device polling endpoint.
- The physical motor was observed switching on and off during earlier
  hardware testing. At that time no acknowledgement was being sent by
  the firmware, so every command record showed the relay as not
  confirmed.
- Water level forecasting endpoint (ONNX LSTM / LR fallback) and
  offline damped-persistence benchmark evaluation
  (evaluated offline; reported as RMSE and skill score).
- Anomaly flagging with Isolation Forest in the ML training pack
  (392 of 3,720 test rows flagged; this is an unsupervised flag count,
  not a detection accuracy — no labelled ground truth exists).

## Not yet demonstrated (pending)

- **Relay acknowledgement from hardware.** ACK support is implemented
  in the firmware (`sendCommandAck()` posting to
  `POST /api/commands/<id>/ack`), the backend (`ack_status`), and the
  web dashboard, and is covered by the automated suites above. The
  updated sketch still has to be flashed to the ESP32 and an OFF-first
  test run with a person at the hardware to show a real device ACK
  recorded end to end. Until then, pump confirmation is
  dispatch-only and must not be described as relay-confirmed. The
  mobile app (v2.0.3) reads the backend `ack_status` field and labels
  a pump change seen only in live readings separately; that labelling
  does not demonstrate a live hardware ACK.
- **FCM delivery.** Firebase Cloud Messaging dispatch is implemented
  in the backend; delivery of a notification to a physical device has
  not been demonstrated.
- **Calibrated real-sensor dataset.** Only a small amount of real
  sensor data was collected (a brief session on presentation day);
  it is enough for pipeline sanity checks, not for training or
  evaluation. ML training therefore used clearly labelled external
  and synthetic data, never presented as AquaFlow's own measurements.
- **Turbidity measurement.** The firmware currently returns a
  simulated dummy turbidity value (random 0.50–1.00 NTU); the
  turbidity sensor path is not calibrated or validated.
- **Threshold alignment.** Firmware local auto-OFF is 80%; backend,
  web, and thesis use 85%. The firmware value still needs aligning
  and retesting.

## Known open issues

- Read endpoints are unauthenticated and the device uses one shared
  key; enforcing authentication requires coordinated app changes.
- The firmware uses `client.setInsecure()`, so TLS certificate
  verification is not performed.
- The backend free tier sleeps when idle (cold starts, occasional
  429/503 responses); wake it 30–45 minutes before any demonstration
  and use a single browser tab.
- Alert sound in the web dashboard has not been confirmed audible in
  a live session.

## Overall verdict

Ready with risk: the core monitoring, dispatch, safety-limit, and
dashboard paths are tested and demonstrated; hardware ACK, FCM
delivery, turbidity sensing, and a calibrated real dataset remain
open and are reported as such.
