# AquaFlow Firmware (ESP32)

ESP32 sketch for the AquaFlow smart water tank monitoring and pump
control system (COMSATS University Islamabad, Abbottabad Campus, Final
Year Project). Hardware and firmware owner: Usman Ali Khan.

`AquaFlow-ESP32.ino` reads the tank sensors, posts telemetry to the
backend every 15 seconds, polls for dashboard pump commands every
15 seconds, drives the pump relay, and reports a relay acknowledgement
(ACK) back to the backend after executing a command. All credentials in
the published copy are `REPLACE_ME` placeholders.

## Wiring

| Component | ESP32 pin | Notes |
| --- | --- | --- |
| Pump relay | GPIO 32 | Active-LOW: `LOW` = pump ON, `HIGH` = pump OFF |
| Ultrasonic sensor (water level) | Trig GPIO 5, Echo GPIO 18 | Distance converted to level % using tank calibration constants |
| TDS sensor | GPIO 34 (ADC) | Analog input, temperature-compensated |
| Turbidity sensor | GPIO 35 (ADC) | Pin reserved; see Known limitations |
| DS18B20 temperature sensor | GPIO 4 (OneWire) | Water temperature |
| Green LED | GPIO 25 | Water quality indicator |
| Red LED | GPIO 26 | Water quality indicator |
| Buzzer | GPIO 27 | Alert indicator |

Tank calibration constants (`EMPTY_DISTANCE`, `FULL_DISTANCE`) are set
for the demonstration tank and must be re-measured for any other tank.

## Setup

1. Install the Arduino IDE with the ESP32 board core.
2. Install libraries: ArduinoJson, OneWire, DallasTemperature.
3. In your **local** copy of `AquaFlow-ESP32.ino`, replace the three
   placeholders with your own values. Never commit real values.

   ```cpp
   const char* WIFI_SSID     = "REPLACE_ME";  // your Wi-Fi network name
   const char* WIFI_PASSWORD = "REPLACE_ME";  // your Wi-Fi password
   const char* DEVICE_KEY    = "REPLACE_ME";  // must match backend DEVICE_API_KEY
   ```

4. Replace `REPLACE_ME_BACKEND_HOST` in `SENSOR_URL` and `COMMAND_URL` with your backend host
   deployment.
5. Select your ESP32 board and port, then upload. Open the serial
   monitor at 115200 baud to watch sensor posts, command polling, and
   ACK results.

## How it works

- **Telemetry:** every 15 seconds the sketch posts JSON
  (`level_pct`, `flow_hz`, `tds_raw`, `turbidity_v`, `temp_c`, `pump`)
  to `POST /api/sensor-data` with the `X-Device-Key` header.
- **Commands:** every 15 seconds it polls `GET /api/commands`, takes
  the newest accepted command, and ignores commands older than
  120 seconds or already executed (the last executed command ID is
  stored in non-volatile preferences, so a reboot does not replay it).
- **Relay acknowledgement (ACK):** after setting the relay, the sketch
  calls `sendCommandAck()`, which posts to
  `POST /api/commands/<id>/ack` with JSON body
  `{"pump_status": 1}` for ON or `{"pump_status": 0}` for OFF, again
  with the `X-Device-Key` header. It retries up to 3 times. The
  backend records this as the command's `ack_status`, which is how the
  web dashboard distinguishes "command dispatched" from "relay
  confirmed".
- **Fail-safe:** on an invalid command response, unknown command, or
  unavailable clock, the sketch forces the pump OFF.
- **Local automatic control:** the firmware also turns the pump ON at
  or below 20% level and OFF at or above its local threshold (see
  Known limitations), independent of dashboard commands.

## Safety

- A person must be present at the hardware during any pump test.
- Visually check the tank and confirm the relay wiring before testing.
- The first command sent in any test session must be OFF. Never test
  with ON first, and only switch ON when the pump can be stopped by
  hand immediately.

## Honest status

- The ACK code in this sketch, and the matching backend and web
  support, are implemented, but a real relay ACK from the physical
  hardware has **not yet been demonstrated** end to end. Until the
  updated sketch is flashed and an OFF-first test shows the backend
  recording `ack_status` from the device, pump confirmation must be
  described as dispatch-only, not relay-confirmed.
- Pump switching itself was observed during earlier testing while no
  ACK was being sent; that is not the same as a demonstrated ACK.

## Known limitations

- **Turbidity is a dummy value.** `readTurbidity()` returns a random
  simulated value between 0.50 and 1.00 NTU; it does not read the
  turbidity sensor on GPIO 35 and performs no optical calibration.
  Turbidity figures from this firmware must not be presented as real
  measurements.
- **Auto-OFF threshold mismatch.** The firmware's local automatic
  control switches the pump OFF at 80% level, while the backend, web
  dashboard, and thesis use 85% (backend ON commands are rejected at
  or above 85%). The firmware threshold still needs to be aligned.
- **No manual-OFF mode lock.** A manual OFF can be overridden by the
  local automatic control when the level is at or below 20%.
- **Invalid level sent as 0.0%.** When the ultrasonic reading is
  invalid, telemetry reports `level_pct` as 0.0 rather than omitting
  the value, so the backend cannot distinguish "empty" from "no valid
  reading" from that field alone.
- **TLS without certificate verification.** The sketch uses
  `client.setInsecure()` (3 call sites), so HTTPS connections do not
  verify the server certificate. This should be replaced with proper
  certificate validation before any production use.
