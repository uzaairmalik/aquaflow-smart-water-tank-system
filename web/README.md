# AquaFlow Web Portal

Flask web dashboard for the AquaFlow household water-tank monitor. It
renders the monitoring/control pages, handles user login/registration, and
proxies data and pump commands to the backend API (see `../backend/`). The
production database behind the backend is TiDB Cloud (MySQL-compatible;
Aiven was the historical database for an earlier export only).

## Setup

```bash
cd web
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env   # then fill in your own values
cp settings.example.json settings.json   # optional UI thresholds
python app.py          # or: gunicorn app:app
```

Tests (require `pytest`): `python -m pytest tests/`. The test file uses
clearly labelled test-only dummy credentials; they are fixtures, not real
secrets.

## Environment variables

See `.env.example`. All secrets come from the environment; none are
hardcoded, and the app refuses to start without `SECRET_KEY`. Key
variables: `SECRET_KEY` (session/token signing), `BACKEND_URL` and
`WEB_API_KEY` (backend API access, sent as `X-API-Key`),
`AQUAFLOW_CORS_ORIGINS`, `AQUAFLOW_ALLOW_REGISTRATION` (keep `0` on a
public deployment), `AQUAFLOW_COOKIE_SECURE` (`1` behind HTTPS),
`AQUAFLOW_USERS_FILE` / `AQUAFLOW_REVOKED_TOKENS_FILE` (optional local
state locations), backend timeout/cache tuning, and `PORT`.

`settings.json` holds only UI thresholds/preferences (no secrets); it is a
runtime file, so this repo ships `settings.example.json` instead.

## Pages and features

- Pages: overview (`/`), dashboard, water quality, predictions, history,
  pump control, alerts, system overview, settings, login/register, and a
  static showcase page (`/showcase`, source in `showcase/index.html`).
- JSON APIs under `/api/web/*` (current reading, history, predictions,
  command, alerts, FCM token, commands, settings) and `/api/auth/*`
  (login, register, me, logout), proxied to or served alongside the
  backend.
- Static assets in `static/js/`, templates in `templates/`.

## Honest status

- **Relay ACK:** the backend acknowledgement endpoint is live and command
  records carry `ack_status`, but a real hardware acknowledgement has
  **not** been demonstrated (commands were dispatched and the motor
  switched; no ACK arrived from the firmware). Any "confirmed" state shown
  from telemetry inference is not a relay ACK.
- **FCM:** dispatch only; handset delivery has not been demonstrated.
- **Pump safety limits:** 20-85% tank-level band (ON rejected at or above
  85%, on stale readings, or with no reading; OFF always allowed; commands
  auto-expire after 2 minutes). Never test with ON unless a person is at
  the hardware, the tank is checked, and wiring is confirmed; first command
  OFF.
- **Database:** TiDB Cloud in production; Aiven references describe the
  historical September 2026 export only.
