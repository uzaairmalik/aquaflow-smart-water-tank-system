// AquaFlow Web Dashboard - Main JavaScript
/* Shared human-readable age formatter — ONE source for every "last
   reading … ago" string (portal pill in base.html, dashboard node bar,
   quality badge). 2613469s -> "30 days 11h"; 3723s -> "1h 2m"; 45s -> "45s".
   Defined here (app.js loads before every page script and the base.html
   inline script) so no page keeps its own copy. */
function aquaflowFormatAge(seconds) {
    if (seconds == null || !(seconds != null && Number.isFinite(Number(seconds)))) return 'unknown time';
    const s = Math.round(Number(seconds));
    if (s < 60) return `${s}s`;
    if (s < 3600) return `${Math.floor(s / 60)}m ${s % 60}s`;
    if (s < 86400) return `${Math.floor(s / 3600)}h ${Math.floor((s % 3600) / 60)}m`;
    const days = Math.floor(s / 86400);
    const hours = Math.floor((s % 86400) / 3600);
    return hours ? `${days} days ${hours}h` : `${days} day${days === 1 ? '' : 's'}`;
}
window.AquaFlowFormatAge = aquaflowFormatAge;

/* Instant paint — last-known telemetry cache (17 Nov, Issue 1: page-switch
   reconnect is slow). The portal is server-rendered Flask, not an SPA, so
   every navigation is a full page load that re-fetches /api/web/current
   from the Render free-tier backend, which sleeps and takes 15–50 s to
   wake. Each page therefore showed "—" / "Checking connections" from
   scratch. Fix: the last successful /api/web/current payload (and the
   last /api/web/alerts payload) is stored in sessionStorage — same
   tab-scoped pattern as the History cache (history.js) — and painted
   immediately on the next page load, honestly labelled "Last known",
   while a fresh fetch runs in the background and replaces it in place.
   Only real backend payloads are ever stored; nothing is invented.
   sessionStorage (not localStorage) is deliberate: a new tab starts
   honest ("Checking connections") instead of painting a reading from
   days ago, and closing the tab drops the cache with it. */
const LAST_KNOWN_KEY = 'aquaflow:lastKnown-v1';

/* "14:32" in PKT from a Date.now() ms stamp — the fetch time shown on
   last-known labels ("Last known — 14:32 PKT"). Same formatter style as
   history.js fmtClockPk; kept separate so app.js has no dependency on a
   page script. */
function aquaflowFormatClockPkt(ms) {
    if (ms == null) return '—';
    const d = new Date(ms);
    return isNaN(d.getTime()) ? '—' : d.toLocaleTimeString('en-GB', {
        timeZone: 'Asia/Karachi', hour: '2-digit', minute: '2-digit'
    });
}
window.AquaFlowFormatClockPkt = aquaflowFormatClockPkt;

const AquaFlow = {
    config: {
        apiBase: '/api/web',
        // 30s poll: the Render free-tier backend serves one worker; 10s polling
// plus retries was tripping edge rate limits (429s) under ESP32 load.
        refreshInterval: 30000,
        chartColors: {
            teal: '#00D09C',
            tealTransparent: 'rgba(0, 208, 156, 0.1)',
            tealGradient: 'rgba(0, 208, 156, 0.3)',
            warning: '#FFB800',
            danger: '#FF4D4F',
            grid: '#1A3A5C',
            text: '#8BA3BE'
        }
    },

    state: {
        currentReading: null,
        isOnline: true,
        refreshTimer: null,
        charts: {}
    },

    // API client — 25 s hard timeout (matches the backend read timeout):
    // a cold Render backend used to leave this fetch hanging with no
    // timeout at all, so the 30 s poller could stack overlapping
    // requests on the single gunicorn worker. Pass timeoutMs to override.
    async fetch(endpoint, options = {}) {
        const { timeoutMs = 25000, ...fetchOptions } = options;
        const controller = new AbortController();
        const timer = setTimeout(() => controller.abort(), timeoutMs);
        try {
            const response = await fetch(`${this.config.apiBase}${endpoint}`, {
                ...fetchOptions,
                signal: controller.signal,
                headers: {
                    'Content-Type': 'application/json',
                    ...fetchOptions.headers
                }
            });
            if (!response.ok) throw new Error(`HTTP ${response.status}`);
            return await response.json();
        } catch (error) {
            this.setOffline(true);
            throw error;
        } finally {
            clearTimeout(timer);
        }
    },

    // --- Last-known cache (17 Nov, Issue 1) --------------------------------
    // One sessionStorage entry: { v, fetchedAt, current, alerts,
    // alertsFetchedAt }. `current` is a /api/web/current payload,
    // `alerts` a /api/web/alerts payload. Both are stored only on a
    // successful fetch that actually carries data — an offline-shaped
    // payload (sensors: null) must never overwrite a good reading.
    readLastKnown() {
        try {
            const parsed = JSON.parse(sessionStorage.getItem(LAST_KNOWN_KEY) || 'null');
            const base = (parsed && typeof parsed === 'object') ? parsed : {};
            if (base.current != null && (typeof base.current !== 'object' || !('data_available' in base.current))) return null;
            if (base.alerts != null && (typeof base.alerts !== 'object' || !Array.isArray(base.alerts.alerts))) return null;
            if (!base.current || !base.current.sensors) {
                // Cold load / new tab: session cache is empty, but the
                // last real reading persists in localStorage (same
                // pattern as last alerts). Paint it instantly, honestly
                // labelled last-known; fresh fetch replaces it.
                const persisted = JSON.parse(localStorage.getItem('aquaflow:lastCurrent-v1') || 'null');
                if (persisted && persisted.current && persisted.current.sensors) {
                    base.current = persisted.current;
                    base.fetchedAt = persisted.fetchedAt || base.fetchedAt || null;
                }
            }
            return (base.current || base.alerts) ? base : null;
        } catch (e) {
            return null;
        }
    },

    // One status derivation for cached paint: recompute reading age
    // NOW. A payload that was live when stored must never repaint as
    // Live API Sync / sensor online after it has gone stale, and a
    // cached paint proves nothing about backend reachability now.
    normalizeCachedCurrent(cached) {
        const data = cached && cached.current;
        if (!data || !data.sensors) return data;
        const out = Object.assign({}, data, {
            connections: Object.assign({}, data.connections || {})
        });
        const ts = Date.parse(out.timestamp || out.timestamp_pkt || '');
        const age = Number.isFinite(ts)
            ? Math.max(0, Math.floor((Date.now() - ts) / 1000))
            : out.last_reading_age_seconds;
        out.last_reading_age_seconds = (age == null ? null : age);
        const fresh = age != null && age < 120;
        out.backend_reachable = false;
        out.connections.esp32_online = false;
        if (!fresh) {
            out.system_status = 'stale';
            out.data_source = 'stale';
            out.stale = true;
        } else {
            // Fresh when stored, not yet re-proven: last-known, not live.
            out.data_source = 'stale';
            out.stale = true;
        }
        return out;
    },

    saveLastKnown(patch) {
        try {
            const prev = this.readLastKnown() || {};
            const next = {
                v: 1,
                fetchedAt: prev.fetchedAt || null,
                current: prev.current || null,
                alerts: prev.alerts || null,
                alertsFetchedAt: prev.alertsFetchedAt || null,
                ...patch
            };
            sessionStorage.setItem(LAST_KNOWN_KEY, JSON.stringify(next));
            if (patch.current && patch.current.sensors) {
                try {
                    localStorage.setItem('aquaflow:lastCurrent-v1', JSON.stringify({
                        current: patch.current,
                        fetchedAt: patch.fetchedAt || Date.now()
                    }));
                } catch (e) { /* private mode */ }
            }
        } catch (e) {
            // Private mode / quota: the page still works, it just cannot
            // repaint last-known data after a page switch. Same guard as
            // the History cache.
            console.warn('Last-known cache write failed:', e);
        }
    },

    // Paint the cached payload into the shared chrome (telemetry cards,
    // status chips, header) BEFORE any fetch runs. Returns true when
    // something was painted. The header must not sit on "Checking
    // connections" for 20 s while cached data is already on screen — it
    // says "Last known data — refreshing…" until the background fetch
    // lands and updateConnectionStatus() writes the real status.
    // Page scripts paint their own page from the same cache (they run
    // after this listener, so they cannot rely on an event for it).
    paintLastKnown() {
        const cached = this.readLastKnown();
        if (!cached) return false;
        // Alert badges paint independently of telemetry: a cache holding
        // alerts but no current reading must still not leave the bell on
        // its placeholder (or on a stale count) until a fetch lands.
        this.paintCachedAlertBadges(cached.alerts);
        if (!cached.current || !cached.current.sensors) return false;
        const data = this.normalizeCachedCurrent(cached);
        this.state.currentReading = data;
        this._hasPaintedData = true;
        this.updateUI(data);
        this.updateConnectionStatus(data);
        // Instant status paint (2026-12-16): cached payload proves the
        // last known state, not reachability now. Label it with its
        // fetch time instead of sitting on Cloud/AI/Database
        // "Checking…" for the whole cold-backend wait on every page.
        // Fresh fetch replaces these labels in place; settle rule and
        // honest stale/sensor-offline wording are unchanged.
        const at = cached.fetchedAt
            ? ` · ${aquaflowFormatClockPkt(cached.fetchedAt)} PKT` : '';
        const conns = data.connections || {};
        this.setStatusChip('cloudStatusChip',
            conns.cloud_online ? `Cloud Last known${at}` : `Cloud Last known offline${at}`,
            false, 'stale');
        this.setStatusChip('mlStatusChip',
            conns.ml_online ? `AI Last known${at}` : `AI Last known offline${at}`,
            false, 'stale');
        this.setStatusChip('dbStatusChip',
            conns.database_online ? `Database Last known${at}` : `Database Last known offline${at}`,
            false, 'stale');
        this.updateHeaderHealth(null,
            `Last known status${at} — refreshing…`, true);
        return true;
    },

    // Alert badges (nav pill + header bell) from the cached alerts
    // payload — same unread count every other alert count uses.
    // ONE badge painter for nav pill + header bell: same count, same
    // data-count (CSS hides both at zero), bell link label carries the
    // count for screen readers. Every caller (cached paint, watcher)
    // goes through here so the two badges can never disagree.
    paintAlertBadges(unread) {
        const count = Math.max(0, Number(unread) || 0);
        const navBadge = document.getElementById('portalAlertBadge');
        if (navBadge) {
            navBadge.textContent = String(count);
            navBadge.setAttribute('data-count', String(count));
        }
        const bellBadge = document.getElementById('headerAlertCount');
        if (bellBadge) {
            bellBadge.textContent = String(count);
            bellBadge.setAttribute('data-count', String(count));
            const bellLink = bellBadge.closest('a');
            if (bellLink) bellLink.setAttribute('aria-label',
                count === 0 ? 'View alerts, no unread alerts'
                            : `View alerts, ${count} unread`);
        }
        const alertsPill = navBadge ? navBadge.closest('a') : null;
        if (alertsPill) alertsPill.setAttribute('aria-label',
            count === 0 ? 'Alerts, no unread alerts' : `Alerts, ${count} unread`);
        // Dashboard "Alerts Center (N unread)" is the SAME count — paint
        // it here too so bell/nav/recent can never disagree (deep-audit
        // bug 2: dashboard.js used to paint only this badge, from the
        // server's unfiltered `unread`, while the bell used the filtered
        // list).
        const dashBadge = document.getElementById('dashAlertCountBadge');
        if (dashBadge) dashBadge.textContent = String(count);
        // Persist for instant paint on the next load/tab: without it a
        // fresh tab sat on "…" placeholders until /api/web/alerts
        // answered (up to 25 s on a cold backend). The fresh fetch
        // replaces it in place; dismissal filtering still applies to
        // the stored feed (storeAlerts) and synthetic keys are checked
        // again at paint time in base.html.
        try {
            localStorage.setItem('aquaflow:lastUnread',
                JSON.stringify({ count, at: Date.now() }));
        } catch (e) { /* private mode */ }
    },

    dismissedSyntheticKeys() {
        try {
            const keys = JSON.parse(localStorage.getItem('aquaflow.dismissedSynthetic') || '[]');
            return Array.isArray(keys) ? keys.filter(k => typeof k === 'string') : [];
        } catch (e) { return []; }
    },

    readSyntheticKeys() {
        try {
            const keys = JSON.parse(localStorage.getItem('aquaflow.readSynthetic') || '[]');
            return Array.isArray(keys) ? keys.filter(k => typeof k === 'string') : [];
        } catch (e) { return []; }
    },

    // Dismissal key for a synthetic alert, derived exactly as alerts.js /
    // app.py derive it when the payload (e.g. an older cached copy) has
    // no dismissal_key field. The old visibleAlerts() required the field,
    // so a cached payload without it resurrected a dismissed alert.
    syntheticKeyForAlert(alert) {
        if (!alert || !(alert.id >= 9000)) return null;
        if (typeof alert.dismissal_key === 'string' && alert.dismissal_key) return alert.dismissal_key;
        const m = String(alert.message || '').toLowerCase();
        const rule = m.includes('tds') ? 'tds-high' : (m.includes('temperature') ? 'temp-high' : null);
        if (!rule || !alert.timestamp) return null;
        const d = new Date(alert.timestamp);
        if (isNaN(d.getTime())) return null;
        try {
            const parts = new Intl.DateTimeFormat('en-CA', {
                timeZone: 'Asia/Karachi', year: 'numeric', month: '2-digit', day: '2-digit',
                hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23'
            }).formatToParts(d);
            const get = t => parts.find(x => x.type === t).value;
            return `${rule}@${get('year')}-${get('month')}-${get('day')}T${get('hour')}:${get('minute')}:${get('second')}`;
        } catch (e) { return null; }
    },

    // THE dismissal/read filter every alert painter must use. Reads
    // localStorage fresh on every call (never a set captured at page
    // load), so a dismissal made seconds ago — this tab or another —
    // is honoured by cached paint, fresh fetch and watcher alike.
    // Returns copies; acknowledged synthetics are marked read.
    visibleAlerts(list) {
        const dismissed = new Set(this.dismissedSyntheticKeys());
        const readKeys = new Set(this.readSyntheticKeys());
        return (Array.isArray(list) ? list : [])
            .filter(a => {
                const k = this.syntheticKeyForAlert(a);
                return !(k && dismissed.has(k));
            })
            .map(a => {
                const k = this.syntheticKeyForAlert(a);
                return (k && readKeys.has(k) && !a.read) ? Object.assign({}, a, { read: true }) : a;
            });
    },

    alertsUrl() {
        const keys = this.dismissedSyntheticKeys();
        return '/api/web/alerts' + (keys.length
            ? ('?dismissed_synthetic=' + keys.map(encodeURIComponent).join(',')) : '');
    },

    // Store ONLY the dismissal-filtered list + its corrected unread, so
    // no cached paint can resurrect a dismissed synthetic. (dashboard.js
    // used to cache the raw payload, overwriting the filtered copy the
    // watcher had stored — whichever fetch landed last won.)
    storeAlerts(data, visible) {
        if (!data || !Array.isArray(data.alerts)) return;
        const list = Array.isArray(visible) ? visible : this.visibleAlerts(data.alerts);
        const stored = Object.assign({}, data,
            { alerts: list, unread: list.filter(a => !a.read).length });
        this.saveLastKnown({ alerts: stored, alertsFetchedAt: Date.now() });
        try {
            localStorage.setItem('aquaflow:lastAlerts', JSON.stringify(
                Object.assign({}, stored, { fetchedAt: Date.now() })));
        } catch (e) { /* private mode / quota */ }
    },

    // ONE shared /api/web/alerts fetch for base.html chrome, dashboard
    // feed, alerts page and the watcher. Concurrent callers share the
    // in-flight request; a result younger than 5 s is reused unless
    // force is set (alerts-page 15 s refresh / manual refresh). This
    // removes the race where three painters fetched separately and the
    // slowest (oldest) response overwrote the others' counts.
    // Resolves { data, alerts (filtered), unread, fetchedAt } or null.
    // Paints bell/nav/dashboard badges and the cache centrally.
    fetchAlertsShared(options = {}) {
        const force = Boolean(options.force);
        const timeoutMs = options.timeoutMs || 25000;
        if (this._alertsPromise) return this._alertsPromise;
        if (!force && this._alertsResult && Date.now() - this._alertsResult.fetchedAt < 5000) {
            return Promise.resolve(this._alertsResult);
        }
        this._alertsPromise = (async () => {
            const controller = new AbortController();
            const timer = setTimeout(() => controller.abort(), timeoutMs);
            try {
                const res = await fetch(this.alertsUrl(), { cache: 'no-store', signal: controller.signal });
                if (!res.ok) return null;
                const data = await res.json();
                if (!data || !Array.isArray(data.alerts)) return null;
                const alerts = this.visibleAlerts(data.alerts);
                const unread = alerts.filter(a => !a.read).length;
                const result = { data, alerts, unread, fetchedAt: Date.now() };
                this._alertsResult = result;
                this.paintAlertBadges(unread);
                this.storeAlerts(data, alerts);
                return result;
            } catch (e) {
                return null;
            } finally {
                clearTimeout(timer);
                this._alertsPromise = null;
            }
        })();
        return this._alertsPromise;
    },

    paintCachedAlertBadges(alertsData) {
        if (!alertsData || !Array.isArray(alertsData.alerts)) return;
        // Count the dismissal-filtered list, never the stored `unread`:
        // a dismissal made after this payload was cached must not
        // resurrect in the bell on the next page switch.
        const unread = this.visibleAlerts(alertsData.alerts).filter(a => !a.read).length;
        this.paintAlertBadges(unread);
    },

    // Initialize — each step is guarded so one failing module can never
    // kill the rest: in particular the alert-modal wiring (Escape +
    // focus return) must bind even if theme/settings/polling break.
    // (The showcase had exactly this failure class: a Chart.js throw in
    // an earlier init step aborted the chain before the resource modal
    // was ever wired — see SUMMARY.md patch for showcase/js/app.js.)
    init() {
        // Double-including app.js (or a second DOMContentLoaded handler)
        // must not bind the theme toggle twice: two click handlers flip
        // the theme twice per click and the toggle looks stuck.
        if (this._initialized) return;
        this._initialized = true;
        const safe = (name, fn) => {
            try { fn(); } catch (e) { console.warn(`AquaFlow init step failed (${name}):`, e); }
        };
        safe('theme', () => this.initTheme());
        safe('settings', () => this.initSettings());
        safe('alertModal', () => this.initAlertModal());
        safe('alertSound', () => this.initAlertSound());
        safe('alertWatcher', () => this.initAlertWatcher());
        safe('3dCards', () => this.initInteractive3DCards());
        safe('pageOpenedTime', () => this.paintPageOpenedTime());
        safe('clock', () => this.updateTime());
        setInterval(() => this.updateTime(), 1000);
        // Instant paint BEFORE the first fetch: a page switch repaints
        // last-known telemetry at once; startPolling() then refreshes
        // it in the background.
        safe('paintLastKnown', () => this.paintLastKnown());
        safe('polling', () => this.startPolling());
    },

    // Header chip "Page opened HH:MM PKT" (header.html): set ONCE, when
    // the page loads. It used to be id="lastSyncTime", rewritten every
    // second by updateTime() under the label "Last Sync" — a wall clock
    // presented as a data sync. The footer clock (#currentTime) is still
    // a live wall clock, but it carries no sync/data label.
    paintPageOpenedTime() {
        const el = document.getElementById('pageOpenedTime');
        if (!el) return;
        el.textContent = `${new Date().toLocaleTimeString('en-US', {
            timeZone: 'Asia/Karachi',
            hour: '2-digit',
            minute: '2-digit',
            hour12: true
        })} PKT`;
    },

    // ONE theme applier for the portal: toggle click, Settings Apply
    // and cross-tab storage sync all go through here, so data-theme,
    // icon, label, aria-pressed and the stored key can never drift
    // apart. (Deep-audit bug 3: Settings Apply used to set data-theme
    // directly while initTheme kept a stale closure copy — the next
    // toggle click then "flipped" to the theme already on screen and
    // looked dead, with aria-pressed disagreeing with the theme.)
    applyTheme(theme, persist) {
        const next = theme === 'light' ? 'light' : 'dark';
        document.documentElement.setAttribute('data-theme', next);
        if (persist) {
            try { localStorage.setItem('aquaflow-theme', next); } catch (e) { /* private mode */ }
        }
        const btn = document.getElementById('themeToggle');
        const icon = document.getElementById('themeIcon');
        const label = document.getElementById('themeLabel');
        const isDark = next === 'dark';
        if (icon) {
            icon.innerHTML = isDark
                ? `<circle cx="12" cy="12" r="5"></circle><line x1="12" y1="1" x2="12" y2="3"></line><line x1="12" y1="21" x2="12" y2="23"></line><line x1="4.22" y1="4.22" x2="5.64" y2="5.64"></line><line x1="18.36" y1="18.36" x2="19.78" y2="19.78"></line><line x1="1" y1="12" x2="3" y2="12"></line><line x1="21" y1="12" x2="23" y2="12"></line><line x1="4.22" y1="19.78" x2="5.64" y2="18.36"></line><line x1="18.36" y1="5.64" x2="19.78" y2="4.22"></line>`
                : `<path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z"></path>`;
        }
        if (label) label.textContent = isDark ? 'Light' : 'Dark';
        if (btn) {
            // aria-pressed=true means "dark theme is on" (same
            // semantics on showcase + login/register); label/title
            // name the theme a click switches TO.
            btn.setAttribute('aria-pressed', String(isDark));
            btn.setAttribute('aria-label', isDark ? 'Switch to light theme' : 'Switch to dark theme');
            btn.title = isDark ? 'Switch to light theme' : 'Switch to dark theme';
        }
        return next;
    },

    initTheme() {
        const themeToggleBtn = document.getElementById('themeToggle');
        // Sync icon/label/aria to the pre-paint theme even if the icon
        // element is missing — never return before binding the click.
        this.applyTheme(
            document.documentElement.getAttribute('data-theme') === 'light' ? 'light' : 'dark',
            false);
        if (!themeToggleBtn || themeToggleBtn.dataset.themeBound === '1') return;
        themeToggleBtn.dataset.themeBound = '1';
        themeToggleBtn.addEventListener('click', () => {
            // Derive the current theme from the DOM at click time, never
            // from a closure: anything that changed data-theme since
            // load (Settings Apply, another script, devtools) must not
            // make this click a no-op.
            const current = document.documentElement.getAttribute('data-theme') === 'light' ? 'light' : 'dark';
            const next = this.applyTheme(current === 'dark' ? 'light' : 'dark', true);
            window.dispatchEvent(new CustomEvent('themeChanged', { detail: { theme: next } }));
        });
        // Another tab (showcase/login/portal share 'aquaflow-theme')
        // changed the theme: follow it so this tab's button state and
        // next click stay truthful.
        window.addEventListener('storage', (e) => {
            if (e.key !== 'aquaflow-theme') return;
            const next = this.applyTheme(e.newValue === 'light' ? 'light' : 'dark', false);
            window.dispatchEvent(new CustomEvent('themeChanged', { detail: { theme: next } }));
        });
    },

    startPolling() {
        this.fetchCurrentShared();
        this.state.refreshTimer = setInterval(() => { if (!document.hidden) this.refreshData(); }, this.config.refreshInterval);
        document.addEventListener('visibilitychange', () => { if (!document.hidden) this.refreshData(); });
    },

    // Shared in-flight /current result: base.html's pill and the alert
    // modal used to fire their own duplicate /api/web/current fetches
    // alongside this poller on every page load (three cold-backend
    // requests for one payload). They now await this promise; a result
    // younger than 10 s is reused instead of refetching.
    fetchCurrentShared() {
        if (this._currentPromise) return this._currentPromise;
        if (this.state.currentReading && this._lastPollAt
                && Date.now() - this._lastPollAt < 10000) {
            return Promise.resolve(this.state.currentReading);
        }
        this._currentPromise = this.refreshData()
            .then(() => this.state.currentReading)
            .catch(() => null)
            .finally(() => { this._currentPromise = null; });
        return this._currentPromise;
    },

    async refreshData() {
        // One refresh at a time: on a cold backend the 30 s tick must not
        // stack a second /current request on the single gunicorn worker
        // while the first is still waiting out its 25 s timeout.
        if (this._refreshInFlight) return;
        this._refreshInFlight = true;
        try {
            const _dk = this.dismissedSyntheticKeys();
            const data = await this.fetch('/current' + (_dk.length
                ? ('?dismissed_synthetic=' + _dk.map(encodeURIComponent).join(',')) : ''),
                { timeoutMs: 20000 });
            this.state.currentReading = data;
            this.updateConnectionStatus(data);
            if (data?.data_available && data.sensors) {
                this.setOffline(false);
                // Cache only payloads where the backend actually
                // answered. A last-good blip serve (data_available
                // true, connections.cloud_online false) carries the
                // same reading but false reachability flags; saving it
                // overwrote the last truly-reachable payload, so the
                // next page painted "Unreachable/Offline" from cache
                // while the backend was up. The blip payload still
                // renders live below — it just is not the cache.
                // Save every real reading payload, including a
                // last-good stale serve: normalizeCachedCurrent()
                // re-derives age/stale at paint time, so this can
                // never repaint as live. Without this a cold load
                // after a backend blip had no cache and sat on dashes.
                this.saveLastKnown({ current: data, fetchedAt: Date.now() });
                this._hasPaintedData = true;
                this.updateUI(data);
                window.dispatchEvent(new CustomEvent('aquaflow:data', { detail: data }));
            } else {
                this.setOffline(true);
                window.dispatchEvent(new CustomEvent('aquaflow:offline', { detail: data }));
            }
        } catch (error) {
            console.error('Failed to fetch data:', error);
            if (this._hasPaintedData) {
                // Last-known data is already on screen (painted from the
                // cache, or from an earlier successful poll): keep it and
                // say the refresh failed, instead of flipping the page to
                // demo/offline because the backend blipped. The next 30 s
                // tick retries. Same rule as the History cache.
                this.updateHeaderHealth(null, 'Last known data — refresh failed · retrying in 30s', true);
                return;
            }
            this.setOffline(true);
            this.updateConnectionStatus(null);
            window.dispatchEvent(new CustomEvent('aquaflow:offline', { detail: null }));
        } finally {
            this._refreshInFlight = false;
            this._lastPollAt = Date.now();
        }
    },

    updateUI(data) {
        if (!data || !data.sensors) return;

        const sensors = data.sensors;
        // Alert badges are owned by ONE source — /api/web/alerts (base.html
        // inline script + alerts.js + the alert watcher below). /api/web/current's
        // alerts_pending is a different count and used to overwrite the bell
        // with a disagreeing number, so it is deliberately NOT written here.

        // Update water level
        const levelEl = document.getElementById('levelValue');
        if (levelEl) levelEl.textContent = (sensors.water_level != null && Number.isFinite(Number(sensors.water_level))) ? Math.round(sensors.water_level) : '--';

        // Update TDS
        const tdsEl = document.getElementById('tdsValue');
        if (tdsEl) tdsEl.textContent = sensors.tds_ppm ?? '--';

        // Update Turbidity
        const turbEl = document.getElementById('turbidityValue');
        if (turbEl) turbEl.textContent = (sensors.turbidity_ntu != null && Number.isFinite(Number(sensors.turbidity_ntu))) ? Number(sensors.turbidity_ntu).toFixed(1) : '--';

        // Update Pump — null/missing must read UNKNOWN, never a confident OFF
        const pumpEl = document.getElementById('pumpValue');
        if (pumpEl) pumpEl.textContent = sensors.pump_state == null ? '—' : (sensors.pump_state ? '• ON' : '• OFF');

        // Update gauges
        this.updateGauges(sensors);
        this.updateBadges(sensors);
    },

    updateGauges(sensors) {
        // Water level gauge
        const levelGauge = document.getElementById('levelGauge');
        if (levelGauge) {
            const circumference = 2 * Math.PI * 45;
            const offset = circumference - (sensors.water_level / 100) * circumference;
            levelGauge.style.strokeDashoffset = offset;
            levelGauge.style.stroke = this.getLevelColor(sensors.water_level);
        }
    },

    getLevelColor(level) {
        if (level <= 20) return this.config.chartColors.danger;
        if (level <= 40) return this.config.chartColors.warning;
        return this.config.chartColors.teal;
    },

    updateBadges(sensors) {
        // TDS badge — null/missing data must never masquerade as UNSAFE
        const tdsBadge = document.getElementById('tdsStatus');
        if (tdsBadge) {
            const tds = Number(sensors.tds_ppm);
            if (tds === 0 || sensors.quality_status === 'sensor_fault') {
                tdsBadge.textContent = 'SENSOR FAULT';
                tdsBadge.className = 'badge badge-danger';
            } else if (!Number.isFinite(tds)) {
                tdsBadge.textContent = 'UNKNOWN';
                tdsBadge.className = 'badge badge-secondary';
            } else if (tds <= 300) {
                tdsBadge.textContent = 'EXCELLENT';
                tdsBadge.className = 'badge badge-success';
            } else if (tds <= 450) {
                tdsBadge.textContent = 'SAFE';
                tdsBadge.className = 'badge badge-success';
            } else if (tds <= 800) {
                tdsBadge.textContent = 'CAUTION';
                tdsBadge.className = 'badge badge-warning';
            } else {
                tdsBadge.textContent = 'UNSAFE';
                tdsBadge.className = 'badge badge-danger';
            }
        }

        // Turbidity badge — same null guard
        const turbBadge = document.getElementById('turbidityStatus');
        if (turbBadge) {
            const turb = Number(sensors.turbidity_ntu);
            if (!Number.isFinite(turb)) {
                turbBadge.textContent = 'UNKNOWN';
                turbBadge.className = 'badge badge-secondary';
            } else if (turb <= 1) {
                turbBadge.textContent = 'CRYSTAL';
                turbBadge.className = 'badge badge-success';
            } else if (turb <= 5) {
                turbBadge.textContent = 'CLEAR';
                turbBadge.className = 'badge badge-success';
            } else if (turb <= 10) {
                turbBadge.textContent = 'HAZY';
                turbBadge.className = 'badge badge-warning';
            } else {
                turbBadge.textContent = 'CLOUDY';
                turbBadge.className = 'badge badge-danger';
            }
        }
    },

    setOffline(offline) {
        this.state.isOnline = !offline;
        const dot = document.getElementById('liveDot');
        if (dot) {
            dot.classList.toggle('offline', offline);
        }
        // 2026-12-03: the old code also wrote 'Live' into #liveText here.
        // No template in the branch has a #liveText element (verified by
        // grep over templates/ + static/js), so that write was dead — but
        // the string itself was a stale-data "Live" claim waiting for any
        // future element with that id. Removed; the dot alone carries it.
    },

    updateConnectionStatus(data) {
        const connections = data?.connections;
        // Status honesty: the REAL data state (offline / stale / live) rules
        // the labels. A reachable API with a 30-day-old reading must never
        // read as "everything is live" — the cloud/DB chips are qualified
        // with "— data stale" and the header says so too.
        const isOffline = !data || data.data_available === false || data.data_source === 'offline';
        const isStale = !!(data && (data.system_status === 'stale' || data.data_source === 'stale' || data.last_reading_age_seconds == null || data.last_reading_age_seconds >= 120));
        // Settle rule (live cycle 2026-12-11): the intermittent
        // free-tier backend must not flip chips Offline/Unreachable on
        // one failed poll. Chips stay calm ('Checking…') until
        // sustained failure: 3 consecutive unreachable polls AND no
        // successful answer for 180 s. A real long outage still reads
        // Offline honestly after that.
        const STATUS_FAIL_STREAK_LIMIT = 3;
        const STATUS_SUSTAINED_FAIL_MS = 180000;
        const answered = !!(connections && (connections.cloud_online || connections.database_online))
            || data?.backend_reachable === true;
        if (answered) {
            this._backendProvenAt = Date.now();
            this._backendFailStreak = 0;
            // Persist proof timestamps so a reload seconds later does
            // not flap to Unreachable/Offline when its first poll hits
            // a worker with a warm negative cache (dashboard.js seeds
            // its evidence clock from this; 180 s expiry there).
            try {
                const prev = JSON.parse(localStorage.getItem('aquaflow:backendProof') || '{}');
                const nowMs = Date.now();
                // backend_reachable is proof the cloud answered even
                // when the stale-sensor payload leaves cloud_online
                // false — persist it so a reload paints the settled
                // state instead of "checking the backend" again.
                if (connections?.cloud_online || data?.backend_reachable === true) prev.cloud = nowMs;
                if (connections?.database_online) prev.db = nowMs;
                if (connections?.ml_online) prev.ml = nowMs;
                localStorage.setItem('aquaflow:backendProof', JSON.stringify(prev));
            } catch (e) { /* private mode */ }
        } else if (data && data !== this._backendCountedPayload) {
            this._backendCountedPayload = data;
            this._backendFailStreak = (this._backendFailStreak || 0) + 1;
        }
        const sustainedFailure = (this._backendFailStreak || 0) >= STATUS_FAIL_STREAK_LIMIT
            && performance.now() >= STATUS_SUSTAINED_FAIL_MS
            && !(this._backendProvenAt
                && Date.now() - this._backendProvenAt < STATUS_SUSTAINED_FAIL_MS);
        // "Waking" only while the backend has not answered yet.
        // Once data has loaded (answered), the waking pill must
        // clear immediately instead of lingering over loaded data.
        const waking = !answered && !sustainedFailure
            && !!(data?.sensors || this._hasPaintedData);
        if (!connections) {
            this.setStatusChip('cloudStatusChip', waking ? 'Cloud Checking…' : 'Server Offline', false, waking ? 'stale' : undefined);
            this.setStatusChip('esp32StatusChip', 'Sensor Offline', false);
            this.setStatusChip('mlStatusChip', waking ? 'AI Checking…' : 'AI Offline', false, waking ? 'stale' : undefined);
            this.setStatusChip('dbStatusChip', waking ? 'Database Checking…' : 'Database Offline', false, waking ? 'stale' : undefined);
            const dbStatus = document.getElementById('settingsDbStatus');
            if (dbStatus) {
                dbStatus.textContent = waking ? 'Checking…' : 'Offline';
                dbStatus.classList.add('is-offline');
            }
            this.updateHeaderHealth(false, waking ? 'Backend waking — showing last known' : 'System offline', waking);
            return;
        }

        this.setStatusChip(
            'cloudStatusChip',
            waking && !connections.cloud_online ? 'Cloud Checking…' : isOffline ? 'Server Offline' : isStale ? 'Cloud Online — data stale' : (connections.cloud_online ? 'Cloud Online' : 'Server Offline'),
            connections.cloud_online && !isOffline,
            isStale ? 'stale' : undefined
        );
        this.setStatusChip(
            'esp32StatusChip',
            connections.esp32_online && !isStale ? 'Sensor Connected' : 'Sensor Offline',
            connections.esp32_online && !isStale
        );
        this.setStatusChip(
            'mlStatusChip',
            connections.ml_online ? 'AI Active' : (waking ? 'AI Checking…' : 'AI Offline'),
            connections.ml_online
        );
        this.setStatusChip(
            'dbStatusChip',
            waking && !connections.database_online ? 'Database Checking…' : isOffline ? 'Database Offline' : isStale ? 'Database Connected — data stale' : (connections.database_online ? 'Database Connected' : 'Database Offline'),
            connections.database_online && !isOffline,
            isStale ? 'stale' : undefined
        );

        const dbStatus = document.getElementById('settingsDbStatus');
        if (dbStatus) {
            dbStatus.textContent = connections.database_online ? 'Connected' : (waking ? 'Checking…' : 'Offline');
            dbStatus.classList.toggle('is-offline', !connections.database_online);
        }

        const fullyOnline = Boolean(connections.cloud_online && connections.database_online && connections.esp32_online && !isStale);
        const partiallyOnline = Boolean(connections.cloud_online || connections.database_online || connections.esp32_online);
        this.updateHeaderHealth(
            fullyOnline && !isStale && !isOffline,
            waking && !partiallyOnline ? 'Backend waking — showing last known' : isOffline ? 'System offline' : isStale ? 'Last recorded reading shown' : fullyOnline ? 'All core services online' : partiallyOnline ? 'Some services need attention' : 'System offline',
            partiallyOnline || isStale
        );
    },

    updateHeaderHealth(online, label, partiallyOnline = false) {
        const dot = document.getElementById('headerHealthDot');
        const text = document.getElementById('headerHealthLabel');
        if (dot) {
            dot.classList.remove('is-checking', 'is-online', 'is-offline');
            dot.classList.add(online ? 'is-online' : partiallyOnline ? 'is-checking' : 'is-offline');
        }
        if (text) text.textContent = label;
    },

    setStatusChip(id, label, online, tone) {
        const chip = document.getElementById(id);
        if (!chip) return;

        chip.classList.remove('is-checking', 'is-offline');
        if (tone === 'stale') {
            // Link is up but the DATA is stale — amber "checking" style,
            // never green "online" and never grey "offline".
            chip.classList.add('is-checking');
        } else {
            chip.classList.toggle('is-offline', !online);
        }
        const labelEl = chip.querySelector('span');
        if (labelEl) labelEl.textContent = label;
    },

    async initSettings() {
        const defaults = {
            defaultTheme: 'dark',
            refreshInterval: '30000',
            compactCards: true,
            lowLevelThreshold: 20,
            tdsThreshold: 450,
            turbidityThreshold: 5,
            autoMode: true,
            anomalyLock: true,
            manualTimeout: 30
        };

        let settings = { ...defaults };
        try {
            const controller = new AbortController();
            const timer = setTimeout(() => controller.abort(), 8000);
            try {
                const response = await fetch('/api/web/settings', { signal: controller.signal });
                if (response.ok) settings = await response.json();
            } finally { clearTimeout(timer); }
        } catch (err) {
            console.warn('Failed to fetch settings from server, using local/defaults', err);
            try {
                const saved = JSON.parse(localStorage.getItem('aquaflow-settings') || '{}');
                if (saved && typeof saved === 'object') settings = { ...defaults, ...saved };
            } catch (e) { /* corrupted/blocked storage: defaults stand */ }
        }
        
        const setValue = (id, value) => {
            const el = document.getElementById(id);
            if (!el) return;
            if (el.type === 'checkbox') {
                el.checked = Boolean(value);
            } else {
                el.value = String(value);
            }
        };

        Object.entries(settings).forEach(([key, value]) => setValue(key, value));
        document.body.classList.toggle('compact-dashboard', Boolean(settings.compactCards));
        this.config.refreshInterval = Math.min(120000, Math.max(10000, Number(settings.refreshInterval) || this.config.refreshInterval));

        // Apply handler lives only in settings.html (single POST, validated,
        // in-flight guarded). A second handler here used to double-POST.
    },

    updateTime() {
        if (document.hidden) return;
        // Footer wall clock ONLY. It used to also rewrite #lastSyncTime
        // every second — a live clock labelled as a data sync. That chip
        // is now "Page opened HH:MM PKT", set once by paintPageOpenedTime().
        const now = new Date().toLocaleTimeString('en-US', {
            timeZone: 'Asia/Karachi',
            hour: '2-digit',
            minute: '2-digit',
            second: '2-digit',
            hour12: true
        });
        const footerTime = document.getElementById('currentTime');
        if (footerTime) footerTime.textContent = `${now} PKT`;
    },


    // Interactive 3D Perspective on Hardware Telemetry Cards
    initInteractive3DCards() {
        if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
        if (window.matchMedia('(hover: none), (pointer: coarse)').matches) return;
        document.querySelectorAll('.telemetry-card').forEach(card => {
            card.addEventListener('mousemove', (e) => {
                const rect = card.getBoundingClientRect();
                const x = e.clientX - rect.left;
                const y = e.clientY - rect.top;
                card.style.setProperty('--mouse-x', `${x}px`);
                card.style.setProperty('--mouse-y', `${y}px`);

                const centerX = rect.width / 2;
                const centerY = rect.height / 2;
                const rotateX = -((y - centerY) / centerY) * 7;
                const rotateY = ((x - centerX) / centerX) * 7;
                card.style.transform = `perspective(800px) rotateX(${rotateX.toFixed(2)}deg) rotateY(${rotateY.toFixed(2)}deg) translateY(-2px)`;
            });

            card.addEventListener('mouseleave', () => {
                card.style.transform = 'perspective(800px) rotateX(0deg) rotateY(0deg) translateY(0)';
            });
        });
    },

    // Pleasant alert chime (Dec 2026, Uzair: "alert sound koi achi si
    // lao"). Replaces the old harsh square-wave siren (0.42 gain,
    // piercing sawtooth harmonic) with a soft Web Audio two-note chime:
    // warning = E6 -> A6, critical = A5 -> E6 -> A6 (a touch firmer,
    // still gentle), info = one soft E6. Sine fundamental + a quiet
    // octave harmonic through a low-pass filter, gentle attack and a
    // long exponential decay, modest peak gain (<= 0.14). No audio
    // file, no dependency, nothing copyrighted.
    //
    // Autoplay policy: the AudioContext is created/resumed only after a
    // user gesture (initAlertSound unlocks on first pointer/key input,
    // and the Test button is itself a gesture). A new alert that
    // arrives before any interaction is dropped silently — never
    // queued (a stale chime minutes later would confuse), never an
    // error in the console.
    alertSoundEnabled() {
        try {
            const pref = localStorage.getItem('aquaflow.alertSound');
            if (pref === 'off') return false;
            if (pref === 'on') return true;
            // No explicit sound pref yet: honour the older Settings
            // "Alarm Sound" choice if the user already turned it off.
            const saved = JSON.parse(localStorage.getItem('aquaflow-settings') || '{}');
            if (saved && saved.audioChime === false) return false;
        } catch (e) { /* storage blocked: default ON */ }
        return true;
    },

    setAlertSoundEnabled(enabled) {
        try { localStorage.setItem('aquaflow.alertSound', enabled ? 'on' : 'off'); } catch (e) {}
        this.syncAlertSoundControls();
    },

    // Keep every sound control on the page in step with the stored
    // preference: Alerts-page toggle button (aria-pressed + label),
    // the channel-strip state, and the Settings checkbox if present.
    syncAlertSoundControls() {
        try {
            const enabled = this.alertSoundEnabled();
            document.querySelectorAll('[data-alert-sound-toggle]').forEach(btn => {
                btn.setAttribute('aria-pressed', String(enabled));
                const label = btn.querySelector('[data-alert-sound-label]');
                if (label) label.textContent = enabled ? 'Sound on' : 'Sound off';
            });
            const channel = document.getElementById('alertSoundChannelState');
            if (channel) channel.textContent = enabled ? 'On — pleasant chime' : 'Off';
            const settingsToggle = document.getElementById('audioChimeToggle');
            if (settingsToggle) settingsToggle.checked = enabled;
        } catch (e) { /* controls are decoration; never break the page */ }
    },

    initAlertSound() {
        // Unlock audio on the first real user gesture anywhere in the
        // portal, so a later new-alert chime is allowed to play.
        const unlock = () => { this.unlockAlertAudio(); };
        document.addEventListener('pointerdown', unlock, { passive: true });
        document.addEventListener('keydown', unlock);
        document.querySelectorAll('[data-alert-sound-toggle]').forEach(btn => {
            btn.addEventListener('click', () => {
                const next = !this.alertSoundEnabled();
                this.setAlertSoundEnabled(next);
                if (next) this.playAlertChime('warning', { preview: true });
            });
        });
        document.querySelectorAll('[data-alert-sound-test]').forEach(btn => {
            btn.addEventListener('click', () => {
                this.playAlertChime('warning', { preview: true });
            });
        });
        this.syncAlertSoundControls();
    },

    unlockAlertAudio() {
        try {
            const ctx = this.ensureAlertAudioContext();
            if (ctx && ctx.state === 'suspended') {
                const p = ctx.resume();
                if (p && p.catch) p.catch(() => {});
            }
            if (ctx && ctx.state === 'running') this._alertAudioUnlocked = true;
        } catch (e) { /* audio is best-effort only */ }
    },

    ensureAlertAudioContext() {
        try {
            if (this._alertAudioCtx && this._alertAudioCtx.state !== 'closed') {
                return this._alertAudioCtx;
            }
            const AudioCtx = window.AudioContext || window.webkitAudioContext;
            if (!AudioCtx) return null;
            this._alertAudioCtx = new AudioCtx();
            return this._alertAudioCtx;
        } catch (e) {
            return null;
        }
    },

    // severity: 'critical' | 'danger' | 'warning' | 'info' (modal
    // labels like 'CRITICAL ALERT' / 'WARNING' are mapped too).
    // options.preview: explicit Test-button press — plays even when
    // the toggle is off, so the user can hear what they are enabling.
    playAlertChime(severity, options) {
        try {
            const preview = Boolean(options && options.preview);
            if (!preview && !this.alertSoundEnabled()) return false;
            // One chime at a time: a burst of new alerts must not stack
            // into a chord. Preview presses are exempt (user intent).
            const nowMs = Date.now();
            if (!preview && this._lastAlertChimeAt && nowMs - this._lastAlertChimeAt < 2500) return false;

            const ctx = this.ensureAlertAudioContext();
            if (!ctx) return false;
            if (ctx.state === 'suspended') {
                // No user gesture yet (or the browser re-suspended us):
                // try to resume, but only schedule notes if the context
                // is actually running — otherwise drop this chime
                // silently instead of queueing a stale one.
                const p = ctx.resume();
                if (p && p.catch) p.catch(() => {});
                if (ctx.state !== 'running' && !preview) return false;
            }
            this._lastAlertChimeAt = nowMs;

            const sev = String(severity || 'warning').toLowerCase();
            const isCritical = sev.includes('critical') || sev.includes('danger');
            const isInfo = sev.includes('info') || sev.includes('normal');
            // [frequency Hz, start offset s, peak gain, decay s]
            const notes = isCritical
                ? [[880.00, 0.00, 0.13, 0.85], [1318.51, 0.15, 0.14, 0.95], [1760.00, 0.30, 0.12, 1.05]]
                : isInfo
                    ? [[1318.51, 0.00, 0.07, 0.65]]
                    : [[1318.51, 0.00, 0.11, 0.85], [1760.00, 0.17, 0.10, 0.95]];

            const t0 = ctx.currentTime + 0.02;
            const master = ctx.createGain();
            master.gain.setValueAtTime(0.9, t0);
            const filter = ctx.createBiquadFilter();
            filter.type = 'lowpass';
            filter.frequency.setValueAtTime(4200, t0);
            filter.Q.setValueAtTime(0.4, t0);
            master.connect(filter);
            filter.connect(ctx.destination);

            notes.forEach(([freq, offset, peak, decay]) => {
                const start = t0 + offset;
                // Fundamental (sine — the soft "water drop" body).
                const osc = ctx.createOscillator();
                const gain = ctx.createGain();
                osc.type = 'sine';
                osc.frequency.setValueAtTime(freq, start);
                gain.gain.setValueAtTime(0.0001, start);
                gain.gain.exponentialRampToValueAtTime(peak, start + 0.018);
                gain.gain.exponentialRampToValueAtTime(0.0001, start + decay);
                osc.connect(gain);
                gain.connect(master);
                osc.start(start);
                osc.stop(start + decay + 0.05);
                // Quiet octave harmonic for a little bell-like shine.
                const harm = ctx.createOscillator();
                const harmGain = ctx.createGain();
                harm.type = 'sine';
                harm.frequency.setValueAtTime(freq * 2, start);
                harmGain.gain.setValueAtTime(0.0001, start);
                harmGain.gain.exponentialRampToValueAtTime(peak * 0.18, start + 0.012);
                harmGain.gain.exponentialRampToValueAtTime(0.0001, start + decay * 0.55);
                harm.connect(harmGain);
                harmGain.connect(master);
                harm.start(start);
                harm.stop(start + decay * 0.55 + 0.05);
            });
            return true;
        } catch (e) {
            return false; // sound must never break the portal
        }
    },

    // Automatic alert popup watcher: polls for NEW critical/warning alerts
    // and shows the popup + alarm sound. Old alerts never re-popup.
    initAlertWatcher() {
        this._seenAlertIds = new Set();
        this._watcherReady = false;

        const check = async () => {
            try {
                // On the alerts page the feed itself is on screen: still
                // refresh the badges/cache from the shared fetch, but
                // never popup or chime there (alerts.js owns sound on
                // that page — no double chime).
                const onAlertsPage = window.location.pathname.includes('/alerts');
                const result = await this.fetchAlertsShared();
                if (!result) return;
                const alerts = result.alerts;

                if (!this._watcherReady) {
                    alerts.forEach(a => this._seenAlertIds.add(String(a.id)));
                    this._watcherReady = true;
                    return;
                }
                if (onAlertsPage) {
                    alerts.forEach(a => this._seenAlertIds.add(String(a.id)));
                    return;
                }

                for (const alert of alerts) {
                    const id = String(alert.id);
                    if (this._seenAlertIds.has(id)) continue;
                    this._seenAlertIds.add(id);
                    const sev = String(alert.severity || '').toLowerCase();
                    const isUrgent = sev === 'critical' || sev === 'danger' || sev === 'warning';
                    if (!isUrgent && !alert.read) {
                        // New info alert: one soft chime, no popup.
                        this.playAlertChime(sev || 'info');
                    }
                    if (isUrgent && !alert.read) {
                        this.showAlert({
                            title: sev === 'warning' ? 'Warning: Check Your Water' : 'Unusual Reading Detected',
                            message: alert.message || 'A sensor reading went past the safe limit.',
                            severity: sev === 'warning' ? 'WARNING' : 'CRITICAL ALERT',
                            trigger: alert.type ? String(alert.type).toUpperCase() + ' sensor' : 'Sensor limit',
                            engine: 'Smart Checker',
                            timestamp: alert.timestamp || null
                        });
                        break; // one popup at a time; rest wait for next cycle
                    }
                }
            } catch (e) { /* watcher never breaks the page */ }
        };

        setTimeout(check, 8000);
        setInterval(check, 30000);
    },

    // Alert Modal Dialog Controller
    initAlertModal() {
        const modal = document.getElementById('aquaAlertModal');
        const closeBtn = document.getElementById('alertModalClose');
        const dismissBtn = document.getElementById('alertModalDismiss');

        const hideModal = () => {
            if (modal) {
                modal.style.display = 'none';
                modal.hidden = true;
                document.body.classList.remove('modal-open');
            }
            // Audit 16 Nov: Escape closes the modal (it only closed on
            // backdrop click) and focus returns to whatever opened it.
            if (this._alertModalTrigger && document.contains(this._alertModalTrigger)) {
                this._alertModalTrigger.focus();
            }
            this._alertModalTrigger = null;
        };

        if (closeBtn) closeBtn.addEventListener('click', hideModal);
        if (dismissBtn) dismissBtn.addEventListener('click', hideModal);
        if (modal) {
            modal.addEventListener('click', (e) => {
                if (e.target === modal) hideModal();
            });
        }
        document.addEventListener('keydown', (e) => {
            if (!modal || modal.style.display !== 'flex') return;
            if (e.key === 'Escape') hideModal();
            if (e.key === 'Tab') {
                // Focus trap: aria-modal="true" must keep Tab inside.
                const focusables = Array.from(modal.querySelectorAll(
                    'a[href], button:not([disabled])'))
                    .filter(el => el.offsetParent !== null);
                if (!focusables.length) return;
                const first = focusables[0];
                const last = focusables[focusables.length - 1];
                if (e.shiftKey && document.activeElement === first) {
                    e.preventDefault(); last.focus();
                } else if (!e.shiftKey && document.activeElement === last) {
                    e.preventDefault(); first.focus();
                }
            }
        });

        window.addEventListener('aquaflow:alert_trigger', (e) => {
            this.showAlert(e.detail);
        });
    },

    showAlert(options = {}) {
        const modal = document.getElementById('aquaAlertModal');
        if (!modal) return;

        const title = document.getElementById('alertModalTitle');
        const message = document.getElementById('alertModalMessage');
        const severity = document.getElementById('alertModalSeverity');
        const trigger = document.getElementById('alertModalTrigger');
        const engine = document.getElementById('alertModalEngine');
        const time = document.getElementById('alertModalTimestamp');

        if (title) title.textContent = options.title || 'Unusual Reading Detected';
        if (message) message.textContent = options.message || 'A sensor reading went past the safe limit.';
        if (severity) severity.textContent = (options.severity || 'CRITICAL ALERT').toUpperCase();
        if (trigger) trigger.textContent = options.trigger || 'Sensor limit';
        if (engine) engine.textContent = options.engine || 'Smart Checker';
        if (time) {
            // The alert's own timestamp when known — never "now" for an
            // old alert, which would present it as just-happened.
            const when = options.timestamp ? new Date(options.timestamp) : null;
            time.textContent = (when && !isNaN(when.getTime()))
                ? when.toLocaleString('en-GB', {
                    timeZone: 'Asia/Karachi', day: '2-digit', month: 'short',
                    year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: true
                  }) + ' PKT'
                : '';
        }

        modal.hidden = false;
        modal.style.display = 'flex';
        document.body.classList.add('modal-open');
        this._alertModalTrigger = document.activeElement;
        const closeBtn = document.getElementById('alertModalClose');
        if (closeBtn) closeBtn.focus();
        this.playAlertChime(options.severity || 'warning');
    },

    // Public simulation helper callable from any button or judge demo
    triggerSimulatedAnomaly() {
        this.showAlert({
            title: '[SIMULATION DRILL] Contamination Outlier Injected',
            message: '[DEMO DRILL] Isolation Forest test simulation: injected synthetic deviation (TDS: 845 ppm, Turbidity: 3.42 NTU) to verify frontend alert pipeline, audio chime, and fail-safe interlocking.',
            severity: 'SIMULATION DRILL',
            trigger: 'Test: TDS 845 ppm, Cloudiness 3.42 NTU',
            engine: 'Smart Checker (Test)'
        });
        window.dispatchEvent(new CustomEvent('aquaflow:anomaly_simulated'));
    }
};

// Expose the single shared client so page-specific modules reuse its polling result.
window.AquaFlow = AquaFlow;

// Initialize on DOM ready
document.addEventListener('DOMContentLoaded', () => {
    if (typeof AquaFlow !== 'undefined') {
        AquaFlow.init();
    }
});
