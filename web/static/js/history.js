// AquaFlow History — Telemetry Logs, Interactive Graph, and TiDB Cloud Telemetry Table
// UI upgrade 2026-11-07: sticky filter bar (1H/24H/7D/30D, All/params/Anomalies Only),
// KPI strip, multi-axis Chart.js with anomaly markers, paginated log + ML Status.
document.addEventListener('DOMContentLoaded', () => {
    initHistory();
});

let histChartInstance = null;
let currentParam = 'all';
let currentRange = '24h';
let currentPage = 1;
const PAGE_SIZE = 10;

// Range -> backend days to fetch. 1H reuses the 1-day fetch and slices client-side.
const RANGE_DAYS = { '1h': 1, '24h': 1, '7d': 7, '30d': 30 };
const RANGE_LABEL = { '1h': 'Last 1 Hour', '24h': '24 Hours', '7d': '7 Days', '30d': '30 Days' };

// 24 Canonical Records with dynamically generated Pakistan Standard Time (PKT) timestamps
const canonicalBase = [
    { level: 68.0, tds: 305, turb: 0.39, temp: 21.2, pump: 1 },
    { level: 74.2, tds: 315, turb: 0.35, temp: 21.0, pump: 0 },
    { level: 79.0, tds: 333, turb: 0.40, temp: 21.2, pump: 0 },
    { level: 82.6, tds: 335, turb: 0.48, temp: 21.7, pump: 0 },
    { level: 80.9, tds: 310, turb: 0.53, temp: 22.4, pump: 0 },
    { level: 81.7, tds: 305, turb: 0.50, temp: 23.1, pump: 0 },
    { level: 83.5, tds: 302, turb: 0.41, temp: 23.7, pump: 0 },
    { level: 80.4, tds: 316, turb: 0.38, temp: 24.0, pump: 0 },
    { level: 75.6, tds: 325, turb: 0.39, temp: 23.9, pump: 0 },
    { level: 75.2, tds: 331, turb: 0.46, temp: 23.5, pump: 0 },
    { level: 70.0, tds: 322, turb: 0.51, temp: 22.8, pump: 0 },
    { level: 63.7, tds: 309, turb: 0.53, temp: 22.1, pump: 0 },
    { level: 59.8, tds: 301, turb: 0.45, temp: 21.4, pump: 1 },
    { level: 55.5, tds: 307, turb: 0.36, temp: 21.1, pump: 0 },
    { level: 52.3, tds: 327, turb: 0.38, temp: 21.0, pump: 0 },
    { level: 51.1, tds: 330, turb: 0.44, temp: 21.4, pump: 0 },
    { level: 48.3, tds: 329, turb: 0.50, temp: 22.0, pump: 1 },
    { level: 48.5, tds: 311, turb: 0.53, temp: 22.7, pump: 0 },
    { level: 47.7, tds: 306, turb: 0.46, temp: 23.4, pump: 0 },
    { level: 50.0, tds: 311, turb: 0.37, temp: 23.9, pump: 0 },
    { level: 53.4, tds: 323, turb: 0.37, temp: 24.0, pump: 1 },
    { level: 55.6, tds: 333, turb: 0.39, temp: 23.8, pump: 0 },
    { level: 62.8, tds: 333, turb: 0.48, temp: 23.2, pump: 0 },
    // Final demo point = the CANONICAL last real reading (2026-10-08,
    // id 11221), so demo data never contradicts the dashboard fallback.
    { level: 45.4, tds: 519, turb: 6.30, temp: 23.3, pump: 0 }
];

const nowHistory = new Date('2026-10-08T12:50:46+05:00'); // 12:50 PKT, aligned with server canonical reading // anchor: the CANONICAL last real reading (id 11221). Demo timestamps used to be generated from wall-clock "now", so the table showed 30-day-old data dated today and the date-range label changed every load. Anchored here, the demo range is stable ("07–08 Oct 2026") and honest.
const canonicalRecords = canonicalBase.map((item, idx) => {
    const hoursAgo = canonicalBase.length - 1 - idx;
    const d = new Date(nowHistory.getTime() - hoursAgo * 3600 * 1000);
    const time = d.toLocaleTimeString('en-US', {
        timeZone: 'Asia/Karachi',
        hour: '2-digit',
        minute: '2-digit',
        hour12: true
    });
    // dateTime carries the DATE too ("08 Oct, 07:50 PM") — table + CSV
    // must never show a bare time with no day (defect 15b).
    const dateTime = `${d.toLocaleDateString('en-GB', { timeZone: 'Asia/Karachi', day: '2-digit', month: 'short' })}, ${time}`;
    return { ...item, time, dateTime, ts: d.getTime(), weakLabel: 'demo', anomalyFlag: 0 };
});

let activeRecords = [...canonicalRecords];
let isLiveHistory = false;
// What activeRecords actually is, for honest CSV labelling (2026-12-19):
// 'loading' | 'demo' | 'backend' | 'backend-stale-serve' |
// 'cached-copy' | 'last-loaded'. isLiveHistory alone could not tell a
// cached copy or a stale serve from a fresh backend answer.
let histDataSource = 'loading';
let liveRangeNote = ''; // actual date span of the live records shown, e.g. "28 Sep – 08 Oct 2026"

// 2026-11-16: History non-determinism (audit 16 Nov). Root cause, all
// web-layer: the backend /api/readings/history is one deterministic
// query — the 24-row set is the hardcoded demo dataset above, and the
// 1,458-row set is the backend's rows. Which one the page showed
// depended on whether that fetch succeeded: Render cold start / 503 /
// timeout -> demo 24; warm backend -> live 1,458. A theme toggle does
// NOT reload or refetch (it only flips data-theme), so a flip "after a
// theme toggle" is a fetch landing at that moment, not the toggle.
// Fix: (1) one fetch at a time — a generation counter drops stale
// responses when a newer fetch is already running (rapid range clicks
// / Sync used to race and last-to-finish won); (2) never silently
// replace live data with demo — once live rows have loaded in this tab,
// a failed refresh keeps them and says so; (3) the last good live set
// is cached in sessionStorage, so a reload in the same tab repaints
// the same dataset instead of flipping to demo when the backend blips;
// (4) each attempt has a 25 s client timeout, so a hung backend cannot
// leave "Loading…" forever; (5) the demo fallback, when it is all
// there is, is labelled DEMO in the badge, the count label and a
// persistent notice — never presented as the record set.
// 922 vs 930 anomalies (audit 11 Nov): pre-PR#1 the KPI strip counted
// anomalies across the FULL fetched set (930) while the table counted
// only the 24 h window slice (922). PR#1 fixed the KPIs to use
// filteredRecords() — the same records the table shows — so the two
// agree now; this change keeps that and adds the guards above.
let histFetchSeq = 0;
let hasLiveHistory = false;
let lastLiveFetchedAt = null; // Date.now() ms of the last successful live fetch
const HIST_CACHE_KEY = 'aquaflow-history-live-v1';
const HIST_FETCH_TIMEOUT_MS = 25000;

function numOrNull(v) {
    if (v == null || v === '') return null;
    const n = Number(v);
    return Number.isFinite(n) ? n : null;
}

function fmtClockPk(ms) {
    if (ms == null) return '—';
    const d = new Date(ms);
    return isNaN(d.getTime()) ? '—' : d.toLocaleTimeString('en-GB', { timeZone: 'Asia/Karachi', hour: '2-digit', minute: '2-digit' });
}

// Newest record age: the backend rows are weeks old, so "live" here
// means "from the backend", not "fresh" — a set whose newest reading
// is older than 120 s is last-known telemetry, never live.
function newestRecordAgeMs(rows) {
    if (!rows || !rows.length) return null;
    const maxTs = Math.max(...rows.map(r => r.ts || 0));
    return maxTs ? (Date.now() - maxTs) : null;
}

function showRefreshNotice(text) {
    const el = document.getElementById('histRefreshNotice');
    if (!el) return;
    if (!text) { el.style.display = 'none'; el.textContent = ''; return; }
    el.textContent = text;
    el.style.display = 'block';
}

function cacheLiveHistory() {
    try {
        if (!activeRecords.length) return;
        sessionStorage.setItem(HIST_CACHE_KEY, JSON.stringify({
            fetchedAt: lastLiveFetchedAt,
            records: activeRecords
        }));
    } catch (e) {
        // Private mode / quota: the page still works, it just cannot
        // repaint the same set after a reload.
        console.warn('History cache write failed:', e);
    }
}

// Repaint the last good live set saved in this tab (if any). Returns
// true when a cached set was painted. The cached set is labelled as a
// cached copy with its fetch time — it is real backend rows, just not
// a fresh fetch.
function restoreCachedHistory() {
    let cached = null;
    try {
        cached = JSON.parse(sessionStorage.getItem(HIST_CACHE_KEY) || 'null');
    } catch (e) {
        cached = null;
    }
    if (!cached || !Array.isArray(cached.records) || !cached.records.length) return false;
    activeRecords = cached.records;
    isLiveHistory = true;
    histDataSource = 'cached-copy';
    hasLiveHistory = true;
    lastLiveFetchedAt = cached.fetchedAt || null;
    const fmtDay = (ts) => new Date(ts).toLocaleDateString('en-GB', { timeZone: 'Asia/Karachi', day: '2-digit', month: 'short', year: 'numeric' });
    const firstTs = activeRecords[0].ts;
    const lastTs = activeRecords[activeRecords.length - 1].ts;
    liveRangeNote = (firstTs != null && lastTs != null)
        ? `${fmtDay(firstTs)} – ${fmtDay(lastTs)}`
        : '';
    updateSourceBadge(true, activeRecords.length, true, true);
    showRefreshNotice(`Showing a cached copy — fetched ${fmtClockPk(lastLiveFetchedAt)} PKT. Refresh to retry the live backend.`);
    renderAll();
    return true;
}

/* Defect 15c: the last real reading is ~30 days old, so a 1-day fetch
   returns nothing and the page silently fell back to demo data while
   implying live. Widen automatically (requested -> 30d) until live
   records arrive, and label the ACTUAL date range covered. The server
   already backfills an empty window to 90 days, so a separate 7-day
   attempt added nothing except a third slow round-trip on a cold
   backend. Returns true when a fresh live set was painted. */
async function fetchHistoryData(days = 1) {
    const seq = ++histFetchSeq;
    const attempts = [...new Set([days, 30].filter(d => d >= days))];
    for (const attemptDays of attempts) {
        const controller = new AbortController();
        const timeoutId = setTimeout(() => controller.abort(), HIST_FETCH_TIMEOUT_MS);
        try {
            const response = await fetch(`/api/web/history?days=${attemptDays}`, { signal: controller.signal });
            if (seq !== histFetchSeq) return false; // superseded by a newer fetch
            if (response.ok) {
                const data = await response.json();
                if (seq !== histFetchSeq) return false;
                if (data && data.data_available && Array.isArray(data.readings) && data.readings.length > 0) {
                    activeRecords = data.readings.map(r => {
                        const d = new Date(r.timestamp);
                        const time = isNaN(d.getTime()) ? (r.timestamp || '--') : d.toLocaleTimeString('en-US', {
                            timeZone: 'Asia/Karachi',
                            hour: '2-digit',
                            minute: '2-digit',
                            hour12: true
                        });
                        const dateTime = isNaN(d.getTime()) ? (r.timestamp || '--')
                            : `${d.toLocaleDateString('en-GB', { timeZone: 'Asia/Karachi', day: '2-digit', month: 'short' })}, ${time}`;
                        return {
                            time,
                            dateTime,
                            ts: isNaN(d.getTime()) ? null : d.getTime(),
                            // Null stays null (2026-12-19): coercing a
                            // missing sensor value to 0 painted a fake
                            // "0 ppm / 0%" reading in table, KPIs, CSV.
                            level: numOrNull(r.water_level),
                            tds: numOrNull(r.tds_ppm),
                            turb: numOrNull(r.turbidity_ntu),
                            temp: numOrNull(r.temperature_c),
                            pump: r.pump_state ? 1 : 0,
                            id: r.id ?? null,
                            weakLabel: r.weak_label ?? 'unlabeled',
                            anomalyFlag: r.anomaly_flag ?? (r.anomaly ? 1 : 0)
                        };
                    })
                        // Backend does not sort: oldest first, so ranges,
                        // KPIs and the chart all agree on order.
                        .sort((a, b) => (a.ts ?? 0) - (b.ts ?? 0));
                    isLiveHistory = true;
                    histDataSource = data.data_source === 'stale' ? 'backend-stale-serve' : 'backend';
                    hasLiveHistory = true;
                    lastLiveFetchedAt = Date.now();
                    const fmtDay = (ts) => new Date(ts).toLocaleDateString('en-GB', { timeZone: 'Asia/Karachi', day: '2-digit', month: 'short', year: 'numeric' });
                    const firstTs = activeRecords[0].ts;
                    const lastTs = activeRecords[activeRecords.length - 1].ts;
                    liveRangeNote = (firstTs != null && lastTs != null)
                        ? `${fmtDay(firstTs)} – ${fmtDay(lastTs)}`
                        : `last ${attemptDays} days`;
                    cacheLiveHistory();
                    showRefreshNotice(null);
                    updateSourceBadge(true, activeRecords.length, data.data_source === 'stale', false);
                    renderAll();
                    return true;
                }
            }
        } catch (err) {
            console.warn(`History fetch (${attemptDays}d) failed, widening:`, err);
        } finally {
            clearTimeout(timeoutId);
        }
        if (seq !== histFetchSeq) return false; // superseded while awaiting
    }

    if (seq !== histFetchSeq) return false;
    // Every attempt failed (or returned no rows). Never silently swap
    // the dataset: if live rows are already on screen, keep them.
    if (hasLiveHistory) {
        histDataSource = 'last-loaded';
        showRefreshNotice(`Couldn't refresh — showing the last loaded data (fetched ${fmtClockPk(lastLiveFetchedAt)} PKT).`);
        updateSourceBadge(true, activeRecords.length, true, false);
        renderAll();
        return false;
    }
    // Nothing live has ever loaded in this tab: a cached copy beats the
    // demo set; the demo set is the last resort and is labelled DEMO.
    if (restoreCachedHistory()) return false;

    activeRecords = [...canonicalRecords];
    isLiveHistory = false;
    histDataSource = 'demo';
    liveRangeNote = '';
    updateSourceBadge(false, activeRecords.length);
    showRefreshNotice('Backend unreachable — showing demo data (24 simulated records), not real readings.');
    renderAll();
    return false;
}

function updateSourceBadge(isLive, count, isStale = false, isCached = false) {
    const subtitle = document.querySelector('.table-panel-head span');
    if (!subtitle) return;
    // Even a backend-served set is stale when its newest reading is
    // weeks old — the portal-wide rule is age > 120 s, not "the API
    // answered". Never label 39-day-old rows "Live".
    const ageMs = newestRecordAgeMs(activeRecords);
    const oldRows = ageMs != null && ageMs > 120000;
    if (isCached) {
        subtitle.textContent = `● Cached copy — fetched ${fmtClockPk(lastLiveFetchedAt)} PKT — ${liveRangeNote} (${count} records)`;
        subtitle.style.color = document.documentElement.getAttribute('data-theme') === 'light' ? '#0369a1' : '#38bdf8';
    } else if (!isLive) {
        subtitle.textContent = `● Demo Mode — Simulated Historical Dataset (${count} records) — last real reading 08 Oct 2026`;
        subtitle.style.color = document.documentElement.getAttribute('data-theme') === 'light' ? '#0369a1' : '#38bdf8';
    } else if (oldRows && isStale) {
        // Served from the web app's last-good copy because the backend
        // did not answer this time.
        subtitle.textContent = performance.now() < 90000
            ? `● Last known telemetry — backend waking, refreshing — ${liveRangeNote} (${count} records)`
            : `● Last known telemetry — backend unreachable — ${liveRangeNote} (${count} records)`;
        subtitle.style.color = document.documentElement.getAttribute('data-theme') === 'light' ? '#92400e' : '#fbbf24';
    } else if (oldRows) {
        // The backend answered, but the rows it returned are weeks old.
        subtitle.textContent = `● Last known telemetry — ${liveRangeNote} (${count} records)`;
        subtitle.style.color = document.documentElement.getAttribute('data-theme') === 'light' ? '#92400e' : '#fbbf24';
    } else {
        subtitle.textContent = `● Live TiDB Cloud Telemetry — ${liveRangeNote} (${count} records)`;
        subtitle.style.color = '#34d399';
    }
}

/* Range windows are measured from the NEWEST record, not wall-clock now:
   the last real reading is ~30 days old, so "last 24h" from now would
   always be empty. */
const RANGE_WINDOW_MS = { '1h': 3600e3, '24h': 86400e3, '7d': 7 * 86400e3, '30d': 30 * 86400e3 };

function recordsInRange(rows, range) {
    const maxTs = rows.length ? Math.max(...rows.map(r => r.ts || 0)) : 0;
    if (!maxTs) return [...rows];
    const windowMs = RANGE_WINDOW_MS[range] || 86400e3;
    return rows.filter(r => r.ts != null && r.ts >= maxTs - windowMs);
}

/* Records visible under the current range + param filters. */
function filteredRecords() {
    let rows = recordsInRange(activeRecords, currentRange);
    if (currentParam === 'anomalies') rows = rows.filter(r => r.anomalyFlag === 1);
    return rows;
}

function renderAll() {
    // Audit P0-A: KPIs must describe the SAME records the table and chart
    // show. They used to be computed from activeRecords (the full fetch)
    // while the table used filteredRecords() (the selected range), so the
    // KPI strip and the "Showing N records" count could disagree.
    renderKpis(filteredRecords());
    renderTelemetryTable(filteredRecords());
    renderHistoricalChart(currentParam, currentRange);
}

/* Sticky filter bar: CSS `position: sticky` (history.html) is the only
   mechanism now. main.css body uses `overflow-x: clip` (2026-11-07), so
   sticky works — the old fixed-position JS fallback was removed because
   its placeholder ignored the bar's 22px margin-bottom, so the pinned bar
   overlapped the chart top and the first table row by 22px. */

function initHistory() {
    // Audit P0-A: do NOT paint the 24-row demo dataset as the page's data
    // on first load. The old code rendered the demo set immediately and
    // only replaced it when the backend fetch landed (~8 s warm, longer
    // cold), so the first thing a visitor saw was "24 records / 0
    // anomalies / Peak TDS 519" — and the same page later showed
    // "1,458 records / 930 anomalies / Peak TDS 1,198". Show a loading
    // state instead; the demo set is still the offline fallback, rendered
    // only after every fetch attempt has failed (see fetchHistoryData).
    // 2026-11-16: if this tab already loaded the live set once, repaint
    // that cached copy immediately (labelled cached) and refresh behind
    // it — a reload must not flip the page back to the 24-row demo just
    // because the backend is cold at that moment.
    const countLabel = document.getElementById('recordCountLabel');
    const hadCache = restoreCachedHistory();
    if (!hadCache) {
        if (countLabel) countLabel.textContent = 'Loading history…';
        renderKpis([]);
        const tbody = document.getElementById('telemetryTableBody');
        if (tbody) tbody.innerHTML = '<tr class="telemetry-empty-row"><td colspan="7">Loading history…</td></tr>';
    }
    fetchHistoryData(1);

    // View Mode Toggle (Graph / Table / Both)
    const modeBtns = document.querySelectorAll('.mode-btn');
    const graphSection = document.getElementById('historyGraphSection');
    const tableSection = document.getElementById('historyTableSection');

    modeBtns.forEach(btn => {
        btn.addEventListener('click', (e) => {
            modeBtns.forEach(b => { b.classList.remove('active'); b.setAttribute('aria-pressed', 'false'); });
            e.currentTarget.classList.add('active');
            e.currentTarget.setAttribute('aria-pressed', 'true');
            const mode = e.currentTarget.dataset.mode;

            if (mode === 'graph') {
                if (graphSection) graphSection.style.display = 'block';
                if (tableSection) tableSection.style.display = 'none';
            } else if (mode === 'table') {
                if (graphSection) graphSection.style.display = 'none';
                if (tableSection) tableSection.style.display = 'block';
            } else {
                if (graphSection) graphSection.style.display = 'block';
                if (tableSection) tableSection.style.display = 'block';
            }
        });
    });

    // Parameter Filter Chips (All / Level / TDS / Turbidity / Temp / Anomalies Only)
    // "Anomalies Only" is a toggle: clicking it again switches it off and
    // returns to "All" (it used to stick on with 0 records until another
    // chip was clicked).
    const paramBtns = document.querySelectorAll('.chip-btn[data-param]');
    paramBtns.forEach(btn => {
        btn.addEventListener('click', (e) => {
            const clicked = e.currentTarget.dataset.param;
            if (clicked === 'anomalies' && currentParam === 'anomalies') {
                paramBtns.forEach(b => { b.classList.remove('active'); b.setAttribute('aria-pressed', 'false'); });
                const allBtn = document.querySelector('.chip-btn[data-param="all"]');
                if (allBtn) { allBtn.classList.add('active'); allBtn.setAttribute('aria-pressed', 'true'); }
                currentParam = 'all';
                currentPage = 1;
                renderAll();
                return;
            }
            paramBtns.forEach(b => { b.classList.remove('active'); b.setAttribute('aria-pressed', 'false'); });
            e.currentTarget.classList.add('active');
            e.currentTarget.setAttribute('aria-pressed', 'true');
            currentParam = e.currentTarget.dataset.param;
            currentPage = 1;
            renderAll();
        });
    });

    // Range Filter Chips (1H / 24H / 7D / 30D)
    const rangeBtns = document.querySelectorAll('.chip-btn[data-range]');
    rangeBtns.forEach(btn => {
        btn.addEventListener('click', async (e) => {
            rangeBtns.forEach(b => { b.classList.remove('active'); b.setAttribute('aria-pressed', 'false'); });
            e.currentTarget.classList.add('active');
            e.currentTarget.setAttribute('aria-pressed', 'true');
            currentRange = e.currentTarget.dataset.range;
            currentPage = 1;
            // 7D/30D need a wider backend fetch; 1H/24H reuse the 1-day fetch.
            if (currentRange === '7d' || currentRange === '30d') {
                await fetchHistoryData(RANGE_DAYS[currentRange]);
            } else {
                renderAll();
            }
        });
    });

    // Pagination
    document.getElementById('histPrevPageBtn')?.addEventListener('click', () => {
        if (currentPage > 1) { currentPage -= 1; renderTelemetryTable(filteredRecords()); }
    });
    document.getElementById('histNextPageBtn')?.addEventListener('click', () => {
        const totalPages = Math.max(1, Math.ceil(filteredRecords().length / PAGE_SIZE));
        if (currentPage < totalPages) { currentPage += 1; renderTelemetryTable(filteredRecords()); }
    });

    // CSV Download
    document.getElementById('histDownloadCsvBtn')?.addEventListener('click', exportToCSV);

    // Live Telemetry Sync — the button must not claim success when the
    // refresh failed and the old data was kept (see fetchHistoryData).
    document.getElementById('histSyncDriveBtn')?.addEventListener('click', async () => {
        const btn = document.getElementById('histSyncDriveBtn');
        const origText = btn.innerHTML;
        btn.innerHTML = 'Syncing...';
        btn.disabled = true;
        const ok = await fetchHistoryData(RANGE_DAYS[currentRange] || 1);
        btn.innerHTML = ok ? 'Synced &#10003;' : 'Refresh failed';
        setTimeout(() => {
            btn.innerHTML = origText;
            btn.disabled = false;
        }, 1800);
    });
}

/* KPI strip: drawdown, peak TDS, anomaly count, pump cycles. */
function renderKpis(records) {
    const set = (id, text) => { const el = document.getElementById(id); if (el) el.textContent = text; };
    if (!records.length) {
        set('kpiDrawdown', '—'); set('kpiPeakTds', '—');
        set('kpiAnomalies', '—'); set('kpiPumpCycles', '—');
        return;
    }
    // Drawdown per day over the ACTUAL date span of the records shown,
    // not the selected range label (a 1-day fetch widened to 30 days
    // covers 10 days of real data, not 1).
    const firstTs = records[0].ts;
    const lastTs = records[records.length - 1].ts;
    const spanDays = (firstTs != null && lastTs != null && lastTs > firstTs)
        ? (lastTs - firstTs) / 86400e3
        : 1;
    const firstLevel = records[0].level;
    const lastLevel = records[records.length - 1].level;
    const drawdown = (firstLevel == null || lastLevel == null)
        ? null : (firstLevel - lastLevel) / spanDays;
    // Audit P0-A: the sign prefix was backwards — a negative drawdown got
    // a '+' and rendered as "+-2.4% / day". toFixed() already carries the
    // sign, so no prefix is added.
    set('kpiDrawdown', drawdown == null ? '—' : `${drawdown.toFixed(1)}% / day`);
    const tdsVals = records.map(r => r.tds).filter(v => v != null);
    set('kpiPeakTds', tdsVals.length ? `${Math.max(...tdsVals)} ppm` : '—');
    const _anom = records.filter(r => r.anomalyFlag === 1).length;
    set('kpiAnomalies', `${_anom} (${records.length ? Math.round(_anom / records.length * 100) : 0}% of shown)`);
    let cycles = 0;
    for (let i = 1; i < records.length; i++) {
        if (records[i - 1].pump === 0 && records[i].pump === 1) cycles += 1;
    }
    set('kpiPumpCycles', String(cycles));
}

function mlBadge(r) {
    // anomaly_flag is the backend ENVELOPE flag (1 = outside safe bounds);
    // the raw IF score is separate. Badge shows the deployed flag.
    return r.anomalyFlag === 1
        ? '<span class="ml-badge-anomaly" title="Envelope flag: reading outside safe bounds">Anomaly</span>'
        : '<span class="ml-badge-normal">Normal</span>';
}

function renderTelemetryTable(records) {
    const tbody = document.getElementById('telemetryTableBody');
    if (!tbody) return;

    const totalPages = Math.max(1, Math.ceil(records.length / PAGE_SIZE));
    if (currentPage > totalPages) currentPage = totalPages;
    const start = (currentPage - 1) * PAGE_SIZE;
    const pageRows = records.slice(start, start + PAGE_SIZE);

    if (!records.length) {
        tbody.innerHTML = `<tr class="telemetry-empty-row"><td colspan="7">No records match this filter for ${RANGE_LABEL[currentRange] || currentRange}. Try a wider time range or a different parameter.</td></tr>`;
    } else {
        tbody.innerHTML = pageRows.map(r => `
        <tr>
            <td>${r.dateTime || r.time}</td>
            <td><strong>${r.level == null ? '—' : r.level.toFixed(1) + '%'}</strong></td>
            <td>${r.tds == null ? '—' : r.tds}</td>
            <td>${r.turb == null ? '—' : r.turb.toFixed(2)}</td>
            <td>${r.temp == null ? '—' : r.temp.toFixed(1)}</td>
            <td>
                <span class="${r.pump ? 'pill-pump-on' : 'pill-pump-off'}">
                    ${r.pump ? 'ON' : 'OFF'}
                </span>
            </td>
            <td>${mlBadge(r)}</td>
        </tr>
    `).join('');
    }

    const info = document.getElementById('histPageInfo');
    if (info) {
        info.textContent = records.length
            ? `Page ${currentPage} of ${totalPages} — showing ${pageRows.length} of ${records.length} records`
            : 'Page 1 of 1 — 0 records';
    }
    const prev = document.getElementById('histPrevPageBtn');
    const next = document.getElementById('histNextPageBtn');
    if (prev) prev.disabled = currentPage <= 1;
    if (next) next.disabled = currentPage >= totalPages;

    const countLabel = document.getElementById('recordCountLabel');
    if (countLabel) {
        // Show the ACTUAL date range covered, not just the range chip label.
        let rangeText = RANGE_LABEL[currentRange] || currentRange;
        if (records.length) {
            const fmtDay = (ts) => new Date(ts).toLocaleDateString('en-GB', { timeZone: 'Asia/Karachi', day: '2-digit', month: 'short', year: 'numeric' });
            const firstTs = records[0].ts;
            const lastTs = records[records.length - 1].ts;
            if (firstTs != null && lastTs != null) rangeText = `${fmtDay(firstTs)} – ${fmtDay(lastTs)}`;
        }
        countLabel.textContent = `Showing ${records.length} records (${rangeText})${isLiveHistory ? '' : ' — demo data'}`;
    }
}

function makeGradient(ctx, hex) {
    const gradient = ctx.createLinearGradient(0, 0, 0, 290);
    gradient.addColorStop(0, hex + '40');
    gradient.addColorStop(1, hex + '00');
    return gradient;
}

function renderHistoricalChart(param, range) {
    const canvas = document.getElementById('historicalTelemetryChart');
    if (!canvas || typeof Chart === 'undefined') return;

    const ctx = canvas.getContext('2d');
    if (histChartInstance) histChartInstance.destroy();

    // Slice dataset by range, measured from the newest record (see
    // recordsInRange — wall-clock windows are empty for stale data).
    const dataset = recordsInRange(activeRecords, range);

    // Date + time (with year) on chart labels: time-only labels made
    // Sep-Oct 2026 rows read as today (Bug 7). Tooltip keeps dateTime.
    const labels = dataset.map(d => {
        const dt = d.ts ? new Date(d.ts) : null;
        return dt && !isNaN(dt.getTime())
            ? `${dt.toLocaleDateString('en-GB', { timeZone: 'Asia/Karachi', day: '2-digit', month: 'short', year: 'numeric' })}, ${d.time}`
            : (d.dateTime || d.time);
    });
    const badge = document.getElementById('histActiveParamBadge');

    // Red point markers where the deployed flag marks an anomaly.
    const anomalyPoints = (values) => dataset.map((d, i) =>
        d.anomalyFlag === 1 ? values[i] : null);
    // With ~1,400 live rows most points are flagged, so full-size
    // markers merge into a solid red band and hide the lines. Shrink
    // the markers (visual only — every flagged row still gets one)
    // when the plotted set is large.
    const anomalyRadius = dataset.length > 200 ? 2 : 5;
    const anomalyHoverRadius = dataset.length > 200 ? 5 : 8;

    const datasets = [];
    let badgeText = 'All parameters';

    if (param === 'all' || param === 'anomalies') {
        // Multi-axis: level on y (cyan), TDS on y1 (amber), turbidity on y2 (violet).
        datasets.push({
            label: 'Water Level (%)',
            data: dataset.map(d => d.level),
            borderColor: '#00F0FF',
            backgroundColor: makeGradient(ctx, '#00F0FF'),
            borderWidth: 2.5, fill: true, tension: 0.25,
            pointRadius: 0, pointHoverRadius: 6,
            yAxisID: 'y'
        });
        datasets.push({
            label: 'TDS (ppm)',
            data: dataset.map(d => d.tds),
            borderColor: '#FBBF24',
            backgroundColor: makeGradient(ctx, '#FBBF24'),
            borderWidth: 2, fill: true, tension: 0.25,
            pointRadius: 0, pointHoverRadius: 6,
            yAxisID: 'y1'
        });
        datasets.push({
            label: 'Turbidity (NTU)',
            data: dataset.map(d => d.turb),
            borderColor: '#8B5CF6',
            backgroundColor: makeGradient(ctx, '#8B5CF6'),
            borderWidth: 2, fill: true, tension: 0.25,
            pointRadius: 0, pointHoverRadius: 6,
            yAxisID: 'y2'
        });
        datasets.push({
            label: 'Anomaly',
            data: anomalyPoints(dataset.map(d => d.level)),
            borderColor: '#EF4444',
            backgroundColor: '#EF4444',
            showLine: false,
            pointRadius: anomalyRadius, pointHoverRadius: anomalyHoverRadius,
            pointBackgroundColor: '#EF4444',
            pointBorderColor: '#fff', pointBorderWidth: 1.5,
            yAxisID: 'y'
        });
        badgeText = param === 'anomalies' ? 'Anomalies Only — all parameters' : 'All parameters';
    } else {
        let values = [];
        let label = 'Water Level (%)';
        let borderColor = '#00F0FF';
        let unit = '%';

        if (param === 'tds') {
            values = dataset.map(d => d.tds);
            label = 'Dissolved Solids (TDS ppm)';
            borderColor = '#FBBF24';
            unit = 'ppm';
        } else if (param === 'turbidity') {
            values = dataset.map(d => d.turb);
            label = 'Water Turbidity (NTU)';
            borderColor = '#8B5CF6';
            unit = 'NTU';
        } else if (param === 'temp') {
            values = dataset.map(d => d.temp);
            label = 'Temperature (°C)';
            borderColor = '#F87171';
            unit = '°C';
        } else {
            values = dataset.map(d => d.level);
            label = 'Water Level (%)';
            borderColor = '#00F0FF';
            unit = '%';
        }

        datasets.push({
            label,
            data: values,
            borderColor,
            backgroundColor: makeGradient(ctx, borderColor),
            borderWidth: 2.5,
            fill: true,
            tension: 0.25,
            pointRadius: 3,
            pointHoverRadius: 7,
            pointBackgroundColor: borderColor,
            pointBorderColor: '#fff',
            pointBorderWidth: 1.5,
            yAxisID: 'y'
        });
        datasets.push({
            label: 'Anomaly',
            data: anomalyPoints(values),
            borderColor: '#EF4444',
            backgroundColor: '#EF4444',
            showLine: false,
            pointRadius: anomalyRadius, pointHoverRadius: anomalyHoverRadius,
            pointBackgroundColor: '#EF4444',
            pointBorderColor: '#fff', pointBorderWidth: 1.5,
            yAxisID: 'y'
        });
        badgeText = `Sensor: ${label}`;
    }

    if (badge) badge.textContent = badgeText;

    // Axis titles follow the SELECTED parameter. The old static titles
    // labelled the left axis "Level (%)" even in TDS view, where it carried
    // 300–480 ppm, while the empty right axis rendered a 0–0.5 default
    // scale. In single-parameter view the unused axes are hidden entirely.
    const singleAxis = (param !== 'all' && param !== 'anomalies')
        ? {
            text: { tds: 'TDS (ppm)', turbidity: 'Turbidity (NTU)', temp: 'Temperature (°C)', level: 'Level (%)' }[param] || 'Level (%)',
            color: { tds: '#FBBF24', turbidity: '#8B5CF6', temp: '#F87171', level: '#00F0FF' }[param] || '#00F0FF'
        }
        : null;

    // Theme-aware axis/legend/tooltip colours (was dark-only: ticks
    // #94a3b8 = 2.56:1 and TDS #FBBF24 = 1.67:1 on white).
    const lightTheme = document.documentElement.getAttribute('data-theme') === 'light';
    const tickColor = lightTheme ? '#475569' : '#94a3b8';
    const tdsColor = lightTheme ? '#92400e' : '#FBBF24';
    const turbColor = lightTheme ? '#6d28d9' : '#8B5CF6';
    const levelColor = lightTheme ? '#0e7490' : '#00F0FF';
    const reduceMotion = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    histChartInstance = new Chart(ctx, {
        type: 'line',
        data: { labels, datasets },
        options: {
            responsive: true,
            maintainAspectRatio: false,
            animation: reduceMotion ? false : undefined,
            interaction: {
                mode: 'index',
                intersect: false
            },
            plugins: {
                legend: {
                    display: true,
                    labels: { color: tickColor, font: { weight: '600' }, usePointStyle: true, boxWidth: 8 }
                },
                tooltip: {
                    // Vertical crosshair: index mode highlights the whole timestamp column.
                    backgroundColor: lightTheme ? 'rgba(255,255,255,0.97)' : 'rgba(15, 23, 42, 0.95)',
                    titleColor: lightTheme ? '#0f172a' : '#f8fafc',
                    bodyColor: lightTheme ? '#334155' : '#e2e8f0',
                    borderColor: lightTheme ? 'rgba(2,132,199,0.35)' : 'rgba(0, 240, 255, 0.3)',
                    borderWidth: 1,
                    // Drop null entries (unflagged anomaly slots, missing
                    // values) so the tooltip never lists empty series.
                    filter: (item) => item.parsed && item.parsed.y !== null && item.parsed.y !== undefined,
                    // X-axis labels carry date + time; the tooltip title
                    // repeats the full date + time for the hovered point.
                    callbacks: {
                        title: (items) => {
                            const idx = items && items[0] ? items[0].dataIndex : -1;
                            return idx >= 0 && dataset[idx] ? (dataset[idx].dateTime || dataset[idx].time) : '';
                        }
                    }
                }
            },
            scales: {
                y: {
                    type: 'linear',
                    position: 'left',
                    // Headroom so peaks/markers are not clipped by the
                    // top axis (spiky series used to touch the border).
                    grace: '8%',
                    title: { display: true, text: singleAxis ? singleAxis.text : 'Level (%)', color: singleAxis ? (lightTheme ? tickColor : singleAxis.color) : levelColor },
                    ticks: { color: tickColor },
                    grid: { color: lightTheme ? 'rgba(15,23,42,0.10)' : 'rgba(148, 163, 184, 0.12)' }
                },
                y1: {
                    type: 'linear',
                    position: 'right',
                    grace: '8%',
                    display: !singleAxis,
                    title: { display: true, text: 'TDS (ppm)', color: tdsColor },
                    ticks: { color: tdsColor },
                    grid: { drawOnChartArea: false }
                },
                y2: {
                    type: 'linear',
                    position: 'right',
                    grace: '8%',
                    display: !singleAxis,
                    title: { display: false, text: 'Turbidity (NTU)' },
                    ticks: { color: turbColor },
                    grid: { drawOnChartArea: false }
                },
                x: {
                    ticks: { color: tickColor, maxTicksLimit: 8, maxRotation: 0, autoSkip: true },
                    grid: { display: false }
                }
            }
        }
    });
}

// --- CSV export (2026-12-19: source/demo/stale labelling) ---
// The old export was 'aquaflow_sensor_history.csv' with a bare
// "08 Oct, 12:50 PM" timestamp (no year), no source column, and an
// "ML Status: Anomaly (-1)" column for what is really the envelope
// flag — a demo export was indistinguishable from real readings.
// Now: every row carries data_source + data_status, timestamps are
// ISO with the PKT offset, the filename names the source, the record
// date span and the export date, and the envelope flag is named as
// such. Missing sensor values export empty, never 0.
function pktDateParts(ms) {
    const parts = new Intl.DateTimeFormat('en-CA', {
        timeZone: 'Asia/Karachi', year: 'numeric', month: '2-digit', day: '2-digit',
        hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23'
    }).formatToParts(new Date(ms));
    const get = t => parts.find(x => x.type === t).value;
    return {
        date: `${get('year')}-${get('month')}-${get('day')}`,
        iso: `${get('year')}-${get('month')}-${get('day')}T${get('hour')}:${get('minute')}:${get('second')}+05:00`
    };
}

function csvEscape(v) {
    if (v == null) return '';
    let text = String(v);
    // Spreadsheet formula-injection guard for text fields only —
    // a genuine negative number must stay numeric.
    if (typeof v === 'string' && /^[=+\-@\t\r]/.test(text)) text = "'" + text;
    return /[",\n\r]/.test(text) ? '"' + text.replace(/"/g, '""') + '"' : text;
}

// Pure builder (unit-tested in Node). meta: {source, range, param,
// exportedAtMs}. Returns {content, filename, sourceLabel, statusLabel}.
function buildHistoryCsv(rows, meta) {
    const exported = pktDateParts(meta.exportedAtMs);
    const tsList = rows.map(r => r.ts).filter(t => t != null);
    const firstDate = tsList.length ? pktDateParts(Math.min(...tsList)).date : 'unknown-date';
    const lastDate = tsList.length ? pktDateParts(Math.max(...tsList)).date : 'unknown-date';
    const newestAgeMs = tsList.length ? meta.exportedAtMs - Math.max(...tsList) : null;
    const stale = newestAgeMs != null && newestAgeMs > 120000;

    const sourceLabel = {
        'demo': 'demo-simulated',
        'backend': 'backend-records',
        'backend-stale-serve': 'backend-records-stale-serve',
        'cached-copy': 'cached-copy-of-backend-records',
        'last-loaded': 'last-loaded-backend-records'
    }[meta.source] || 'unknown-source';
    const statusLabel = meta.source === 'demo'
        ? 'DEMO simulated data - not real sensor readings'
        : (stale ? 'stale last-known records (newest reading over 120s old at export)'
                 : 'backend records as shown on the History page');

    const headers = ['timestamp_pkt_iso', 'water_level_pct', 'tds_ppm',
        'turbidity_ntu', 'temperature_c', 'pump_on_1_0',
        'envelope_anomaly_flag_1_0', 'weak_label', 'data_source',
        'data_status', 'exported_at_pkt_iso', 'filter_range', 'filter_parameter'];
    const lines = rows.map(r => [
        r.ts != null ? pktDateParts(r.ts).iso : '',
        r.level, r.tds, r.turb, r.temp,
        r.pump ? 1 : 0,
        r.anomalyFlag === 1 ? 1 : 0,
        r.weakLabel || '',
        sourceLabel, statusLabel, exported.iso, meta.range, meta.param
    ].map(csvEscape).join(','));

    const span = firstDate === lastDate ? firstDate : `${firstDate}_to_${lastDate}`;
    const filename = `aquaflow_history_${sourceLabel}${stale && meta.source !== 'demo' ? '_stale' : ''}_${span}_exported-${exported.date}.csv`;
    return {
        content: [headers.join(','), ...lines].join('\n') + '\n',
        filename, sourceLabel, statusLabel
    };
}

function exportToCSV() {
    const rows = filteredRecords();
    const notice = document.getElementById('histCsvNotice');
    // 0-record exports used to download silently as a header-only file.
    if (!rows.length) {
        if (notice) {
            notice.textContent = 'No records match the current filter — export is empty.';
            notice.style.display = 'block';
        }
        return;
    }
    const built = buildHistoryCsv(rows, {
        source: histDataSource, range: currentRange, param: currentParam,
        exportedAtMs: Date.now()
    });
    // Blob, not a data: URI — encodeURI broke on '#' and large exports.
    const blob = new Blob([built.content], { type: 'text/csv;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const link = document.createElement('a');
    link.href = url;
    link.download = built.filename;
    document.body.appendChild(link);
    link.click();
    document.body.removeChild(link);
    setTimeout(() => URL.revokeObjectURL(url), 1000);
    if (notice) {
        notice.textContent = `Exported ${rows.length} shown records — ${built.statusLabel}. File: ${built.filename}`;
        notice.style.display = 'block';
    }
}

// Rebuild the chart in the other theme's colours on toggle (no refetch).
window.addEventListener('themeChanged', () => {
    if (histChartInstance) renderHistoricalChart(currentParam, currentRange);
});

if (typeof module !== 'undefined' && module.exports) {
    module.exports = { buildHistoryCsv, csvEscape, numOrNull };
}
