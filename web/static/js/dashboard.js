// AquaFlow Dashboard - Live Telemetry, Circular Gauge, and Forecast Visualization
document.addEventListener('DOMContentLoaded', () => {
    // Initial fetch and data bindings. The 'aquaflow:data' listener is
    // registered once, inside initDashboard() — a second listener here
    // used to render every poll twice (and clobber lastDashSource).
    initDashboard();
});

let forecastChartInstance = null;
let anomalyChartInstance = null;

/* Demo/illustrative chart labels are anchored at the canonical last
   real reading (08 Oct 2026, 12:50 PM PKT) and carry the date, so a
   demo axis can never be read as today/live (deep-audit bug 7 class;
   this used to label demo points with the current wall-clock hours). */
const CANONICAL_LAST_READING_MS = Date.parse('2026-10-08T12:50:46+05:00');
function generatePktHourlyLabels(count = 24) {
    const labels = [];
    for (let i = count - 1; i >= 0; i--) {
        const d = new Date(CANONICAL_LAST_READING_MS - i * 3600 * 1000);
        labels.push(d.toLocaleDateString('en-GB', {
            timeZone: 'Asia/Karachi', day: '2-digit', month: 'short'
        }) + ' ' + d.toLocaleTimeString('en-US', {
            timeZone: 'Asia/Karachi', hour: '2-digit', minute: '2-digit', hour12: true
        }));
    }
    return labels;
}

/* Dashboard "System Alerts Log": REAL alerts only, from the same
   /api/web/alerts feed the Alerts page uses (single count source).
   The old static "Automated Ingestion Cycle" / "LSTM Forecast Updated"
   rows implied recent activity that never happened — removed. On empty:
   an honest "No alerts logged yet." When the backend blips, the route
   serves the last real alerts as stale (labelled "Last known alerts")
   instead of "unavailable"; only a genuinely empty store shows that. */
let dashAlertFeedLastFetch = 0;
// Instant paint (17 Nov, Issue 1): whether this load painted last-known
// telemetry from the shared cache, and whether the shared poller
// (app.js) has delivered a fresh event yet. The 30 s safety net below
// fires only when NEITHER happened — i.e. app.js never ran — so the
// normal path makes exactly one /current request (the poller's), not
// one per page script on top of it.
let dashPaintedFromCache = false;
let dashGotFreshEvent = false;
let dashAlertFeedLiveLoaded = false;
const dashLoadedAt = Date.now(); // initial-state grace: no 'unreachable' verdict before the backend has had a fair chance to wake
// Dec 3 fix 8/15: last render, for the theme toggle repaint (the stale
// amber / gauge note must follow the active theme, not the paint-time one).
let lastDashData = null;
let lastDashSource = 'fresh';
/* Shared backend evidence (live-fix A): the dashboard widgets used to
   each trust only their own fetch — /current (25 s poller), predictions
   (8 s, one-shot), history (15 s x3) — so one blip (e.g. /current
   serving its last-good copy with connections all false while the
   backend wakes) flipped System Status to Unreachable/Offline/Degraded
   on the same screen where the forecast/history had just loaded from
   that same backend. Now every fresh backend-backed payload stamps
   what it actually proves (cloud answered / DB rows read / ML model
   answered), and the status rows read that shared state: a single
   blip payload cannot downgrade a row another endpoint just proved,
   and evidence arriving after a blip re-renders the status at once
   (self-heal, no waiting for the next 30 s poll). Evidence expires
   after the evidence TTL, so a backend that really dies still reads
   Offline — nothing is latched "online" forever. Stale/offline
   last-good serves (data_source 'stale'/'offline') stamp nothing.
   Settle rule (live cycle 2026-12-11: Online 15 s -> Checking 35 s ->
   Degraded/Offline 60-120 s -> Online again): the Render free-tier
   backend is intermittent, so ONE failed poll must not change the
   verdict. Evidence now lives 180 s, and regression to
   Unreachable/Offline/Degraded additionally needs sustained failure:
   3 consecutive unreachable polls AND no successful backend answer
   for 180 s. In between the rows read the calm intermediate
   'Stale · rechecking' / 'Checking…', never Offline next to
   telemetry that is on screen. */
const dashEvidenceAt = { cloud: 0, db: 0, ml: 0 };
const DASH_EVIDENCE_TTL_MS = 180000; // 180 s: outlives intermittent blips
const DASH_FAIL_STREAK_LIMIT = 3;     // consecutive unreachable polls
const DASH_SUSTAINED_FAIL_MS = 180000; // + no success for 180 s
let dashFailStreak = 0;
let dashCountedPayload = null;
let dashLastBackendSuccessAt = 0;
function dashSustainedFailure() {
    const lastOk = Math.max(dashLastBackendSuccessAt, dashEvidenceAt.cloud);
    return dashFailStreak >= DASH_FAIL_STREAK_LIMIT
        && Date.now() - Math.max(lastOk, dashLoadedAt) >= DASH_SUSTAINED_FAIL_MS;
}
function dashEvidenceFresh(kind) {
    return Date.now() - dashEvidenceAt[kind] < DASH_EVIDENCE_TTL_MS;
}
function noteBackendEvidence(kinds) {
    let changed = false;
    for (const kind of kinds) {
        if (!dashEvidenceFresh(kind)) changed = true;
        dashEvidenceAt[kind] = Date.now();
    }
    // Evidence landing after a blip render fixes the status rows (and
    // the chart caption) immediately instead of at the next poll.
    if (changed && lastDashData) {
        renderDashboard(lastDashData, lastDashSource);
        if (forecastCache) buildForecastChartFromCache();
    }
}
// Last alert-feed payload rendered, so renderDashboard can refresh the
// empty-feed wording once it learns the envelope state (fix 3), and
// the breach signature it last refreshed for (avoid re-render loops).
let lastAlertFeedRender = null;
let dashBreachSignature = null;
// Last predictions payload, so renderDashboard can re-apply the
// forecast summary once the shared stale/live state is known (fix 5).
let lastPredData = null;
// Dec 3 fix 15: light-mode amber text must pass AA on white (#92400e);
// dark mode keeps the old #fbbf24.
const staleAmberText = () => document.documentElement.getAttribute('data-theme') === 'light' ? '#92400e' : '#fbbf24';
function escapeHtml(str) {
    return String(str == null ? '' : str)
        .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;').replace(/'/g, '&#039;');
}
async function loadDashAlertFeed() {
    const list = document.getElementById('dashAlertFeedList');
    if (!list) return;
    // Instant paint: the last-known alerts from the shared cache render
    // at once (labelled with their fetch time); the fresh fetch below
    // replaces them in place. renderDashAlertFeed dismissal-filters
    // whatever it is given, cached or fresh.
    const cached = (typeof window.AquaFlow !== 'undefined' && window.AquaFlow.readLastKnown)
        ? window.AquaFlow.readLastKnown() : null;
    if (cached && cached.alerts && Array.isArray(cached.alerts.alerts)) {
        renderDashAlertFeed(cached.alerts, cached.alertsFetchedAt, true);
    } else {
        // New tab / first load this session: paint the persisted
        // last-known feed (app.js storeAlerts) instead of sitting on
        // "Loading alerts…" / "…" until the fetch lands. Still
        // dismissal-filtered inside renderDashAlertFeed.
        try {
            const persisted = JSON.parse(localStorage.getItem('aquaflow:lastAlerts') || 'null');
            if (persisted && Array.isArray(persisted.alerts)) {
                renderDashAlertFeed(persisted, persisted.fetchedAt, true);
            }
        } catch (e) { /* private mode */ }
    }
    const now = Date.now();
    if (now - dashAlertFeedLastFetch < 60000 && dashAlertFeedLiveLoaded) return;
    dashAlertFeedLastFetch = now;
    // Deep-audit bug 2 root cause: this feed used to fetch
    // /api/web/alerts WITHOUT ?dismissed_synthetic=…, render the raw
    // list, trust the server's unfiltered `unread`, and cache the raw
    // payload over the watcher's filtered copy — so a dismissed
    // synthetic (tds-high@2026-10-08T12:50:46) resurrected here as
    // "Alerts Center (1 unread)" while bell/nav (filtered) said 0,
    // depending on which fetch landed last. Now it uses the ONE shared
    // dismissal-filtered fetch (app.js fetchAlertsShared), which also
    // paints bell/nav/this badge and stores only the filtered list.
    let result = null;
    if (typeof window.AquaFlow !== 'undefined' && window.AquaFlow.fetchAlertsShared) {
        result = await window.AquaFlow.fetchAlertsShared({ timeoutMs: 35000 });
        if (!result) {
            // One retry after a short pause (cold backend waking); the
            // 30 s poller / next aquaflow:data event retries after that.
            await new Promise(r => setTimeout(r, 3000));
            dashAlertFeedLastFetch = 0;
            result = await window.AquaFlow.fetchAlertsShared({ timeoutMs: 35000, force: true });
        }
    }
    if (!result) {
        if (list.dataset.loaded === '1') return; // last-known feed already painted
        list.innerHTML = `<div class="alert-feed-item"><div class="alert-feed-copy"><strong>Alert feed unavailable.</strong><small>Could not reach the backend and no recent alerts are stored — retrying automatically.</small></div></div>`;
        return;
    }
    dashAlertFeedLiveLoaded = true;
    dashAlertFeedLastFetch = Date.now();
    renderDashAlertFeed(result.data, null, false);
}

// Renders the 3-row dashboard alert feed from one /api/web/alerts
// payload. fromCache paints the last-known copy with its fetch time;
// a fresh payload keeps the existing "Last known alerts" line only when
// the server itself served it as stale.
function renderDashAlertFeed(data, fetchedAtMs, fromCache) {
    const list = document.getElementById('dashAlertFeedList');
    if (!list) return;
    lastAlertFeedRender = { data, fetchedAtMs, fromCache };
    // Single choke point: whatever payload arrives (cached, fresh, or
    // a future caller), dismissal-filter it here and count the filtered
    // list — never data.unread, which may come from a worker that never
    // saw the dismissal. Bell/nav/this badge paint together.
    const visible = (typeof window.AquaFlow !== 'undefined' && window.AquaFlow.visibleAlerts)
        ? window.AquaFlow.visibleAlerts(data.alerts) : data.alerts;
    const unread = visible.filter(a => !a.read).length;
    if (typeof window.AquaFlow !== 'undefined' && window.AquaFlow.paintAlertBadges) {
        window.AquaFlow.paintAlertBadges(unread);
    } else {
        const badge = document.getElementById('dashAlertCountBadge');
        if (badge) badge.textContent = String(unread);
    }
    const alerts = visible.slice(0, 3);
    if (!alerts.length) {
        // One truth with the anomaly panel (fix 3): an empty feed only
        // means no ACTIVE alerts (a breach alert may have been read or
        // dismissed) — it never proves "nothing has breached". When the
        // last-known reading itself sits outside the envelope, say so
        // here instead of contradicting the "Problem Found" badge.
        const s = (lastDashData && lastDashData.sensors) || null;
        const reason = s ? envelopeBreachReason(s) : 'outside safe bounds';
        const breached = !!s && (lastDashData.anomaly_detected === true
            || lastDashData.anomaly_flag === 1 || reason !== 'outside safe bounds');
        const stale = !!lastDashData && lastDashData.system_status === 'stale';
        list.innerHTML = breached
            ? `<div class="alert-feed-item"><div class="alert-feed-copy"><strong>No active alerts.</strong><small>The ${stale ? 'last recorded' : 'current'} reading itself was outside the envelope (${escapeHtml(reason)}) — see the anomaly panel. That is the reading's state, not an active alert.</small></div></div>`
            : `<div class="alert-feed-item"><div class="alert-feed-copy"><strong>No alerts logged yet.</strong><small>No threshold-breach alerts in the feed.</small></div></div>`;
        list.dataset.loaded = '1';
        return;
    }
    const fmtClock = (typeof window.AquaFlowFormatClockPkt === 'function')
        ? window.AquaFlowFormatClockPkt : (ms => '—');
    list.innerHTML = alerts.map(a => {
        const sev = String(a.severity || '').toLowerCase();
        const isAlert = sev === 'critical' || sev === 'danger' || sev === 'warning';
        const time = formatPktDateTime(a.timestamp);
        return `<div class="alert-feed-item">
            <span class="alert-feed-icon ${isAlert ? 'is-alert' : 'is-check'}">
                <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" width="16" height="16">
                    ${isAlert
                        ? '<path d="M10.29 3.86L1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z"></path><line x1="12" y1="9" x2="12" y2="13"></line><line x1="12" y1="17" x2="12.01" y2="17"></line>'
                        : '<polyline points="20 6 9 17 4 12"></polyline>'}
                </svg>
            </span>
            <div class="alert-feed-copy">
                <strong>${escapeHtml(a.message || 'Alert')}</strong>
                <small>${isAlert ? 'Envelope breach — see Alerts page for details.' : 'Informational alert.'}</small>
            </div>
            <span class="alert-feed-time">${time ? escapeHtml(time) + ' PKT' : '—'}</span>
        </div>`;
    }).join('') + (fromCache
        ? `<div class="alert-feed-item"><div class="alert-feed-copy"><small>Last known alerts — fetched ${fmtClock(fetchedAtMs)} PKT · refreshing…</small></div></div>`
        : (data.data_source === 'stale'
            ? `<div class="alert-feed-item"><div class="alert-feed-copy"><small>Last known alerts — backend waking, refreshing…</small></div></div>`
            : ''));
    list.dataset.loaded = '1';
}

function initDashboard() {
    // Instant paint (17 Nov, Issue 1): render the last-known telemetry
    // from the shared cache at once — the cards, mode badge and node bar
    // are all driven by renderDashboard(), so a page switch shows the
    // last reading immediately (labelled stale by the payload itself)
    // instead of "—" for 20–40 s while the cold backend wakes. The
    // global poller (app.js) already fetched in the background and
    // dispatches 'aquaflow:data' when fresh data lands; this page no
    // longer makes its own duplicate /current request on load.
    const cached = (typeof window.AquaFlow !== 'undefined' && window.AquaFlow.readLastKnown)
        ? window.AquaFlow.readLastKnown() : null;
    if (cached && cached.current && cached.current.sensors) {
        dashPaintedFromCache = true;
        // Session evidence: a payload the backend answered moments ago
        // (same tab) is proof it was up — seed the evidence clock at
        // its fetch time so initial paint cannot contradict it.
        const cc = cached.current.connections || {};
        if (cached.fetchedAt) {
            if (cc.cloud_online) dashEvidenceAt.cloud = cached.fetchedAt;
            if (cc.database_online) dashEvidenceAt.db = cached.fetchedAt;
            if (cc.ml_online) dashEvidenceAt.ml = cached.fetchedAt;
        }
        renderDashboard(window.AquaFlow.normalizeCachedCurrent
            ? window.AquaFlow.normalizeCachedCurrent(cached) : cached.current, 'cache');
    }

    // Cross-reload evidence: app.js persists the last backend proof
    // (cloud/db/ml timestamps) in localStorage. A reload seconds after
    // the backend answered must not paint Unreachable because this
    // load's first poll landed on a worker whose 8 s negative cache
    // was still warm. Evidence still expires (180 s TTL above).
    try {
        const proof = JSON.parse(localStorage.getItem('aquaflow:backendProof') || 'null');
        if (proof) {
            for (const kind of ['cloud', 'db', 'ml']) {
                if (proof[kind] && proof[kind] > dashEvidenceAt[kind]) {
                    dashEvidenceAt[kind] = proof[kind];
                }
            }
        }
    } catch (e) { /* private mode */ }

    // Load Both Telemetry Charts
    loadForecastChart();
    loadAnomalySignalChart();
    initHardwareInspectorModal();
    initTankDimsModal();
    // Real alert feed (same /api/web/alerts source as the Alerts page).
    loadDashAlertFeed();

    // Live updates arrive via the global poller (app.js dispatches 'aquaflow:data').
    // No per-page timer: a single 30s cadence keeps us clear of backend rate limits.
    window.addEventListener('aquaflow:data', (e) => {
        dashGotFreshEvent = true;
        if (e.detail) {
            renderDashboard(e.detail, 'fresh');
            loadDashAlertFeed();
            // Backend answered the shared poller: if the chart is not
            // COMPLETE yet (real history + forecast — a partial load
            // used to latch "live" and keep demo history forever),
            // retry it now instead of showing demo until reload, so a
            // "backend not answering" note can never latch while other
            // pages already say reachable (deep-audit bug 5). The
            // server serves stale-sensor payloads as data_source
            // 'stale' with backend_reachable true — that still counts
            // as answered. loadForecastChart throttles itself and
            // keeps whatever real parts it already has.
            if (!forecastChartLive && e.detail.data_available
                    && (e.detail.data_source === 'backend' || e.detail.backend_reachable)) {
                loadForecastChart();
            }
        }
    });
    window.addEventListener('aquaflow:offline', () => {
        dashGotFreshEvent = true;
        // Last-known data is already on screen: keep it (app.js only
        // dispatches this when nothing was ever painted).
        if (!dashPaintedFromCache) renderFallbackDashboard();
    });

    // Safety net — only if the shared poller never delivered AND nothing
    // was painted from cache (i.e. app.js never ran). A cold backend
    // takes up to ~25 s to answer the poller, so the net waits 30 s.
    // With cached data on screen the poller's own 30 s tick retries.
    setTimeout(async () => {
        if (dashGotFreshEvent || dashPaintedFromCache) return;
        const data = await fetchJsonWithTimeout('/api/web/current', 12000);
        if (data) renderDashboard(data, 'fresh');
        else renderFallbackDashboard();
    }, 30000);

    // Rebuild charts with the other theme's colors when the user toggles
    // dark/light (defect 4: charts must render in BOTH themes).
    window.addEventListener('themeChanged', () => {
        buildForecastChartFromCache();
        loadAnomalySignalChart();
        // Dec 3 fix 15: repaint the tiles too, so the stale amber and the
        // gauge last-known note follow the new theme instead of keeping
        // the old theme's colours until the next 30 s poll.
        if (lastDashData) renderDashboard(lastDashData, lastDashSource);
    });
}

function renderDashboard(data, source) {
    if (!data || !data.sensors) {
        renderFallbackDashboard();
        return;
    }
    // Dec 3 fix 8/15: remember the render so a theme toggle can repaint
    // it (stale amber + gauge note must follow the active theme).
    lastDashData = data;
    lastDashSource = source || 'fresh';
    const s = data.sensors || {}; // offline payloads send sensors: null

    // --- Status honesty (defect 1): every "live/online" string below is
    // driven by /api/web/current. system_status 'stale' = last reading
    // older than 120 s. Never print "Sensor online / Updates every 5s"
    // when the sensor is silent.
    // ONE derivation for badge/header/cards: live only when this load
    // got a fresh backend answer AND the reading itself is <120 s old.
    // Cached paint is always last-known/stale-labelled, even if it was
    // live when stored; unknown age is never live.
    const _ts = Date.parse(data.timestamp || data.timestamp_pkt || '');
    const _age = Number.isFinite(_ts)
        ? Math.max(0, Math.floor((Date.now() - _ts) / 1000))
        : data.last_reading_age_seconds;
    if (_age != null) data.last_reading_age_seconds = _age;
    const isLive = source === 'fresh' && data.data_available && data.data_source === 'backend'
        && data.system_status !== 'stale' && data.backend_reachable === true
        && _age != null && _age < 120;
    const isStale = data.data_available && !isLive;

    // 1. Water Level — no invented fallback: missing data shows "—".
    const level = (s.water_level != null && Number.isFinite(Number(s.water_level))) ? Number(s.water_level) : null;
    noteReadingForForecast(data, level);
    setText('levelValue', level == null ? '—' : level.toFixed(1));
    flashEl('levelValue');
    setText('dashGaugeHeaderLevel', level == null ? '—%' : `${level.toFixed(1)}%`);
    setText('gaugeNumberDisplay', level == null ? '—%' : `${level.toFixed(1)}%`);

    const airGap = level == null ? null : Math.max(5, Math.round((100 - level) * 0.35 + 5));
    setText('airGapDetail', airGap == null ? 'Air gap —' : `Air gap ${airGap}cm`);

    // Circular gauge stroke animation (circumference = 2 * PI * 75 = 471.24)
    const gaugeCircle = document.getElementById('dashCircularGauge');
    if (gaugeCircle) {
        const circumference = 471.24;
        const pct = level == null ? 0 : Math.min(100, Math.max(0, level));
        const offset = circumference - (pct / 100) * circumference;
        gaugeCircle.style.strokeDashoffset = offset;
        gaugeCircle.style.stroke = level == null ? '#64748b' : level <= 15 ? '#f87171' : level <= 40 ? '#38bdf8' : '#22d3ee';
    }

    // Liter volume estimate & state
    const estLiters = level == null ? null : Math.round(level * 10);
    setText('gaugeLitersEstimate', estLiters == null ? 'Est. — L (prototype can)' : `Est. ${estLiters} L (prototype can)`);
    setText('gaugeUsageState', level == null ? '—' : (s.pump_state ? 'Filling Up' : 'Stable / In Use'));

    // Dec 3 fix 8: a cached last-known value may paint, but it must be
    // labelled as last-known, never as live. Live data clears the note;
    // an empty gauge (level null) shows nothing at all — the arc and the
    // wave chamber already sit empty until the first real value (the
    // static HTML defaults are empty too).
    const gaugeNote = document.getElementById('gaugeDataNote');
    if (gaugeNote) {
        if (level == null) {
            gaugeNote.textContent = '';
        } else if (!isLive) {
            // Nits fix 2: a cached stale payload already carries its
            // timestamp, so paint the settled caption instantly and
            // refresh silently — "refreshing…" used to sit there for
            // ~15 s after reload looking like a stuck load.
            const when = formatPktDateTime(data.timestamp);
            gaugeNote.textContent = when
                ? `Last known reading ${when} — sensor offline`
                : 'Last known reading — sensor offline';
        } else if (lastDashSource === 'cache') {
            // Cached payload that was live when stored: not yet
            // re-proven live, so keep the honest refreshing label.
            gaugeNote.textContent = 'Last known reading — refreshing…';
        } else {
            gaugeNote.textContent = '';
        }
    }

    // Dynamic SVG liquid wave chamber height
    const waveContainer = document.getElementById('gaugeWaveContainer');
    if (waveContainer) {
        const waveY = level == null ? 155 : 155 - (Math.min(100, Math.max(0, level)) / 100) * 130;
        waveContainer.setAttribute('transform', `translate(0, ${waveY.toFixed(1)})`);
    }

    // 2. Dissolved Solids (TDS)
    const tds = (s.tds_ppm != null && Number.isFinite(Number(s.tds_ppm))) ? Math.round(s.tds_ppm) : null;
    setText('tdsValue', tds == null ? '—' : tds);
    flashEl('tdsValue');
    const tdsBadge = document.getElementById('tdsBadge');
    if (tdsBadge) {
        tdsBadge.style.background = '';
        tdsBadge.style.color = '';
        if (tds === 0) {
            tdsBadge.textContent = 'Sensor fault';
            tdsBadge.className = 'badge-digital';
            tdsBadge.style.background = 'rgba(239,68,68,0.2)';
            tdsBadge.style.color = '#f87171';
        } else if (tds == null) {
            tdsBadge.textContent = '—';
            tdsBadge.className = 'badge-potable';
            tdsBadge.style.background = 'rgba(148, 163, 184, 0.15)';
            tdsBadge.style.color = '#94a3b8';
        } else if (tds <= 450) {
            tdsBadge.textContent = 'Safe';
            tdsBadge.className = 'badge-potable';
        } else if (tds <= 800) {
            tdsBadge.textContent = 'Caution';
            tdsBadge.className = 'badge-digital';
        } else {
            tdsBadge.textContent = 'Unsafe';
            tdsBadge.className = 'badge-digital';
            tdsBadge.style.background = 'rgba(239,68,68,0.2)';
            tdsBadge.style.color = '#f87171';
        }
    }

    // 3. Turbidity
    const turb = (s.turbidity_ntu != null && Number.isFinite(Number(s.turbidity_ntu))) ? Number(s.turbidity_ntu) : null;
    setText('turbidityValue', turb == null ? '—' : turb.toFixed(2));
    flashEl('turbidityValue');
    const turbBadge = document.getElementById('turbidityBadge');
    if (turbBadge) {
        turbBadge.style.background = '';
        turbBadge.style.color = '';
        if (turb == null) {
            turbBadge.textContent = '—';
            turbBadge.className = 'badge-clear';
            turbBadge.style.background = 'rgba(148, 163, 184, 0.15)';
            turbBadge.style.color = '#94a3b8';
        } else if (turb <= 1.0) {
            turbBadge.textContent = 'Clear';
            turbBadge.className = 'badge-clear';
        } else if (turb <= 2.5) {
            turbBadge.textContent = 'Hazy';
            turbBadge.className = 'badge-digital';
        } else {
            turbBadge.textContent = 'Cloudy';
            turbBadge.className = 'badge-digital';
            turbBadge.style.background = 'rgba(239,68,68,0.2)';
            turbBadge.style.color = '#f87171';
        }
    }

    // 4. Temperature
    const temp = (s.temperature_c != null && Number.isFinite(Number(s.temperature_c))) ? Number(s.temperature_c) : null;
    setText('temperatureValue', temp == null ? '—' : temp.toFixed(1));
    flashEl('temperatureValue');

    // 5. Pump Relay
    const pumpEl = document.getElementById('pumpValue');
    if (pumpEl) {
        if (s.pump_state == null) {
            pumpEl.textContent = '—';
            pumpEl.style.color = '#94a3b8';
        } else {
            const pumpState = Boolean(s.pump_state);
            pumpEl.textContent = pumpState ? '• ON' : '• OFF';
            pumpEl.style.color = pumpState ? '#34d399' : '#94a3b8';
        }
    }

    // isLive / isStale are computed at the top of this function (they
    // also drive the gauge last-known note above).
    const nodeStatus = document.getElementById('nodeSyncStatus');
    if (nodeStatus) {
        if (isLive) {
            nodeStatus.textContent = `Sensor online • Pump ${s.pump_state ? 'running' : 'on standby'} • Live sync`;
        } else if (isStale) {
            // The stale AGE lives in ONE place only — the portal pill
            // (base.html). This bar states the condition, not the age.
            nodeStatus.textContent = `Sensor offline • Pump ${s.pump_state ? 'running' : 'on standby'} • No live sync`;
        } else {
            nodeStatus.textContent = (!dashSustainedFailure() && !dashEvidenceFresh('cloud'))
                ? 'Backend waking — showing last known reading • No live sync'
                : 'Last known reading — sensor offline • No live sync';
        }
    }

    // System Status card rows + header badge, from the shared data
    // state: this payload's connections OR fresh evidence another
    // backend endpoint just proved (see dashEvidenceAt). A last-good
    // blip serve of /current (connections all false) therefore cannot
    // flip the rows to Unreachable/Offline while predictions/history
    // from the same backend are on screen; with no fresh evidence the
    // rows still read Offline honestly. A cached paint proves nothing
    // about reachability NOW, so its false rows read "Checking…"
    // until the poller/forecast/history answer, never "Unreachable".
    // Status honesty: a reachable API with stale data must not read as
    // "200 OK / Connected" — the cloud/DB rows are qualified "— data stale"
    // in amber while the data is stale.
    const conns = data.connections || {};
    if (source === 'fresh') {
        // backend_reachable counts as proof too: with the sensor stale
        // the route serves data_source 'stale' even when the backend
        // just answered, so keying evidence on 'backend' alone meant
        // /current never stamped evidence and the rows cycled.
        const answered = data.backend_reachable === true
            || data.data_source === 'backend' || !!conns.cloud_online;
        if (answered) {
            dashEvidenceAt.cloud = Date.now();
            dashLastBackendSuccessAt = Date.now();
            if (conns.database_online) dashEvidenceAt.db = Date.now();
            if (conns.ml_online) dashEvidenceAt.ml = Date.now();
        }
        // Count each distinct payload once (re-renders must not inflate
        // the streak); any answered payload resets it.
        if (data !== dashCountedPayload) {
            dashCountedPayload = data;
            dashFailStreak = answered ? 0 : dashFailStreak + 1;
        }
    }
    const cloudOnline = !!conns.cloud_online || dashEvidenceFresh('cloud');
    const dbOnline = !!conns.database_online || dashEvidenceFresh('db');
    const mlOnline = !!conns.ml_online || dashEvidenceFresh('ml');
    // Settle rule: 'Checking…' until sustained failure is proven
    // (3 consecutive unreachable polls AND 180 s without a successful
    // answer — see dashSustainedFailure). One intermittent blip after
    // a success therefore cannot flip the rows to
    // Unreachable/Offline/Degraded next to real telemetry.
    const checking = !cloudOnline && !dbOnline
        && (source === 'cache' || !dashSustainedFailure());
    setStatusChip('dashEsp32RowStatus',
        isLive ? '● Online' : '● Offline',
        isLive ? '#10b981' : (isStale ? '#fbbf24' : '#94a3b8'));
    setStatusChip('dashCloudRowStatus',
        // Micro-polish: fresh backend proof paints the settled value
        // at once and a silent recheck never flips it to
        // 'Stale · rechecking' — the chip only changes when the state
        // actually changes (proof expires / sustained failure).
        !cloudOnline ? (checking ? '● Checking…' : '● Unreachable') : isStale ? '● Online · stale' : '● 200 OK',
        !cloudOnline ? '#94a3b8' : isStale ? '#fbbf24' : '#10b981');
    setStatusChip('dashDbRowStatus',
        !dbOnline ? (checking ? '● Checking…' : '● Offline') : isStale ? '● Online · stale' : '● Connected (SSL)',
        !dbOnline ? '#94a3b8' : isStale ? '#fbbf24' : '#10b981');
    setStatusChip('dashMlRowStatus',
        mlOnline ? '● Active (damped persistence; IF shadow)' : (checking ? '● Checking…' : '● Offline'),
        mlOnline ? '#10b981' : '#94a3b8');
    const sysBadge = document.getElementById('dashSystemBadge');
    const sysBadgeText = document.getElementById('dashSystemBadgeText');
    if (sysBadge && sysBadgeText) {
        const dot = sysBadge.querySelector('span');
        if (isLive) {
            sysBadgeText.textContent = 'Operational';
            sysBadge.style.color = '#10b981';
            sysBadge.style.background = 'rgba(16, 185, 129, 0.12)';
            sysBadge.style.borderColor = 'rgba(16, 185, 129, 0.3)';
            if (dot) dot.style.background = '#10b981';
        } else if (isStale) {
            // Backend answering + sensor silent is precisely "Sensor
            // offline", not a vague "Degraded" next to online rows.
            // "Degraded" stays only when nothing has answered (the
            // stale age itself is stated once, in the portal pill).
            sysBadgeText.textContent = cloudOnline ? 'Sensor offline' : (checking ? 'Checking backend…' : 'Degraded');
            sysBadge.style.color = '#fbbf24';
            sysBadge.style.background = 'rgba(251, 191, 36, 0.12)';
            sysBadge.style.borderColor = 'rgba(251, 191, 36, 0.35)';
            if (dot) dot.style.background = '#fbbf24';
        } else {
            sysBadgeText.textContent = checking ? 'Checking backend…' : 'Last known data';
            sysBadge.style.color = '#94a3b8';
            sysBadge.style.background = 'rgba(148, 163, 184, 0.12)';
            sysBadge.style.borderColor = 'rgba(148, 163, 184, 0.3)';
            if (dot) dot.style.background = '#94a3b8';
        }
    }

    // Alerts feed timestamps: the feed now renders real alerts with their
    // own timestamps (loadDashAlertFeed) — nothing to patch here.
    // (updateAlertFeedTimes removed with the static fabricated feed rows.)

    // Portal data mode badge (2026-11-07 review fix): never silently show
    // demo/stale data as live. 'stale' = backend reachable but the last
    // sensor reading is older than 120s (see /api/web/current).
    const modeBadge = document.getElementById('portalDataModeBadge');
    if (modeBadge) {
        if (isStale) {
            // Shared formatter (window.AquaFlowFormatAge, app.js) — the same
            // "30 days 11h ago" the tank card used. Never raw seconds.
            const fmt = (typeof window.AquaFlowFormatAge === 'function')
                ? window.AquaFlowFormatAge
                : (s => `${Math.round(Number(s) || 0)}s`);
            const age = data.last_reading_age_seconds;
            modeBadge.textContent = (age != null)
                ? `Stale Data — last reading ${fmt(age)} ago`
                : 'Stale Data — sensor silent';
            modeBadge.style.color = staleAmberText();
        } else if (isLive) {
            modeBadge.textContent = 'Live API Sync';
            modeBadge.style.color = '';
        } else {
            modeBadge.textContent = (!dashSustainedFailure() && !dashEvidenceFresh('cloud'))
                ? 'Checking backend — last known data'
                : 'Last known data — backend offline';
            modeBadge.style.color = '';
        }
    }
    // A-04 (2026-10-27): anomaly badge from the LIVE latest reading.
    // anomaly_flag is the ENVELOPE flag (1 = outside envelope), NOT an
    // IF prediction. Defect 8: never show a red alarm driven by the
    // envelope rule next to the IF-score chart without saying which
    // bound was breached — name the breached bound in the badge itself.
    const sigBadgeLive = document.getElementById('dashAnomalySignalBadge');
    if (sigBadgeLive) {
        if (data.anomaly_detected === true || data.anomaly_flag === 1) {
            sigBadgeLive.textContent = `Problem Found (envelope: ${envelopeBreachReason(s)})`;
            sigBadgeLive.style.background = 'rgba(239, 68, 68, 0.2)';
            sigBadgeLive.style.borderColor = 'rgba(239, 68, 68, 0.5)';
            sigBadgeLive.style.color = '#f87171';
        } else if (data.data_available === false) {
            sigBadgeLive.textContent = 'Status: Offline';
            sigBadgeLive.style.background = 'rgba(148, 163, 184, 0.2)';
            sigBadgeLive.style.borderColor = 'rgba(148, 163, 184, 0.5)';
            sigBadgeLive.style.color = '#94a3b8';
        } else {
            sigBadgeLive.textContent = 'Normal (envelope)';
            sigBadgeLive.style.background = 'rgba(16, 185, 129, 0.15)';
            sigBadgeLive.style.borderColor = 'rgba(16, 185, 129, 0.35)';
            sigBadgeLive.style.color = '#34d399';
        }
    }
    // Known-fault (weak label) line: only from the real latest reading's weak_label, never from the IF score alone.
    const faultLine = document.getElementById('dashKnownFaultLine');
    const faultText = document.getElementById('dashKnownFaultText');
    if (faultLine && faultText) {
        if (data.weak_label === 'fault_labeled') {
            faultText.textContent = data.reading_id ? `Reading #${data.reading_id}` : 'Latest reading';
            faultLine.style.display = 'block';
        } else {
            faultLine.style.display = 'none';
        }
    }

    // Fix 3: if the alert feed already rendered (possibly before this
    // payload arrived) and the envelope state just became known or
    // changed, refresh its empty-feed wording so it cannot contradict
    // the anomaly badge above.
    const breachSig = `${data.anomaly_detected === true || data.anomaly_flag === 1}|${envelopeBreachReason(s)}|${data.system_status}`;
    if (breachSig !== dashBreachSignature) {
        dashBreachSignature = breachSig;
        if (lastAlertFeedRender) {
            renderDashAlertFeed(lastAlertFeedRender.data,
                lastAlertFeedRender.fetchedAtMs, lastAlertFeedRender.fromCache);
        }
    }
    // Fix 5: the forecast summary's stale/live gate reads this shared
    // state — re-apply it now that the state is known/changed (the
    // predictions fetch may have landed before the first /current).
    if (lastPredData) updateForecastSummary(lastPredData);
}

/* Human-readable age lives in ONE place now — window.AquaFlowFormatAge
   (app.js). The local copy was deleted so the pill, node bar and quality
   badge can never drift apart again. */

function setStatusChip(id, text, color) {
    const el = document.getElementById(id);
    if (!el) return;
    el.textContent = text;
    el.style.color = color;
}

/* Which envelope bound did this reading breach? Envelope: level 20-85%,
   TDS <= 450 ppm, turbidity < 5 NTU, temp <= 45 C. Returns e.g.
   "TDS 519 ppm > 450". Used by the anomaly badge (defect 8). */
function envelopeBreachReason(s) {
    const reasons = [];
    const level = Number(s.water_level);
    const tds = Number(s.tds_ppm);
    const turb = Number(s.turbidity_ntu);
    const temp = Number(s.temperature_c);
    if (Number.isFinite(level) && (level < 20 || level > 85)) reasons.push(`Level ${level.toFixed(1)}% outside 20–85%`);
    if (Number.isFinite(tds) && tds > 450) reasons.push(`TDS ${Math.round(tds)} ppm > 450`);
    if (Number.isFinite(turb) && turb >= 5) reasons.push(`Turbidity ${turb.toFixed(2)} NTU ≥ 5`);
    if (Number.isFinite(temp) && temp > 45) reasons.push(`Temp ${temp.toFixed(1)}°C > 45`);
    return reasons.length ? reasons.join(', ') : 'outside safe bounds';
}

/* Fetch with a hard timeout so a cold Render backend (30-60 s spin-up)
   cannot leave a chart blank forever. Returns parsed JSON or null. */
async function fetchJsonWithTimeout(url, ms = 8000) {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), ms);
    try {
        const res = await fetch(url, { signal: controller.signal });
        if (!res.ok) return null;
        return await res.json();
    } catch (_) {
        return null;
    } finally {
        clearTimeout(timer);
    }
}

/* Chart.js tick/grid/tooltip colors for the ACTIVE theme, so charts stay
   legible in both dark and light mode (defect 4). */
function chartThemeColors() {
    const dark = document.documentElement.getAttribute('data-theme') !== 'light';
    return dark
        ? { tick: '#94a3b8', grid: 'rgba(148, 163, 184, 0.12)', tooltipBg: 'rgba(15, 23, 42, 0.95)', tooltipTitle: '#f8fafc', tooltipBody: '#e2e8f0', tooltipBorder: 'rgba(56, 189, 248, 0.3)' }
        : { tick: '#64748b', grid: 'rgba(15, 23, 42, 0.10)', tooltipBg: 'rgba(255, 255, 255, 0.97)', tooltipTitle: '#0f172a', tooltipBody: '#334155', tooltipBorder: 'rgba(2, 132, 199, 0.3)' };
}

/* "08 Oct, 07:50 AM" in PKT — used for honest last-reading timestamps. */
function formatPktDateTime(isoString) {
    if (!isoString) return null;
    const d = new Date(isoString);
    if (isNaN(d.getTime())) return null;
    const date = d.toLocaleDateString('en-GB', { timeZone: 'Asia/Karachi', day: '2-digit', month: 'short' });
    const time = d.toLocaleTimeString('en-US', { timeZone: 'Asia/Karachi', hour: '2-digit', minute: '2-digit', hour12: true });
    return `${date}, ${time}`;
}

function renderFallbackDashboard() {
    // No reading available on this load: show an explicit no-data state.
    // Never paint the pinned canonical (08 Oct) values here — once newer
    // real readings exist that made pages flap between two readings.
    renderDashboard({
        data_available: false,
        data_source: 'offline',
        system_status: 'offline',
        timestamp: null,
        last_reading_age_seconds: null,
        connections: { cloud_online: false, database_online: false, esp32_online: false, ml_online: false },
        sensors: {}
    }, 'offline');
}

// --- Forecast chart state (cached so theme toggles rebuild without refetching) ---
// forecastChartLive means COMPLETE (real history AND forecast) — a
// partial load must not latch it, or the demo half stays forever.
let forecastChartLive = false;
let forecastCache = null; // { labels, historyLevels, forecastLevels, historyLabel, isDemo, historyStale, forecastStale, rangeNote, note }
let forecastLoadInFlight = false;
let forecastRetryTimer = null;
let forecastRetryDelayMs = 20000;
let forecastSummaryFresh = false;
// Set once /current shows a reading newer than the October snapshot
// anchor. From that point the October forecast must never paint:
// the tile showed 44.5% (October) flipping to the next-step value
// for the latest recorded reading on every load.
let newerReadingKnown = false;
let forecastLastAttemptAt = 0;
// Canonical last-known forecast from the 08 Oct 2026 reading (45.4%):
// step +1 = 44.8%, step +6 = 44.5%; steps +2..+5 are not stored, so
// they stay null (same convention as showcase/predictions). Painted
// immediately and kept until genuinely fresher real data replaces it —
// the summary used to flicker to dashes on a slow fetch and vary
// (45.1% vs 44.5%) between loads for the same anchor reading.
const CANONICAL_FORECAST_LEVELS = [44.8, null, null, null, null, 44.5];
const CANONICAL_ANCHOR_LEVEL = 45.4;

const DEMO_HISTORY_LEVELS = [
    68, 71, 74, 78, 80, 82, 81, 80, 78, 75, 73, 70,
    66, 62, 58, 54, 51, 48, 47, 49, 52, 50, 48, 45.4
];
// Demo series ends at the CANONICAL last real reading (45.4%, 2026-10-08)
// and is always labelled "Past Levels (Demo)". No invented forecast.

function buildForecastChartFromCache() {
    if (!forecastCache) return;
    buildForecastChart(forecastCache);
}

function buildForecastChart(cache) {
    const canvas = document.getElementById('dashForecastChart');
    if (!canvas || typeof Chart === 'undefined') return;
    const colors = chartThemeColors();
    const ctx = canvas.getContext('2d');
    if (forecastChartInstance) forecastChartInstance.destroy();

    const labels = [...cache.labels];
    const historyPoints = [...cache.historyLevels];
    while (historyPoints.length < 24) historyPoints.unshift(null);
    const historyData = [...historyPoints.slice(-24), null, null, null, null, null, null];

    const datasets = [{
        label: cache.historyLabel,
        data: historyData,
        borderColor: '#22d3ee',
        backgroundColor: (() => {
            const gradient = ctx.createLinearGradient(0, 0, 0, 260);
            gradient.addColorStop(0, 'rgba(34, 211, 238, 0.28)');
            gradient.addColorStop(1, 'rgba(34, 211, 238, 0.00)');
            return gradient;
        })(),
        borderWidth: 2.5,
        fill: true,
        tension: 0.35,
        pointRadius: (c) => (c.dataIndex === 23 ? 6 : 2.5),
        pointHoverRadius: 7,
        pointBackgroundColor: (c) => (c.dataIndex === 23 ? '#fff' : '#22d3ee'),
        pointBorderColor: '#22d3ee',
        pointBorderWidth: 2,
        spanGaps: false
    }];

    if (cache.forecastLevels && cache.forecastLevels.length) {
        const anchor = historyData[23];
        const forecastData = new Array(23).fill(null);
        forecastData.push(anchor);
        forecastData.push(...cache.forecastLevels.slice(0, 6));
        datasets.push({
            label: 'Smart Forecast',
            data: forecastData,
            borderColor: '#f59e0b',
            borderWidth: 2.5,
            borderDash: [6, 5],
            fill: false,
            tension: 0.2,
            pointRadius: 4.5,
            pointHoverRadius: 7,
            pointBackgroundColor: '#f59e0b',
            pointBorderColor: '#fff',
            pointBorderWidth: 2,
            spanGaps: true
        });
    }

    forecastChartInstance = new Chart(ctx, {
        type: 'line',
        data: { labels, datasets },
        options: {
            responsive: true,
            maintainAspectRatio: false,
            interaction: { mode: 'index', intersect: false },
            plugins: {
                legend: { display: false },
                tooltip: {
                    backgroundColor: colors.tooltipBg,
                    titleColor: colors.tooltipTitle,
                    bodyColor: colors.tooltipBody,
                    borderColor: colors.tooltipBorder,
                    borderWidth: 1,
                    padding: 10,
                    callbacks: {
                        // Dec 3 fix 10: the forecast dataset's first point
                        // (index 23) is NOT a forecast — it is the anchor,
                        // the current level the forecast starts from. The
                        // old label showed it as "Smart Forecast: 45.4%",
                        // contradicting the summary's Expected 44.5% (the
                        // LAST step). Name the anchor for what it is.
                        label: (c) => {
                            if (c.dataset.label === 'Smart Forecast' && c.dataIndex === 23 && c.raw != null) {
                                return ` Current level: ${Number(c.raw).toFixed(1)}%`;
                            }
                            return ` ${c.dataset.label}: ${c.raw != null ? Number(c.raw).toFixed(1) + '%' : '--'}`;
                        }
                    }
                }
            },
            scales: {
                y: {
                    min: 0, max: 100,
                    ticks: { color: colors.tick, callback: (v) => `${v}%`, stepSize: 20 },
                    grid: { color: colors.grid }
                },
                x: {
                    ticks: { color: colors.tick, maxTicksLimit: 9 },
                    grid: { display: false }
                }
            }
        }
    });
    // If the canvas was laid out at zero height (e.g. built while its
    // container was hidden), force a resize once it has a real size.
    requestAnimationFrame(() => { if (forecastChartInstance) forecastChartInstance.resize(); });

    // Legend + note follow the data source — each part named for what
    // it is (fixes 1+2): recorded history is never "Live readings",
    // and a demo history next to a backend forecast is never
    // "backend unreachable" (the forecast just proved otherwise).
    const legendItem = document.getElementById('dashForecastLegendItem');
    if (legendItem) legendItem.style.display = (cache.forecastLevels && cache.forecastLevels.length) ? '' : 'none';
    const note = document.getElementById('dashForecastChartNote');
    if (note) {
        if (cache.note) {
            note.textContent = cache.note;
        } else {
            const hasForecast = !!(cache.forecastLevels && cache.forecastLevels.length);
            if (!cache.isDemo) {
                const kind = cache.historyStale ? 'Recorded readings' : 'Live readings';
                note.textContent = hasForecast
                    ? `${kind} (${cache.rangeNote}) + next-step damped-persistence forecast${cache.historyStale ? ' from the last recorded reading' : ''}.`
                    : `${kind} (${cache.rangeNote}).`;
            } else if (hasForecast) {
                note.textContent = cache.forecastStale
                    ? 'Demo history pattern — recorded history not loaded yet. Forecast line is the historical Oct snapshot (08 Oct 2026, not live).'
                    : 'Demo history pattern — recorded history not loaded yet. Forecast line is from the backend.';
            } else if (dashEvidenceFresh('cloud')) {
                note.textContent = 'Recorded history not loaded yet — refreshing…';
            } else {
                note.textContent = (!dashSustainedFailure())
                ? 'Recorded history not loaded yet — backend waking, refreshing…'
                : 'Demo history pattern — backend unreachable. Recorded history not loaded.';
            }
        }
    }
}

/* Forecast Summary card — stable canonical paint first, fresher real
   data only as a replacement (deep-audit bug 5). The old version
   blanked every field to "—" whenever one fetch timed out, and
   repainted whatever forecast the server returned for the same
   08 Oct anchor, so the card varied between loads (45.1% vs 44.5%).
   Now: paint the canonical last-known forecast (44.5% at step +6,
   labelled 08 Oct 2026) immediately; replace it only when the payload
   is anchored on a different (newer) reading than 45.4%. The
   predictions payload carries no reading timestamp (Worker 3 note in
   NOTES.md), so anchor level is the freshness signal available. */
function noteReadingForForecast(data, level) {
    const ts = Date.parse((data && (data.timestamp || data.timestamp_pkt)) || '');
    const newerByTime = Number.isFinite(ts) && ts > Date.parse('2026-10-09T00:00:00Z');
    const newerByLevel = level != null && Math.abs(level - CANONICAL_ANCHOR_LEVEL) > 0.05;
    if ((newerByTime || newerByLevel) && !newerReadingKnown) {
        newerReadingKnown = true;
        if (!forecastSummaryFresh) paintAwaitingForecastSummary();
    }
}
function paintAwaitingForecastSummary() {
    const set = (id, text) => { const el = document.getElementById(id); if (el) el.textContent = text; };
    set('dashForecastValue', '—');
    set('dashForecastStepLabel', 'Expected level (next step, ~9 s)');
    set('dashForecastChangeNote', 'in ~9 s');
    set('dashForecastHorizonNote', '≈9 s ahead');
    set('dashForecastModel', 'Damped persistence');
    set('dashForecastModelNote', 'k=0.70 · live');
    set('dashForecastTrajectory', 'Next-step forecast for the latest recorded reading is loading…');
    set('dashDepletionRate', '—');
    set('dashForecastHorizon', '1 step · ~9 s');
}
function paintCanonicalForecastSummary() {
    if (forecastSummaryFresh) return;
    if (newerReadingKnown) { paintAwaitingForecastSummary(); return; }
    const set = (id, text) => { const el = document.getElementById(id); if (el) el.textContent = text; };
    set('dashForecastValue', '44.5%');
    set('dashForecastStepLabel', 'Expected level (historical step +6 of 6)');
    set('dashForecastChangeNote', 'in 54 s (historical)');
    set('dashForecastHorizonNote', 'historical snapshot');
    set('dashForecastModel', 'Historical LSTM snapshot');
    set('dashForecastModelNote', 'not the live method');
    set('dashForecastTrajectory', 'Historical Oct LSTM snapshot — 08 Oct 2026, not live · step +1: 44.8% → step +6: 44.5%');
    // Change over the horizon in percentage points: 44.5 − 45.4 =
    // −0.9 pp. (Extrapolating that 54 s change to −60.0%/h read as an
    // alarming drawdown next to a near-flat forecast.)
    set('dashDepletionRate', '−0.9 pp');
    set('dashForecastHorizon', 'Historical 6-step snapshot');
}

function isFresherForecast(predData, levels) {
    if (!predData || !levels.length) return false;
    const anchor = Number(predData.current_level);
    return Number.isFinite(anchor) && Math.abs(anchor - CANONICAL_ANCHOR_LEVEL) > 0.05;
}

function updateForecastSummary(predData) {
    if (predData) lastPredData = predData;
    const set = (id, text) => { const el = document.getElementById(id); if (el) el.textContent = text; };
    const forecast = predData && Array.isArray(predData.forecast) ? predData.forecast : [];
    const levels = forecast
        .map(p => Number(p.predicted_level))
        .filter(v => Number.isFinite(v));
    if (!levels.length || !isFresherForecast(predData, levels)) {
        // No forecast, a failed fetch, or a re-run for the same
        // 08 Oct anchor: keep the stable canonical paint, never dashes.
        paintCanonicalForecastSummary();
        return;
    }
    forecastSummaryFresh = true;
    const expected = levels[levels.length - 1];
    // Labels follow the returned horizon: the live contract is the
    // next step (~9 s, damped persistence k=0.70); never leave the
    // historical 6-step / 54 s wording on a live forecast.
    set('dashForecastStepLabel', levels.length === 1
        ? 'Expected level (next step, ~9 s)'
        : `Expected level (step +${levels.length} of ${levels.length})`);
    set('dashForecastChangeNote', `in ~${levels.length * 9} s`);
    set('dashForecastHorizonNote', `≈${levels.length * 9} s ahead`);
    set('dashForecastModel', 'Damped persistence');
    set('dashForecastModelNote', 'k=0.70 · live');
    set('dashForecastValue', `${expected.toFixed(1)}%`);
    // Fix 5: the %/h slope and "Empty in ~X h" extrapolate a 54 s
    // horizon — on stale data that reads as a live drawdown prediction
    // for a tank nobody has measured in weeks. Show the extrapolation
    // ONLY when the shared state positively says the reading is live
    // (fresh backend payload, not stale) and the forecast itself is a
    // fresh backend answer; otherwise hide it behind a plain caveat.
    // renderDashboard re-applies this once /current lands, so a live
    // system still gets the line as soon as liveness is proven.
    const readingLive = !!lastDashData && lastDashData.data_available
        && lastDashData.data_source === 'backend'
        && lastDashData.system_status !== 'stale';
    const forecastFresh = predData.data_source === 'backend' && !!predData.ml_online;
    if (!readingLive || !forecastFresh) {
        const staleKnown = (lastDashData && lastDashData.system_status === 'stale')
            || predData.data_source === 'stale' || predData.data_source === 'offline';
        set('dashForecastTrajectory', staleKnown
            ? 'From the last recorded reading — no live drawdown rate'
            : '—');
        set('dashDepletionRate', '—');
        set('dashForecastHorizon', levels.length === 1 ? '1 step · ~9 s' : `${levels.length} steps`);
        return;
    }
    // Forecast slope over the 6-step (~54 s) horizon, shown as %/hour.
    // This slope is the SINGLE canonical depletion computation: "Empty in"
    // is derived from it (level / |slope|), never from the backend's
    // usage_rate_per_hour (256 %/h live — implausible) or its
    // hours_until_empty (11 min). No "Empty in" figure is shown unless the
    // forecast is actually falling.
    const horizonSeconds = Math.max(forecast.length, levels.length) * 9;
    const slopePerHour = (levels[levels.length - 1]
        - ((predData.current_level != null && Number.isFinite(Number(predData.current_level))) ? Number(predData.current_level) : levels[0]))
        / horizonSeconds * 3600;
    const curLevel = (predData && (predData.current_level != null && Number.isFinite(Number(predData.current_level))))
        ? Number(predData.current_level) : levels[0];
    const emptyIn = (slopePerHour < -0.1 && curLevel > 0)
        ? formatEmptyIn(curLevel / Math.abs(slopePerHour)) : null;
    // Tile shows the change over the horizon itself (pp), the same
    // scale as the canonical paint; %/h extrapolation stays only in
    // the derived "Empty in" estimate, labelled approximate.
    const changePp = levels[levels.length - 1] - curLevel;
    const changeText = `${changePp > 0 ? '+' : changePp < 0 ? '−' : ''}${Math.abs(changePp).toFixed(1)} pp`;
    if (Math.abs(slopePerHour) < 0.1) {
        set('dashForecastTrajectory', '→ Steady — no drawdown in forecast');
        set('dashDepletionRate', '0.0 pp');
    } else if (slopePerHour < 0) {
        set('dashForecastTrajectory', `↘ Falling ${changeText} over ~${horizonSeconds} s${emptyIn ? ` · Empty in ${emptyIn} at this rate` : ''}`);
        set('dashDepletionRate', changeText);
    } else {
        set('dashForecastTrajectory', `↗ Rising ${changeText} over ~${horizonSeconds} s`);
        set('dashDepletionRate', changeText);
    }
    set('dashForecastHorizon', levels.length === 1 ? '1 step · ~9 s' : `${levels.length} steps`);
}

/* "~2.7 h" for 2.72 h, "~3.2 days" beyond 48 h — always from the forecast
   slope, never a separate estimate. */
function formatEmptyIn(hours) {
    if (!Number.isFinite(hours) || hours <= 0) return null;
    if (hours < 48) return `~${hours.toFixed(1)} h`;
    return `~${(hours / 24).toFixed(1)} days`;
}

function scheduleForecastRetry() {
    if (forecastRetryTimer) return;
    const delay = forecastRetryDelayMs;
    forecastRetryDelayMs = Math.min(60000, forecastRetryDelayMs * 2);
    forecastRetryTimer = setTimeout(() => {
        forecastRetryTimer = null;
        loadForecastChart();
    }, delay);
}

async function loadForecastChart() {
    const canvas = document.getElementById('dashForecastChart');
    if (!canvas || typeof Chart === 'undefined') return;
    // One attempt at a time, at most one retry a minute: the shared
    // poller calls this on every backend answer until the chart is
    // complete, and retries must neither pile up on the single-worker
    // backend nor flap the chart back to demo (the old code reset the
    // cache to demo at the start of EVERY attempt).
    if (forecastLoadInFlight) return;
    if (forecastCache && Date.now() - forecastLastAttemptAt < 60000) return;
    forecastLoadInFlight = true;
    forecastLastAttemptAt = Date.now();
    try {
        // Defect 4: build the chart IMMEDIATELY with clearly-labelled
        // demo data on first load, so the panel is never a blank
        // rectangle while the backend (Render free tier, 30-60 s cold
        // start) wakes up. On retries keep whatever real parts are
        // already on screen.
        if (!forecastCache) {
            forecastCache = {
                labels: [...generatePktHourlyLabels(24), '+9s', '+18s', '+27s', '+36s', '+45s', '+54s'],
                historyLevels: [...DEMO_HISTORY_LEVELS],
                forecastLevels: newerReadingKnown ? [] : [...CANONICAL_FORECAST_LEVELS],
                historyLabel: 'Past Levels (Demo — 08 Oct 2026)',
                isDemo: true,
                historyStale: false,
                forecastStale: true,
                rangeNote: '',
                // Paint the last-known backend state instantly: if a
                // recent proof says the backend already answered, the
                // subtitle must not revert to "while we check…" on
                // every reload before settling.
                note: dashEvidenceFresh('cloud')
                    ? 'Showing the last known reading pattern (08 Oct 2026) — backend reachable, sensor offline.'
                    : 'Showing the last known reading pattern (08 Oct 2026) while we check the backend…'
            };
            buildForecastChartFromCache();
            paintCanonicalForecastSummary();
        }
        const prev = forecastCache;

        // Predictions timeout 20 s (aligned with the shared poller):
        // the old 8 s gave up on a waking backend long before /current
        // answered. Summary paints canonical 44.5% immediately and is
        // replaced only by a fresher-anchor payload; the chart line
        // likewise keeps the canonical endpoints for the 08 Oct anchor
        // (stable 44.8/44.5, null gaps kept), never a same-anchor
        // re-run (45.1%) and never dashes.
        const predData = await fetchJsonWithTimeout('/api/web/predictions', 35000);
        let liveForecast = null;
        let forecastStale = false;
        if (predData && Array.isArray(predData.forecast) && predData.forecast.length >= 1
                && (predData.ml_online || predData.data_source === 'stale')) {
            const levels = predData.forecast
                .map(p => Number(p.predicted_level))
                .filter(v => Number.isFinite(v));
            if (levels.length && isFresherForecast(predData, levels)) liveForecast = levels;
            forecastStale = predData.data_source === 'stale' || !predData.ml_online;
        }
        updateForecastSummary(predData);
        if (predData && predData.data_source === 'backend' && predData.ml_online) {
            noteBackendEvidence(['cloud', 'ml']);
        }

        // History: widen automatically (1d -> 7d -> 30d) — the last
        // real reading is ~30 days old, so a 1-day window is usually
        // empty. But if the route itself failed/timed out or served
        // its offline shape, wider windows hit the same dead backend:
        // stop and let the next poller answer retry, instead of three
        // stacked 15 s timeouts.
        let liveHistory = null;
        let liveRangeNote = '';
        let historyStale = false;
        let historyAnswered = false;
        for (const days of [1, 7, 30]) {
            const histData = await fetchJsonWithTimeout(`/api/web/history?days=${days}`, 35000);
            if (!histData || histData.data_source === 'offline') break;
            historyAnswered = true;
            const rows = Array.isArray(histData.readings) ? histData.readings : [];
            if (rows.length >= 6) {
                const sorted = rows
                    .map(r => ({ ts: new Date(r.timestamp).getTime(), level: Number(r.water_level ?? r.level_pct), row: r }))
                    .filter(r => Number.isFinite(r.ts) && Number.isFinite(r.level))
                    .sort((a, b) => a.ts - b.ts);
                if (sorted.length >= 6) {
                    const last24 = sorted.slice(-24);
                    loadAnomalySignalChart(sorted.map(r => r.row || r));
                    liveHistory = {
                        labels: last24.map(r => new Date(r.ts).toLocaleDateString('en-GB', { timeZone: 'Asia/Karachi', day: '2-digit', month: 'short' }) + ' ' + new Date(r.ts).toLocaleTimeString('en-US', { timeZone: 'Asia/Karachi', hour: '2-digit', minute: '2-digit', hour12: true })),
                        levels: last24.map(r => r.level)
                    };
                    const first = new Date(sorted[0].ts);
                    const last = new Date(sorted[sorted.length - 1].ts);
                    const fmt = (d) => d.toLocaleDateString('en-GB', { timeZone: 'Asia/Karachi', day: '2-digit', month: 'short', year: 'numeric' });
                    liveRangeNote = `${fmt(first)} – ${fmt(last)}`;
                    // Same 120 s liveness rule as /current: older than
                    // that is recorded history, never "Live readings".
                    historyStale = Date.now() - last.getTime() > 120000;
                    if (histData.data_source === 'backend') {
                        noteBackendEvidence(['cloud', 'db']);
                    }
                    break;
                }
            }
        }

        // Merge with what is already on screen: a retry that gets the
        // history but blips on predictions (or vice versa) must not
        // throw away the real half it already had.
        const keepHistory = !liveHistory && prev && !prev.isDemo;
        const keepForecast = !liveForecast && prev && prev.forecastLevels && prev.forecastLevels.length;
        const backendAnswered = Boolean(predData) || historyAnswered;
        if (liveHistory || liveForecast || keepHistory || keepForecast) {
            forecastCache = {
                labels: liveHistory
                    ? [...liveHistory.labels, '+9s', '+18s', '+27s', '+36s', '+45s', '+54s']
                    : prev.labels,
                historyLevels: liveHistory ? liveHistory.levels : prev.historyLevels,
                forecastLevels: liveForecast || (keepForecast ? prev.forecastLevels : [...CANONICAL_FORECAST_LEVELS]),
                historyLabel: (liveHistory || keepHistory) ? 'Past Levels' : 'Past Levels (Demo — 08 Oct 2026)',
                isDemo: !(liveHistory || keepHistory),
                historyStale: liveHistory ? historyStale : !!prev.historyStale,
                forecastStale: liveForecast ? forecastStale : !!prev.forecastStale,
                rangeNote: liveHistory ? liveRangeNote : prev.rangeNote,
                note: (liveHistory || keepHistory) ? undefined
                    : 'Backend reachable · sensor offline — showing the last known reading pattern and forecast (08 Oct 2026).'
            };
            forecastChartLive = !forecastCache.isDemo
                && !!(forecastCache.forecastLevels && forecastCache.forecastLevels.length);
            if (forecastChartLive) forecastRetryDelayMs = 20000;
            buildForecastChartFromCache();
            return;
        }
        if (backendAnswered) {
            // Reachable but no usable history/forecast rows: say so
            // calmly, keep the canonical paint, and re-check on the
            // normal poll cadence instead of latching "unreachable".
            forecastRetryDelayMs = 20000;
            forecastCache = Object.assign({}, forecastCache, {
                note: 'Backend reachable · sensor offline — showing the last known reading and forecast (08 Oct 2026).'
            });
            buildForecastChartFromCache();
            return;
        }
        // Nothing answered (cold backend): honest, calm, and a retry is
        // ALWAYS scheduled — this state clears itself when the backend
        // wakes, instead of latching for the life of the page.
        forecastCache = Object.assign({}, forecastCache, {
            note: 'Backend not answering yet — it may be waking from sleep. Showing the last known reading and forecast (08 Oct 2026); retrying automatically…'
        });
        buildForecastChartFromCache();
        scheduleForecastRetry();
    } finally {
        forecastLoadInFlight = false;
    }
}

let dashAnomalyRows = null; // real history rows (anomaly_score/flag), set by forecast loader
function loadAnomalySignalChart(rows) {
    if (Array.isArray(rows)) dashAnomalyRows = rows;
    const canvas = document.getElementById('dashAnomalySignalChart');
    if (!canvas || typeof Chart === 'undefined') return;
    const ctx = canvas.getContext('2d');
    if (anomalyChartInstance) anomalyChartInstance.destroy();
    // Real recorded envelope flags / IF shadow scores only. The old
    // demo series is gone: with no real rows the chart
    // is an honest empty state, never invented health scores.
    const real = (dashAnomalyRows || [])
        .filter(r => r && (r.anomaly_score != null || r.anomaly_flag != null || r.anomaly != null))
        .slice(-24);
    const note = document.getElementById('dashAnomalyChartNote');
    if (!real.length) {
        if (note) note.textContent = 'Badge: safety envelope (TDS \u2264 450 ppm, turbidity < 5 NTU, temp \u2264 45 \u00b0C, level 20\u201385%). Chart: no recorded Isolation Forest scores loaded yet \u2014 nothing illustrative is plotted.';
        canvas.setAttribute('aria-label', 'Isolation Forest chart unavailable: no recorded scores loaded');
        anomalyChartInstance = new Chart(ctx, {
            type: 'line',
            data: { labels: [], datasets: [{ label: 'No recorded IF scores', data: [] }] },
            options: { responsive: true, maintainAspectRatio: false,
                plugins: { legend: { display: false } },
                scales: { y: { min: -0.5, max: 0.5 }, x: { ticks: { maxTicksLimit: 9 } } } }
        });
        return;
    }
    const labels = real.map(r => {
        const d = new Date(r.timestamp);
        return isNaN(d.getTime()) ? '' : d.toLocaleDateString('en-GB', { timeZone: 'Asia/Karachi', day: '2-digit', month: 'short' })
            + ' ' + d.toLocaleTimeString('en-US', { timeZone: 'Asia/Karachi', hour: '2-digit', minute: '2-digit', hour12: true });
    });
    const scores = real.map(r => (r.anomaly_score != null && Number.isFinite(Number(r.anomaly_score))) ? Number(r.anomaly_score) : null);
    const flags = real.map(r => ((r.anomaly_flag === 1 || r.anomaly === true) ? 0 : null));
    const hasScores = scores.some(v => v !== null);
    if (note) note.textContent = hasScores
        ? 'Badge: safety envelope. Chart: recorded Isolation Forest shadow scores (cutoff 0) with envelope-flagged readings marked; stale readings are labelled in the portal pill.'
        : 'Badge: safety envelope. Chart: envelope-flagged recorded readings only \u2014 Isolation Forest shadow score unavailable for these rows.';
    canvas.setAttribute('aria-label', 'Chart of recorded Isolation Forest shadow scores and envelope-flagged readings');
    anomalyChartInstance = new Chart(ctx, {
        type: 'line',
        data: { labels, datasets: [
            { label: 'IF shadow score (recorded)', data: scores, borderColor: '#34d399',
              borderWidth: 2.5, fill: false, tension: 0.25, pointRadius: 3, spanGaps: false },
            { label: 'Envelope-flagged reading', data: flags, borderColor: '#ef4444',
              backgroundColor: '#ef4444', showLine: false, pointRadius: 6, pointStyle: 'triangle' },
            { label: 'Cutoff 0', data: real.map(() => 0), borderColor: '#f87171',
              borderDash: [5, 4], borderWidth: 2, pointRadius: 0 }
        ] },
        options: { responsive: true, maintainAspectRatio: false,
            interaction: { mode: 'index', intersect: false },
            plugins: { legend: { display: false },
                tooltip: { callbacks: { label: (c) => ` ${c.dataset.label}: ${c.raw == null ? '--' : c.raw}` } } },
            scales: { y: { min: -0.5, max: 0.5, ticks: { stepSize: 0.25 } },
                      x: { ticks: { maxTicksLimit: 9, maxRotation: 0, autoSkip: true } } } }
    });
}

/* handleSimulatedAnomaly removed 2026-11-08: the drill injected a fake
   '[TEST] Fake contamination' row into the real alert feed, overwrote the
   live TDS/turbidity tiles with invented values (845 ppm / 3.42 NTU) and
   inflated the alert badges. The drill trigger was removed from the
   Predictions page (Test Alert button deleted 2026-11-08); the modal in
   app.js is now unreachable from the portal. The dashboard no longer
   fabricates feed rows or tile values. */

/* Dec 3 fix 7 — Tank Dimensions modal. The gauge label promises tank
   dimensions, so the gauge opens this, not the Water Level sensor modal.
   Every value comes from the gauge card itself — no invented dimensions:
   estimated capacity is the gauge's own "Est. N L (prototype can)"
   (level × 10 L), current level is the gauge number, and Low 20% /
   Normal 78% / Full 85% are the thresholds printed under the gauge.
   "Normal: 78%" is restated exactly as printed; no meaning is invented
   for it beyond being the gauge's nominal marker. */

// Keep Tab inside an open modal (both dashboard dialogs).
function trapModalTab(modal, e) {
    if (e.key !== 'Tab' || modal.style.display !== 'flex') return;
    const focusables = [...modal.querySelectorAll('button, a[href], [tabindex]:not([tabindex="-1"])')]
        .filter(el => !el.disabled && el.offsetParent !== null);
    if (!focusables.length) return;
    const first = focusables[0], last = focusables[focusables.length - 1];
    if (e.shiftKey && document.activeElement === first) { e.preventDefault(); last.focus(); }
    else if (!e.shiftKey && document.activeElement === last) { e.preventDefault(); first.focus(); }
}

function initTankDimsModal() {
    const modal = document.getElementById('tankDimsModal');
    const closeBtn = document.getElementById('tankDimsCloseBtn');
    const dismissBtn = document.getElementById('tankDimsDismissBtn');
    const gauge = document.getElementById('dashGaugeWrap');
    if (!modal || !gauge) return;

    let lastTrigger = null;
    const hide = () => {
        modal.style.display = 'none';
        modal.setAttribute('aria-hidden', 'true');
        if (lastTrigger && document.contains(lastTrigger)) lastTrigger.focus();
        lastTrigger = null;
    };
    const open = (trigger) => {
        lastTrigger = trigger || null;
        const capEl = document.getElementById('tankDimsCapacity');
        const lvlEl = document.getElementById('tankDimsLevel');
        if (capEl) capEl.textContent = document.getElementById('gaugeLitersEstimate')?.textContent || '—';
        if (lvlEl) lvlEl.textContent = document.getElementById('gaugeNumberDisplay')?.textContent || '—';
        modal.style.display = 'flex';
        modal.setAttribute('aria-hidden', 'false');
        if (closeBtn) closeBtn.focus();
    };
    if (closeBtn) closeBtn.addEventListener('click', hide);
    if (dismissBtn) dismissBtn.addEventListener('click', hide);
    modal.addEventListener('click', (e) => {
        if (e.target === modal) hide();
    });
    document.addEventListener('keydown', (e) => {
        if (e.key === 'Escape' && modal.style.display === 'flex') hide();
        trapModalTab(modal, e);
    });
    gauge.addEventListener('click', () => open(gauge));
    gauge.addEventListener('keydown', (e) => {
        if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); open(gauge); }
    });
}

function setText(id, val) {
    const el = document.getElementById(id);
    if (el) el.textContent = val;
}

/* Brief pulse on a number when fresh data arrives — shows the app is live. */
function flashEl(id) {
    const el = document.getElementById(id);
    if (!el) return;
    el.classList.remove('val-flash');
    void el.offsetWidth;
    el.classList.add('val-flash');
}

// Interactive Hardware Telemetry Inspector
function initHardwareInspectorModal() {
    const modal = document.getElementById('telemetryInspectorModal');
    const closeBtn = document.getElementById('inspectorCloseBtn');
    const dismissBtn = document.getElementById('inspectorDismissBtn');
    if (!modal) return;

    // Audit 16 Nov: the inspector closed on backdrop click only. Escape
    // closes it too, and focus returns to the card that opened it (the
    // cards are tabindex="0" buttons in dashboard.html so focus has
    // somewhere to return to; Enter/Space open it for keyboard users).
    let lastTrigger = null;
    const hide = () => {
        modal.style.display = 'none';
        modal.setAttribute('aria-hidden', 'true');
        if (lastTrigger && document.contains(lastTrigger)) lastTrigger.focus();
        lastTrigger = null;
    };
    if (closeBtn) closeBtn.addEventListener('click', hide);
    if (dismissBtn) dismissBtn.addEventListener('click', hide);
    modal.addEventListener('click', (e) => {
        if (e.target === modal) hide();
    });
    document.addEventListener('keydown', (e) => {
        if (e.key === 'Escape' && modal.style.display === 'flex') hide();
        trapModalTab(modal, e);
    });

    const specs = {
        level: {
            icon: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M12 2.69l5.66 5.66a8 8 0 1 1-11.31 0z"></path></svg>',
            title: 'Water Level Sensor (ultrasonic)',
            subtitle: 'Ultrasonic level sensor · air-gap measurement',
            val: () => `${document.getElementById('levelValue')?.textContent || '—'}%`,
            pinout: 'Trigger: GPIO 5 | Echo: GPIO 18 (5V Buck Powered)',
            standard: 'Normal: 20% - 85% (Low alert < 20%, Full stop > 85%)',
            formula: 'Level% = max(0, min(100, ((TankDepth - EchoCm) / UsableHeight) * 100))',
            desc: 'The JSN-SR04T waterproof transducer emits 40 kHz ultrasonic bursts into the tank headspace. The echo time-of-flight is sampled with microsecond precision on ESP32 to compute surface height without corrosion.'
        },
        tds: {
            icon: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polygon points="13 2 3 14 12 14 11 22 21 10 12 10 13 2"></polygon></svg>',
            title: 'TDS Sensor (dissolved solids)',
            subtitle: 'Dissolved solids (conductivity) probe',
            val: () => `${document.getElementById('tdsValue')?.textContent || '—'} ppm`,
            pinout: 'Analog ADC: GPIO 34 (12-bit ADC0 attenuation)',
            standard: 'Envelope: ≤ 450 ppm · Above envelope 450–500 ppm · Above envelope + WHO guideline > 500 ppm',
            formula: 'V_out = ADC * (3.3 / 4095); TDS = (V_out * 133.42) / (1 + 0.02 * (T_c - 25))',
            desc: 'Measures electrolytic conductance across titanium probe pins. Compensated dynamically against DS18B20 temperature coefficient (2%/°C) to prevent thermal calibration drift.'
        },
        turbidity: {
            icon: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M2 12c2-2.5 4-2.5 6 0s4 2.5 6 0 4-2.5 6 0"></path><path d="M2 17c2-2.5 4-2.5 6 0s4 2.5 6 0 4-2.5 6 0"></path></svg>',
            title: 'Cloudiness Sensor (optical)',
            subtitle: 'Optical turbidity sensor',
            val: () => `${document.getElementById('turbidityValue')?.textContent || '—'} NTU`,
            pinout: 'Analog Out: GPIO 35 (ADC1 Channel 7)',
            standard: 'Safe drinking: < 5.0 NTU',
            formula: 'NTU = -1120.4 * V² + 5742.3 * V - 4352.9 (Clear Water ≈ 4.2V)',
            desc: 'Projects infrared light across the fluid sample. Suspended colloidal silts and particles attenuate transmission, lowering sensor photodiode output voltage below 2.5V.'
        },
        temp: {
            icon: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M14 14.76V3.5a2.5 2.5 0 0 0-5 0v11.26a4.5 4.5 0 1 0 5 0z"></path></svg>',
            title: 'Temperature Sensor (waterproof)',
            subtitle: 'DS18B20 digital temperature sensor',
            val: () => `${document.getElementById('temperatureValue')?.textContent || '—'} °C`,
            pinout: '1-Wire Bus: GPIO 4 (with 4.7kΩ pull-up resistor)',
            standard: 'Good: 10°C - 25°C (Too hot above 45°C)',
            formula: 'Dallas 1-Wire 12-bit digital scratchpad register readout (±0.5°C)',
            desc: 'Monitors reservoir temperature gradients to track thermal stagnation, legionella incubation thresholds, and calibrate the TDS electrochemical conductance slope.'
        },
        pump: {
            icon: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="3"></circle><path d="M12 2v3M12 19v3M2 12h3M19 12h3M4.9 4.9 7 7M17 17l2.1 2.1M19.1 4.9 17 7M7 17l-2.1 2.1"></path></svg>',
            title: 'Pump switch (relay)',
            subtitle: 'Pump Controller',
            val: () => document.getElementById('pumpValue')?.textContent || 'OFF',
            pinout: 'Pump switch (automatic)',
            standard: 'Automatic fail-safe interlock with dry-run protection (<20%) and overflow shutoff (>85%)',
            formula: 'ON = pumping | OFF = resting',
            desc: 'Relay switch between the ESP32 and the 12V pump, interlocked by the low-water and tank-full safety limits. Manual commands stay disabled while the sensor is offline.'
        }
    };

    const openInspector = (type, trigger) => {
        const item = specs[type] || specs.level;
        lastTrigger = trigger || null;
        const iconEl = document.getElementById('inspectorIcon');
        const titleEl = document.getElementById('inspectorTitle');
        const subEl = document.getElementById('inspectorSubtitle');
        const liveValEl = document.getElementById('inspectorLiveVal');
        const pinEl = document.getElementById('inspectorPinout');
        const stdEl = document.getElementById('inspectorStandard');
        const formEl = document.getElementById('inspectorFormula');
        const descEl = document.getElementById('inspectorDescription');

        if (iconEl) iconEl.innerHTML = item.icon;
        if (titleEl) titleEl.textContent = item.title;
        if (subEl) subEl.textContent = item.subtitle;
        if (liveValEl) liveValEl.textContent = item.val();
        // 2026-12-03: the static badge used to claim "Calibrated & Operating
        // Nominally" for a sensor offline 56 days. Set it from freshness.
        const healthBadge = document.getElementById('inspectorHealthBadge');
        if (healthBadge) {
            const cached = (typeof window.AquaFlow !== 'undefined' && window.AquaFlow.readLastKnown)
                ? window.AquaFlow.readLastKnown() : null;
            const cur = cached && cached.current;
            const stale = !cur || cur.system_status === 'stale' || cur.data_source === 'offline';
            healthBadge.textContent = stale
                ? '\u25cf Sensor offline \u2014 last known value'
                : '\u25cf Calibrated & Operating Nominally';
        }
        if (pinEl) pinEl.textContent = item.pinout;
        if (stdEl) stdEl.textContent = item.standard;
        if (formEl) formEl.textContent = item.formula;
        if (descEl) descEl.textContent = item.desc;

        if (window.AquaFlow?.playDropletChime) {
            window.AquaFlow.playDropletChime();
        }
        modal.style.display = 'flex';
        modal.setAttribute('aria-hidden', 'false');
        if (closeBtn) closeBtn.focus();
    };

    // Dec 3 fix 7: the gauge no longer opens the Water Level sensor
    // modal — its label promised "Tank Dimensions & Telemetry Breakdown".
    // The gauge now opens the tank-dimensions modal (initTankDimsModal
    // below); the level sensor modal is still reachable from the Level
    // telemetry card.
    const inspectorTriggers = [
        ['levelCard', 'level'], ['tdsCard', 'tds'],
        ['turbidityCard', 'turbidity'], ['temperatureCard', 'temp'], ['pumpCard', 'pump']
    ];
    inspectorTriggers.forEach(([id, type]) => {
        const el = document.getElementById(id);
        if (!el) return;
        el.addEventListener('click', (e) => { if (e.target.closest('a')) return; openInspector(type, el); });
        el.addEventListener('keydown', (e) => {
            if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); openInspector(type, el); }
        });
    });
}
