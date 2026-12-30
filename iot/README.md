# AquaFlow ESP32 Firmware

ESP32 sketch for the AquaFlow smart water tank: reads water level
(ultrasonic), TDS, turbidity (real analog sensor) and temperature
(DS18B20), posts telemetry to the Flask backend every 15 s, polls for
dashboard pump commands every 15 s, actuates an active-LOW relay, and
ACKs each executed command.

```
iot/
├── AquaFlow-ESP32/
│   ├── AquaFlow-ESP32.ino   # sketch (open this in Arduino IDE)
│   ├── config.example.h     # template - copy to config.h
│   └── config.h             # YOUR secrets (gitignored, not in repo)
└── README.md
```

## Hardware prototype and serial-monitor evidence


*Figure 1. AquaFlow ESP32 hardware prototype, including the controller, sensor interfaces, relay module, pump, power supply, and prototype tank.*


*Figure 2. Serial-monitor output at a measured water level of 20.00%, with the pump state maintained under automatic control.*


*Figure 3. Serial-monitor output at a measured water level of 90.00%, showing automatic pump shutdown above the 85% upper threshold.*

## Wiring / pin map

| Function | ESP32 GPIO | Notes |
|---|---|---|
| TDS sensor (analog) | 34 | ADC1, 11 dB attenuation, input-only pin |
| Turbidity sensor (analog) | 35 | ADC1, 11 dB attenuation, input-only pin |
| DS18B20 temperature (OneWire) | 4 | Needs 4.7 kΩ pull-up to 3.3 V |
| Ultrasonic TRIG | 5 | HC-SR04-style |
| Ultrasonic ECHO | 18 | **Level-shift/divide ECHO to 3.3 V** if sensor is 5 V |
| Relay (pump) | 32 | Active-LOW: `LOW` = pump ON, `HIGH` = pump OFF |
| Green LED | 25 | Water-quality indicator |
| Red LED | 26 | Water-quality indicator |
| Buzzer | 27 | Sounds when TDS ≥ 500 ppm (local indicator only) |

Power the pump/relay coil from a supply rated for it, with a common
ground to the ESP32; do not power a pump from the ESP32 3.3 V rail.

## Libraries / toolchain

- Arduino IDE with the **ESP32 Arduino core** (board: your ESP32 dev board).
- **ArduinoJson v7** (`JsonDocument` API; v6 will not compile as-is).
- **OneWire** and **DallasTemperature**.
- `WiFi`, `WiFiClientSecure`, `HTTPClient`, `Preferences` ship with the ESP32 core.

## Setup

1. Copy the config template and fill in your values:
   `cp AquaFlow-ESP32/config.example.h AquaFlow-ESP32/config.h`
   Set `WIFI_SSID`, `WIFI_PASSWORD`, and `DEVICE_KEY` (must match the
   backend `DEVICE_API_KEY`). Backend URLs default to the deployed
   Render backend; change them if you run your own.
2. **Never commit `config.h`** — it is covered by `.gitignore`.
3. Open `AquaFlow-ESP32/AquaFlow-ESP32.ino`, select board/port, upload.
4. Open Serial Monitor at 115200 baud. The relay starts OFF; the device
   connects to Wi-Fi, syncs UTC via NTP (needed to validate command age),
   then begins telemetry + command polling.

## Backend contract

| Direction | Endpoint | Notes |
|---|---|---|
| POST telemetry | `/api/sensor-data` | Header `X-Device-Key`. JSON: `device_id`, `level_pct` (0–100), `tds_raw` (0–2000 ppm), `turbidity_v` (**NTU despite the name**, 0–20), `temp_c` (−20–80), `pump` (exactly 0/1). Out-of-range fields reject the whole payload (HTTP 400). |
| GET commands | `/api/commands` | Header `X-Device-Key`. Firmware acts only on the newest `status="accepted"` command, only if < 120 s old (backend also auto-expires at 2 min), and only once per command ID (persisted in NVS/Preferences across reboots). |
| POST ACK | `/api/commands/<id>/ack` | Body `{"pump_status": 0\|1}` = actual relay state after actuation. 3 attempts; a lost ACK is re-sent on the next poll (backend ACK is idempotent). |

## Safety behaviour

- Relay is OFF at boot, on Wi-Fi loss (with exponential reconnect
  backoff, 1 s → 30 s cap), on NTP/time failure, and on any invalid
  command response.
- **Automatic control:** pump ON at level ≤ 20%, OFF at level ≥ 85%
  (aligned with the backend operating envelope: level 20–85%,
  temp ≤ 45 °C, TDS ≤ 450 ppm, turbidity < 5 NTU). 85% leaves less
  overflow margin than the earlier 80% cutoff — an independent hardware
  float switch is recommended.
- **Invalid level:** if no valid ultrasonic echo is received, the pump
  is forced OFF and telemetry is **not** posted (the backend has no
  validity flag and defaults missing fields to 0, so sending anything
  would fabricate a reading; a stale backend reading also blocks remote
  pump-ON, which is the desired fail-safe). Same for a faulted
  temperature sensor (DS18B20 −127 / 85 fault values are rejected).
- **Manual OFF lock:** a dashboard OFF suppresses automatic re-start
  until the level rises above 20%; automatic filling then resumes on
  the next drop. A dashboard ON is re-checked locally at actuation
  time and refused (pump OFF, ACK `pump_status=0`, recorded backend-side
  as a relay mismatch) if the level is invalid or ≥ 85%.
- TDS is saturated at 2000 ppm and turbidity at 20 NTU so an extreme
  reading cannot make the backend reject the entire payload.

## Calibration (edit constants in the sketch, then re-flash)

- **Level:** `EMPTY_DISTANCE` = 44.12 cm and `FULL_DISTANCE` = 21.20 cm
  (sensor-to-water distance at empty/full for the prototype tank).
  Measure both on your tank; level % is linear between them. Readings
  are the mean of 10 echoes; echoes outside 20–450 cm are discarded.
- **TDS:** 30-sample average, temperature-compensated
  (2 %/°C around 25 °C), standard cubic polynomial × 0.5, `VREF` 3.3 V.
  Verify against a reference solution/meter and adjust if needed.
- **Turbidity:** 30-sample average on GPIO 35, piecewise-linear through
  measured points 0.755 V → 0 NTU, 0.677 V → 3 NTU, 0.576 V → 10 NTU,
  extrapolated (then saturated at 20 NTU) below 0.576 V. These points
  are prototype-specific — re-measure with your sensor/water samples.
- Local LED/buzzer thresholds (TDS 300/500 ppm, turbidity "SAFE" < 3 NTU)
  are indicators only and differ slightly from the backend envelope
  (450 ppm / 5 NTU); the backend envelope governs alerts/anomaly flags.

## Implementation notes

- **Demonstrated system:** the complete AquaFlow hardware system has
  been demonstrated in operation, including sensing, telemetry, automatic
  pump control, and relay acknowledgement. The motor was intentionally
  not dry-run, as a safety precaution.
- **TLS:** `client.setInsecure()` disables certificate verification —
  traffic is encrypted but server identity is not authenticated.
  Replace with `setCACert()` for the backend CA for production use.
- No flow sensor: no `flow_hz` is sent (backend ignores/removes flow).
- Command timestamps are parsed as UTC; this assumes the backend DB
  clock is UTC. A timezone mismatch would make commands look expired
  or future-dated (firmware then refuses/keeps state — fail-safe, but
  commands would not execute).
- Single-device assumption (`device_id` fixed to `esp32_01`).
- Compile the sketch in Arduino IDE with the ESP32 Arduino core before
  flashing a device.

## Hardware demonstration checklist

1. Compile and flash with a person present, with the pump outlet arranged safely. Do not dry-run the motor.
2. OFF-first: send dashboard OFF, confirm relay click/state, serial log, ACK 200, backend `status=acked` / `relay_confirmed`.
3. ON at a mid level: same confirmations; then ON at ≥ 85% (backend should reject) and with ultrasonic disconnected (firmware must refuse + force OFF).
4. Auto cycle: drain to ≤ 20% (pump ON), fill to ≥ 85% (pump OFF) with a float-switch/overflow safeguard in place.
5. Faults: disconnect ultrasonic mid-fill (pump OFF, telemetry stops), disconnect DS18B20 (telemetry stops), kill Wi-Fi mid-fill (pump OFF, reconnect with backoff, no stale command executes).
6. Reboot after a command: same command ID must not re-execute; ACK re-send only.
7. Compare level/TDS/turbidity/temperature against manual measurements; record calibration error.
