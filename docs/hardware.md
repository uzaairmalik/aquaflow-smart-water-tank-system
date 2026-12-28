# Hardware

Owner: Usman Ali Khan (SP23-BCS-064). Firmware: `USMAN/AquaFlow-ESP32.ino`
(see `USMAN/README.md` for wiring table and flashing steps).

## Components

- ESP32 microcontroller running the AquaFlow sketch.
- Ultrasonic level sensor (HC-SR04 class) measuring distance to the
  water surface; level percentage is derived from tank depth and
  clamped to 0–100%.
- TDS probe (GPIO 34) with temperature compensation to a 25 °C
  baseline.
- Turbidity sensor (GPIO 35). Known limitation: the current sketch
  sends a dummy random turbidity value instead of reading the
  sensor; this is documented, not hidden.
- DS18B20 temperature sensor (GPIO 4).
- Relay module on GPIO 32, active-LOW, OFF at startup, switching
  the pump. Status LEDs and buzzer for local indication.

## Control and safety behaviour

- The sketch polls the backend every 15 seconds and acts only on
  the latest accepted command; executed command IDs are stored so a
  command never runs twice, including across reboots.
- After switching the relay it reports acknowledgement:
  `POST /api/commands/<command_id>/ack` with
  `{"pump_status": 1}` or `{"pump_status": 0}`, device-key header,
  up to 3 attempts.
- Backend safety limits: ON rejected at or above 85% level, on
  stale readings (older than 120 s), or with no reading; OFF always
  allowed; commands auto-expire after 2 minutes.
- Known limitations: local automatic OFF in the sketch is at 80%
  (backend/web limit is 85%); no manual-OFF mode lock yet, so local
  auto-control can restart the pump at low level; an invalid level
  reading is sent as 0.0%; TLS certificate verification is disabled
  (`setInsecure()`) in the sketch.
- Hardware acknowledgement status: implemented in firmware and
  backend, **not yet demonstrated** in a live OFF-first test with a
  person present at the hardware. That test is the remaining step.
