# Machine Learning

Owner: Uzair Malik (SP23-BCS-065). Code, notebook, dataset, and
results: `ml/` (see `ml/README.md` for protocol and provenance).

## What runs live

The live forecaster is **damped persistence** (k = 0.70, next step
~9 s), implemented in the backend with no model files required.
It was the strongest short-horizon model on held-out domestic
sessions (skill +0.584, RMSE 0.217). ONNX LSTM / Linear Regression
run only as labelled shadow/research forecasts when artifacts are
present. Pump decisions never use ML; they use the 20-85% envelope
and safety guards.

## What was evaluated offline

- Horizon forecasting on held-out domestic sessions (sessions 4–6):
  30-minute HistGradientBoosting with jitter — skill **+0.715**,
  RMSE 16.19 level-points; 60-minute Random Forest with jitter —
  skill **+0.825**, RMSE 15.38 level-points. Skill is measured
  against the persistence baseline. Absolute error is large, so
  these are research results, not a deployed forecaster.
- A trained 2-layer hidden-64 LSTM was evaluated and was unstable
  on this short, mixed-regime dataset; it is retained only as a
  shadow/research forecast, never the live forecaster.
- Isolation Forest anomaly scoring (200 trees, contamination 0.05,
  scaler fitted on training sessions only) flagged **392 of 3,720**
  held-out rows (10.54%). Unsupervised with no labels: scores and
  flags only, never a detection accuracy. Threshold alerts remain
  the operational anomaly mechanism.

## Data honesty

The September 2026 domestic export (9,594 rows; 9,593 after removing
one duplicate timestamp) mixes eras and formulas and is not fully
real sensor data. A stored `predicted_level` column is a
deterministic formula, not a model output, and is excluded from
features. Regression quality is always RMSE/skill, never an
"accuracy %". The limiting factor is calibrated real data, not the
choice of algorithm.
