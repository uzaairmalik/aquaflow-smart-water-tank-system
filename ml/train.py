"""AquaFlow ML training and evaluation.

Run from this directory:  python train.py
Or open AquaFlow_ML.ipynb and run all cells.

Data note: the September export is mixed-era and partly formula-derived,
so it is not fully real sensor data. The `predicted_level` column is a
deterministic formula, not a model output, and is excluded from all
features. Regression results are reported as RMSE and skill against
persistence, never as an accuracy percentage.
"""
# %% [markdown]
# # AquaFlow ML
#
# This notebook documents the complete machine-learning pipeline for AquaFlow:
# data provenance, leakage control, baselines, tree-based models,
# domain-randomized pretraining as a research experiment, conformal
# prediction intervals, and anomaly scoring.
#
# Three rules apply throughout:
#
# 1. `predicted_level` is never used as a feature (it is a formula, see Block 3).
# 2. Hyperparameters are never tuned on the test sessions.
# 3. Synthetic data is always labelled as synthetic and is never presented
#    as real sensor data.

# %% [markdown]
# ## Key concept: persistence and damped persistence
#
# Persistence and damped persistence are untrained baselines. They are not
# deep learning and they are not an LSTM: no weights are learned.
#
# - **Persistence** predicts `next_level = current_level`.
# - **Damped persistence** predicts
#   `next = level + 0.70 * (level - previous_level)`, following only part of
#   the recent trend. This rule runs in the live system.
# - **The LSTM** is a trained deep-learning model. It was evaluated, was
#   unstable across seeds, and is not deployed.
# - Pump decisions use 20-85% level thresholds and safety guards, not
#   predictions.

# %% [markdown]
# ## Block 1 - Libraries
#
# Python with pandas, NumPy, scikit-learn and matplotlib. Install the
# dependencies from `requirements.txt` before running.

# %%
# Block 1: libraries (install from requirements.txt first).
import os, sys
for _v in ("OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS", "MKL_NUM_THREADS"):
    os.environ.setdefault(_v, "2")   # limit thread oversubscription on small machines
import sklearn
import json, math, time
from pathlib import Path
import numpy as np
import pandas as pd
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from sklearn.ensemble import (HistGradientBoostingRegressor,
                              IsolationForest, RandomForestRegressor)
from sklearn.preprocessing import StandardScaler

T_START = time.time()
NAVY, RED, GREEN, GREY = "#1F3864", "#C00000", "#2E7D32", "#666666"
plt.rcParams.update({"font.family": "DejaVu Sans", "axes.titlesize": 13,
                     "axes.labelsize": 11, "figure.dpi": 200})
print("python", sys.version.split()[0], "| sklearn", sklearn.__version__,
      "| pandas", pd.__version__, "| numpy", np.__version__)

# Locate the CSV whether run from ml/, from the repository root, or in a
# notebook with the CSV uploaded alongside.
for _data, _out in [(Path("data/aquaflow_training_data.csv"), Path("outputs")),
                    (Path("ml/data/aquaflow_training_data.csv"), Path("ml/outputs")),
                    (Path("aquaflow_training_data.csv"), Path("outputs"))]:
    if _data.exists():
        DATA_PATH, OUT = _data, _out; break
else:
    raise FileNotFoundError("data/aquaflow_training_data.csv not found")
OUT.mkdir(parents=True, exist_ok=True)
print("Data file:", DATA_PATH)

# %% [markdown]
# ## Block 2 - Data provenance
#
# The training file is a September export that mixes recording eras and
# includes formula-derived values, so it must not be described as fully real
# sensor data. A later set of 181 real sensor readings (17 December, 174 of
# them with a TDS value of zero) was faulty; those readings are not in this
# CSV and were not used for training.

# %%
# Block 2: load the raw CSV and report its size and time range.
raw = pd.read_csv(DATA_PATH, parse_dates=["timestamp"])
print("Raw rows:", len(raw))
print("Time:", raw.timestamp.min(), "->", raw.timestamp.max())
print("Duplicate timestamps:", int(raw.timestamp.duplicated().sum()))
df = raw.sort_values("timestamp").drop_duplicates("timestamp").reset_index(drop=True)
print("Dedup rows:", len(df))
df.head()

# %% [markdown]
# ## Block 3 - Columns and the excluded formula column
#
# `predicted_level` is not a model output. It is a deterministic linear
# formula that tracks the measured level almost exactly, so using it as a
# feature would leak the target. The correlation printed below is the
# evidence. `anomaly_flag` and `anomaly_score` are legacy rule-based outputs
# and are excluded for the same reason.

# %%
# Block 3: column guide plus correlation evidence for the excluded column.
columns_table = pd.DataFrame([
    ["timestamp",       "Reading time",                      "Time order / session split"],
    ["water_level",     "Tank level (%)",                    "Prediction target"],
    ["temperature",     "Water temperature (C)",             "Feature"],
    ["tds",             "Total dissolved solids (ppm)",      "Feature / quality alert"],
    ["turbidity",       "Turbidity (NTU)",                   "Feature / quality alert"],
    ["pump_status",     "Pump on (1) or off (0)",            "Feature"],
    ["predicted_level", "Legacy formula, not a model output", "Excluded - would leak the target"],
    ["anomaly_flag",    "Legacy rule-based flag",            "Excluded - not a feature"],
    ["anomaly_score",   "Legacy score",                      "Excluded - not a feature"],
], columns=["Column", "Meaning", "Use"])
corr = float(raw.predicted_level.corr(raw.water_level))
print(f"predicted_level vs water_level correlation = {corr:.6f}  (near 1 = formula copy of the level)")
print("Therefore predicted_level, anomaly_flag and anomaly_score are never used as features.")
columns_table

# %% [markdown]
# ## Block 4 - Cleaning
#
# Negative temperatures are sensor errors and are treated as missing values.
# Missing values are only ever filled causally from the past (limited
# forward-fill in Block 12), never from future readings.

# %%
# Block 4: cleaning counts. Horizon features use df_clean; the Isolation
# Forest protocol uses df (Block 23).
cleaning = {
    "raw_rows": int(len(raw)),
    "dedup_rows": int(len(df)),
    "duplicate_timestamps": int(raw.timestamp.duplicated().sum()),
    "negative_temperature_rows_raw": int((raw.temperature < 0).sum()),
    "template_rows_kept_and_disclosed": int(
        ((df.water_level == 70) & (df.tds == 280) & (df.turbidity == 1.5)).sum()),
    "level_outside_0_100": int(((df.water_level < 0) | (df.water_level > 100)).sum()),
    "predicted_level_corr_with_level": round(corr, 6),
}
df_clean = df.copy()
df_clean.loc[df_clean.temperature < 0, "temperature"] = np.nan   # sensor error
df_clean = df_clean.drop(columns=[c for c in
    ["predicted_level", "anomaly_flag", "anomaly_score", "id"] if c in df_clean])
print(json.dumps(cleaning, indent=2))

# %% [markdown]
# ## Block 5 - Sessions and time-based splits
#
# A gap of more than 60 seconds starts a new recording session. Splits are
# made by session, never randomly, so the test data is always later in time
# than the training data:
#
# - Next-step and anomaly tasks: sessions 0-3 train, sessions 4-6 test.
# - 30/60-minute horizon tasks: sessions 0-2 train, session 3 validation,
#   sessions 4-6 test.

# %%
# Block 5: a gap over 60 seconds starts a new session.
for frame in (df, df_clean):
    gap = frame["timestamp"].diff().dt.total_seconds()
    frame["session"] = (gap > 60).cumsum()
session_table = df.groupby("session").agg(
    rows=("water_level", "size"), start=("timestamp", "min"), end=("timestamp", "max"))
print(session_table)
print("Next-step / IF split: sessions 0-3 train, 4-6 test")
print("Horizon split:        sessions 0-2 train, 3 validation, 4-6 test")

# %% [markdown]
# ## Block 6 - Leakage check
#
# The excluded columns are asserted absent from every feature list before
# any model is trained.

# %%
# Block 6: verify excluded columns are absent from all feature lists.
BANNED = ["predicted_level", "anomaly_flag", "anomaly_score"]
IF_FEATURES = ["water_level", "temperature", "tds", "turbidity", "pump_status"]
assert not (set(BANNED) & set(IF_FEATURES)), "Excluded column present in IF_FEATURES"
assert not (set(BANNED) & set(df_clean.columns)), "Excluded column still present in df_clean"
print("Leakage check PASS: excluded =", BANNED)
print("IF features =", IF_FEATURES)

# %% [markdown]
# ## Block 7 - Next-step windows (about 9 seconds ahead)
#
# Each sample uses the current readings and predicts the next water level
# within the same session. Windows never cross a session boundary. The same
# windows are reused for the Isolation Forest protocol in Block 23.

# %%
# Block 7: next-step windows (reused by the Isolation Forest in Block 23).
WINDOW = 10
rows = []
for _, g in df.groupby("session"):
    g = g.reset_index(drop=True)
    for i in range(WINDOW - 1, len(g) - 1):
        row = {f: g.loc[i, f] for f in IF_FEATURES}
        row["prev_level"] = g.loc[i - 1, "water_level"]
        row["target"] = g.loc[i + 1, "water_level"]
        row["session"] = g.loc[i, "session"]
        rows.append(row)
data = pd.DataFrame(rows)
train_ns = data[data.session <= 3]; test_ns = data[data.session >= 4]
y_ns = test_ns["target"].to_numpy()
print("Train windows:", len(train_ns), " Test windows:", len(test_ns))

results = []   # one row per evaluated model
def add_result(horizon, model, y_true, y_pred, base_mse, verdict, source="rerun here"):
    mse = float(np.mean((np.asarray(y_true) - np.asarray(y_pred)) ** 2))
    r = {"Horizon": horizon, "Model": model, "RMSE": round(math.sqrt(mse), 6),
         "Skill vs persistence": round(1 - mse / base_mse, 6),
         "Verdict": verdict, "Source": source}
    results.append(r)
    print(f"{horizon:>8} | {model:38s} RMSE={r['RMSE']:.3f}  Skill={r['Skill vs persistence']:+.3f}  {verdict}")
    return r

# %% [markdown]
# ## Block 8 - Persistence baseline
#
# Persistence predicts that the next level equals the current level. Over a
# 9-second step the level barely changes, which makes this a strong
# baseline. Every model must beat it: skill above zero means better than
# persistence, skill below zero means worse. Persistence is an untrained
# rule, not deep learning and not an LSTM.

# %%
# Block 8: persistence baseline, next-step.
base_ns = float(np.mean((y_ns - test_ns["water_level"].to_numpy()) ** 2))
add_result("~9 sec", "Persistence (baseline)", y_ns,
           test_ns["water_level"].to_numpy(), base_ns, "Baseline")

# %% [markdown]
# ## Block 9 - Damped persistence (live baseline)
#
# Damped persistence follows 70% of the most recent trend:
# `next = level + 0.70 * (level - previous_level)`. The coefficient is a
# fixed constant, not a learned weight, so this is also an untrained
# baseline. It is the forecaster used in the live system. Machine learning
# never controls the pump; pump decisions use level thresholds and safety
# guards.

# %%
# Block 9: damped persistence, k=0.70.
k = 0.70
pred_damped = (test_ns["water_level"] + k * (test_ns["water_level"] - test_ns["prev_level"])).to_numpy()
add_result("~9 sec", "Damped persistence (k=0.70)", y_ns, pred_damped, base_ns,
           "Live system baseline")

# %% [markdown]
# ## Block 10 - Linear regression (failed)
#
# Linear regression failed on the test sessions because the effect of the
# pump changed between data regimes. R-squared is not reported as a
# headline metric here because the strong autocorrelation of the level makes
# it misleading; RMSE and skill are reported instead.

# %%
# Block 10: linear regression - fit on train, evaluate on test only.
x_train = np.column_stack([np.ones(len(train_ns)), train_ns[IF_FEATURES]])
x_test = np.column_stack([np.ones(len(test_ns)), test_ns[IF_FEATURES]])
coef, *_ = np.linalg.lstsq(x_train, train_ns["target"], rcond=None)
add_result("~9 sec", "Linear Regression", y_ns, x_test @ coef, base_ns,
           "Failed - regime shift")

# %% [markdown]
# ## Block 11 - LSTM (recorded result, not rerun)
#
# A trained two-layer LSTM with hidden size 64 was evaluated separately over
# five seeds. It was unstable across seeds on this small dataset
# (skill -277.26 +/- 205.34) and is not deployed. The recorded result is
# listed here for completeness; it is not rerun in this notebook.

# %%
# Block 11: recorded LSTM result (5 seeds); not rerun here.
results.append({"Horizon": "~9 sec", "Model": "LSTM (5 seeds, recorded)",
                "RMSE": None, "Skill vs persistence": -277.26,
                "Verdict": "Unstable - not deployed",
                "Source": "recorded result, not rerun here"})
print("LSTM recorded: skill -277.26 +/- 205.34 (5 seeds) - unstable, not deployed, not rerun here")

# %% [markdown]
# ## Block 12 - Features for 30- and 60-minute horizons
#
# Horizon features use only the past: lagged levels, rates of change,
# rolling means and standard deviations, pump and water-quality summaries,
# and time-of-day terms. The target is the change in level over the horizon,
# never the future level as an input.

# %%
# Block 12: resample to 1 minute, then past-only features.
# Target = change in level over the horizon.
RAW = ["water_level", "tds", "turbidity", "temperature", "pump_status"]
H_FEATURES = (["level"] + [f"{p}{l}" for l in [5, 10, 15, 30, 60] for p in ("lag", "roc")]
              + [f"{p}{w}" for w in [15, 30, 60] for p in ("rmean", "rstd")] + ["dev_rmean60"]
              + [f"{c}{s}" for c in ["pump_status", "tds", "turbidity", "temperature"]
                 for s in ("", "_rmean15")] + ["tod_sin", "tod_cos"])
assert not (set(BANNED) & set(H_FEATURES))
print("Horizon features:", len(H_FEATURES), H_FEATURES)

def segments(session_ids):
    segs = []
    for sid in session_ids:
        d = df_clean[df_clean.session == sid].set_index("timestamp")
        r = d[RAW].resample("1min").mean().ffill(limit=5).dropna()
        run = (r.index.to_series().diff().dt.total_seconds() != 60).cumsum()
        segs.extend(g for _, g in r.groupby(run))
    return segs

def add_features(d):
    lv = d["water_level"]; f = pd.DataFrame(index=d.index); f["level"] = lv
    for lag in [5, 10, 15, 30, 60]:
        f[f"lag{lag}"] = lv.shift(lag); f[f"roc{lag}"] = lv - lv.shift(lag)
    for w in [15, 30, 60]:
        f[f"rmean{w}"] = lv.rolling(w).mean(); f[f"rstd{w}"] = lv.rolling(w).std()
    f["dev_rmean60"] = lv - f["rmean60"]
    for c in ["pump_status", "tds", "turbidity", "temperature"]:
        f[c] = d[c]; f[f"{c}_rmean15"] = d[c].rolling(15).mean()
    mins = d.index.hour * 60 + d.index.minute
    f["tod_sin"] = np.sin(2 * np.pi * mins / 1440); f["tod_cos"] = np.cos(2 * np.pi * mins / 1440)
    return f[H_FEATURES]

def build(segs, h):
    Xs, ys = [], []
    for d in segs:
        f = add_features(d); y = d["water_level"].shift(-h) - d["water_level"]
        ok = f.notna().all(axis=1) & y.notna(); Xs.append(f[ok]); ys.append(y[ok])
    return pd.concat(Xs), pd.concat(ys).to_numpy()

# %% [markdown]
# ## Block 13 - Horizon dataset sizes
#
# Horizon samples are few, which limits how strong any conclusion can be.
# Test origins effectively come from sessions 4-5; session 6 is too short to
# contribute 30/60-minute samples.

# %%
# Block 13: build both horizon datasets.
train_segs, val_segs, test_segs = segments([0, 1, 2]), segments([3]), segments([4, 5, 6])
DOM = {}
for h in (30, 60):
    DOM[h] = {"tr": build(train_segs, h), "va": build(val_segs, h), "te": build(test_segs, h)}
    print(f"h={h} min: train {len(DOM[h]['tr'][1])}  val {len(DOM[h]['va'][1])}  test {len(DOM[h]['te'][1])}")

# %% [markdown]
# ## Block 14 - Persistence and damped baselines at 30/60 minutes
#
# Persistence weakens at longer horizons. The damped horizon model is a
# mean-reversion rule, `a * (-dev_rmean60)`, where `a` is chosen on the
# validation session only. This is a different formula from the
# trend-following damped persistence in Block 9, despite the similar name.

# %%
# Block 14: baselines at both horizons.
for h in (30, 60):
    Xva, yva = DOM[h]["va"]; Xte, yte = DOM[h]["te"]
    base = float(np.mean(yte ** 2))
    add_result(f"{h} min", "Persistence", yte, np.zeros(len(yte)), base, "Baseline")
    best = None
    for kind, vb, tb in [("trend", Xva.roc15.values * h / 15, Xte.roc15.values * h / 15),
                         ("meanrev", -Xva.dev_rmean60.values, -Xte.dev_rmean60.values)]:
        for a in np.arange(0, 1.01, 0.05):
            m = float(np.mean((yva - a * vb) ** 2))
            if best is None or m < best[0]:
                best = (m, kind, a, tb)
    add_result(f"{h} min", f"Damped ({best[1]}, a={best[2]:.2f})", yte,
               best[2] * best[3], base, "Chosen on validation")

# %% [markdown]
# ## Block 15 - Jitter augmentation
#
# The training set is small, so a jittered copy of the training data is
# added to reduce overfitting. The jitter scale is chosen on the validation
# session. Validation and test data are never jittered.

# %%
# Block 15: jitter augmentation; scale chosen on validation.
def jitter(X, y, scale, seed):
    rng = np.random.default_rng(seed)
    return (pd.concat([X, X + rng.normal(0, scale, X.shape) * X.std().values]),
            np.concatenate([y, y + rng.normal(0, 1, len(y))]))

def hgb(seed=42, **kw):
    return HistGradientBoostingRegressor(loss="absolute_error", random_state=seed, **kw)

def rf(seed=42):
    return RandomForestRegressor(n_estimators=120, min_samples_leaf=5,
                                 n_jobs=2, random_state=seed)

chosen = {}
for h in (30, 60):
    Xtr, ytr = DOM[h]["tr"]; Xva, yva = DOM[h]["va"]
    for name, make in [("histgb_abs", lambda s: hgb(s)), ("rf", lambda s: rf(s))]:
        best = None
        for scale in [0.01, 0.02, 0.05]:
            Xa, ya = jitter(Xtr, ytr, scale, seed=42)
            vm = float(np.mean((yva - make(42).fit(Xa, ya).predict(Xva)) ** 2))
            if best is None or vm < best[0]:
                best = (vm, scale)
        chosen[(h, name)] = best[1]
        print(f"h={h} {name}: jitter scale chosen on validation = {best[1]}")

# %% [markdown]
# ## Block 16 - HistGradientBoosting with jitter (5-seed average)
#
# HistGradientBoosting with absolute-error loss, jitter augmentation and
# averaging over five seeds. This is the 30-minute headline model.

# %%
# Block 16: HistGB with jitter, 5 seeds, both horizons.
# Validation/test predictions are kept for conformal intervals.
val_preds, test_preds = {}, {}
for h in (30, 60):
    Xtr, ytr = DOM[h]["tr"]; Xva, yva = DOM[h]["va"]; Xte, yte = DOM[h]["te"]
    pva_list, pte_list = [], []
    for s in range(100, 105):
        Xa, ya = jitter(Xtr, ytr, chosen[(h, "histgb_abs")], seed=s)
        m = hgb(s).fit(Xa, ya)
        pva_list.append(m.predict(Xva)); pte_list.append(m.predict(Xte))
    val_preds[(h, "histgb")] = np.mean(pva_list, axis=0)
    test_preds[(h, "histgb")] = np.mean(pte_list, axis=0)
    add_result(f"{h} min", f"HistGB abs + jitter{chosen[(h,'histgb_abs')]} (5-seed)",
               yte, test_preds[(h, "histgb")], float(np.mean(yte ** 2)),
               "Headline (30 min)" if h == 30 else "Research result")

# %% [markdown]
# ## Block 17 - Random Forest with jitter (5-seed average)
#
# Random Forest with jitter augmentation and averaging over five seeds.
# This is the 60-minute headline model. The error is still large in absolute
# terms, so the result is reported as research, not as a deployed
# forecaster.

# %%
# Block 17: Random Forest with jitter, 5 seeds, both horizons.
for h in (30, 60):
    Xtr, ytr = DOM[h]["tr"]; Xva, yva = DOM[h]["va"]; Xte, yte = DOM[h]["te"]
    pva_list, pte_list = [], []
    for s in range(200, 205):
        Xa, ya = jitter(Xtr, ytr, chosen[(h, "rf")], seed=s)
        m = rf(s).fit(Xa, ya)
        pva_list.append(m.predict(Xva)); pte_list.append(m.predict(Xte))
    val_preds[(h, "rf")] = np.mean(pva_list, axis=0)
    test_preds[(h, "rf")] = np.mean(pte_list, axis=0)
    add_result(f"{h} min", f"Random Forest + jitter{chosen[(h,'rf')]} (5-seed)",
               yte, test_preds[(h, "rf")], float(np.mean(yte ** 2)),
               "Headline (60 min)" if h == 60 else "Research result")

# %% [markdown]
# ## Block 18 - Headline replication check
#
# The rerun values are compared with the reference verification values
# (30 min RMSE 16.532; 60 min RMSE 15.421). The recorded run of 25 Dec 2026
# reported slightly different values (see README.md);
# small differences between runs and library versions are expected and are
# reported rather than hidden.

# %%
# Block 18: headline replication check against reference values
# (soft check; warns rather than failing on version differences).
def rmse_of(y, p): return float(np.sqrt(np.mean((np.asarray(y) - np.asarray(p)) ** 2)))
headline = {30: (rmse_of(DOM[30]["te"][1], test_preds[(30, "histgb")]), 16.532),
            60: (rmse_of(DOM[60]["te"][1], test_preds[(60, "rf")]), 15.421)}
for h, (got, want) in headline.items():
    ok = abs(got - want) < 0.05
    print(f"h={h} headline RMSE got {got:.3f} reference {want:.3f} -> {'PASS' if ok else 'WARN differs, investigate'}")

# %% [markdown]
# ## Block 19 - Domain-randomized simulator (synthetic, labelled)
#
# Because the domestic dataset is small, a mass-balance tank simulator with
# randomized parameters (drain rate, fill rate, thresholds, noise) generates
# labelled synthetic data for pretraining experiments. Synthetic data is
# never presented as real readings.

# %%
# Block 19: domain-randomized simulator (synthetic). Each seed is a new
# simulated household; 21 days at 1-minute resolution.
def _quality(rng, n, means, sds, tod):
    out = {}
    for c, mu, sd in zip(["tds", "turbidity", "temperature"], means, sds):
        x = np.empty(n); x[0] = mu
        innov = rng.normal(0, sd * 0.14, n)
        for t in range(1, n):
            x[t] = x[t - 1] + 0.02 * (mu - x[t - 1]) + innov[t]
        out[c] = x
    out["temperature"] += 1.5 * np.sin(2 * np.pi * (tod - 540) / 1440)
    out["turbidity"] = np.clip(out["turbidity"], 0.05, None)
    return out

def simulate_dr(days, seed):
    """Domain-randomized mass-balance tank. Synthetic data, not real readings."""
    rng = np.random.default_rng(seed)
    n = days * 1440
    level = np.empty(n); pump = np.zeros(n)
    tod = np.arange(n) % 1440
    diurnal = 1 + 0.5 * np.exp(-((tod - 480) / 120) ** 2) \
                + 0.5 * np.exp(-((tod - 1200) / 150) ** 2) \
                - 0.4 * np.exp(-((tod - 180) / 180) ** 2)
    diurnal /= diurnal.mean()
    true = 60.0; state = 0
    q_means = [292, 1.63, 26.8]; q_sds = [15, 0.26, 2.8]
    block = 2 * 1440
    params = None
    for t in range(n):
        if t % block == 0:   # new parameters every 2 days (domain randomization)
            params = dict(
                drain=float(np.exp(rng.uniform(np.log(0.12), np.log(2.5)))),
                fill=float(np.exp(rng.uniform(np.log(0.8), np.log(30)))),
                lo=float(rng.uniform(15, 40)), hi=float(rng.uniform(75, 95)),
                noise=float(rng.uniform(0.1, 2.0)),
                jump_p=float(rng.uniform(0, 0.05)),
                jump_sd=float(rng.uniform(3, 15)),
                amp=float(rng.uniform(0, 0.9)))
        p = params
        if true <= p["lo"]:
            state = 1
        if true >= p["hi"]:
            state = 0
        usage = p["drain"] * (1 + p["amp"] * (diurnal[t] - 1))
        if rng.random() < 0.01:            # demand burst
            usage *= rng.uniform(2, 5)
        delta = state * p["fill"] * rng.uniform(0.7, 1.3) - usage \
            + rng.normal(0, p["noise"])
        if rng.random() < p["jump_p"]:     # formula-era style jump
            delta += rng.normal(0, p["jump_sd"])
        true = float(np.clip(true + delta, 2, 98))
        obs = true + rng.normal(0, 0.3)
        level[t] = float(np.clip(obs, 0, 100)); pump[t] = state
    idx = pd.date_range("2026-02-01", periods=n, freq="1min")
    q = _quality(rng, n, q_means, q_sds, tod)
    return pd.DataFrame({"water_level": level, "pump_status": pump, **q},
                        index=idx)[RAW]

demo = simulate_dr(2, seed=2000 + 105)
print("Synthetic demo (2 days):", demo.shape, "| level mean", round(float(demo.water_level.mean()), 1))
print("This is simulated data, not tank readings, and stays labelled as such.")

# %% [markdown]
# ## Block 20 - Domain-randomized pretraining and finetuning (research only)
#
# Models are pretrained on synthetic simulator data, then finetuned on the
# domestic data, averaged over 30 generated datasets. This improves skill
# but remains a research result: the absolute error is still large and it is
# not deployed.

# %%
# Block 20: 30 seeds (105-114 and 200-219), one simulated household each.
DR_SEEDS = list(range(105, 115)) + list(range(200, 220))
dr_test_preds = {30: [], 60: []}
for s in DR_SEEDS:
    sim = simulate_dr(21, seed=2000 + s)          # SYNTHETIC
    for h in (30, 60):
        Xs_all, ys_all = build([sim], h)
        idx = np.random.default_rng(s * 7 + h).choice(
            len(ys_all), min(3000, len(ys_all)), replace=False)
        Xs, ys = Xs_all.iloc[idx], ys_all[idx]
        Xtr, ytr = DOM[h]["tr"]; Xte, yte = DOM[h]["te"]
        Xd, yd = jitter(Xtr, ytr, 0.01, s)
        m = hgb(s, max_iter=0, warm_start=True, early_stopping=False)
        m.set_params(max_iter=100); m.fit(Xs, ys)     # pretrain: synthetic
        m.set_params(max_iter=150); m.fit(Xd, yd)     # finetune: domestic
        dr_test_preds[h].append(m.predict(Xte))
    print(f"DR seed {s} done ({DR_SEEDS.index(s)+1}/30)", flush=True)

for h in (30, 60):
    yte = DOM[h]["te"][1]
    ens = np.mean(dr_test_preds[h], axis=0)
    add_result(f"{h} min", "DR pretrain+finetune (30-seed ensemble)", yte, ens,
               float(np.mean(yte ** 2)), "Research only - not deployed",
               source="rerun here (synthetic pretraining)")

# %% [markdown]
# ## Block 21 - Ensemble-size check
#
# The full 30-seed ensemble is reported, not a smaller ensemble that happens
# to score better by chance.

# %%
# Block 21: ensemble-size curve and 30-seed reference check.
dr_curve = {}
for h in (30, 60):
    yte = DOM[h]["te"][1]
    dr_curve[h] = {k: round(rmse_of(yte, np.mean(dr_test_preds[h][:k], axis=0)), 3)
                   for k in (1, 2, 3, 5, 10, 15, 20, 30)}
    print(f"h={h} ensemble RMSE by seeds:", dr_curve[h])
for h, want in [(30, 13.947), (60, 13.912)]:
    got = dr_curve[h][30]
    print(f"h={h} DR 30-seed RMSE got {got:.3f} reference {want:.3f} -> "
          f"{'PASS' if abs(got-want) < 0.05 else 'WARN differs'}")

# %% [markdown]
# ## Block 22 - Conformal prediction intervals
#
# Split-conformal intervals are built from validation residuals so each
# forecast carries an uncertainty band. Coverage on the test sessions is
# reported as measured, not promised, because the data regime shifts over
# time. Note: this is split-conformal on absolute residuals, not conformal
# quantile regression; the two methods give different numbers and must not
# be mixed.

# %%
# Block 22: split-conformal intervals from headline-model validation residuals.
conformal = {}
headline_model = {30: "histgb", 60: "rf"}
for h in (30, 60):
    yva = DOM[h]["va"][1]; yte = DOM[h]["te"][1]
    pva = val_preds[(h, headline_model[h])]; pte = test_preds[(h, headline_model[h])]
    resid = np.abs(yva - pva)
    level_q = min(1.0, math.ceil((len(resid) + 1) * 0.90) / len(resid))
    q = float(np.quantile(resid, level_q, method="higher"))
    cov = float(np.mean(np.abs(yte - pte) <= q))
    conformal[str(h)] = {"method": "split-conformal absolute-residual (NOT round-4 CQR)",
                         "model": headline_model[h], "target_coverage": 0.90,
                         "half_width_level_points": round(q, 6),
                         "mean_width_level_points": round(2 * q, 6),
                         "test_coverage_measured": round(cov, 6),
                         "n_val": int(len(yva)), "n_test": int(len(yte))}
    print(f"h={h}: 90% interval half-width {q:.1f} points, measured test coverage {cov:.3f}")
print(json.dumps(conformal, indent=2))

# %% [markdown]
# ## Block 23 - Isolation Forest anomaly scoring
#
# Isolation Forest is unsupervised and returns a score for each test window;
# a score below zero is flagged. The domestic data has no ground-truth
# anomaly labels, so no detection accuracy can be computed. Only the
# protocol, the scores and the flagged count are reported. Protocol note:
# windows are built from the uncleaned frame (negative temperatures
# retained), which is the protocol behind the flagged count of 392.

# %%
# Block 23: Isolation Forest protocol - scaler fit on train only.
scaler = StandardScaler().fit(train_ns[IF_FEATURES])
forest = IsolationForest(n_estimators=200, contamination=0.05, random_state=42)
forest.fit(scaler.transform(train_ns[IF_FEATURES]))
scores = forest.decision_function(scaler.transform(test_ns[IF_FEATURES]))
flagged = int((scores < 0).sum())
if_proof = {
    "protocol": "sessions 0-3 train (5803 windows), 4-6 test (3720); "
                "features water_level,temperature,tds,turbidity,pump_status; "
                "windows from df (negative temperatures retained); "
                "scaler fit on train only; IsolationForest(200 trees, "
                "contamination=0.05, random_state=42); flagged = score < 0",
    "train_rows": int(len(train_ns)), "test_rows": int(len(test_ns)),
    "flagged_score_below_0": flagged,
    "flagged_pct": round(100 * flagged / len(test_ns), 2),
    "score_min": round(float(scores.min()), 4),
    "score_median": round(float(np.median(scores)), 4),
    "score_max": round(float(scores.max()), 4),
    "accuracy": "NOT COMPUTABLE - no ground-truth anomaly labels in domestic data",
}
print(json.dumps(if_proof, indent=2))
print("Check: reference flagged = 392 ->", "PASS" if flagged == 392 else f"WARN got {flagged}")

# %% [markdown]
# ## Block 24 - Envelope rules
#
# Deterministic envelope rules (level, TDS, turbidity and temperature
# limits) produce the user-facing alerts. The Isolation Forest score is
# logged as supporting evidence. The overlap between the two is reported.

# %%
# Block 24: envelope rules and overlap with Isolation Forest flags.
def envelope(d):
    return ((d.water_level < 20) | (d.water_level > 85) | (d.tds > 450)
            | (d.turbidity >= 5) | (d.temperature > 45)).to_numpy()
env = envelope(test_ns); if_flag = scores < 0
envelope_stats = {
    "test_rows": int(len(test_ns)),
    "if_flagged": int(if_flag.sum()), "if_flag_rate": round(float(if_flag.mean()), 4),
    "envelope_flagged": int(env.sum()), "envelope_flag_rate": round(float(env.mean()), 4),
    "both_flagged": int((if_flag & env).sum()),
    "either_flagged": int((if_flag | env).sum()),
}
print(json.dumps(envelope_stats, indent=2))

# %% [markdown]
# ## Block 25 - Synthetic fault injection (labelled)
#
# Faults are injected into a copy of the test windows to check which method
# reacts. The injected labels are synthetic, so the resulting rates are not
# real-world anomaly accuracy. Protocol note: injection uses the 3,720
# Isolation Forest test windows.

# %%
# Block 25: inject synthetic faults into a copy of the test windows.
inj = test_ns[IF_FEATURES].copy().reset_index(drop=True)
labels = np.zeros(len(inj), bool)
r = np.random.default_rng(1)
idx = r.choice(len(inj), 300, replace=False); labels[idx] = True
inj.loc[idx[:100], "tds"] += 800
inj.loc[idx[100:200], "water_level"] += 25
inj.loc[idx[200:], "turbidity"] += 6
iscore = forest.decision_function(scaler.transform(inj)) < 0
ienv = envelope(inj)
def rates(pred):
    return {"detection_rate_injected_synthetic": round(float(pred[labels].mean()), 4),
            "false_flag_rate_clean": round(float(pred[~labels].mean()), 4)}
fault_injection = {"protocol": "Isolation Forest test windows, n=3720",
                   "n_injected_synthetic": 300,
                   "if": rates(iscore), "envelope": rates(ienv),
                   "or": rates(iscore | ienv), "and": rates(iscore & ienv),
                   "note": "Synthetic labels only - not real anomaly accuracy"}
print(json.dumps(fault_injection, indent=2))

# %% [markdown]
# ## Block 26 - Synthetic twin (recorded summary, labelled)
#
# A larger labelled synthetic twin dataset (75 days) was evaluated
# separately. Mixing it with the domestic data made domestic performance
# worse, so it is used only for method testing and future work. The recorded
# summary below is not rerun here.

# %%
# Block 26: recorded synthetic-twin summary (not rerun here).
twin_summary = pd.DataFrame([
    ["Label", "SYNTHETIC_TWIN_V2 on every row"],
    ["Size", "75 days, 1-minute, 108,000 rows"],
    ["Anomaly rows (synthetic labels)", "11.33%"],
    ["Pump duty", "6.07%"],
    ["Level median (clean twin vs domestic)", "54.44 vs 54.36, KS 0.073 (clean subset)"],
    ["Level median (twin, all rows)", "54.05 (differs from clean-subset 54.44; do not mix)"],
    ["Effect on domestic data", "Mixing made results worse - method testing / future work only"],
], columns=["Item", "Recorded value"])
print(twin_summary.to_string(index=False))
print("Source: recorded summary, not rerun here.")

# %% [markdown]
# ## Block 27 - Simulated sensors (local only)
#
# Simulated sensor payloads are for local testing only and are labelled as
# simulation. They must never be sent to the live backend, where the
# simulation label would not be stored and a simulated reading could help
# authorise a real pump command. This block contains no network or pump
# code.

# %%
# Block 27: local simulated-sensor demo. No network and no pump code.
rng_sim = np.random.default_rng(42)
level_sim = 55.0
print("SIMULATION (local only) - first 3 payloads:")
for seq in range(3):
    level_sim = float(np.clip(level_sim - 0.06 + rng_sim.normal(0, 0.35), 2, 98))
    payload = {"device_id": "sim-esp32-01", "level_pct": round(level_sim, 2),
               "tds_raw": round(290 + rng_sim.normal(0, 3), 1),
               "turbidity_v": round(max(0.05, 0.8 + rng_sim.normal(0, 0.05)), 3),
               "temp_c": round(22 + rng_sim.normal(0, 0.12), 2), "pump": 0,
               "source": "SIMULATION", "simulation": True, "seq": seq}
    print(json.dumps(payload))
print("Never send simulation to the live backend: the label would not be stored.")

# %% [markdown]
# ## Block 28 - Metrics matrix
#
# All models are compared on the same held-out test sessions. RMSE is the
# typical error in level percentage points. Skill compares each model with
# persistence. Regression results are never expressed as an accuracy
# percentage.

# %%
# Block 28: metrics matrix.
matrix = pd.DataFrame(results)
print(matrix.to_string(index=False))
matrix

# %% [markdown]
# ## Block 29 - Graphs
#
# The same results plotted: RMSE, skill, Isolation Forest scores and
# conformal bands.

# %%
# Block 29: save the four graphs.
plot_df = matrix[matrix.RMSE.notna() & matrix.Horizon.str.contains("min")].copy()
fig, ax = plt.subplots(figsize=(10, 4.6))
labels = plot_df.Horizon + " " + plot_df.Model
ax.barh(labels, plot_df.RMSE,
        color=[GREEN if s > 0 else RED if s < 0 else GREY
               for s in plot_df["Skill vs persistence"]])
ax.set_xlabel("RMSE (level points) - lower is better"); ax.set_title("30/60-minute model error (RMSE)")
ax.invert_yaxis(); fig.tight_layout(); fig.savefig(OUT / "graph_rmse.png", bbox_inches="tight"); plt.close(fig)

skill_df = matrix[matrix["Skill vs persistence"] > -2].copy()
fig, ax = plt.subplots(figsize=(10, 4.6))
ax.barh(skill_df.Horizon + " " + skill_df.Model, skill_df["Skill vs persistence"], color=NAVY)
ax.axvline(0, color=RED); ax.set_xlabel("Skill vs persistence - above 0 beats the baseline")
ax.set_title("Skill vs persistence (linear regression and LSTM are off-scale; see table)")
ax.invert_yaxis(); fig.tight_layout(); fig.savefig(OUT / "graph_skill.png", bbox_inches="tight"); plt.close(fig)

fig, axes = plt.subplots(1, 2, figsize=(11, 4.2))
axes[0].hist(scores[scores >= 0], bins=40, color=NAVY, label="Not flagged")
axes[0].hist(scores[scores < 0], bins=20, color=RED, label="Flagged (score < 0)")
axes[0].axvline(0, color=RED, linestyle="--"); axes[0].legend()
axes[0].set_xlabel("Isolation Forest score"); axes[0].set_ylabel("Rows")
axes[0].set_title(f"Scores: {flagged}/{len(test_ns)} flagged ({100*flagged/len(test_ns):.2f}%)")
axes[1].plot(test_ns["water_level"].to_numpy(), color=GREY, lw=0.7, label="Water level")
idx_f = np.where(scores < 0)[0]
axes[1].scatter(idx_f, test_ns["water_level"].to_numpy()[idx_f], s=8, color=RED, label="Flagged")
axes[1].set_xlabel("Test row (time order)"); axes[1].set_ylabel("Water level %")
axes[1].set_title("Flagged readings over time"); axes[1].legend()
fig.tight_layout(); fig.savefig(OUT / "graph_isolation_forest.png", bbox_inches="tight"); plt.close(fig)

fig, axes = plt.subplots(1, 2, figsize=(11, 4.2), sharex=False)
for ax, h in zip(axes, (30, 60)):
    yte = DOM[h]["te"][1]; pte = test_preds[(h, headline_model[h])]
    q = conformal[str(h)]["half_width_level_points"]
    ax.plot(yte, color=GREY, lw=0.8, label="Actual change")
    ax.plot(pte, color=NAVY, lw=1.0, label="Forecast")
    ax.fill_between(range(len(yte)), pte - q, pte + q, color=NAVY, alpha=0.15,
                    label="90% conformal band")
    ax.set_title(f"{h} min: coverage {conformal[str(h)]['test_coverage_measured']:.3f}")
    ax.set_xlabel("Test sample"); ax.set_ylabel("Level change (points)"); ax.legend(fontsize=8)
fig.tight_layout(); fig.savefig(OUT / "graph_conformal.png", bbox_inches="tight"); plt.close(fig)
print("Graphs saved: graph_rmse.png, graph_skill.png, graph_isolation_forest.png, graph_conformal.png")

# %% [markdown]
# ## Block 30 - Save outputs
#
# Writes the metrics matrix, column guide, JSON summaries, graphs, an HTML
# report and a PDF report into `outputs/`.

# %%
# Block 30: save all outputs - CSV, JSON, table image, HTML and PDF reports.
matrix.to_csv(OUT / "metrics_matrix.csv", index=False)
columns_table.to_csv(OUT / "columns_explained.csv", index=False)
(OUT / "isolation_forest_proof.json").write_text(json.dumps(if_proof, indent=2))
(OUT / "cleaning_audit.json").write_text(json.dumps(cleaning, indent=2))
(OUT / "conformal.json").write_text(json.dumps(conformal, indent=2))
summary = {
    "cleaning": cleaning,
    "sessions_rows": {int(k): int(v) for k, v in df.groupby("session").size().items()},
    "horizon_counts": {str(h): {"train": int(len(DOM[h]["tr"][1])),
                                "val": int(len(DOM[h]["va"][1])),
                                "test": int(len(DOM[h]["te"][1]))} for h in (30, 60)},
    "jitter_chosen_on_validation": {f"h{h}_{n}": chosen[(h, n)]
                                    for h in (30, 60) for n in ("histgb_abs", "rf")},
    "headline_rmse": {str(h): round(headline[h][0], 4) for h in (30, 60)},
    "dr_ensemble_curve_rmse": {str(h): dr_curve[h] for h in (30, 60)},
    "conformal": conformal,
    "isolation_forest": if_proof,
    "envelope": envelope_stats,
    "synthetic_fault_injection": fault_injection,
    "results": results,
    "runtime_seconds": round(time.time() - T_START, 1),
    "versions": {"python": sys.version.split()[0], "sklearn": sklearn.__version__,
                 "pandas": pd.__version__, "numpy": np.__version__},
}
(OUT / "results_summary.json").write_text(json.dumps(summary, indent=2, default=str))

show = matrix.copy()
show["Source"] = show["Source"].map(lambda v: "recorded, not rerun" if "recorded" in v
                                    else "rerun (synthetic pretraining)" if "synthetic" in v else "rerun")
show["RMSE"] = show["RMSE"].map(lambda v: "-" if pd.isna(v) else f"{v:.2f}")
show["Skill vs persistence"] = show["Skill vs persistence"].map(lambda v: f"{v:+.3f}")
fig, ax = plt.subplots(figsize=(13, 0.55 * len(show) + 1.2)); ax.axis("off")
tbl = ax.table(cellText=show.values, colLabels=show.columns, loc="center", cellLoc="center",
               colWidths=[0.09, 0.32, 0.09, 0.15, 0.20, 0.15])
tbl.auto_set_font_size(False); tbl.set_fontsize(8.5); tbl.scale(1, 1.5)
for (r, c), cell in tbl.get_celld().items():
    if r == 0:
        cell.set_facecolor(NAVY); cell.set_text_props(color="white", weight="bold")
ax.set_title("AquaFlow ML metrics - held-out test sessions, RMSE and skill",
             color=NAVY, weight="bold", pad=14)
fig.savefig(OUT / "metrics_matrix.png", bbox_inches="tight"); plt.close(fig)

def img(name): return f'<img src="{name}" style="max-width:100%">'
html = f"""<!DOCTYPE html><html><head><meta charset="utf-8">
<title>AquaFlow ML Report</title><style>
body{{font-family:Arial,sans-serif;max-width:960px;margin:auto;padding:24px;color:#222}}
h1,h2{{color:{NAVY}}} table{{border-collapse:collapse;width:100%}}
th{{background:{NAVY};color:#fff;padding:8px}} td{{border:1px solid #ccc;padding:7px}}
.note{{background:#FFF4E5;border-left:5px solid {RED};padding:12px}}</style></head><body>
<h1>AquaFlow ML Report</h1>
<p><b>Summary:</b> damped persistence is the strongest next-step forecaster
and runs in the live system. At 30-60 minute horizons the tree models beat
persistence but with large absolute error, so they are research results.
The September data is mixed-era and partly formula-derived, not fully real.
Synthetic data is always labelled.</p>
<h2>Column guide</h2>{columns_table.to_html(index=False)}
<h2>Metrics matrix</h2>{show.to_html(index=False)}
<p>RMSE is the typical error in level percentage points. Skill above 0
means better than persistence. Regression is not reported as an accuracy
percentage.</p>
{img("graph_rmse.png")}{img("graph_skill.png")}
<h2>Conformal intervals (90%)</h2><pre>{json.dumps(conformal, indent=2)}</pre>
{img("graph_conformal.png")}
<h2>Isolation Forest</h2>
<div class="note"><b>No accuracy can be computed:</b> the domestic data
has no ground-truth anomaly labels. The protocol and scores follow.</div>
<pre>{json.dumps(if_proof, indent=2)}</pre>
{img("graph_isolation_forest.png")}
<h2>Envelope rules and synthetic fault injection</h2>
<pre>{json.dumps({"envelope": envelope_stats, "fault_injection": fault_injection}, indent=2)}</pre>
<p>Fault injection uses synthetic labels; it is not real anomaly accuracy.</p>
</body></html>"""
(OUT / "ML_REPORT.html").write_text(html, encoding="utf-8")

from matplotlib.backends.backend_pdf import PdfPages
with PdfPages(OUT / "ML_REPORT.pdf") as pdf:
    for name in ["metrics_matrix.png", "graph_rmse.png", "graph_skill.png",
                 "graph_conformal.png", "graph_isolation_forest.png"]:
        im = plt.imread(OUT / name)
        fig = plt.figure(figsize=(11, 11 * im.shape[0] / im.shape[1]))
        plt.imshow(im); plt.axis("off"); pdf.savefig(fig, bbox_inches="tight"); plt.close(fig)

print("Saved outputs:")
for f in sorted(OUT.iterdir()):
    print(" -", f.name)
print(f"Runtime: {time.time() - T_START:.1f} seconds")

# %% [markdown]
# ## Block 31 - Summary and limitations
#
# - The September export is mixed-era and partly formula-derived; it is not
#   fully real sensor data.
# - `predicted_level` is a formula column and is excluded to prevent leakage.
# - Persistence is a strong baseline. The tree models beat it only at
#   30-60 minute horizons, with large absolute error, so they are research
#   results rather than a deployed forecaster.
# - Damped persistence (skill +0.584 at the next step) is the live baseline.
# - The LSTM was evaluated, was unstable, and is not deployed.
# - Isolation Forest flagged 392 of 3,720 test windows (10.54%). With no
#   ground-truth labels, no anomaly accuracy exists to report.
# - Synthetic data is labelled and used only for method testing and
#   pretraining experiments.
# - Machine learning never controls the pump.

# %%
# Block 31: print the closing summary.
print("Persistence is a strong baseline; the tree models beat it only at")
print("30-60 minute horizons, with large error, so they stay research results.")
print("Synthetic data stays labelled. No anomaly accuracy exists without labels.")
