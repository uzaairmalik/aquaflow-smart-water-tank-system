# Model artifacts

The backend loads these binary artifacts from this directory at startup:

| File | Purpose |
|---|---|
| `lstm_water_level.onnx` + `lstm_water_level.onnx.data` | ONNX LSTM forecaster (external-data format; both files required) |
| `scaler_lstm.pkl` | Input scaler for the LSTM |
| `iso_model_hw.pkl` | Isolation Forest anomaly scoring (shadow/log-only) |
| `lr_model_hw.pkl` | Linear Regression fallback forecaster |
| `scaler_hw.pkl` | Scaler for the fallback/anomaly models |
| `lstm_metrics.json` | Legacy training-file metrics (not held-out accuracy) |

These are the project's own trained artifacts (~3.6 MB total). They are
versioned with the repository so a fresh clone can run the full backend;
pickle loading is trusted-source only — never load pickles from
untrusted sources. Pinned `scikit-learn` in `../requirements.txt`
matches the version the pickles were created with.

Without these files the backend still starts (guarded imports) and
serves readings, commands and alerts, but reports ML offline and
`GET /api/predictions` returns HTTP 503.
