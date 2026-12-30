# AquaFlow — Smart Water Tank Monitoring, Quality Detection and Pump Automation System

**Final Year Project — Department of Computer Science, COMSATS University
Islamabad, Abbottabad Campus**

AquaFlow monitors household water-tank level and water quality
(temperature, TDS and turbidity), presents readings on a web dashboard
and a Flutter mobile application, raises threshold alerts, and controls
the pump through an ESP32 node under backend safety limits. Machine
learning is used for level forecasting and anomaly scoring; pump
decisions themselves are made by deterministic safety rules, never by a
model.

> **Status at a glance (30 December 2026):** the cloud backend, web
> dashboard and mobile application are implemented and were deployed
> during the project. The ESP32 node was offline at the final audit —
> its last recorded reading was on **17 December 2026** — so live
> telemetry is not currently being received. Relay acknowledgement and
> push-notification delivery are implemented in code but have **not yet
> been demonstrated end to end on hardware / a handset**. See
> [Honest limitations](#honest-limitations) before quoting any result
> from this repository.

## Contents

- [Overview](#overview)
- [Architecture](#architecture)
- [Features by component](#features-by-component)
- [Technology stack](#technology-stack)
- [Repository structure](#repository-structure)
- [Quick start](#quick-start)
- [Deployment](#deployment)
- [Machine learning — honest summary](#machine-learning--honest-summary)
- [Testing](#testing)
- [Team](#team)
- [Honest limitations](#honest-limitations)
- [Documentation](#documentation)
- [License](#license)

## Overview

A household overhead tank is easy to forget: it overflows, runs dry, or
its water quality degrades unnoticed. AquaFlow addresses this with four
cooperating parts:

1. **Sensing and actuation (ESP32).** An ESP32 node measures tank level
   (ultrasonic), water temperature (DS18B20) and TDS, with a turbidity
   sensor path on an ADC pin (calibration pending — see limitations).
   Every 15 seconds it posts telemetry to the backend over HTTPS with a
   shared device key, polls for pump commands, drives the pump relay,
   and reports a relay acknowledgement (ACK) after executing a command.
2. **Backend API (Flask).** The backend validates and stores readings,
   applies a deterministic safety envelope (level 20–85%, temperature,
   TDS and turbidity thresholds) that owns the user-facing anomaly flag
   and alerts, scores each reading with an Isolation Forest in
   shadow/log-only mode, produces short-horizon level forecasts (see
   the forecasting note below), arbitrates pump commands with safety
   guards, records relay ACKs, and dispatches Firebase Cloud Messaging
   (FCM) notifications to registered devices.
3. **Web dashboard (Flask + Jinja2).** An authenticated operator portal
   showing current level and quality, history, predictions, alerts and
   pump control, with explicit live/stale labelling when telemetry is
   old. Pump confirmation is shown only from a backend relay ACK, never
   optimistically.
4. **Mobile application (Flutter, v2.0.3).** Live readings, pump
   control, history, quality, predictions, alerts and notifications,
   with Firebase Authentication and Firestore user profiles. Release
   APKs are provided in [`executables/`](executables/) with SHA-256
   checksums.

**Pump safety rules (backend-enforced):** a pump **ON** command is
rejected when the level is at or above 85%, when the latest reading is
stale (older than 120 seconds), when no reading exists, or when another
ON command is already pending. **OFF is always allowed** and cancels a
pending ON. Accepted commands auto-expire after 2 minutes. The firmware
also applies local automatic control and a fail-safe OFF on invalid
commands or unavailable clock.

## Architecture

![AquaFlow system architecture](docs/diagrams/architecture.png)

```text
ESP32 + sensors ──HTTPS + device key, 15 s──▶ Flask backend API ──▶ TiDB Cloud
      ▲  relay + ACK                              │  ▲               (MySQL-compatible)
      └──────────── command polling, 15 s ────────┘  │
Web dashboard (Flask, Azure) ────────────────────────┤
Flutter app (Firebase Auth/Firestore, FCM) ──────────┘
Backend ──▶ Firebase Cloud Messaging (dispatch to registered tokens)
ML: offline training/evaluation in ml/; backend forecasting as
    implemented in code (ONNX LSTM → Linear Regression fallback)
```

Further diagrams, verified against the files in this repository:

| Diagram | File |
| --- | --- |
| System architecture | [`docs/diagrams/architecture.png`](docs/diagrams/architecture.png) |
| Deployment | [`docs/diagrams/deployment.png`](docs/diagrams/deployment.png) |
| Use case | [`docs/diagrams/use-case.png`](docs/diagrams/use-case.png) |
| Activity | [`docs/diagrams/activity.png`](docs/diagrams/activity.png) |
| Sequence (telemetry and pump control) | [`docs/diagrams/sequence.png`](docs/diagrams/sequence.png) |
| Class | [`docs/diagrams/class.png`](docs/diagrams/class.png) |
| Package | [`docs/diagrams/package.png`](docs/diagrams/package.png) |
| Entity–relationship | [`docs/diagrams/er.png`](docs/diagrams/er.png) |
| Hardware circuit | [`docs/diagrams/circuit.png`](docs/diagrams/circuit.png) |

See [`docs/diagrams/README.md`](docs/diagrams/README.md) for thesis
figure cross-references. A few diagram labels predate final
implementation changes (for example the earlier database name); where a
label disagrees with [`docs/architecture.md`](docs/architecture.md) or
this README, the text documentation is the source of truth. The current
production database is TiDB Cloud; Aiven MySQL was used historically.

## Features by component

### IoT firmware — [`iot/`](iot/)

- Ultrasonic level measurement with tank calibration constants,
  temperature-compensated TDS, DS18B20 temperature, relay control,
  status LEDs and buzzer.
- Telemetry POST and command polling every 15 seconds; commands older
  than 120 seconds or already executed are ignored, and the last
  executed command ID persists across reboots.
- Relay ACK reporting after switching, with up to 3 retries.
- Fail-safe pump OFF on invalid command data or unavailable clock.
- All credentials in the published sketch are `REPLACE_ME`
  placeholders; real values belong only in a local copy.

### Backend API — [`backend/`](backend/)

- Sensor ingestion with strict validation (types, ranges, finite
  values) and per-caller rate limiting; device-key authentication
  (constant-time comparison, fail-closed if unset) on ingest, command
  and mutation endpoints.
- Deterministic envelope alerting with cooldowns; Isolation Forest
  anomaly scoring on every reading (shadow/log-only — it does not own
  the user-facing flag).
- Pump-command arbitration with the safety rules above, command expiry,
  and idempotent ACK recording (`relay_confirmed`, `relay_mismatch`,
  `relay_not_confirmed`).
- Dashboard, history, alerts, predictions and FCM token-registration
  endpoints. See [`backend/README.md`](backend/README.md) and
  [`docs/api-reference.md`](docs/api-reference.md).
- **Model artifacts:** `lstm_predictor.py` and pinned dependencies
  (including `onnxruntime`) are included; the binary artifacts under
  `backend/models/` (ONNX + pickles, ~3.6 MB) are added separately —
  see [`backend/models/README.md`](backend/models/README.md). Until
  they are present a fresh clone starts with ML reported offline and
  the predictions endpoint returns HTTP 503.

### Web dashboard — [`web/`](web/)

- Pages for overview, dashboard, water quality, predictions, history,
  pump control, alerts, system overview, settings, login/registration,
  and a clearly labelled static showcase/demo page.
- Own user authentication with signed tokens, revocation, login
  rate-limiting/lockout, CSRF protection and security headers.
- Last-known data is painted with explicit live/stale labelling;
  backend timeouts and caching keep the portal responsive when the
  backend is waking up.
- All dashboard CSS and showcase CSS/JS assets are included, so a
  fresh clone renders styled.

### Mobile application — [`mobile/`](mobile/) and [`executables/`](executables/)

- Flutter app v2.0.3 (build 15): dashboard, control, history, quality,
  predictions, alerts/notifications and settings.
- Firebase Authentication, Firestore user profiles, FCM registration
  and background polling.
- Pump state is shown as confirmed only on a backend relay ACK; a
  change seen only in live readings is labelled separately.
- Configuration is supplied at build time via `--dart-define`;
  `google-services.json` is intentionally not committed.
- Release APKs (64-bit and 32-bit) with SHA-256 checksums are in
  [`executables/`](executables/).

### Machine learning — [`ml/`](ml/)

- Reproducible notebook and training script over the project's domestic
  tank dataset, with session-based (never random) train/test splits,
  leakage controls, baseline comparisons, horizon models, conformal
  intervals and Isolation Forest scoring.
- Results are reported as RMSE and skill against a persistence
  baseline — never as an "accuracy %". See the honest summary below.

## Technology stack

| Layer | Technology |
| --- | --- |
| Firmware | ESP32, Arduino core (C++), ArduinoJson, OneWire / DallasTemperature |
| Sensors / actuation | Ultrasonic level sensor, DS18B20 temperature, TDS (ADC), turbidity (ADC, calibration pending), relay module |
| Backend API | Python, Flask, Gunicorn, mysql-connector-python |
| Database | TiDB Cloud (MySQL-compatible); Aiven MySQL historically |
| Web dashboard | Python, Flask, Jinja2, Flask-WTF, vanilla JavaScript, Chart.js |
| Mobile app | Flutter / Dart, Firebase Authentication, Cloud Firestore, FCM |
| Machine learning | NumPy, pandas, scikit-learn, Matplotlib; ONNX Runtime for the backend LSTM; Google Colab / Jupyter for training |
| Notifications | Firebase Cloud Messaging (dispatch implemented; handset delivery not yet demonstrated) |
| Deployment | Render (backend API), Microsoft Azure Web Apps (web dashboard), TiDB Cloud (database), Firebase (auth, Firestore, FCM) |

## Repository structure

```text
aquaflow-smart-water-tank-system/
├── backend/          Flask API: ingestion, envelope alerts, pump
│                     commands and relay ACK, predictions, FCM dispatch
├── web/              Flask web dashboard: monitoring, quality, history,
│                     predictions, alerts, pump control, showcase demo
├── iot/              ESP32 firmware sketch and wiring/setup notes
├── mobile/           Flutter application source (v2.0.3)
├── ml/               Forecasting/anomaly notebook, training script,
│                     dataset, data card and recorded outputs
├── docs/             Architecture, API reference, hardware, ML, setup
│                     guide, user manual, testing summary, diagrams/
├── executables/      Release mobile APKs (v2.0.3) + SHA256SUMS.txt
├── README.md         This file
├── SUBMISSION_CHECKLIST.md
└── LICENSE           Academic project — all rights reserved
```

## Quick start

Each component has its own README with full instructions. In short:

### Backend

```bash
cd backend
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env    # fill in your own database and key values
python app.py           # or: gunicorn app:app
```

Configuration is read from the environment; see
[`backend/.env.example`](backend/.env.example) for the full list
(database host/port/user/password/name and TLS options, `DEVICE_API_KEY`,
Firebase service-account settings, `PORT`). Note the model-file gap
described above: without `lstm_predictor.py` and `models/`, ML
prediction endpoints report the models as offline.

### Web dashboard

```bash
cd web
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env    # set SECRET_KEY, BACKEND_URL, WEB_API_KEY, …
cp settings.example.json settings.json   # optional UI thresholds
python app.py
```

See [`web/.env.example`](web/.env.example). Keep
`AQUAFLOW_ALLOW_REGISTRATION=0` on any public deployment and
`AQUAFLOW_COOKIE_SECURE=1` behind HTTPS.

### Firmware (ESP32)

1. Install the Arduino IDE with the ESP32 board core and the libraries
   ArduinoJson, OneWire and DallasTemperature.
2. In your **local** copy of `iot/AquaFlow-ESP32.ino`, replace the
   `REPLACE_ME` Wi-Fi, device-key and backend-host placeholders with
   your own values. Never commit real values.
3. Re-measure the tank calibration constants for your tank, select the
   board/port, flash, and watch the serial monitor at 115200 baud.

Safety: a person must be present at the hardware during any pump test,
the tank and relay wiring must be checked first, and the first command
in any test session must be OFF. See [`iot/README.md`](iot/README.md).

### Mobile application

```bash
cd mobile
flutter pub get
flutter run \
  --dart-define=AQUAFLOW_API_BASE_URL=https://your-backend.example.com/api \
  --dart-define=AQUAFLOW_API_KEY=your-device-key \
  --dart-define=AQUAFLOW_ADMIN_EMAIL=admin@example.com
```

Place your own `google-services.json` in `mobile/android/app/` locally;
it is intentionally not committed. Prebuilt release APKs are in
[`executables/`](executables/) — verify them against
`executables/SHA256SUMS.txt` before installing. See
[`mobile/README.md`](mobile/README.md).

### Machine learning

```bash
cd ml
pip install -r requirements.txt
python train.py         # full training/evaluation, writes outputs/
python make_charts.py   # charts from outputs/
```

Or open `ml/AquaFlow_ML.ipynb` in Jupyter or Google Colab and run all
cells. Read the dataset card in `ml/data/README.md` before using the
data. See [`ml/README.md`](ml/README.md).

**Secrets:** never commit a filled-in `.env`, a real API/device key,
Wi-Fi credentials, a Firebase service-account file or
`google-services.json`. Only the `.env.example` / `*.example.json`
placeholder files belong in Git.

## Deployment

The system was deployed during the project as follows. These are the
deployment targets and configuration shape; live URLs and credentials
are intentionally not published here, and the ESP32 node was offline at
the final audit (last reading 17 December 2026), so a deployed instance
may show stale, last-known data with explicit stale labelling.

| Component | Deployment | Notes |
| --- | --- | --- |
| Backend API | Render (Flask + Gunicorn, health check `/api/health`) | Free-tier cold starts are possible; environment variables (database, device key, Firebase) are set in the host dashboard, never in Git |
| Web dashboard | Microsoft Azure Web Apps (Python, deployed from the project's web repository) | A Render configuration was also prepared as an alternative host |
| Database | TiDB Cloud (MySQL-compatible, TLS) | Migrated from Aiven MySQL, which is historical only |
| Auth / profiles / push | Firebase (Authentication, Cloud Firestore, FCM) | Mobile `google-services.json` and the backend service account are supplied outside Git |
| ML training | Google Colab / local Jupyter | Offline only; no model is trained in production |

## Machine learning — honest summary

This section distinguishes three things that are easy to confuse:
**what the backend code implements**, **what the offline experiments
found**, and **what is not claimed**.

### Forecasting as implemented in the backend

The backend forecasting path, as written in `backend/app.py`, is:

1. **ONNX LSTM first** — when `lstm_predictor.py` and the model
   artifacts in `models/` are present, ingest and
   `GET /api/predictions` use the LSTM (a 6-step, roughly 54-second
   rollout with pump-ON/OFF scenarios).
2. **Linear Regression fallback** — if the LSTM is unavailable but the
   scikit-learn artifacts are present, the Linear Regression model is
   used.
3. **HTTP 503 otherwise** — if no model artifacts are present, the
   predictions endpoint reports the models as offline. That is the
   state of a fresh clone of this repository snapshot, because the
   model files are not included here (see limitations).

There is **no damped-persistence implementation in the backend code**.
Damped persistence is an offline benchmark result (below), not the live
forecaster, and this README does not claim otherwise. Reconciling the
deployed forecasting behaviour with the offline evidence — either by
shipping the model artifacts with this repository or by changing the
backend to serve the benchmark forecaster — is an open item recorded in
[`SUBMISSION_CHECKLIST.md`](SUBMISSION_CHECKLIST.md).

### Offline results (domestic data, held-out sessions)

Data: a September 2026 domestic export (28–30 September, 9,594 rows,
~9-second cadence, 7 sessions). It **mixes recording eras and includes
formula-derived values, so it is not fully real sensor data**; the
formula-derived `predicted_level` column and legacy anomaly columns are
excluded from every feature list to prevent leakage. Splits are by
recording session, never random. Skill is measured against persistence
(predicting no change); above 0 beats the baseline.

| Horizon | Model | RMSE (level points) | Skill vs persistence |
| --- | --- | ---: | ---: |
| ~9 s (next step) | Persistence (baseline) | 0.337 | 0 |
| ~9 s | Damped persistence, k = 0.70 (offline benchmark) | 0.217 | **+0.584** |
| ~9 s | Linear Regression | 2.484 | −53.31 (failed) |
| ~9 s | LSTM, 5 seeds (recorded frozen rerun) | — | −277.26 ± 205.34 (unstable) |
| 30 min | HistGradientBoosting + jitter, 5 seeds | 16.19 recorded / 16.53 rerun | +0.715 / +0.702 |
| 60 min | Random Forest + jitter, 5 seeds | 15.38 recorded / 15.42 rerun | +0.825 / +0.824 |

Reading these honestly:

- **At the next-step horizon, persistence beats the trained models on
  domestic data.** The level barely moves in ~9 seconds. Damped
  persistence (following 70% of the recent trend) is the best
  next-step forecaster found offline; Linear Regression failed because
  the pump effect changed between recording regimes, and the LSTM was
  unstable across seeds on this small dataset. This is precisely why
  the backend's implemented LSTM → Linear Regression chain should not
  be described as validated by the domestic experiments.
- **The 30/60-minute tree models are research results, not a deployed
  forecaster.** Their skill is positive, but RMSE of roughly 15–16
  level points (and 90% conformal half-widths of about ±36 / ±41
  points) is far too large for control decisions. Domain-randomized
  synthetic pretraining improved skill further in experiments; it
  remains research only, and synthetic data is never presented as real
  readings.
- **Anomaly scoring is shadow-only.** Isolation Forest flagged
  **392 of 3,720** held-out domestic windows (10.54%). There are no
  ground-truth labels, so no detection accuracy or F1 is claimed for
  domestic data; deterministic envelope rules produce the user-facing
  alerts. (Benchmark-dataset results from earlier project phases, such
  as SWaT, invert the model ranking and must not be quoted as domestic
  performance.)
- Regression quality is reported as RMSE and skill, never as an
  "accuracy %". Legacy training-file scores stored with older model
  artifacts are labelled as such and are not current claims.

See [`ml/README.md`](ml/README.md) and
[`docs/machine-learning.md`](docs/machine-learning.md) for protocol,
provenance and limitations. The honest next step is a longer run of
clean, calibrated data from one tank, after which the same pipeline can
be rerun unchanged.

## Testing

- **Web dashboard:** `web/tests/test_backend_security.py` contains 22
  test functions covering authentication/security behaviour; run with
  `python -m pytest tests/` from `web/` (requires `pytest`).
- **Mobile application:** 15 unit/widget test files under
  `mobile/test/`; run with `flutter test`.
- **Backend:** a backend test suite is **not included in this
  repository snapshot**, so backend test counts quoted in project
  documents cannot be reproduced from this repository alone. Restoring
  a runnable backend suite is an open checklist item.
- **Hardware:** pump switching was observed in team testing, but a
  relay ACK from the physical ESP32 and FCM delivery to a handset have
  not yet been demonstrated end to end (see limitations). Any further
  pump test must be OFF-first with a person present at the hardware.

See [`docs/testing-summary.md`](docs/testing-summary.md) for the project
testing record, read together with the caveats above.

## Team

| Member | Registration | Responsibility |
| --- | --- | --- |
| Uzair Malik | SP23-BCS-065 | Backend API, web dashboard, machine learning, server deployment |
| Syed Faraz Ahmad Shah | SP23-BCS-062 | Flutter mobile application |
| Usman Ali Khan | SP23-BCS-064 | Hardware: ESP32, sensors and relay |
| Ayesha Irshad | — | Supervisor |

Department of Computer Science, COMSATS University Islamabad,
Abbottabad Campus.

## Honest limitations

- **ESP32 offline.** At the final audit on 30 December 2026 the node
  was offline and the last recorded sensor reading was from
  **17 December 2026**. Deployed pages therefore show last-known data
  (labelled stale), and any forecast shown is based on old data until
  the node is reconnected and fresh readings arrive.
- **Relay ACK not yet hardware-demonstrated.** ACK handling is
  implemented in the firmware, backend and clients, and pump switching
  was observed in testing, but no ACK from the physical device has yet
  been recorded end to end. Pump confirmation must be described as
  dispatch-only until an OFF-first hardware test demonstrates it.
- **FCM delivery not yet demonstrated.** The backend implements FCM
  dispatch and token registration/pruning; delivery to a handset has
  not been demonstrated and is not claimed.
- **Turbidity calibration pending.** The turbidity sensor path is wired
  to the ESP32 (GPIO 35), but calibrated, validated NTU measurement has
  not been demonstrated; turbidity values must not be presented as
  calibrated measurements, and water-quality conclusions should rest on
  the calibrated level/temperature/TDS readings until turbidity
  calibration is completed and the shipped firmware is verified against
  it.
- **September training data is mixed-era.** The ML dataset mixes
  recording eras and includes formula-derived values; it is not fully
  real sensor data (see the ML summary and `ml/data/README.md`).
- **Model artifacts.** Binary model files under `backend/models/`
  are added separately (see `backend/models/README.md`); until then
  predictions return 503 from a fresh clone. This is an open item in
  [`SUBMISSION_CHECKLIST.md`](SUBMISSION_CHECKLIST.md).
- **Forecasting wording vs code.** Earlier project documents described
  damped persistence as the live forecaster; the backend code implements
  ONNX LSTM → Linear Regression → 503 with no damped persistence. This
  README describes the code as implemented, and the discrepancy is
  recorded as an open reconciliation item rather than papered over.
- **Firmware verification.** The shipped sketch reads turbidity on
  GPIO 35 with the team's bench calibration constants, aligns
  auto-OFF with the 85% envelope, locks manual OFF against auto-ON,
  and fails safe (pump OFF, no fabricated telemetry) on invalid
  level/temperature. It has not yet been compile-verified in this
  repository's CI (there is none) nor demonstrated end-to-end on
  hardware after the latest safety fixes — see `iot/README.md`
  test checklist. TLS certificate verification is not enabled
  (`setInsecure()`), a known limitation.

- **Security scope.** Backend read endpoints (latest/history/dashboard/
  predictions/alerts) are unauthenticated, which was acceptable for a
  supervised demo but is a privacy/abuse risk for any wider deployment.
  Web user/settings state is stored in JSON files rather than a
  database, which is fragile on ephemeral hosts. The shared device key
  is also embedded in the mobile build via `--dart-define`; treat it as
  a demo-grade shared secret, not per-device credentials.
- **Showcase is a demo.** The web showcase page includes simulator/
  mock visuals and must never be confused with live telemetry.

## Documentation

- [Architecture](docs/architecture.md)
- [API reference](docs/api-reference.md)
- [Hardware](docs/hardware.md)
- [Machine learning](docs/machine-learning.md)
- [Setup guide](docs/setup-guide.md)
- [User manual](docs/user-manual.md)
- [Testing summary](docs/testing-summary.md)
- [Diagrams](docs/diagrams/README.md)
- Component READMEs: [backend](backend/README.md) ·
  [web](web/README.md) · [iot](iot/README.md) ·
  [mobile](mobile/README.md) · [ml](ml/README.md)
- [Submission checklist](SUBMISSION_CHECKLIST.md)

## License

Academic project — see [`LICENSE`](LICENSE). No open-source license has
been chosen for this repository: all rights are reserved by the authors
(Uzair Malik, Syed Faraz Ahmad Shah and Usman Ali Khan), and the code is
published for Final Year Project evaluation. No part of it may be
copied, redistributed or used commercially without written permission
from the authors, unless the team later adopts a license and updates
this section.
