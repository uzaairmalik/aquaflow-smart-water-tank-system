# Hardware

Owner: Usman Ali Khan (SP23-BCS-064). Firmware: `iot/AquaFlow-ESP32.ino`
(see `iot/README.md` for wiring table and flashing steps).

## Components

- ESP32 microcontroller running the AquaFlow sketch.
- Ultrasonic level sensor (HC-SR04 class) measuring distance to the
  water surface; level percentage is derived from tank depth and
  clamped to 0–100%.
- TDS probe (GPIO 34) with temperature compensation to a 25 °C
  baseline.
- Turbidity sensor (GPIO 35), read directly by the sketch with
  averaged ADC sampling and a calibrated voltage-to-NTU conversion.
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
- Local automatic control follows the system-wide 20–85% operating
  envelope, with a manual-OFF lock that suppresses automatic restart
  until the level rises above 20%. Invalid level readings trigger
  the fail-safe pump OFF behaviour.
- Hardware acknowledgement was demonstrated with the physical ESP32:
  the firmware, backend and dashboard record and display the device
  acknowledgement for executed pump commands. The motor was not
  dry-run during demonstration, as a safety precaution.
