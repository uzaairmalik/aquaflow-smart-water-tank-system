# User Manual

## Web dashboard

1. Sign in with your account.
2. The dashboard shows live tank level, TDS, turbidity, and
   temperature, with the age of the latest reading. Data older
   than 120 seconds is marked stale and pump START is locked.
3. **Pump control:** START requests pump ON (rejected at or above
   85% level, on stale data, or with no reading). STOP and
   Emergency Stop are always available. A confirmation dialog
   appears before any command is sent.
4. Command status: "Dispatched — relay not confirmed" means the
   backend accepted the command; "Relay confirmed" appears only
   when the ESP32 acknowledgement returns.
5. Alerts page lists threshold alerts (high TDS, high turbidity,
   anomaly). History page shows past readings and command history.
   Predictions page shows the backend forecast (ONNX LSTM with
   Linear Regression fallback), labelled
   as a baseline forecast.

## Mobile application

Live readings, pump control, alerts, and history mirror the web
dashboard. In v2.0.3, pump confirmation is shown as confirmed only
when the backend reports a relay acknowledgement (`ack_status`); a
pump change seen only in live readings is labelled separately and is
not a relay acknowledgement.

## Safety rules for operators

- Always keep a person at the hardware for the first test after any
  firmware change, and send OFF first.
- Never test with an ON command into an unchecked tank.
- If readings look wrong (for example TDS stuck at 0), treat the
  sensor as uncalibrated and do not rely on automatic control.
