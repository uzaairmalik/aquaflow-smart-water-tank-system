# Submission Checklist — External FYP Portal

**Deadline: Thursday, 31 December 2026.**

**Project:** AquaFlow — Smart Water Tank Monitoring, Quality Detection
and Pump Automation System.
Department of Computer Science, COMSATS University Islamabad,
Abbottabad Campus.

**Team:** Uzair Malik (SP23-BCS-065), Syed Faraz Ahmad Shah
(SP23-BCS-062), Usman Ali Khan (SP23-BCS-064).
**Supervisor:** Ayesha Irshad.

This checklist tracks the department's portal requirements and the
repository's readiness. An item is ticked only when it is actually
done and verifiable; pending work stays unticked, including where a
result has been claimed in project documents but the supporting
evidence has not yet been checked for submission.

## 1. Portal submission (pending)

- [ ] Final thesis PDF uploaded to the FYP portal — the
      supervisor-reviewed, approved and **signed** version. (Thesis
      drafts, similarity reports and supervisor comments are submitted
      through the portal/department channel as required; they are not
      part of this repository.)
- [ ] Similarity index **below 20%** on the final thesis text,
      evidenced by the report for the exact submitted version.
- [ ] AI-detection score **below 20%** on the final thesis text,
      evidenced for the exact submitted version.
- [ ] Public GitHub repository link pasted into the portal
      (this repository: backend, web, IoT firmware, mobile source, ML,
      docs and executables).
- [ ] Repository access granted to **csfyp@cuiatd.edu.pk**
      (GitHub: repository Settings → Collaborators → Add people), as
      the department notice asks for both a public link and access.
- [ ] Final logged-out check: open the repository link in a private
      browser window, confirm it loads without sign-in, and confirm
      the README, docs and executables are visible before submitting.

## 2. Repository contents (verified)

- [x] Repository is public with fresh Git history; no history imported
      from the team's private working repositories.
- [x] Complete component source included: `backend/`, `web/`, `iot/`
      (ESP32 firmware), `mobile/` (Flutter application, v2.0.3),
      `ml/` (notebook, training script, dataset and outputs) and
      `docs/` (including the nine diagram PNGs under `docs/diagrams/`).
- [x] Executables provided: release mobile APKs (v2.0.3, 64-bit and
      32-bit) in `executables/`, with SHA-256 checksums in
      `executables/SHA256SUMS.txt`.
- [x] Secret hygiene: no committed `.env` files, credentials, API keys
      or tokens. Only `.env.example` / `*.example.json` placeholders,
      firmware `REPLACE_ME` placeholders, and build-time
      `--dart-define` configuration are present; `google-services.json`
      and Firebase service-account files are intentionally excluded.
- [x] English only throughout the repository, including notebooks and
      chart labels.
- [x] No thesis drafts, similarity-report material or supervisor
      comments in the repository.
- [x] License position stated: academic project, all rights reserved
      (see `LICENSE`); no open-source license claimed.

## 3. Repository fixes still pending

These are known gaps in the current snapshot. They stay unticked until
the fix is committed and verified from a fresh clone.

- [ ] **Backend model artifacts:** add `backend/lstm_predictor.py` and
      the sanitized `backend/models/` artifacts (ONNX LSTM, Isolation
      Forest / Linear Regression pickles and scalers), and add
      `onnxruntime` to `backend/requirements.txt` — or, alternatively,
      change the backend forecasting implementation and document the
      change. Until then a fresh clone reports ML offline and
      `GET /api/predictions` returns HTTP 503.
- [x] **Web static assets:** dashboard CSS (`web/static/css/`, 6 files)
      and showcase assets (`web/showcase/css/`, `js/`, favicon/og SVG)
      restored from the deployed web repository (2026-12-30).
- [ ] **Forecasting wording reconciliation:** align README, `docs/`,
      thesis and viva material with the implemented backend behaviour
      (ONNX LSTM → Linear Regression fallback → 503; damped persistence
      is an offline benchmark result, not the live forecaster), or
      change the code to match the documents. Do not submit wording
      that claims damped persistence runs live while the code does not
      implement it.
- [ ] **Backend tests:** restore a runnable backend test suite in this
      repository so backend test results quoted in project documents
      are reproducible from the submission repo (the web suite,
      22 tests, and the mobile tests, 15 files, are already included).
- [ ] **Fresh-clone verification:** clone the public repository into a
      clean directory and follow the README quick start for backend,
      web, firmware, mobile and ML; fix or document every step that
      fails before pasting the link into the portal.

## 4. Hardware and live-system verification (pending)

- [ ] Reconnect the ESP32 node (offline at the 30 December 2026 audit;
      last recorded reading 17 December 2026) and confirm fresh
      telemetry reaches the dashboard, or prepare an explicit
      last-deployment narrative for the demo.
- [ ] Flash the current firmware and run an **OFF-first** relay test
      with a person present at the hardware; confirm the backend
      records `ack_status` from the device. Until this passes, relay
      confirmation is described as implemented but not demonstrated.
- [ ] Demonstrate FCM delivery to a physical handset using the shipped
      APK and the production Firebase configuration. Until then, FCM
      is described as dispatch-implemented only.
- [ ] Complete turbidity sensor calibration/validation and verify the
      shipped firmware against it; until then turbidity values are not
      presented as calibrated measurements.
- [ ] Align firmware local auto-OFF threshold (80%) with the
      system-wide 85% threshold, and review the other firmware items
      listed in `iot/README.md` (manual-OFF lock, invalid level sent
      as 0.0%, TLS certificate verification).
- [ ] Warm up the deployed backend/dashboard before any live demo and
      rehearse with the stale-data labelling visible, so cold starts
      and old readings are explained rather than discovered live.

## 5. Claims discipline (applies to thesis, portal text and viva)

- [x] Relay acknowledgement and FCM delivery are **not** claimed as
      demonstrated.
- [x] ML results are reported as RMSE and skill against persistence,
      never as an accuracy percentage; no Isolation Forest accuracy/F1
      is claimed for the unlabelled domestic data.
- [x] The September 2026 training data is described as mixed-era and
      partly formula-derived, not fully real sensor data.
- [x] 30/60-minute horizon models are described as research results
      with large absolute error, not a deployed forecaster or control
      input; pump decisions are threshold/safety rules.
- [ ] Final pass over thesis, slides and portal text to remove any
      stale figures from earlier project phases (for example legacy
      benchmark-dataset scores, old database/hosting names, or
      superseded model metrics) so every number matches the final ML
      evidence pack.
