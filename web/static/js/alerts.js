 // AquaFlow Alerts Page JavaScript - Live Alerts Manager
// Instant paint (17 Nov, Issue 1): whether this load painted the
// last-known alerts from the shared cache. A failed refresh keeps that
// list (labelled "Last known") instead of wiping it.
let alertsPaintedFromCache = false;

document.addEventListener('DOMContentLoaded', async () => {
    // Instant paint: the last-known alert list renders at once, labelled
    // with its fetch time, instead of "Loading alerts..." for 20 s while
    // the cold backend wakes. The fresh fetch below replaces it in place.
    paintCachedAlerts();
    await loadAlerts();

    // Filter pills
    document.querySelectorAll('.filter-pill').forEach(pill => {
        pill.addEventListener('click', (e) => {
            document.querySelectorAll('.filter-pill').forEach(p => { p.classList.remove('is-active', 'is-active-crit', 'is-active-warn'); p.setAttribute('aria-pressed', 'false'); });
            pill.setAttribute('aria-pressed', 'true');
            const filter = pill.getAttribute('data-filter');
            if (filter === 'critical') pill.classList.add('is-active-crit');
            else if (filter === 'warning') pill.classList.add('is-active-warn');
            else pill.classList.add('is-active');

            activeFilter = filter;
            renderFilteredAlerts();
        });
    });

    // Sound toggle + "Test sound" in the hero are bound by app.js
    // (data-alert-sound-toggle / data-alert-sound-test). The old
    // "Preview Alert Popup" fake-alert button stays removed.

    // Refresh Alerts
    document.getElementById('btnRefreshAlerts')?.addEventListener('click', async (e) => {
        const btn = e.currentTarget;
        if (btn.disabled) return;
        const label = btn.innerHTML;
        btn.disabled = true; btn.setAttribute('aria-busy', 'true'); btn.textContent = 'Refreshing…';
        try { await loadAlerts(); } finally {
            btn.disabled = false; btn.removeAttribute('aria-busy'); btn.innerHTML = label;
        }
    });

    // Mark all as read — Issue 2: synthetic acknowledgements are also
    // persisted by dismissal key, so they survive refresh/reload.
    document.getElementById('btnMarkAllRead')?.addEventListener('click', async () => {
        const btn = document.getElementById('btnMarkAllRead');
        if (btn && btn.disabled) return;
        if (btn) { btn.disabled = true; btn.setAttribute('aria-busy', 'true'); btn.textContent = 'Marking…'; }
        try {
            const res = await fetch('/api/web/alerts/read-all', { method: 'POST', headers: { ...(window.csrfHeaders ? window.csrfHeaders() : {}) } });
            if (!res.ok) throw new Error(`Mark-all-read returned HTTP ${res.status}`);
            const readKeys = loadStoredKeys(READ_SYNTHETIC_LS_KEY);
            allAlerts.forEach(a => {
                const k = syntheticKeyForAlert(a);
                if (k) readKeys.add(k);
                a.read = true;
            });
            saveStoredKeys(READ_SYNTHETIC_LS_KEY, readKeys);
            syncAlertsCache();
            updateCounts();
            renderFilteredAlerts();
        } catch (e) {
            console.warn('Mark-all-read failed:', e);
            showAlertNotice('Could not mark alerts as seen — please try again.', true);
        }
        if (btn) { btn.removeAttribute('aria-busy'); btn.innerHTML = '&#10003; Mark All as Read'; btn.disabled = !allAlerts.some(a => !a.read); btn.setAttribute('aria-disabled', btn.disabled ? 'true' : 'false'); }
    });

    // "Clear Seen Alerts" was removed from alerts.html (it deleted
    // read alerts via /api/web/alerts/clear-read). "Mark All as Read" stays.

    // Save Thresholds
    document.getElementById('saveThresholds')?.addEventListener('click', saveSafetyThresholds);

    // Auto-refresh alerts stream every 15s
    setInterval(async () => {
        await loadAlerts();
    }, 15000);
});

let allAlerts = [];
let activeFilter = 'all';
let alertsLoading = false;
// Banner hysteresis: one stale blip right after a fresh answer must
// not bring the 'backend unreachable' banner back (live cycles were
// clear 7s -> back 37s -> clear 70s, then clear 30s -> back 60s ->
// clear 90s — 2-stale/60s was not enough for the intermittent
// free-tier backend). Show it only on sustained failure: 3 stale
// results in a row AND nothing fresh for 180 s (or nothing fresh yet
// this load after 3 stale in a row). A real long outage still
// banners; honesty is unchanged, the feed stays labelled last-known.
// The hard-failure path ("Alert stream unavailable" in loadAlerts'
// catch) shares this same gate and streak: it used to render on a
// single failed refresh whenever no cached list was painted, so
// alternating timeouts/successes flapped clear -> unavailable ->
// clear even while the stale/waking banner stayed settled.
const ALERTS_BANNER_STALE_STREAK = 3;
const ALERTS_BANNER_GRACE_MS = 180000;
let alertsStaleStreak = 0;
let alertsLastFreshAt = 0;
// True once any load (fresh or stale serve) has put a real list on
// screen; a gated hard failure then keeps that list, calmly labelled
// last-known, instead of wiping it for the unavailable state.
let alertsHasOnScreenData = false;
function alertsShouldBanner() {
    alertsStaleStreak += 1;
    if (alertsStaleStreak < ALERTS_BANNER_STALE_STREAK) return false;
    return !alertsLastFreshAt
        || Date.now() - alertsLastFreshAt > ALERTS_BANNER_GRACE_MS;
}
// Alert sound (Dec 2026): ids already seen on THIS page load. The
// first successful load only establishes the baseline (no sound for
// alerts that were already there); a later 15 s refresh that brings a
// genuinely new unread alert plays the pleasant chime once. The
// portal-wide watcher in app.js skips /alerts, so there is no double
// sound. Dismissed synthetics are filtered before this runs, so a
// dismissed/stale alert never chimes.
let alertSoundSeenIds = null;

function noteAlertsForSound(alerts, isStale) {
    try {
        const ids = alerts.map(a => String(a.id));
        if (alertSoundSeenIds === null || isStale) {
            // Baseline (or stale last-known data): remember, never chime.
            alertSoundSeenIds = new Set([...(alertSoundSeenIds || []), ...ids]);
            return;
        }
        const fresh = alerts.filter(a => !alertSoundSeenIds.has(String(a.id)) && !a.read);
        ids.forEach(id => alertSoundSeenIds.add(id));
        if (!fresh.length) return;
        const rank = sev => {
            const v = String(sev || '').toLowerCase();
            return (v === 'critical' || v === 'danger') ? 3 : (v === 'warning' ? 2 : 1);
        };
        const top = fresh.reduce((best, a) => (rank(a.severity) > rank(best.severity) ? a : best), fresh[0]);
        if (window.AquaFlow && typeof window.AquaFlow.playAlertChime === 'function') {
            window.AquaFlow.playAlertChime(top.severity || 'warning');
        }
    } catch (e) { /* sound is best-effort only */ }
}

// Instant paint (17 Nov, Issue 1): render the last-known alerts from
// the shared cache (same payload the alert watcher stores). Returns true
// when something was painted. The note is removed by the fresh load's
// success path (it deletes any .stale-alerts-note first), so it can
// never linger next to fresh data.
function paintCachedAlerts() {
    const cached = (typeof window.AquaFlow !== 'undefined' && window.AquaFlow.readLastKnown)
        ? window.AquaFlow.readLastKnown() : null;
    const data = cached && cached.alerts;
    if (!data || !Array.isArray(data.alerts)) return false;
    // Shared dismissal/read filter (app.js) — cached paint can never
    // resurrect a dismissed synthetic, even without dismissal_key.
    allAlerts = (typeof window.AquaFlow !== 'undefined' && window.AquaFlow.visibleAlerts)
        ? window.AquaFlow.visibleAlerts(data.alerts)
        : data.alerts.filter(a => { const k = syntheticKeyForAlert(a); return !(k && loadStoredKeys(DISMISSED_SYNTHETIC_LS_KEY).has(k)); });
    noteAlertsForSound(allAlerts, true);
    updateCounts();
    renderFilteredAlerts();
    const fmtClock = (typeof window.AquaFlowFormatClockPkt === 'function')
        ? window.AquaFlowFormatClockPkt : (ms => '—');
    const badge = document.getElementById('alertCountBadge');
    if (badge) {
        badge.textContent += ' · Last known — fetched ' + fmtClock(cached.alertsFetchedAt) + ' PKT';
        badge.style.color = '#fbbf24';
    }
    const feed = document.getElementById('alertFeed');
    if (feed) {
        const oldNote = document.querySelector('.stale-alerts-note');
        if (oldNote) oldNote.remove();
        const note = document.createElement('div');
        note.className = 'stale-alerts-note';
        note.setAttribute('role', 'status');
        note.textContent = 'Showing last known alerts — fetched ' + fmtClock(cached.alertsFetchedAt) + ' PKT.';
        note.style.cssText = 'padding: 10px 14px; margin-bottom: 12px; border-radius: 10px; background: rgba(251, 191, 36, 0.12); border: 1px solid rgba(251, 191, 36, 0.4); color: #fbbf24; font-size: 0.82rem; font-weight: 600; text-align: center;';
        feed.prepend(note);
    }
    alertsPaintedFromCache = true;
    return true;
}

// (Re)writes the "last known" note above the feed; used when a refresh
// fails while a cached list is on screen.
function setCachedAlertsNote(text) {
    const feed = document.getElementById('alertFeed');
    if (!feed) return;
    let note = document.querySelector('.stale-alerts-note');
    if (!note) {
        note = document.createElement('div');
        note.className = 'stale-alerts-note';
        note.style.cssText = 'padding: 10px 14px; margin-bottom: 12px; border-radius: 10px; background: rgba(251, 191, 36, 0.12); border: 1px solid rgba(251, 191, 36, 0.4); color: #fbbf24; font-size: 0.82rem; font-weight: 600; text-align: center;';
        feed.prepend(note);
    }
    note.textContent = text;
}

// Issue 2 (17 Nov 2026): a synthetic alert (id 9001/9002) is regenerated
// from the last real reading on every load, so deleting it locally was
// undone by the 15 s refresh. Dismissal is keyed on RULE + READING
// TIMESTAMP, e.g. "tds-high@2026-10-08T12:50:46" (PKT wall clock), and
// kept in localStorage: it survives reloads in this browser and is sent
// on every /api/web/alerts load, so the server suppresses it even on a
// worker that never saw the DELETE. A NEW reading gets a new key, so it
// still alerts honestly. HONEST LIMIT: clearing this browser's storage
// (or a different browser) resurrects the alert until the backend owns
// dismissal state — see the Issue 2 note in app.py.
const DISMISSED_SYNTHETIC_LS_KEY = 'aquaflow.dismissedSynthetic';
const READ_SYNTHETIC_LS_KEY = 'aquaflow.readSynthetic';

function loadStoredKeys(lsKey) {
    try {
        const parsed = JSON.parse(localStorage.getItem(lsKey) || '[]');
        return new Set(Array.isArray(parsed) ? parsed.filter(k => typeof k === 'string') : []);
    } catch (e) { return new Set(); }
}

function saveStoredKeys(lsKey, keys) {
    try { localStorage.setItem(lsKey, JSON.stringify([...keys].slice(-50))); } catch (e) { /* storage full/blocked: server set still covers this session */ }
}

function syntheticRuleForMessage(message) {
    const m = String(message || '').toLowerCase();
    if (m.includes('tds')) return 'tds-high';
    if (m.includes('temperature')) return 'temp-high';
    return null;
}

// Server sends dismissal_key on synthetic alerts; derive it the same way
// (PKT wall-clock seconds) as a fallback for older cached responses.
function syntheticKeyForAlert(alert) {
    if (!alert || !(alert.id >= 9000)) return null;
    if (typeof alert.dismissal_key === 'string' && alert.dismissal_key) return alert.dismissal_key;
    const rule = syntheticRuleForMessage(alert.message);
    if (!rule || !alert.timestamp) return null;
    const d = new Date(alert.timestamp);
    if (isNaN(d.getTime())) return null;
    const parts = new Intl.DateTimeFormat('en-CA', {
        timeZone: 'Asia/Karachi', year: 'numeric', month: '2-digit', day: '2-digit',
        hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23'
    }).formatToParts(d);
    const get = t => parts.find(p => p.type === t).value;
    return `${rule}@${get('year')}-${get('month')}-${get('day')}T${get('hour')}:${get('minute')}:${get('second')}`;
}

function dismissedSyntheticQuery() {
    const keys = [...loadStoredKeys(DISMISSED_SYNTHETIC_LS_KEY)];
    return keys.length ? ('?dismissed_synthetic=' + keys.map(encodeURIComponent).join(',')) : '';
}

function readingLabelForKey(key) {
    try {
        const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
        const datePart = String(key).split('@')[1].split('T')[0].split('-');
        return `${datePart[2]} ${months[Number(datePart[1]) - 1]} ${datePart[0]}`;
    } catch (e) { return 'that reading'; }
}

// Small transient notice above the feed (no template change needed).
function showAlertNotice(text, isError) {
    const feed = document.getElementById('alertFeed');
    if (!feed || !feed.parentNode) { if (isError) console.error(text); return; }
    let note = document.getElementById('alertDismissNotice');
    if (!note) {
        note = document.createElement('div');
        note.id = 'alertDismissNotice';
        note.setAttribute('role', 'status');
        note.setAttribute('aria-live', 'polite');
        feed.parentNode.insertBefore(note, feed);
    }
    note.textContent = text;
    const light = document.documentElement.getAttribute('data-theme') === 'light';
    note.style.cssText = isError
        ? `padding: 10px 14px; margin-bottom: 12px; border-radius: 10px; background: rgba(239, 68, 68, 0.12); border: 1px solid rgba(248, 113, 113, 0.4); color: ${light ? '#991b1b' : '#fca5a5'}; font-size: 0.85rem; font-weight: 600; text-align: center;`
        : `padding: 10px 14px; margin-bottom: 12px; border-radius: 10px; background: rgba(52, 211, 153, 0.12); border: 1px solid rgba(52, 211, 153, 0.4); color: ${light ? '#065f46' : '#6ee7b7'}; font-size: 0.85rem; font-weight: 600; text-align: center;`;
    clearTimeout(showAlertNotice._t);
    showAlertNotice._t = setTimeout(() => { if (note.parentNode) note.parentNode.removeChild(note); }, 6000);
}

async function loadAlerts() {
    // Defect 2: never pile up concurrent loads — the 15 s auto-refresh used
    // to stack requests on the single gunicorn worker while one slow
    // upstream call (up to ~50 s cold) was still in flight, so the feed
    // looked stuck forever.
    if (alertsLoading) return;
    alertsLoading = true;
    try {
        // ONE shared dismissal-filtered fetch (app.js): bell/nav/feed
        // counts, cache and this list all come from the same payload,
        // so they cannot disagree (deep-audit bug 2). force: the 15 s
        // refresh and manual refresh must really re-fetch.
        let result = null;
        if (typeof window.AquaFlow !== 'undefined' && window.AquaFlow.fetchAlertsShared) {
            result = await window.AquaFlow.fetchAlertsShared({ force: true, timeoutMs: 20000 });
        }
        if (!result) throw new Error('Alert stream unavailable');
        const data = result.data;
        allAlerts = result.alerts;
        // Honest states: a legitimately-empty backend list renders the existing
        // "No alerts" empty state via renderFilteredAlerts(); a fetch failure
        // shows an explicit unavailable notice in catch below — never invented alerts.

        const isStaleServe = data.data_source === 'stale' || data.stale === true;
        if (!isStaleServe) {
            alertsStaleStreak = 0; alertsLastFreshAt = Date.now();
            // Fetch succeeded fresh: every stale banner/explainer clears.
            const explainer = document.getElementById('alertsStaleExplainer');
            if (explainer) explainer.style.display = 'none';
            document.querySelectorAll('.stale-alerts-note').forEach(n => n.remove());
        }
        noteAlertsForSound(allAlerts, isStaleServe);
        updateCounts();
        renderFilteredAlerts();
        alertsPaintedFromCache = false;
        alertsHasOnScreenData = true;

        // Stale last-good data: label it honestly. api_alerts serves the last
        // known alerts with data_source "stale" when the backend is
        // unreachable — the page must not present them as live.
        const oldStaleNote = document.querySelector('.stale-alerts-note');
        if (oldStaleNote) oldStaleNote.remove();
        if (isStaleServe && alertsShouldBanner()) {
            const badge = document.getElementById('alertCountBadge');
            if (badge) {
                badge.textContent += ' · Last known — backend unreachable';
                badge.style.color = '#fbbf24';
            }
            const feed = document.getElementById('alertFeed');
            if (feed) {
                const note = document.createElement('div');
                note.className = 'stale-alerts-note';
                note.textContent = 'Showing last known alerts while the backend refreshes. The feed updates automatically; each alert shows its own reading date.';
                note.style.cssText = 'padding: 10px 14px; margin-bottom: 12px; border-radius: 10px; background: rgba(251, 191, 36, 0.12); border: 1px solid rgba(251, 191, 36, 0.4); color: #fbbf24; font-size: 0.82rem; font-weight: 600; text-align: center;';
                feed.prepend(note);
            }
        }

    } catch (error) {
        console.error("Could not load alerts:", error);
        // 17 Nov, Issue 1: a cached list is already on screen — keep it
        // (labelled "Last known", refresh failed) instead of wiping it
        // for "showing nothing". Only a page with nothing cached at all
        // shows the unavailable state.
        if (alertsPaintedFromCache) {
            const showBanner = alertsShouldBanner();
            setCachedAlertsNote(showBanner
                ? 'Showing last known alerts while the backend refreshes. Retrying automatically every 15 s; each alert shows its own reading date.'
                : 'Showing last known alerts.');
            const badge = document.getElementById('alertCountBadge');
            if (badge && showBanner) {
                badge.textContent = 'Last known alerts — backend unreachable.';
                badge.style.color = '#fbbf24';
            }
            return;
        }
        // Same settle gate as the stale/waking banner: an isolated
        // failed refresh after a recent good answer must not flash
        // "Alert stream unavailable" or wipe the counts to "—" —
        // alternating cold-backend timeouts/successes flapped the
        // banner clear -> unavailable -> clear. Keep the last good
        // list and counts on screen, calmly labelled last-known
        // (never presented as live), and let the 15 s refresh retry.
        // Sustained failure (3 in a row and 180 s with nothing
        // fresh, or 3 in a row with nothing fresh yet this load)
        // still falls through to the unavailable state below.
        if (!alertsShouldBanner()) {
            if (alertsHasOnScreenData) {
                setCachedAlertsNote('Showing last known alerts.');
            }
            return;
        }
        const feed = document.getElementById('alertFeed');
        if (feed) {
            feed.innerHTML = `
                <div style="text-align: center; padding: 36px 16px; color: var(--text-secondary, #94a3b8);">
                    <p style="margin: 0 0 6px 0; font-size: 1rem; font-weight: 700;">Alert stream unavailable.</p>
                    <small>Could not reach the backend &mdash; showing nothing rather than stale data. Retrying automatically.</small>
                </div>`;
        }
        // Defect 2: the badge used to stay "Loading alerts..." forever on
        // failure. Show the failure honestly and mark counts unknown ("—").
        const badge = document.getElementById('alertCountBadge');
        if (badge) {
            badge.textContent = 'Alert stream unavailable — could not reach the backend.';
            badge.style.color = '#fbbf24';
        }
        ['countAll', 'countCrit', 'countWarn', 'countInfo'].forEach(id => setText(id, '—'));
    } finally {
        alertsLoading = false;
    }
}

// After a local dismiss/acknowledge/mark-all, rewrite the shared
// cache from the filtered list at once — otherwise the next page's
// cached paint (or this page's reload) could resurrect the alert
// until a fresh fetch lands.
function syncAlertsCache() {
    try {
        if (typeof window.AquaFlow === 'undefined' || !window.AquaFlow.saveLastKnown) return;
        const cached = window.AquaFlow.readLastKnown ? window.AquaFlow.readLastKnown() : null;
        const base = (cached && cached.alerts) ? cached.alerts : {};
        window.AquaFlow.saveLastKnown({
            alerts: Object.assign({}, base, {
                alerts: allAlerts,
                unread: allAlerts.filter(a => !a.read).length
            }),
            alertsFetchedAt: Date.now()
        });
        if (window.AquaFlow._alertsResult) {
            window.AquaFlow._alertsResult = Object.assign({}, window.AquaFlow._alertsResult, {
                alerts: allAlerts,
                unread: allAlerts.filter(a => !a.read).length,
                fetchedAt: Date.now()
            });
        }
    } catch (e) { /* cache is best-effort; localStorage keys still hold */ }
}

function updateCounts() {
    const total = allAlerts.length;
    const critCount = allAlerts.filter(a => a.severity === 'critical' || a.severity === 'danger').length;
    const warnCount = allAlerts.filter(a => a.severity === 'warning').length;
    const infoCount = allAlerts.filter(a => a.severity === 'info' || a.severity === 'normal').length;
    const unreadCount = allAlerts.filter(a => !a.read).length;

    setText('countAll', total);
    setText('countCrit', critCount);
    setText('countWarn', warnCount);
    setText('countInfo', infoCount);

    // Nits fix 3: nothing to mark when 0 unread — disable the button
    // instead of leaving it clickable over an empty feed.
    const markAllBtn = document.getElementById('btnMarkAllRead');
    if (markAllBtn && !markAllBtn.hasAttribute('aria-busy')) {
        markAllBtn.disabled = unreadCount === 0;
        markAllBtn.setAttribute('aria-disabled', unreadCount === 0 ? 'true' : 'false');
    }

    const badge = document.getElementById('alertCountBadge');
    if (badge) {
        badge.textContent = `${unreadCount} unread of ${total} total alerts`;
        badge.style.color = unreadCount > 0 ? '#f87171' : '#34d399';
    }

    // Defect 11: the nav pill badge and the header bell badge are the same
    // unread count as this page — one source of truth (/api/web/alerts).
    // Genuinely 0 unread shows 0 everywhere, never a stale hard-coded "2".
    // Central painter: nav + bell + dashboard badge, data-count and
    // aria-labels together — never textContent-only (which left
    // data-count/aria stale and let counts disagree).
    if (typeof window.AquaFlow !== 'undefined' && window.AquaFlow.paintAlertBadges) {
        window.AquaFlow.paintAlertBadges(unreadCount);
    } else {
        const navBadge = document.getElementById('portalAlertBadge');
        if (navBadge) navBadge.textContent = String(unreadCount);
        const bellBadge = document.getElementById('headerAlertCount');
        if (bellBadge) bellBadge.textContent = String(unreadCount);
    }
}

function escapeHTML(str) {
    if (str === null || str === undefined) return '';
    return String(str)
        .replace(/&/g, '&amp;')
        .replace(/</g, '&lt;')
        .replace(/>/g, '&gt;')
        .replace(/"/g, '&quot;')
        .replace(/'/g, '&#039;');
}

// Focus preservation (2026-12-19): the feed re-renders every 15 s and
// after every ack/dismiss. Replacing innerHTML used to drop keyboard
// focus to <body> mid-tab. Capture which alert + which action held
// focus, then restore it on the re-rendered button (same alert first,
// else the alert now at that position, else Refresh when empty).
// Focus outside the feed (filter pills, thresholds) is never touched.
function captureFeedFocus(feed) {
    const active = document.activeElement;
    if (!active || !feed.contains(active)) return null;
    const entry = active.closest ? active.closest('.alert-entry') : null;
    if (!entry) return null;
    const entries = [...feed.querySelectorAll('.alert-entry')];
    return {
        id: entry.getAttribute('data-id'),
        action: active.getAttribute('data-action'),
        index: entries.indexOf(entry)
    };
}

function restoreFeedFocus(feed, captured) {
    if (!captured) return;
    const entries = [...feed.querySelectorAll('.alert-entry')];
    const pick = (entry) => {
        if (!entry) return null;
        const btns = [...entry.querySelectorAll('button')].filter(b => !b.disabled);
        return btns.find(b => b.getAttribute('data-action') === captured.action) || btns[0] || null;
    };
    const same = entries.find(e => e.getAttribute('data-id') === captured.id);
    const target = pick(same)
        || pick(entries[Math.min(Math.max(captured.index, 0), entries.length - 1)]);
    if (target) { target.focus(); return; }
    // Feed is now empty: land somewhere predictable, not <body>.
    const refresh = document.getElementById('btnRefreshAlerts');
    if (refresh) refresh.focus();
}

function renderFilteredAlerts() {
    const feed = document.getElementById('alertFeed');
    if (!feed) return;
    const capturedFocus = captureFeedFocus(feed);

    let filtered = allAlerts;
    if (activeFilter === 'critical') {
        filtered = allAlerts.filter(a => a.severity === 'critical' || a.severity === 'danger');
    } else if (activeFilter === 'warning') {
        filtered = allAlerts.filter(a => a.severity === 'warning');
    } else if (activeFilter === 'info') {
        filtered = allAlerts.filter(a => a.severity === 'info' || a.severity === 'normal');
    }

    if (filtered.length === 0) {
        // 2026-11-16: the old sub-line claimed parameters were "within
        // nominal thresholds" even when TDS was high — the empty state
        // only says this filter has no alerts, nothing about the water.
        // Nits fix 3: one empty message, not a heading plus a
        // near-identical sub-line ("No alerts in this view." AND
        // "No alerts match this filter." showed together).
        const msg = activeFilter === 'critical'
            ? 'No critical alerts in this view.'
            : activeFilter === 'all'
                ? 'No alerts in this view.'
                : 'No alerts match this filter.';
        feed.innerHTML = `
            <div style="text-align: center; padding: 36px 16px; color: var(--text-secondary, #94a3b8);">
                <p style="margin: 0; font-size: 1rem; font-weight: 700;">${msg}</p>
            </div>
        `;
        restoreFeedFocus(feed, capturedFocus);
        return;
    }

    const _ageText = (a) => {
        const secs = (a.age_seconds != null) ? Number(a.age_seconds)
            : Math.max(0, (Date.now() - new Date(a.timestamp).getTime()) / 1000);
        if (!Number.isFinite(secs)) return 'age unknown';
        if (secs < 3600) return Math.max(1, Math.round(secs / 60)) + ' min old';
        if (secs < 86400) return Math.round(secs / 3600) + ' h old';
        return Math.round(secs / 86400) + ' days old';
    };
    const _bySev = {};
    filtered.forEach(a => { const k = String(a.severity || 'info'); _bySev[k] = (_bySev[k] || 0) + 1; });
    const _oldest = filtered.reduce((m, a) => Math.max(m, Number(a.age_seconds) || 0), 0);
    const _summary = `<div role="status" style="padding:10px 14px;margin-bottom:10px;border:1px solid rgba(148,163,184,.35);border-radius:12px;font-size:.82rem;line-height:1.5;">`
        + `<strong>${filtered.length} alert${filtered.length === 1 ? '' : 's'} in this view</strong> `
        + `(${Object.entries(_bySev).map(([k, v]) => escapeHTML(k) + ': ' + v).join(' · ')})`
        + (_oldest ? ` · oldest ${_ageText({ age_seconds: _oldest })}` : '')
        + `. Alerts stay listed until acknowledged/dismissed here — nothing is auto-cleared.</div>`;
    feed.innerHTML = _summary + filtered.map(alert => {
        const isCrit = alert.severity === 'critical' || alert.severity === 'danger';
        const isWarn = alert.severity === 'warning';
        const sevClass = isCrit ? 'is-critical' : (isWarn ? 'is-warning' : 'is-info');

        const sevBadge = isCrit
            ? `<span style="background: rgba(239, 68, 68, 0.2); color: #f87171; border: 1px solid rgba(248, 113, 113, 0.4); padding: 2px 8px; border-radius: 6px; font-weight: 800; font-size: 0.72rem; text-transform: uppercase;">CRITICAL</span>`
            : (isWarn
                ? `<span style="background: rgba(245, 158, 11, 0.2); color: #fbbf24; border: 1px solid rgba(251, 191, 36, 0.4); padding: 2px 8px; border-radius: 6px; font-weight: 800; font-size: 0.72rem; text-transform: uppercase;">WARNING</span>`
                : `<span style="background: rgba(14, 165, 233, 0.2); color: #38bdf8; border: 1px solid rgba(56, 189, 248, 0.4); padding: 2px 8px; border-radius: 6px; font-weight: 800; font-size: 0.72rem; text-transform: uppercase;">INFO</span>`
            );

        const iconBg = isCrit ? 'rgba(239, 68, 68, 0.15)' : (isWarn ? 'rgba(245, 158, 11, 0.15)' : 'rgba(14, 165, 233, 0.15)');
        const iconColor = isCrit ? '#f87171' : (isWarn ? '#fbbf24' : '#38bdf8');

        // Defect 21: never show a future timestamp — clamp to now (a backend
        // timestamp stored without a timezone can arrive shifted ahead).
        const parsedTime = new Date(alert.timestamp);
        const timeDate = (!isNaN(parsedTime.getTime()) && parsedTime > new Date()) ? new Date() : parsedTime;
        // Dec 3 fix 17: timestamps carry the DATE, not just the clock —
        // "12:50:46 PM PKT" on a 56-day-old alert reads as today. Format:
        // "08 Oct 2026, 12:50 PM PKT".
        const timeStr = isNaN(timeDate.getTime())
            ? '—'
            : timeDate.toLocaleDateString('en-GB', { timeZone: 'Asia/Karachi', day: '2-digit', month: 'short', year: 'numeric' })
            + ', ' + timeDate.toLocaleTimeString('en-US', { timeZone: 'Asia/Karachi', hour: '2-digit', minute: '2-digit', hour12: true }) + ' PKT';
        const safeId = parseInt(alert.id, 10) || 0;
        const safeType = escapeHTML(alert.type || 'SYSTEM');
        const safeMessage = escapeHTML(alert.message || '');

        return `
            <div class="alert-entry ${sevClass}" data-id="${safeId}">
                <div class="alert-entry-left">
                    <div class="alert-icon-box" style="background: ${iconBg}; color: ${iconColor};">
                        <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2">
                            ${isCrit ? '<path d="M10.29 3.86L1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0zM12 9v4m0 4h.01"/>'
                                : (isWarn ? '<circle cx="12" cy="12" r="10"/><line x1="12" y1="8" x2="12" y2="12"/><line x1="12" y1="16" x2="12.01" y2="16"/>'
                                : '<path d="M12 2s7 7 7 12a7 7 0 0 1-14 0c0-5 7-12 7-12Z"/>')
                            }
                        </svg>
                    </div>
                    <div class="alert-entry-text">
                        <div style="display: flex; align-items: center; gap: 8px; margin-bottom: 4px;">
                            ${sevBadge}
                            <span style="font-size: 0.76rem; font-weight: 700; color: var(--text-primary, #fff); text-transform: uppercase;">${safeType} ADVISORY</span>
                        </div>
                        <p>${safeMessage}</p>
                        <div class="alert-entry-meta">
                            <span><svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="10"/><polyline points="12 6 12 12 16 14"/></svg> ${timeStr}</span>
                            <span>&bull; Node ESP32-TK-01</span>
                            <span>&bull; ${_ageText(alert)}</span>
                            <span>&bull; ${alert.read ? 'Acknowledged' : 'Active / unread'}</span>
                        </div>
                    </div>
                </div>
                <div style="display: flex; flex-direction: column; gap: 6px;">
                    <button type="button" class="btn-ack" data-action="ack" onclick="acknowledgeAlert(${safeId})" ${alert.read ? 'disabled aria-disabled="true"' : ''}>
                        ${alert.read ? 'Acknowledged &#10003;' : 'Mark as Seen'}
                    </button>
                    <button type="button" class="btn-del-alert" data-action="dismiss" onclick="deleteAlert(${safeId})" aria-label="Dismiss this alert">
                        Dismiss
                    </button>
                </div>
            </div>
        `;
    }).join('');
    restoreFeedFocus(feed, capturedFocus);
}

// Pure rollback helpers (unit-tested in Node): a NON-synthetic alert
// lives only on the server, so a failed/unconfirmed DELETE must put it
// back — the old code left it removed locally with an "Alert deleted."
// notice and it silently resurrected on the next 15 s refresh. A
// SYNTHETIC dismissal is authoritative in this browser by design
// (Issue 2: localStorage key), so it is never rolled back; only its
// server sync retries.
function shouldRollbackDelete(dismissalKey, serverOk) {
    return !serverOk && !dismissalKey;
}
function restoreAlertAt(list, alert, index) {
    if (!alert || list.some(a => a.id === alert.id)) return list;
    const at = Math.min(Math.max(index, 0), list.length);
    return [...list.slice(0, at), alert, ...list.slice(at)];
}
const alertsInFlight = new Set();

async function acknowledgeAlert(alertId) {
    if (alertsInFlight.has('ack:' + alertId)) return;
    alertsInFlight.add('ack:' + alertId);
    const target = allAlerts.find(a => a.id === alertId);
    const key = syntheticKeyForAlert(target);
    try {
        // Issue 2: synthetic alerts carry their dismissal key so the
        // acknowledgement can be re-sent on every load (localStorage).
        const res = await fetch(`/api/web/alerts/${alertId}/read`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', ...(window.csrfHeaders ? window.csrfHeaders() : {}) },
            body: JSON.stringify(key ? { dismissal_key: key } : {})
        });
        if (!res.ok) throw new Error(`Acknowledge returned HTTP ${res.status}`);
        const data = await res.json().catch(() => ({}));
        if (data && data.success === false) throw new Error(data.message || 'Acknowledge failed');
        if (key) {
            const readKeys = loadStoredKeys(READ_SYNTHETIC_LS_KEY);
            readKeys.add(key);
            saveStoredKeys(READ_SYNTHETIC_LS_KEY, readKeys);
        }
        if (target) target.read = true;
        syncAlertsCache();
        updateCounts();
        renderFilteredAlerts();
    } catch (e) {
        console.warn('Acknowledge error:', e);
        showAlertNotice('Could not mark this alert as seen — please try again.', true);
    } finally {
        alertsInFlight.delete('ack:' + alertId);
    }
}

// Fix 3 (Dec 2026): in-page confirm dialog (Promise<boolean>). The
// native confirm() used here before is auto-dismissed by browser
// automation (Playwright/Puppeteer dismiss dialogs by default unless a
// handler is registered), so confirm() returned false before any human
// or harness ever saw it and deleteAlert returned early with no toast
// and no removal — exactly what the two live tests on 10 Dec 2026 saw.
// A DOM modal cannot be auto-dismissed, works in automation and for
// humans, and needs no template change. Escape / backdrop / Cancel all
// resolve false; only the Dismiss button resolves true.
function confirmDismissInPage(message) {
    return new Promise((resolve) => {
        const overlay = document.createElement('div');
        overlay.setAttribute('role', 'dialog');
        overlay.setAttribute('aria-modal', 'true');
        overlay.setAttribute('aria-label', 'Confirm dismiss alert');
        overlay.style.cssText = 'position: fixed; inset: 0; z-index: 9999; display: flex; align-items: center; justify-content: center; background: rgba(2, 6, 23, 0.6); padding: 16px;';
        overlay.innerHTML = `
            <div style="background: var(--bg-card, #0f172a); color: var(--text-primary, #fff); border: 1px solid rgba(251, 191, 36, 0.4); border-radius: 14px; max-width: 420px; width: 100%; padding: 20px; box-shadow: 0 18px 50px rgba(0,0,0,0.5);">
                <p style="margin: 0 0 16px 0; font-size: 0.95rem; line-height: 1.5;">${escapeHTML(message)}</p>
                <div style="display: flex; gap: 10px; justify-content: flex-end;">
                    <button type="button" data-act="cancel" style="min-height: 44px; padding: 10px 18px; border-radius: 8px; border: 1px solid rgba(148, 163, 184, 0.4); background: transparent; color: inherit; font-weight: 700; cursor: pointer;">Cancel</button>
                    <button type="button" data-act="ok" style="min-height: 44px; padding: 10px 18px; border-radius: 8px; border: none; background: #f59e0b; color: #1c1005; font-weight: 800; cursor: pointer;">Dismiss alert</button>
                </div>
            </div>`;
        const previouslyFocused = document.activeElement;
        const done = (v) => {
            overlay.remove();
            document.removeEventListener('keydown', onKey, true);
            if (previouslyFocused && document.contains(previouslyFocused)) previouslyFocused.focus();
            resolve(v);
        };
        const onKey = (e) => {
            if (e.key === 'Escape') { done(false); return; }
            if (e.key !== 'Tab') return;
            const btns = [...overlay.querySelectorAll('button')];
            if (!btns.length) return;
            const first = btns[0], last = btns[btns.length - 1];
            if (e.shiftKey && document.activeElement === first) { e.preventDefault(); last.focus(); }
            else if (!e.shiftKey && document.activeElement === last) { e.preventDefault(); first.focus(); }
        };
        document.addEventListener('keydown', onKey, true);
        overlay.addEventListener('click', (e) => {
            if (e.target === overlay) done(false);
            const act = e.target.closest('[data-act]') && e.target.closest('[data-act]').getAttribute('data-act');
            if (act === 'ok') done(true);
            else if (act === 'cancel') done(false);
        });
        document.body.appendChild(overlay);
        // Safe default: focus Cancel, not the destructive action.
        const cancelBtn = overlay.querySelector('[data-act="cancel"]');
        if (cancelBtn) cancelBtn.focus();
    });
}

async function deleteAlert(alertId) {
    if (alertsInFlight.has('del:' + alertId)) return;
    alertsInFlight.add('del:' + alertId);
    try {
        await deleteAlertInner(alertId);
    } finally {
        alertsInFlight.delete('del:' + alertId);
    }
}

async function deleteAlertInner(alertId) {
    const targetIndex = allAlerts.findIndex(a => a.id === alertId);
    const target = targetIndex >= 0 ? allAlerts[targetIndex] : undefined;
    const key = syntheticKeyForAlert(target);
    const label = key ? readingLabelForKey(key) : null;
    // Issue 2: for a synthetic alert this is a dismissal of one reading's
    // condition, not a database delete — say so in the confirm.
    // (Fix 3: in-page confirm, not native confirm() — see above.)
    const confirmed = await confirmDismissInPage(key
        ? `Dismiss this alert? It will not return for the ${label} reading. (A new reading that breaks the limit will still alert.)`
        : 'Delete this alert?');
    if (!confirmed) return;
    // Fix 2 (Dec 2026): dismiss locally FIRST, then tell the server.
    // The old code waited for the DELETE response before touching
    // localStorage, so a cold backend (DELETE held ~28 s by the inline
    // backend POST) meant the browser gave up, no toast appeared, and
    // the alert came straight back on reload. The local dismissal holds
    // in this browser whatever the server does; the DELETE below is
    // for cross-browser permanence only, capped at 10 s, retried once
    // after 30 s if the backend response was still delayed.
    if (key) {
        const dismissedKeys = loadStoredKeys(DISMISSED_SYNTHETIC_LS_KEY);
        dismissedKeys.add(key);
        saveStoredKeys(DISMISSED_SYNTHETIC_LS_KEY, dismissedKeys);
    }
    allAlerts = allAlerts.filter(a => a.id !== alertId);
    syncAlertsCache();
    updateCounts();
    renderFilteredAlerts();
    showAlertNotice(label
        ? `Dismissed \u2014 this alert will not return for the ${label} reading.`
        : 'Alert deleted.');
    const qs = key ? ('?dismissal_key=' + encodeURIComponent(key)) : '';
    const sendDelete = async () => {
        const controller = new AbortController();
        const timeoutId = setTimeout(() => controller.abort(), 10000);
        try {
            const res = await fetch(`/api/web/alerts/${alertId}` + qs, { method: 'DELETE', signal: controller.signal, headers: { ...(window.csrfHeaders ? window.csrfHeaders() : {}) } });
            const data = await res.json().catch(() => ({}));
            return res.ok && data.success !== false;
        } catch (e) {
            console.warn('Delete alert sync failed:', e);
            return false;
        } finally {
            clearTimeout(timeoutId);
        }
    };
    const serverOk = await sendDelete();
    if (shouldRollbackDelete(key, serverOk)) {
        // Rollback (2026-12-19): the server did not confirm deleting a
        // real alert, so restore it at its old position instead of
        // claiming "deleted" until the next refresh resurrects it. The
        // DELETE may still have landed server-side with the response
        // lost — the notice says to refresh to check, and a refresh
        // then removes it for real.
        allAlerts = restoreAlertAt(allAlerts, target, targetIndex);
        syncAlertsCache();
        updateCounts();
        renderFilteredAlerts();
        const restoredBtn = document.querySelector(
            `.alert-entry[data-id="${alertId}"] [data-action="dismiss"]`);
        if (restoredBtn) restoredBtn.focus();
        showAlertNotice('Could not confirm the deletion — the alert has been restored. Please refresh to check, then try again.', true);
        return;
    }
    if (!serverOk) {
        // Synthetic: still dismissed in this browser (localStorage key
        // is authoritative here); say the server sync is pending and
        // retry once so the backend receives the key
        // for other browsers/devices.
        showAlertNotice(label
            ? `Dismissed in this browser \u2014 server sync pending; it will not return for the ${label} reading here.`
            : 'Dismissed in this browser — server sync pending.');
        setTimeout(async () => {
            if (key && loadStoredKeys(DISMISSED_SYNTHETIC_LS_KEY).has(key)) {
                if (!await sendDelete()) console.warn('Delete alert retry failed; key stays dismissed in this browser only.');
            }
        }, 30000);
    }
}

async function saveSafetyThresholds() {
    const btn = document.getElementById('saveThresholds');
    if (btn && btn.disabled) return;
    if (btn) { btn.disabled = true; btn.setAttribute('aria-busy', 'true'); btn.textContent = 'Saving…'; }

    // Dec 3 fix 12: fallbacks match the canonical envelope (TDS 450 /
    // turbidity 5 NTU), never the old 10 NTU — the input itself defaults
    // to 5.0 NTU and the envelope calls >= 5 NTU cloudy.
    // Envelope fallbacks, numeric: TDS 450 ppm / turbidity 5 NTU /
    // level 20% / 85% — wherever a default is needed (bug 4).
    const numOr = (id, fallback) => {
        const v = Number(document.getElementById(id)?.value);
        return Number.isFinite(v) && v > 0 ? v : fallback;
    };
    const payload = {
        tdsThreshold: numOr('tdsThreshold', 450),
        lowLevelThreshold: numOr('levelThreshold', 20),
        overflowThreshold: Math.min(85, numOr('overflowThreshold', 85)),
        turbidityThreshold: numOr('turbidityThreshold', 5)
    };

    try {
        const res = await fetch('/api/web/settings', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', ...(window.csrfHeaders ? window.csrfHeaders() : {}) },
            body: JSON.stringify(payload)
        });
        const data = await res.json().catch(() => ({}));
        if (res.ok && data.success !== false) {
            if (btn) btn.textContent = 'Saved ✓';
            showAlertNotice('Safety limits saved.', false);
            setTimeout(() => {
                if (btn) { btn.disabled = false; btn.removeAttribute('aria-busy'); btn.textContent = 'Save Safety Limits'; }
            }, 1800);
        } else {
            showAlertNotice('Could not save safety limits' + (data.message ? ': ' + data.message : ' — please check the values and try again.'), true);
            if (btn) { btn.disabled = false; btn.removeAttribute('aria-busy'); btn.textContent = 'Save Safety Limits'; }
        }
    } catch (err) {
        console.error('Save error:', err);
        showAlertNotice('Connection problem while saving — the backend did not confirm the save. Please try again.', true);
        if (btn) { btn.disabled = false; btn.removeAttribute('aria-busy'); btn.textContent = 'Save Safety Limits'; }
    }
}

function setText(id, val) {
    const el = document.getElementById(id);
    if (el) el.textContent = val;
}
if (typeof module !== 'undefined' && module.exports) {
    module.exports = { shouldRollbackDelete, restoreAlertAt, syntheticKeyForAlert };
}
