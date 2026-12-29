# AquaFlow: Smart Water Tank Monitoring, Quality Detection and Pump Automation System

Final Year Project, Department of Computer Science,
COMSATS University Islamabad, Abbottabad Campus (2023–2027).

AquaFlow monitors household water-tank level and water quality
(TDS, turbidity, temperature), presents live readings on a web
dashboard and a mobile application, raises threshold alerts, and
controls the pump through an ESP32 with backend safety limits:
pump ON is rejected at or above 85% level, on stale readings older
than 120 seconds, or when no reading exists; OFF is always allowed;
accepted commands auto-expire after 2 minutes.

## Team

| Member | Responsibility |
| --- | --- |
| Uzair Malik (SP23-BCS-065) | Backend API, web dashboard, machine learning, server deployment |
| Syed Faraz Ahmad Shah (SP23-BCS-062) | Flutter mobile application |
| Usman Ali Khan (SP23-BCS-064) | Hardware: ESP32, sensors and relay |
| Ayesha Irshad | Supervisor / corresponding author |

## Repository structure

```text
aquaflow-smart-water-tank-system/
├── backend/          Flask API: sensor ingestion, pump commands,
│                     relay acknowledgement status, alerts, storage
├── web/              Flask web dashboard: live level and quality,
│                     pump control, alerts, history, predictions
├── iot/              ESP32 sketch: sensors, relay, command polling,
│                     acknowledgement reporting (credentials are
│                     placeholders — set your own locally)
├── mobile/           Flutter application: live readings, pump
│                     control, alerts, history, notifications
├── executables/      Release mobile APKs (v2.0.3) with SHA-256 checksums
├── ml/               Forecasting and anomaly-scoring notebook,
│                     training script, dataset, and results
└── docs/             Architecture, API reference, setup guide,
                      testing summary, and diagrams
```

The Flutter mobile application by Syed Faraz Ahmad Shah is included
under `mobile/`; its release APKs (v2.0.3, 64-bit and 32-bit) are
provided in `executables/` with SHA-256 checksums in
`executables/SHA256SUMS.txt`.

## How the system fits together

```text
ESP32 + sensors --(HTTPS, device key)--> Backend API --> TiDB Cloud
                                              ^   |       (MySQL-compatible)
Web dashboard --------------------------------+   |
Flutter app --------------------------------------+--> FCM dispatch
ML: offline training/evaluation; live forecast = damped persistence
```

## Quick start

Each component has its own README with full instructions. In short:

1. **Backend** — copy `backend/.env.example` to `.env`, fill in your
   own database and key values, `pip install -r requirements.txt`,
   then `python app.py`.
2. **Web** — copy `web/.env.example` to `.env`, point `BACKEND_URL`
   at the backend, `pip install -r requirements.txt`, then
   `python app.py`.
3. **Firmware** — open `iot/AquaFlow-ESP32.ino` in the
   Arduino IDE, replace the `REPLACE_ME` placeholders with your own
   Wi-Fi and device-key values in your local copy only, and flash.
4. **ML** — open `ml/AquaFlow_ML.ipynb` in Jupyter or Google Colab
   and run all cells; or run `python ml/train.py`.

Never commit a filled-in `.env`, a real API key, or real
Wi-Fi/device credentials. Only the `.env.example` placeholder files
belong in Git.

## Machine learning summary

- Live forecasting uses **damped persistence**, an untrained baseline
  (skill +0.584 at the 1-step horizon on held-out sessions).
- Horizon models evaluated on held-out domestic sessions:
  30-minute HistGradientBoosting with jitter, skill **+0.715**,
  RMSE 16.19 level-points; 60-minute Random Forest with jitter,
  skill **+0.825**, RMSE 15.38 level-points. These are research
  results with large absolute error, not a deployed forecaster.
- A trained LSTM was evaluated offline, was unstable, and is **not**
  deployed live.
- Isolation Forest anomaly scoring flagged **392 of 3,720** held-out
  rows (10.54%). It is unsupervised with no labels, so only scores
  and flags are reported — never a detection accuracy.
- Regression quality is reported as RMSE and skill against the
  baseline, never as an "accuracy %".

See `ml/README.md` for data provenance, protocol, and limitations.

## Honest status notes

- Pump command dispatch is implemented end to end, and the backend
  and web dashboard support relay acknowledgement (`ack_status`).
  The firmware in this repository reports the acknowledgement after
  switching the relay; a live hardware acknowledgement test is
  still pending, so it is not claimed as demonstrated.
- FCM notification dispatch is implemented; handset delivery is not
  claimed as demonstrated.
- The mobile application (v2.0.3) shows pump confirmation only on a
  backend relay acknowledgement (`ack_status`); a pump change seen
  only in live readings is labelled separately.

## Documentation

- [Architecture](docs/architecture.md)
- [API reference](docs/api-reference.md)
- [Hardware](docs/hardware.md)
- [Machine learning](docs/machine-learning.md)
- [Setup guide](docs/setup-guide.md)
- [User manual](docs/user-manual.md)
- [Testing summary](docs/testing-summary.md)
- [Diagrams](docs/diagrams/README.md)

## License

Academic project — see [LICENSE](LICENSE). All rights reserved by
the authors; published for Final Year Project evaluation.
