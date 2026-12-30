# AquaFlow Machine Learning

Machine-learning work for AquaFlow, a household water-tank monitoring
system: water-level forecasting at next-step, 30-minute and 60-minute
horizons, plus anomaly scoring for sensor readings. Everything in this
directory uses the project's own domestic tank data. Synthetic data is
used only in clearly labelled method experiments and is never presented
as real readings.

![Headline results](outputs/headline_summary.png)

## Headline results

| Task | Model | RMSE (level points) | Skill vs persistence |
| --- | --- | ---: | ---: |
| 30-minute forecast | HistGradientBoosting + jitter (5 seeds) | 16.19 | **+0.715** |
| 60-minute forecast | Random Forest + jitter (5 seeds) | 15.38 | **+0.825** |
| Next step (~9 s), offline benchmark | Damped persistence (k = 0.70) | 0.22 | **+0.584** |
| Anomaly scoring | Isolation Forest | - | 392 / 3,720 flagged (10.54%) |

The 30- and 60-minute headline values are from the recorded run of
25 December 2026. Skill is measured against persistence (predicting no
change): above 0 beats the baseline. Regression results are reported as
RMSE and skill, never as an accuracy percentage.

![Metrics matrix](outputs/metrics_matrix.png)

The full matrix is in [outputs/metrics_matrix.csv](outputs/metrics_matrix.csv).
Its Source column separates the recorded headline rows from the rerun
rows saved by `train.py`; the complete rerun record, including library
versions, is in [outputs/results_summary.json](outputs/results_summary.json).
Small differences between runs and library versions are expected, which
is why both are kept and labelled rather than merged silently.

![Forecast error by horizon](outputs/graph_rmse.png)

![Skill by horizon](outputs/graph_skill.png)

## What the results mean, honestly

- **Persistence is a strong baseline.** Over one ~9-second step the level
  barely moves, so damped persistence (following 70% of the recent
  trend) is the strongest offline benchmark. It is an untrained rule,
  not deep learning, and it is not implemented in the backend: the
  live endpoint serves ONNX LSTM with a Linear Regression fallback. Machine learning never controls the pump;
  pump decisions use 20-85% level thresholds and safety guards.
- **The tree models win only at 30-60 minutes, with large error.** An
  RMSE around 15-16 level points is far too large for control decisions,
  so these are research results, not a deployed forecaster. Conformal
  intervals make the same point: the 90% half-width is about +/-36 points
  at 30 minutes and +/-41 points at 60 minutes.
- **Linear regression failed** on the test sessions because the pump
  effect changed between data regimes.
- **A retrained LSTM was unstable offline.** A trained two-layer LSTM
  (hidden size 64) was unstable across five seeds (skill -277.26 +/-
  205.34) on this small dataset.
- **Domain-randomized pretraining helps but stays research.** Pretraining
  on a labelled synthetic tank simulator, then finetuning on domestic
  data over 30 generated datasets, improves skill (+0.788 / +0.857), but
  the absolute error is still large.
- **Anomaly scoring has no accuracy figure.** Isolation Forest flagged
  392 of 3,720 test windows (10.54%). The data has no ground-truth
  anomaly labels, so no detection accuracy can be computed; only scores
  and flagged counts are reported. Deterministic envelope rules produce
  the user-facing alerts.

![Isolation Forest](outputs/graph_isolation_forest.png)

![Conformal intervals](outputs/graph_conformal.png)

## Data

[Data card](data/README.md) - read this before using the data. In short:
the September export in `data/aquaflow_training_data.csv` (9,594 rows)
mixes recording eras and includes formula-derived values, so it is not
fully real sensor data. The `predicted_level` column is a deterministic
formula that tracks the measured level almost exactly (correlation
0.999966); it is excluded from every feature list, along with the legacy
`anomaly_flag` and `anomaly_score` columns, to prevent target leakage.

Splits are by recording session, never random, so test data is always
later in time than training data:

- Next-step and anomaly tasks: sessions 0-3 train, sessions 4-6 test.
- 30/60-minute horizons: sessions 0-2 train, session 3 validation,
  sessions 4-6 test. Hyperparameters and jitter scales are chosen on the
  validation session only.

## How to run

```bash
pip install -r requirements.txt
python train.py        # full training and evaluation, writes outputs/
python make_charts.py  # polished metrics matrix and charts in outputs/
```

Or open `AquaFlow_ML.ipynb` and run all cells; it contains the same
numbered blocks as `train.py`, with a short explanation before each one.
The full run takes a few minutes, mostly the 30-seed domain-randomized
experiment. Recorded environment: Python 3.12.3, scikit-learn 1.10.0,
pandas 3.1.2, NumPy 2.5.5.

## Files

| Path | Contents |
| --- | --- |
| `AquaFlow_ML.ipynb` | Notebook version of the pipeline (31 blocks) |
| `train.py` | Same pipeline as a script |
| `make_charts.py` | Builds the polished matrix and charts from `outputs/` |
| `requirements.txt` | Python dependencies |
| `data/aquaflow_training_data.csv` | Domestic training export (see data card) |
| `data/README.md` | Dataset card: provenance, columns, known issues |
| `outputs/metrics_matrix.csv` / `.png` | Full results matrix |
| `outputs/headline_summary.png` | Headline results tiles |
| `outputs/graph_rmse.png`, `graph_skill.png` | Forecast error and skill charts |
| `outputs/graph_isolation_forest.png` | Anomaly flagging and envelope overlap |
| `outputs/graph_conformal.png` | Conformal interval width and coverage |
| `outputs/results_summary.json` | Full rerun record with versions |
| `outputs/cleaning_audit.json` | Cleaning counts |
| `outputs/conformal.json` | Conformal interval details |
| `outputs/isolation_forest_proof.json` | Isolation Forest protocol and scores |
| `outputs/columns_explained.csv` | Column guide |

## Limitations and next steps

The main blocker is calibrated real data: the domestic export is small,
mixed-era and partly formula-derived, and the later real sensor readings
were too faulty to train on. The honest next step is a longer run of
clean, calibrated sensor data from one tank, after which the same
pipeline can be rerun unchanged. Until then, damped persistence
remains the offline benchmark to beat and the horizon models stay
research results.
