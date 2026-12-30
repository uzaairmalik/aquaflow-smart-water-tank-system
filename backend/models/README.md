# Model artifacts

Live level forecasting is damped persistence (k = 0.70, next step),
implemented in `../app.py`. It requires no model files, so a fresh
clone serves predictions immediately.

This directory contains the shadow/research artifacts included with
the repository:

| File | Purpose |
|---|---|
| `lr_model_hw.pkl` | Linear Regression shadow/research forecaster |
| `lstm_metrics.json` | Legacy training-file metrics (not held-out accuracy) |

Optional shadow/research artifacts may also be placed in this
directory when available: the ONNX LSTM forecaster
(`lstm_water_level.onnx` with `lstm_water_level.onnx.data` and
`scaler_lstm.pkl`), the Isolation Forest anomaly model
(`iso_model_hw.pkl`) and its scaler (`scaler_hw.pkl`). These models
run only in shadow/research mode when present and enabled; they
never own the live forecast, the stored `predicted_level`, or pump
decisions. When an optional artifact is absent, the backend reports
that shadow component as explicitly unavailable and continues to
serve readings, commands, alerts and the live damped-persistence
forecast.

Pickle loading is trusted-source only — never load pickles from
untrusted sources. The pinned `scikit-learn` in
`../requirements.txt` matches the version the included pickle was
created with.
