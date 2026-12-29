# Submission Checklist — External FYP Portal

Deadline: **Thursday, 31 December 2026**.
Project: AquaFlow: Smart Water Tank Monitoring, Quality Detection
and Pump Automation System.
COMSATS University Islamabad, Abbottabad Campus, Department of
Computer Science.

Team: Uzair Malik (SP23-BCS-065), Syed Faraz Ahmad Shah
(SP23-BCS-062), Usman Ali Khan (SP23-BCS-064).
Supervisor: Ayesha Irshad.

## Department requirements

- [ ] Supervisor-signed final thesis PDF uploaded to the portal
      (submitted separately; thesis drafts, Turnitin reports, and
      supervisor comments are **not** part of this repository).
- [ ] Similarity index below 20% and AI writing score below 20%
      on the final thesis text.
- [ ] This repository made **public** on GitHub and its link pasted
      into the portal. Complete code and documentation are included:
      `backend/`, `web/`, `iot/` (firmware), `ml/`, `docs/`,
      `mobile/` (Flutter application source).
- [x] Executable provided: release mobile APKs (v2.0.3) in
      `executables/`, with SHA-256 checksums in
      `executables/SHA256SUMS.txt`. (APK is built from the Flutter
      application source maintained by Syed Faraz Ahmad Shah; see
      `mobile/README.md`.)
- [ ] Repository access granted to **csfyp@cuiatd.edu.pk**
      (GitHub web UI step: repository Settings → Collaborators →
      Add people). A public repository is readable by anyone; the
      grant is done because the notice asks for both.

## Pre-publication verification (done locally, evidence in commit)

- [x] Fresh Git history; no history imported from private
      repositories.
- [x] Secret scan: no credentials, keys, tokens, `.env` files, or
      private hosts. Only `.env.example` placeholders and firmware
      `REPLACE_ME` placeholders are present.
- [x] Language scan: English only throughout, including notebooks
      and chart labels.
- [x] No thesis drafts, Turnitin material, or supervisor comments.
- [x] Claims match evidence: relay acknowledgement implemented but
      not yet demonstrated on hardware; FCM dispatch implemented,
      delivery not claimed; live forecast is damped persistence;
      LSTM evaluated offline and not deployed.

## Known gaps still open

- [ ] Backend `lstm_predictor.py` and model files are not in this
      repository. The import is guarded, so the backend starts and
      reports ML as offline without them; supply them (sanitized)
      for full ML prediction behaviour.
- [x] Flutter application source included under `mobile/`
      (credentials supplied at build time, none hardcoded).
- [x] Release APKs (v2.0.3) provided in `executables/` with checksums.
- [ ] Firmware acknowledgement flash + OFF-first hardware test.
- [ ] Final logged-out check of the public repository link before
      pasting it into the portal.
