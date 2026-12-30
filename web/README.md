# AquaFlow Web Portal

Flask web dashboard for the AquaFlow household water-tank monitor. It
renders the monitoring and control pages, handles user
login/registration, and proxies data and pump commands to the backend
API (see [`../backend/`](../backend/)). The production database behind
the backend is TiDB Cloud (MySQL-compatible; Aiven was the historical
database for an earlier export only).

Part of the AquaFlow Final Year Project (COMSATS University Islamabad,
Abbottabad Campus). Backend, web, ML and deployment: Uzair Malik
(SP23-BCS-065). See the [repository README](../README.md) for the
system overview.

## Setup

```bash
cd web
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
cp .env.example .env   # then fill in your own values
cp settings.example.json settings.json   # optional UI thresholds
python app.py          # or: gunicorn app:app
```

> All dashboard CSS (`static/css/`) and showcase assets
> (`showcase/css/`, `showcase/js/`) are included in this repository,
> so a fresh clone renders styled. The showcase demo reads an
> optional `window.AQUAFLOW_API_BASE_URL`; with none set it uses the
> same origin and falls back to clearly labelled simulated data.

## Environment variables

See [`.env.example`](.env.example). All secrets come from the
environment; none are hardcoded, and the app refuses to start without
`SECRET_KEY`.

| Variable | Purpose |
| --- | --- |
| `SECRET_KEY` | Required. Long random string signing sessions/tokens |
| `BACKEND_URL` | Backend API base URL |
| `WEB_API_KEY` | Shared key sent to the backend as `X-API-Key`; must match the backend `DEVICE_API_KEY` |
| `AQUAFLOW_CORS_ORIGINS` | Allowed CORS origins |
| `AQUAFLOW_ALLOW_REGISTRATION` | Keep `0` on a public deployment; enable only for a private, controlled signup window |
| `AQUAFLOW_COOKIE_SECURE` | `1` behind HTTPS; `0` only for local plain-HTTP development |
| `AQUAFLOW_USERS_FILE` / `AQUAFLOW_REVOKED_TOKENS_FILE` | Optional locations for local user/token state files |
| Backend timeout/cache tuning, `TANK_HEIGHT_MM`, `WATER_LEVEL_UNIT`, `PORT` | Optional; see `.env.example` |

`settings.json` holds only UI thresholds/preferences (no secrets); it
is a runtime file, so this repository ships `settings.example.json`
instead. User, settings and revoked-token state is stored in JSON
files rather than a database — simple for a project deployment, but
fragile on ephemeral hosts, and settings are global rather than
per-user. Use persistent storage paths in production and treat a real
user database as future work.

## Pages and features

- **Pages:** showcase (`/` and `/showcase`), overview (`/overview`),
  dashboard (`/dashboard`), water quality (`/quality`), predictions
  (`/predictions`), history (`/history`), pump control (`/control`),
  alerts (`/alerts`), system overview (`/system-overview`), settings
  (`/settings`), login (`/login`), register (`/register`, closed by
  default), logout (`POST /logout`).
- **JSON APIs:** `/api/web/*` (current reading, history, predictions,
  command, alerts, FCM token, commands, settings) and `/api/auth/*`
  (login, register, me, logout), proxied to or served alongside the
  backend, plus `/api/health`.
- **Authentication and security:** signed bearer tokens with a
  revocation denylist, login rate-limiting/lockout, CSRF protection
  and security headers.
- **Honest data presentation:** last-known data is painted immediately
  with explicit live/stale labelling; backend timeouts, caching and a
  health fallback keep pages responsive while the backend wakes up.
  Synthetic (derived) alerts are labelled as such and dismissals are
  stored server-side.
- **Pump control:** confirmation dialogs before commands, OFF always
  available, and no optimistic state — a command is shown as
  relay-confirmed only when the backend reports a device ACK
  (`ack_status`). A pump change inferred from telemetry is labelled
  separately and is not a relay acknowledgement.
- **Showcase:** the showcase page is a marketing/demo site with
  simulator and mock visuals. It is labelled as a demo and must never
  be presented as live telemetry.

Static assets live in `static/js/` and `static/css/`; templates are in
`templates/`. The dashboard uses Chart.js for charts. All
template-referenced CSS/JS and showcase assets are included, so a
fresh clone renders styled.

## Deployment

Deployed during the project on **Microsoft Azure Web Apps** (Python,
deployed from the project's web repository via GitHub Actions), talking
to the Render-hosted backend and TiDB Cloud database. A Render
configuration was also prepared as an alternative host (with
registration/demo features off). All secrets are supplied through host
environment variables, never committed. The ESP32 node was operated online during the project and is
currently switched off; the portal presents the recorded deployment
data with clear live/stale labelling.

## Testing

```bash
python -m pytest tests/   # requires pytest
```

`tests/test_backend_security.py` contains 22 test functions covering
authentication/security behaviour. The test file uses clearly labelled
test-only fixture credentials, not real secrets.

## Honest status

- **Relay ACK:** device acknowledgement was demonstrated end to end
  with the physical ESP32; command records carry `ack_status` and
  pump confirmation is shown from the device acknowledgement.
- **FCM:** notification delivery to a physical handset was
  demonstrated.
- **Predictions:** live forecasting is next-step damped persistence
  (k=0.70, ~9 s; held-out RMSE 0.217, skill +0.584 vs persistence),
  which beat LR/LSTM on domestic data. LSTM/LR and Isolation Forest
  are shadow/research only; a null IF score renders as explicitly
  unavailable. The Oct 2026 canonical fallback is a labelled
  historical LSTM snapshot, never presented as live. Forecasts based
  on stale readings are labelled stale/not-live (backend
  `forecast_is_live`/`forecast_status` are authoritative).
- **Pump safety limits:** 20–85% tank-level band (ON rejected at or
  above 85%, on stale readings, or with no reading; OFF always
  allowed; commands auto-expire after 2 minutes). Never test with ON
  unless a person is at the hardware, the tank is checked, and wiring
  is confirmed; first command OFF.
- **Database:** TiDB Cloud in production; Aiven references describe
  the historical September 2026 export only.
- **Water quality:** the firmware reports measured turbidity from
  the GPIO 35 sensor with a calibrated voltage-to-NTU conversion.
  Sensor faults (e.g. TDS 0) suppress the quality score instead of
  painting an Excellent rating.
