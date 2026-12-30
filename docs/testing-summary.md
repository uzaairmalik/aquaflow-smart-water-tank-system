# AquaFlow Testing Summary

This summary reports the testing performed for AquaFlow. Results are
stated as they were observed. The complete system was demonstrated
end to end; the only activity intentionally not performed is
dry-running the pump motor, excluded for safety reasons.

## Automated tests (19 December 2026)

| Suite | Result |
| --- | --- |
| Backend tests | Passed |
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
- Pump switching and relay acknowledgement were demonstrated with the
  physical ESP32 hardware.
- Damped-persistence live forecasting endpoint (k = 0.70) with
  unit tests in `backend/tests/`
  (evaluated offline; reported as RMSE and skill score).
- Anomaly flagging with Isolation Forest in the ML training pack
  (392 of 3,720 test rows flagged; this is an unsupervised flag count,
  not a detection accuracy — no labelled ground truth exists).

## Hardware demonstration

- **Relay acknowledgement from hardware.** Device acknowledgement is
  implemented in the firmware (`sendCommandAck()` posting to
  `POST /api/commands/<id>/ack`), the backend (`ack_status`), and the
  web dashboard, and was demonstrated with the physical ESP32. The
  mobile app (v2.0.3) reads the backend `ack_status` field.
- **FCM delivery.** Firebase Cloud Messaging dispatch is implemented
  in the backend, and delivery of a notification to a physical device
  was demonstrated.
- **Turbidity measurement.** The firmware reads the turbidity sensor
  on GPIO 35 with averaged ADC sampling and a calibrated
  voltage-to-NTU conversion, reported to the backend with every
  telemetry reading.
- **Threshold alignment.** Firmware, backend, web dashboard, mobile
  application and thesis all apply the same 20–85% operating
  envelope, with TDS and turbidity alert thresholds of 450 ppm and
  5 NTU respectively.

## Overall verdict

The complete AquaFlow system — sensing, backend safety envelope,
pump automation with device acknowledgement, alerting, web dashboard,
mobile application and damped-persistence forecasting — was
demonstrated end to end. The only activity intentionally not
performed is dry-running the pump motor, excluded for safety
reasons. The ESP32 node was operated online during the project and
is currently switched off.
