// AquaFlow Predictions — Dual-Model Machine Learning Intelligence
//
// Bug 4 (2026-12-11): this was the weakest page on a cold backend —
// "— Offline" forecast cards and a single unexplained chart dot, while
// the Dashboard painted fine in the same session. Root causes, all
// fixed below:
//   1. All-or-nothing gate: if EITHER /api/web/predictions OR
//      /api/web/current failed, every forecast tile was blanked, even
//      when the other call had succeeded (the Dashboard renders each
//      source independently and keeps last-known data on screen).
//   2. No last-good forecast anywhere: /api/web/current, /history and
//      /alerts all serve a stale last-good copy server-side and the
//      shared sessionStorage cache holds current+alerts, but the
//      forecast was cached nowhere (server fix in app.py
//      api_predictions; client cache below), so a sleeping Render
//      backend (30-60 s wake vs the 20 s prediction read timeout)
//      meant no forecast at all.
//   3. One retry, then never again: a single 8 s retry, no backoff,
//      and no listener for the app.js 30 s poller — so once the retry
//      also landed inside the wake window the page stayed offline
//      until a manual Sync, even after the backend (and Dashboard)
//      recovered. Now: backoff retries + aquaflow:data recovery,
//      the same pattern dashboard.js uses for its forecast chart.
//   4. Single-dot chart: on the failed retry the chart was drawn with
//      forecast=[] and no history, i.e. one current-level point with
//      nulls either side. Now a real last-known series (cached payload
//      or server stale copy) is painted immediately and labelled; with
//      none available the page shows a neutral loading state, never a
//      superseded snapshot.

document.addEventListener('DOMContentLoaded', () => {
    initPredictions();

    // No drill trigger on this page: the "Test Alert" button was removed
    // 2026-11-08 — a monitoring page must not inject fake alerts. The
    // "Inject Synthetic Anomaly" button was already removed for the same
    // reason.
    document.getElementById('predSyncBtn')?.addEventListener('click', (e) => {
        const btn = e.currentTarget;
        if (btn.disabled) return;
        clearPredRetry();
        predRetryAttempt = 0;
        btn.disabled = true; btn.setAttribute('aria-busy', 'true'); btn.textContent = 'Syncing…';
        Promise.resolve(initPredictions()).finally(() => {
            btn.disabled = false; btn.removeAttribute('aria-busy'); btn.textContent = 'Sync';
        });
    });

    // Filter Chips — range actually slices the history.
    document.querySelectorAll('.time-chip[data-time]').forEach(btn => {
        btn.addEventListener('click', (e) => {
            document.querySelectorAll('.time-chip[data-time]').forEach(b => { b.classList.remove('active'); b.setAttribute('aria-pressed', 'false'); });
            e.currentTarget.classList.add('active');
            e.currentTarget.setAttribute('aria-pressed', 'true');
            renderPredictionChart(e.currentTarget.dataset.time, lastPredData, lastCurrData, lastHistData);
        });
    });

    // Dashboard pattern (dashboard.js initDashboard): when the shared
    // app.js poller next reaches the backend, reload the forecast at
    // once instead of waiting out the backoff schedule. Only when this
    // page is actually waiting on a retry.
    window.addEventListener('aquaflow:data', (e) => {
        // The shared poller already fetched /api/web/current — keep its
        // payload so initPredictions never duplicates that request.
        if (e && e.detail && e.detail.sensors) lastPollerCurr = e.detail;
        // Settled sensor-offline state: only a genuinely fresh reading
        // (backend payload, not stale) is worth a re-sync; the 30 s
        // poller repeating the stale reading must not loop fetches.
        const freshReading = e?.detail?.data_source === 'backend'
            && e.detail.system_status !== 'stale';
        if ((predNeedsRetry || freshReading) && !predLoading) {
            clearPredRetry();
            initPredictions();
        }
    });

    // Charts must render in BOTH themes: rebuild, no refetch.
    window.addEventListener('themeChanged', () => {
        const activeRange = document.querySelector('.time-chip[data-time].active')?.dataset.time || '24h';
        renderPredictionChart(activeRange, lastPredData, lastCurrData, lastHistData);
    });
});

let trajectoryChartInstance = null;
let lastPredData = null;
let lastCurrData = null;
let lastPollerCurr = null; // /current payload from the shared app.js poller
let lastHistData = null;
// Render state of the last paint: { stale, historical, dateLabel }.
let lastRenderState = { stale: true, historical: false, dateLabel: null, loading: true };
let predLoading = false;
let predNeedsRetry = false;
let predRetryTimer = null;
let predRetryAttempt = 0;
let predHistoryToken = 0;
// Backoff while the Render free-tier backend wakes (30-60 s+).
const PRED_RETRY_DELAYS_MS = [5000, 10000, 20000, 30000];

// A historical snapshot payload may still arrive from the server; it
// is recognised by this date label and labelled as historical wherever
// it is shown. It is never painted as the initial state: before real
// data arrives the page shows a neutral loading state, and a real
// last-known payload (tab cache / shared current) paints instead.
const HISTORICAL_SNAPSHOT_DATE_LABEL = '08 Oct 2026';

function loadingPredPlaceholder() {
    return {
        data_available: false, data_source: 'loading', current_level: null,
        forecast: [],
        model_metrics: { r2_score: null, mae: null, rmse: null, skill_vs_persistence: null },
        prediction_model: { name: 'Damped Persistence (k=0.70)' }
    };
}
function loadingCurrPlaceholder() {
    return {
        data_available: false, data_source: 'loading', timestamp: null,
        envelope_flag: null, anomaly_score: null,
        sensors: {
            water_level: null, tds_ppm: null, turbidity_ntu: null,
            temperature_c: null, pump_state: null
        }
    };
}

// Client-side last-good forecast, tab-scoped sessionStorage like the
// shared current/alerts cache (app.js). Separate key because app.js
// saveLastKnown() rebuilds its entry from current/alerts only.
// Only a real backend payload is ever stored.
const PRED_CACHE_KEY = 'aquaflow:lastKnownPredictions-v1';

function forecastListOf(pred) {
    if (Array.isArray(pred?.forecast) && pred.forecast.length > 0) return pred.forecast;
    if (Array.isArray(pred?.quality_forecast_24h)) return pred.quality_forecast_24h;
    return [];
}

function hasForecast(pred) {
    return forecastListOf(pred).some(p => p?.predicted_level != null
        && Number.isFinite(Number(p.predicted_level)));
}

function isUsablePred(pred) {
    return !!pred && pred.data_available !== false && hasForecast(pred);
}

function isUsableCurr(curr) {
    return !!curr && curr.data_available !== false && !!curr.sensors;
}

function readPredCache() {
    try {
        const parsed = JSON.parse(sessionStorage.getItem(PRED_CACHE_KEY) || 'null');
        if (!parsed || typeof parsed !== 'object' || !isUsablePred(parsed.pred)) return null;
        // A tab cache from the superseded snapshot era must not paint
        // first and then flip when the server answer for the latest
        // recorded reading lands.
        const steps = forecastListOf(parsed.pred)
            .map(p => (p?.predicted_level != null ? Number(p.predicted_level) : null))
            .filter(v => v !== null && Number.isFinite(v));
        const historicalEra = readingDateLabel(parsed.currTimestamp) === HISTORICAL_SNAPSHOT_DATE_LABEL
            || (parsed.pred.current_level != null && Number(parsed.pred.current_level) === 45.4);
        if (historicalEra && steps.length && Math.abs(steps[steps.length - 1] - 44.5) > 0.05) {
            try { sessionStorage.removeItem(PRED_CACHE_KEY); } catch (e) { /* ignore */ }
            return null;
        }
        return parsed;
    } catch (e) {
        return null;
    }
}

function savePredCache(pred, curr) {
    try {
        sessionStorage.setItem(PRED_CACHE_KEY, JSON.stringify({
            fetchedAt: Date.now(),
            pred,
            currTimestamp: curr?.timestamp || null
        }));
    } catch (e) {
        console.warn('Last-known forecast cache write failed:', e);
    }
}

function readingDateLabel(isoString) {
    if (!isoString) return null;
    const d = new Date(isoString);
    if (isNaN(d.getTime())) return null;
    return d.toLocaleDateString('en-GB', {
        timeZone: 'Asia/Karachi', day: '2-digit', month: 'short', year: 'numeric'
    });
}

/* Resolve what to paint. Each source judged on its own (no
   all-or-nothing gate). Fallback per source: fresh -> server stale
   -> tab cache / shared last-known current -> neutral loading state.
   fresh = BOTH calls answered from the backend just now. */
function resolvePredState(pred, curr) {
    const predFresh = isUsablePred(pred) && pred.data_source === 'backend';
    const currFresh = isUsableCurr(curr) && curr.data_source === 'backend';

    let effPred = null;
    let historical = false;
    if (isUsablePred(pred)) {
        effPred = pred;
    } else {
        const cached = readPredCache();
        effPred = cached ? cached.pred : loadingPredPlaceholder();
    }

    let effCurr = null;
    if (isUsableCurr(curr)) {
        effCurr = curr;
    } else {
        const shared = (typeof window.AquaFlow !== 'undefined' && window.AquaFlow.readLastKnown)
            ? window.AquaFlow.readLastKnown() : null;
        effCurr = (shared && isUsableCurr(shared.current))
            ? shared.current
            : loadingCurrPlaceholder();
    }

    // Historical flag follows the payload actually shown (the chart
    // re-resolves an already-resolved payload). A server historical
    // payload is data_source 'stale' + canonical_last_known.
    if (effPred?.canonical_last_known === true) historical = true;

    // Never pair a fresh reading from a returned sensor with a
    // historical snapshot forecast/current (or vice versa): the
    // cross-era net delta would mislead. Show the fresh side only
    // and let the retry fill the rest.
    if (currFresh && historical && readingDateLabel(curr.timestamp) !== HISTORICAL_SNAPSHOT_DATE_LABEL) {
        effPred = {
            data_available: true, data_source: 'partial',
            current_level: curr.sensors.water_level, forecast: [],
            model_metrics: { r2_score: null, mae: null, rmse: null, skill_vs_persistence: null },
            prediction_model: { name: 'Damped Persistence (k=0.70)' }
        };
        historical = false;
    }
    if (predFresh && !isUsableCurr(effCurr)
            && pred.current_level != null) {
        effCurr = {
            data_available: true, data_source: 'partial', timestamp: null,
            envelope_flag: null, anomaly_score: null,
            sensors: {
                water_level: pred.current_level, tds_ppm: null,
                turbidity_ntu: null, temperature_c: null, pump_state: null
            }
        };
    }

    const stale = !(predFresh && currFresh);
    const dateLabel = readingDateLabel(effCurr?.timestamp)
        || effPred?.last_reading_date
        || (historical ? HISTORICAL_SNAPSHOT_DATE_LABEL : null);
    const loading = !isUsablePred(effPred) && !isUsableCurr(effCurr);
    return { pred: effPred, curr: effCurr, stale, historical, dateLabel, fresh: !stale, loading };
}

function lastKnownLabel(state) {
    return state.dateLabel ? `Last known · ${state.dateLabel}` : 'Last known';
}

/* Mid-sentence form — keep the month capitalised. */
function lastKnownLabelLower(state) {
    return lastKnownLabel(state).replace(/^Last/, 'last');
}

async function fetchJsonTimeout(url, ms) {
    const controller = new AbortController();
    const timeoutId = setTimeout(() => controller.abort(), ms || 35000);
    try {
        const res = await fetch(url, { signal: controller.signal });
        if (!res.ok) return null;
        return await res.json();
    } catch (e) {
        return null;
    } finally {
        clearTimeout(timeoutId);
    }
}

function clearPredRetry() {
    if (predRetryTimer) {
        clearTimeout(predRetryTimer);
        predRetryTimer = null;
    }
}

function schedulePredRetry(state) {
    clearPredRetry();
    // Once real last-known data is on screen the pill settles at once:
    // it names the last recorded reading and the check time, and never
    // sits on a "backend waking" message next to data that has loaded.
    // A silent retry still runs so the page recovers by itself; a fresh
    // sensor reading via the shared poller also re-runs initPredictions.
    const backendReachable = state.pred?.backend_reachable === true
        || state.curr?.backend_reachable === true;
    const hasLastKnown = !state.loading
        && (isUsablePred(state.pred) || isUsableCurr(state.curr));
    if (hasLastKnown) {
        const checked = new Date().toLocaleTimeString('en-GB', {
            timeZone: 'Asia/Karachi', hour: '2-digit', minute: '2-digit'
        });
        setText('predSyncPill', backendReachable
            ? `${lastKnownLabel(state)} — sensor offline · backend reachable · checked ${checked} PKT`
            : `${lastKnownLabel(state)} — device currently switched off · checked ${checked} PKT`);
        if (backendReachable) {
            predNeedsRetry = false;
            predRetryAttempt = 0;
            return;
        }
        if (predRetryAttempt < PRED_RETRY_DELAYS_MS.length) {
            const delay = PRED_RETRY_DELAYS_MS[predRetryAttempt];
            predRetryAttempt += 1;
            predNeedsRetry = true;
            predRetryTimer = setTimeout(() => {
                predRetryTimer = null;
                initPredictions();
            }, delay);
        } else {
            predNeedsRetry = true; // shared poller recovery stays armed
        }
        return;
    }
    // No recorded data yet: neutral loading pill with a short retry.
    if (predRetryAttempt >= PRED_RETRY_DELAYS_MS.length) {
        predNeedsRetry = true;
        setText('predSyncPill', 'Recorded forecast is not available yet — tap Sync to retry');
        return;
    }
    const delay = PRED_RETRY_DELAYS_MS[predRetryAttempt];
    predRetryAttempt += 1;
    predNeedsRetry = true;
    setText('predSyncPill',
        `Loading recorded forecast — retrying in ${Math.round(delay / 1000)} s…`);
    predRetryTimer = setTimeout(() => {
        predRetryTimer = null;
        initPredictions();
    }, delay);
}

async function initPredictions() {
    if (predLoading) return;
    predLoading = true;
    const historyToken = ++predHistoryToken;

    // Instant paint: a real labelled last-known forecast + current when
    // this tab already holds one; otherwise a neutral loading state
    // with next-step (~9 s) labels. A superseded snapshot never paints.
    if (!lastPredData && !lastCurrData) {
        const initial = resolvePredState(null, null);
        lastRenderState = initial;
        renderPredictionMetrics(initial.pred, initial.curr, initial);
        renderPredictionChart('24h', initial.pred, initial.curr, lastHistData);
        setText('predSyncPill', initial.loading
            ? 'Loading recorded forecast…'
            : `${lastKnownLabel(initial)} — refreshing…`);
    }

    // Dedupe (2026-12-11): the shared app.js poller already requests
    // /api/web/current every 30 s and broadcasts it as 'aquaflow:data'
    // (and caches it in readLastKnown). Fetching /current here too
    // doubled that traffic on the single gunicorn worker. Reuse the
    // poller/cache payload; only if neither exists AND the forecast
    // call succeeded do we fetch /current once as a fallback.
    // 25 s = app.js poller cap / backend read timeout.
    const predData = await fetchJsonTimeout('/api/web/predictions', 25000);
    let currData = lastPollerCurr;
    if (!isUsableCurr(currData)) {
        const shared = (typeof window.AquaFlow !== 'undefined' && window.AquaFlow.readLastKnown)
            ? window.AquaFlow.readLastKnown() : null;
        if (shared && isUsableCurr(shared.current)) currData = shared.current;
    }
    if (!isUsableCurr(currData) && isUsablePred(predData)) {
        currData = await fetchJsonTimeout('/api/web/current', 25000);
    }
    lastPredData = predData;
    lastCurrData = currData;
    predLoading = false;

    const state = resolvePredState(predData, currData);
    lastRenderState = state;
    renderPredictionMetrics(state.pred, state.curr, state);
    renderPredictionChart(
        document.querySelector('.time-chip[data-time].active')?.dataset.time || '24h',
        state.pred, state.curr, lastHistData);

    if (state.fresh) {
        predNeedsRetry = false;
        predRetryAttempt = 0;
        clearPredRetry();
        savePredCache(predData, currData);
    } else {
        schedulePredRetry(state);
    }

    // History only when at least one call was usable (fresh or server
    // stale): when both failed the backend is asleep and history
    // requests would compete with the retry. 15 s cap per attempt,
    // same as dashboard.js (was 45 s x 3 widening attempts).
    if (!isUsablePred(predData) && !isUsableCurr(currData)) return;
    let histData = null;
    for (const days of [1, 7, 30]) {
        const attempt = await fetchJsonTimeout(`/api/web/history?days=${days}`, 35000);
        if (historyToken !== predHistoryToken) return;
        if (attempt && Array.isArray(attempt.readings) && attempt.readings.length >= 6) {
            histData = attempt;
            break;
        }
        if (attempt && Array.isArray(attempt.readings) && attempt.readings.length > 0) histData = attempt;
    }
    if (histData) {
        lastHistData = histData;
        const activeRange = document.querySelector('.time-chip[data-time].active')?.dataset.time || '24h';
        renderPredictionChart(activeRange, lastPredData, lastCurrData, histData);
    }
}

/* Signed delta at 1 dp. Anything that rounds to zero is plain
   "0.0%" — never "-0.0%"/"+0.0%" and no arrow (a -0.04 step used
   to paint "⇘ -0.0%"). */
function formatDelta(delta, withArrow) {
    const rounded = Math.round(delta * 10) / 10;
    if (rounded === 0) return '0.0%';
    const sign = rounded > 0 ? '+' : '';
    const arrow = withArrow ? (rounded > 0 ? '⇗ ' : '⇘ ') : '';
    return `${arrow}${sign}${rounded.toFixed(1)}%`;
}

function renderPredictionMetrics(pred, curr, state) {
    state = state || lastRenderState;
    // Single current level: the latest reading (curr) wins; the
    // forecast input is labelled separately when it differs.
    const curLevelRaw = curr?.sensors?.water_level ?? pred?.current_level;
    const curLevel = curLevelRaw == null ? null : Number(curLevelRaw);
    if (curLevel === null || !Number.isFinite(curLevel)) {
        // Neutral loading state: next-step (~9 s) labels, no values.
        setText('predCurLevel', '—');
        setText('predForecastLevel', '—');
        setText('predPanelLevel', '—');
        setText('predNetDelta', '—');
        setText('predDropRate', '1 step · ~9s');
        setText('predExpectedLabel', 'Expected (next reading, +9 s)');
        setText('predPanelExpectedLabel', 'Expected level (next reading, +9 s, as above)');
        setText('predPanelHorizon', 'Next-step baseline horizon (~9 s)');
        setText('predModelTitle', 'Water Level Trajectory & Forecast (damped persistence)');
        setText('panelModelTitle', 'Smart Level Forecast (damped persistence)');
        setText('panelMetricsNote', 'Held-out next-step scores (Sep 2026 export, sessions 4–6). MAE/R² are not reported for the deployed damped-persistence forecast.');
        hideMetricBadge('panelR2Badge');
        hideMetricBadge('panelMaeVal');
        setText('weightValLevel', '—');
        setText('weightValPump', '—');
        setText('weightValTemp', '—');
        setText('weightValTds', '—');
        setText('weightValTurb', '—');
        setText('vectorTds', '—');
        setText('vectorTurb', '—');
        setText('vectorTemp', '—');
        setText('vectorLevel', '—');
        const gapCard = document.getElementById('predStepsGap');
        if (gapCard) gapCard.hidden = true;
        for (let i = 1; i <= 6; i++) {
            const stepEl = document.getElementById(`step${i}Val`);
            if (stepEl) stepEl.textContent = '—';
            const subEl = stepEl?.parentElement?.querySelector('.step-sub');
            if (subEl) subEl.textContent = i === 1 ? 'next step · ~9 s' : '—';
            const card = stepEl?.closest('.step-card');
            if (card) card.style.display = i === 1 ? '' : 'none';
        }
        setText('predStepsNote', 'Next-step baseline forecast (damped persistence, k=0.70, ~9 s) is loading — shown exactly as returned once it arrives, never interpolated.');
        updateAnomalyUI({ offline: true, reason: 'Recorded reading inputs are loading…' });
        return;
    }
    const mismatchNote = document.getElementById('predLevelMismatchNote');
    if (mismatchNote) {
        const inputLevel = pred?.forecast_input_level ?? pred?.current_level;
        const mismatch = pred?.level_mismatch === true
            || (inputLevel != null && Math.abs(Number(inputLevel) - curLevel) > 0.1 && !state.historical);
        mismatchNote.hidden = !mismatch;
        if (mismatch) mismatchNote.textContent = pred.level_mismatch_note
            || `Forecast was computed from an older reading (${Number(inputLevel).toFixed(1)}%), not the latest reading (${curLevel.toFixed(1)}%) shown above.`;
    }

    const forecastList = forecastListOf(pred);
    const finiteSteps = forecastList
        .map(p => (p?.predicted_level != null ? Number(p.predicted_level) : null))
        .filter(v => v !== null && Number.isFinite(v));
    const forecastLevel = finiteSteps.length ? finiteSteps[finiteSteps.length - 1] : null;
    const netDelta = forecastLevel === null ? null : forecastLevel - curLevel;
    // Backend usage_rate_per_hour must never be shown; only the
    // returned forecast horizon is (1 step / ~9 s live contract).
    const horizonText = forecastList.length > 0
        ? `${forecastList.length} step${forecastList.length === 1 ? '' : 's'} · ~${forecastList.length * 9}s`
        : '—';
    // "Expected" is Reading +1 under the 1-step contract; only a
    // historical snapshot payload's Expected is its final step +6.
    setText('predExpectedLabel', state.historical
        ? 'Expected (historical final step +6)'
        : forecastList.length > 1
            ? `Expected (step +${forecastList.length}, final)`
            : 'Expected (next reading, +9 s)');
    setText('predPanelExpectedLabel', state.historical
        ? 'Expected level (historical step +6, as above)'
        : forecastList.length > 1
            ? `Expected level (step +${forecastList.length}, as above)`
            : 'Expected level (next reading, +9 s, as above)');
    setText('predPanelHorizon', state.historical
        ? 'Historical final of 6 steps (snapshot horizon)'
        : forecastList.length > 1
            ? `Final of ${forecastList.length} steps, ~${forecastList.length * 9} s horizon`
            : 'Next-step baseline horizon (~9 s)');

    setText('predCurLevel', `${curLevel.toFixed(1)}%`);
    setText('predForecastLevel', forecastLevel === null ? '—' : `${forecastLevel.toFixed(1)}%`);
    setText('predPanelLevel', forecastLevel === null ? '—' : `${forecastLevel.toFixed(1)}%`);
    // Percentage points, not % (the %/h slope extrapolation, when shown,
    // lives on the Dashboard tile).
    setText('predNetDelta', netDelta === null ? '—' : formatDelta(netDelta, false).replace('%', ' pp'));
    setText('predDropRate', horizonText);
    if (!state.stale) {
        const refreshed = new Date().toLocaleTimeString('en-US', { timeZone: 'Asia/Karachi', hour: '2-digit', minute: '2-digit', second: '2-digit' });
        const todayLabel = readingDateLabel(new Date().toISOString());
        setText('predSyncPill', state.dateLabel && state.dateLabel !== todayLabel
            ? `Last reading ${state.dateLabel} · refreshed ${refreshed} PKT`
            : `Snapshot • updated ${refreshed} PKT`);
    }
    // Stale pill copy owned by initPredictions/schedulePredRetry.

    if (state.historical) {
        setText('predModelTitle', `Water Level Trajectory & Forecast (historical LSTM snapshot, ${lastKnownLabelLower(state)})`);
        setText('panelModelTitle', `Historical LSTM snapshot forecast (${lastKnownLabelLower(state)})`);
    } else if (state.stale) {
        const staleModel = pred?.prediction_model?.name;
        setText('predModelTitle', staleModel
            ? `Water Level Trajectory & Forecast (${staleModel}, ${lastKnownLabelLower(state)})`
            : `Water Level Trajectory & Forecast (${lastKnownLabelLower(state)})`);
        setText('panelModelTitle', staleModel
            ? `${staleModel} Forecast (${lastKnownLabelLower(state)})`
            : `Forecast (${lastKnownLabelLower(state)})`);
    } else if (pred?.prediction_model?.name) {
        setText('predModelTitle', `Water Level Trajectory & Forecast (${pred.prediction_model.name})`);
        setText('panelModelTitle', `${pred.prediction_model.name} Forecast`);
    }
    // Live contract metrics: RMSE + skill vs persistence (mae/r2 null).
    // R²/MAE badges remain only for a historical snapshot payload
    // (or a legacy payload that still reports them).
    if (pred?.model_metrics?.r2_score != null) {
        setMetricBadge('panelR2Badge', state.historical
            ? `Historical R² = ${pred.model_metrics.r2_score} (historical LSTM snapshot)`
            : `R² = ${pred.model_metrics.r2_score}`);
    } else if (pred?.model_metrics?.rmse != null) {
        setMetricBadge('panelR2Badge', `RMSE = ${pred.model_metrics.rmse} pts`);
    } else {
        hideMetricBadge('panelR2Badge');
    }
    if (pred?.model_metrics?.mae != null) {
        setMetricBadge('panelMaeVal', `MAE = ${pred.model_metrics.mae} %`);
    } else if (pred?.model_metrics?.skill_vs_persistence != null) {
        const skill = Number(pred.model_metrics.skill_vs_persistence);
        setMetricBadge('panelMaeVal',
            `Skill vs persistence = ${skill >= 0 ? '+' : ''}${pred.model_metrics.skill_vs_persistence}`);
    } else {
        hideMetricBadge('panelMaeVal');
    }
    setText('panelMetricsNote', state.historical
        ? `${lastKnownLabel(state)} historical LSTM snapshot — not the current method (live: next-step damped persistence, k=0.70). R² is a training-file score (9,594 readings, Sep 2026 export) — not held-out accuracy. MAE and steps +2…+5 are not stored in the web app, so they are not shown.`
        : (pred?.model_metrics?.rmse != null || pred?.model_metrics?.skill_vs_persistence != null)
            ? 'Held-out next-step scores (Sep 2026 export, sessions 4–6). MAE/R² are not reported for the deployed damped-persistence forecast.'
            : (pred?.model_metrics?.r2_score != null || pred?.model_metrics?.mae != null)
                ? 'Training-file scores (9,594 readings, Sep 2026 export) — not a fresh multi-seed evaluation.'
                : 'Metrics not reported for this deployment.');

    setText('weightValLevel', `${curLevel.toFixed(1)}%`);
    setText('weightValPump', curr?.sensors?.pump_state == null ? '—'
        : (curr.sensors.pump_state ? '1 (Active)' : '0 (Standby)'));
    const temp = curr?.sensors?.temperature_c != null
        ? Number(curr.sensors.temperature_c).toFixed(1)
        : (pred?.current_temperature != null ? Number(pred.current_temperature).toFixed(1) : null);
    setText('weightValTemp', temp === null ? '—' : `${temp}°C`);
    setText('weightValTds', curr?.sensors?.tds_ppm != null ? `${Math.round(curr.sensors.tds_ppm)} ppm` : '—');
    setText('weightValTurb', curr?.sensors?.turbidity_ntu != null ? `${Number(curr.sensors.turbidity_ntu).toFixed(2)} NTU` : '—');

    // Step cards: ~9 s apart. Missing step = '—', never interpolated.
    // Historical snapshot: steps +2..+5 say "not stored", not "offline".
    let previousVal = curLevel;
    let previousStepKnown = true;
    for (let i = 1; i <= 6; i++) {
        const stepEl = document.getElementById(`step${i}Val`);
        const subEl = stepEl?.parentElement?.querySelector('.step-sub');
        if (forecastList[i - 1]?.predicted_level != null) {
            const val = Number(forecastList[i - 1].predicted_level);
            if (stepEl) stepEl.textContent = `${val.toFixed(1)}%`;
            if (subEl) {
                if (previousStepKnown) {
                    subEl.textContent = formatDelta(val - previousVal, true).replace('%', ' pp');
                } else {
                    subEl.textContent = state.stale ? lastKnownLabelLower(state) : 'final step';
                }
            }
            previousVal = val;
            previousStepKnown = true;
        } else {
            if (stepEl) stepEl.textContent = '—';
            if (subEl) subEl.textContent = state.historical ? 'not stored' : 'no forecast';
            previousStepKnown = false;
        }
    }
    // Historical snapshot: collapse the four unstored step cards into
    // the one gap card, keeping historical +1/+6 visible. Otherwise
    // hide step cards beyond the returned horizon (1-step contract:
    // only Reading +1 shows; +2…+6 must not render as "no forecast").
    const gapCard = document.getElementById('predStepsGap');
    if (gapCard) gapCard.hidden = !state.historical;
    for (let i = 1; i <= 6; i++) {
        const card = document.getElementById(`step${i}Val`)?.closest('.step-card');
        if (!card) continue;
        card.style.display = state.historical
            ? (i === 1 || i === 6 ? '' : 'none')
            : (i <= forecastList.length ? '' : 'none');
    }
    // Provenance, one truth everywhere: the live backend forecast is
    // 1-step damped persistence (k=0.70, ~9 s), shown exactly as
    // returned — nothing here is interpolated. Only a historical
    // LSTM snapshot payload stores just +1/+6, so
    // +2…+5 stay blank there. allStepsPresent must require a full
    // 6-step array: slice(0,6).every(...) alone is vacuously true
    // for the 1-step live forecast.
    const allStepsPresent = forecastList.length >= 6 && forecastList.slice(0, 6)
        .every(p => p?.predicted_level != null && Number.isFinite(Number(p.predicted_level)));
    setText('predStepsNote', state.historical
        ? `${lastKnownLabel(state)} historical LSTM snapshot (not the current method): only Reading +1 and Reading +6 are stored in the web app; Readings +2…+5 are not stored and are not interpolated. “Expected” above is the historical Reading +6, the final snapshot step.`
        : forecastList.length === 1
            ? 'Next-step baseline forecast (damped persistence, k=0.70, ~9 s), shown exactly as returned — not interpolated. “Expected” above is Reading +1. Longer-horizon models are research-only and are not shown as live.'
            : allStepsPresent
                ? 'All six steps were returned by the backend forecast and are shown exactly as returned — none is interpolated. (Only the offline historical snapshot stores just +1 and +6.) “Expected” above is Reading +6, the final returned step.'
                : forecastList.length > 1
                    ? `Steps the backend did not return stay hidden — they are not interpolated. “Expected” above is Reading +${forecastList.length}, the final returned step.`
                    : 'No forecast step was returned by the backend — nothing is interpolated.');

    // Defect 8: envelope flag is the deployed decision; raw IF score
    // is a separate line. No flag on the shown reading (historical
    // snapshot / partial failure): apply the envelope rules named under
    // the panel to the shown values, labelled last-known; no breach
    // and no flag stays unknown. Never the clamped confidence.
    const envelopeFlag = curr?.envelope_flag ?? curr?.anomaly_flag ?? null;
    const ifScoreSource = curr?.anomaly_score ?? pred?.anomaly_score ?? null;
    const ifScoreRaw = (ifScoreSource != null && Number.isFinite(Number(ifScoreSource)))
        ? Number(ifScoreSource) : null;
    // Explicit IF-unavailable state: a null shadow score must say so,
    // not silently render as a normal online Isolation Forest.
    const ifStatus = pred?.isolation_forest_status || pred?.anomaly_score_status || null;
    const ifUnavailableSuffix = (pred?.anomaly_score == null && ifScoreRaw === null)
        ? ` • Isolation Forest shadow score unavailable${ifStatus ? ` (${ifStatus})` : ''}`
        : '';
    const s = curr?.sensors || {};
    const reasons = [];
    if (s.tds_ppm != null && Number(s.tds_ppm) > 450) reasons.push(`TDS ${Math.round(s.tds_ppm)} ppm > 450 ppm envelope`);
    if (s.turbidity_ntu != null && Number(s.turbidity_ntu) >= 5) reasons.push(`Turbidity ${Number(s.turbidity_ntu).toFixed(2)} NTU ≥ 5 NTU envelope`);
    if (s.temperature_c != null && Number(s.temperature_c) > 45) reasons.push(`Temp ${Number(s.temperature_c).toFixed(1)}°C > 45°C envelope`);
    const lvlForReason = (s.water_level != null) ? Number(s.water_level) : curLevel;
    if (lvlForReason != null && (lvlForReason < 20 || lvlForReason > 85)) reasons.push(`Level ${lvlForReason.toFixed(1)}% outside 20–85% envelope`);
    const staleSuffix = state.stale ? ` (${lastKnownLabelLower(state)})` : '';
    if (envelopeFlag != null) {
        updateAnomalyUI({
            envelope: Number(envelopeFlag) === 1,
            reason: (reasons.length > 0 ? reasons.join(' • ')
                : (Number(envelopeFlag) === 1 ? 'Outside safe envelope (backend flag)' : 'All readings inside envelope')) + staleSuffix + ifUnavailableSuffix,
            ifScore: ifScoreRaw,
            offline: false
        });
    } else if (reasons.length > 0) {
        updateAnomalyUI({
            envelope: true,
            reason: reasons.join(' • ') + staleSuffix + ifUnavailableSuffix,
            ifScore: ifScoreRaw,
            offline: false
        });
    } else {
        updateAnomalyUI({
            offline: true,
            reason: `No envelope breach in the shown readings; backend flag unavailable${staleSuffix}${ifUnavailableSuffix}`
        });
    }

    setText('vectorTds', curr?.sensors?.tds_ppm != null ? `${Math.round(curr.sensors.tds_ppm)} ppm` : '—');
    setText('vectorTurb', curr?.sensors?.turbidity_ntu != null ? `${Number(curr.sensors.turbidity_ntu).toFixed(2)} NTU` : '—');
    setText('vectorTemp', temp === null ? '—' : `${temp} °C`);
    setText('vectorLevel', `${curLevel.toFixed(1)}%`);
}

// Defect 8: headline follows ENVELOPE flag; raw IF score separate
// (-0.5 … +0.5, cutoff 0). options: { envelope, reason, ifScore, isDrill, offline }
function updateAnomalyUI(options = {}) {
    const { envelope = false, reason = null, ifScore = null, isDrill = false, offline = false } = options;
    const badge = document.getElementById('iforestStatusBadge');
    const scoreVal = document.getElementById('iforestScoreVal');
    const envelopeLine = document.getElementById('iforestEnvelopeLine');
    const fill = document.getElementById('iforestMeterFill');

    if (envelopeLine) {
        if (offline) {
            envelopeLine.textContent = reason || '—';
            envelopeLine.style.color = '#94a3b8';
        } else if (isDrill) {
            envelopeLine.textContent = 'TEST drill — no live envelope breach';
            envelopeLine.style.color = '#fbbf24';
        } else if (envelope) {
            envelopeLine.textContent = reason || 'Outside safe envelope';
            envelopeLine.style.color = '#f87171';
        } else {
            envelopeLine.textContent = reason || 'All readings inside envelope';
            envelopeLine.style.color = '#34d399';
        }
    }

    if (isDrill) {
        if (badge) {
            badge.textContent = 'TEST: Problem (Simulated)';
            badge.style.background = 'rgba(239, 68, 68, 0.2)';
            badge.style.borderColor = 'rgba(239, 68, 68, 0.5)';
            badge.style.color = '#f87171';
        }
        if (scoreVal) {
            scoreVal.textContent = 'TEST';
            scoreVal.style.color = '#f87171';
        }
        if (fill) {
            fill.style.width = '74%';
            fill.style.background = '#f87171';
        }
        return;
    }

    if (offline) {
        if (badge) {
            badge.textContent = '—';
            badge.style.background = 'rgba(148, 163, 184, 0.15)';
            badge.style.borderColor = 'rgba(148, 163, 184, 0.35)';
            badge.style.color = '#94a3b8';
        }
        if (scoreVal) { scoreVal.textContent = '—'; scoreVal.style.color = '#94a3b8'; }
        if (fill) { fill.style.width = '0%'; fill.style.background = '#94a3b8'; }
        return;
    }

    const scoreNum = (ifScore != null && Number.isFinite(Number(ifScore))) ? Number(ifScore) : null;
    const fillPct = scoreNum === null ? 0 : Math.min(100, Math.max(0, ((scoreNum + 0.5) / 1.0) * 100));
    if (envelope) {
        if (badge) {
            badge.textContent = 'PROBLEM FOUND';
            badge.style.background = 'rgba(239, 68, 68, 0.2)';
            badge.style.borderColor = 'rgba(239, 68, 68, 0.5)';
            badge.style.color = '#f87171';
        }
        if (scoreVal) {
            scoreVal.textContent = scoreNum === null ? '—' : scoreNum.toFixed(3);
            scoreVal.style.color = '#f87171';
        }
        if (fill) {
            fill.style.width = `${fillPct}%`;
            fill.style.background = '#f87171';
        }
    } else {
        if (badge) {
            badge.textContent = 'NORMAL';
            badge.style.background = 'rgba(16, 185, 129, 0.15)';
            badge.style.borderColor = 'rgba(16, 185, 129, 0.35)';
            badge.style.color = '#34d399';
        }
        if (scoreVal) {
            scoreVal.textContent = scoreNum === null ? '—' : scoreNum.toFixed(3);
            scoreVal.style.color = '#34d399';
        }
        if (fill) {
            fill.style.width = `${fillPct}%`;
            fill.style.background = '#34d399';
        }
    }
}

/* Same palette as dashboard.js chartThemeColors(). */
function predChartThemeColors() {
    const dark = document.documentElement.getAttribute('data-theme') !== 'light';
    return dark
        ? { tick: '#94a3b8', grid: 'rgba(148, 163, 184, 0.12)', tooltipBg: 'rgba(15, 23, 42, 0.95)', tooltipTitle: '#f8fafc', tooltipBody: '#e2e8f0', tooltipBorder: 'rgba(56, 189, 248, 0.3)' }
        : { tick: '#64748b', grid: 'rgba(15, 23, 42, 0.10)', tooltipBg: 'rgba(255, 255, 255, 0.97)', tooltipTitle: '#0f172a', tooltipBody: '#334155', tooltipBorder: 'rgba(2, 132, 199, 0.3)' };
}

function renderPredictionChart(range, pred = lastPredData, curr = lastCurrData, hist = null) {
    const canvas = document.getElementById('predictionTrajectoryChart');
    if (!canvas || typeof Chart === 'undefined') return;

    // Resolve fallbacks so chip clicks / theme toggles after a failed
    // load redraw the labelled last-known series, or the neutral
    // loading state when none is available — never a lone dot.
    const state = resolvePredState(pred, curr);
    const effPred = state.pred;
    const effCurr = state.curr;

    const ctx = canvas.getContext('2d');
    if (trajectoryChartInstance) trajectoryChartInstance.destroy();

    const curLevelRaw = effCurr?.sensors?.water_level ?? effPred?.current_level;
    const curLevel = curLevelRaw == null ? null : Number(curLevelRaw);
    const forecastList = forecastListOf(effPred);
    const pktTimeOpts = { timeZone: 'Asia/Karachi', hour: '2-digit', minute: '2-digit', hour12: true };
    const labels = [];
    const historical = [];
    const predicted = [];
    const histRows = Array.isArray(hist?.readings) ? hist.readings
        : (Array.isArray(hist) ? hist : []);
    // Range window anchored to newest data point, not wall-clock now.
    const rangeHours = { '6h': 6, '12h': 12, '24h': 24 }[range] ?? 24;
    const parsedRows = histRows
        .filter(r => r && r.water_level != null)
        .map(r => ({ row: r, ts: new Date(r.timestamp).getTime() }));
    const validTs = parsedRows.filter(p => Number.isFinite(p.ts)).map(p => p.ts);
    const anchorMs = validTs.length ? Math.max(...validTs) : null;
    const cutoffMs = anchorMs == null ? null : anchorMs - rangeHours * 3600 * 1000;
    const windowRows = parsedRows
        .filter(p => cutoffMs == null || !Number.isFinite(p.ts) || p.ts >= cutoffMs)
        .sort((a, b) => (Number.isFinite(a.ts) ? a.ts : 0) - (Number.isFinite(b.ts) ? b.ts : 0))
        .map(p => p.row);
    const MAX_PLOT_POINTS = 100;
    const histChrono = windowRows.length > MAX_PLOT_POINTS
        ? Array.from({ length: MAX_PLOT_POINTS }, (_, i) =>
            windowRows[Math.round(i * (windowRows.length - 1) / (MAX_PLOT_POINTS - 1))])
        : windowRows;
    histChrono.forEach(r => {
        const d = new Date(r.timestamp);
        // Date + time on every label: time-only labels made recorded
        // rows read as today (Bug 7).
        labels.push(isNaN(d.getTime()) ? (r.timestamp || '')
            : `${readingDateLabel(r.timestamp)} ${d.toLocaleTimeString('en-US', pktTimeOpts)}`);
        historical.push(Number(r.water_level));
        predicted.push(null);
    });
    // Anchor label: reading's own date/time, never wall-clock now.
    const anchorDate = effCurr?.timestamp ? new Date(effCurr.timestamp) : null;
    labels.push(anchorDate && !isNaN(anchorDate.getTime())
        ? `${readingDateLabel(effCurr.timestamp)} ${anchorDate.toLocaleTimeString('en-US', pktTimeOpts)}`
        : (state.loading ? 'Loading…' : (state.dateLabel || 'Last reading')));
    historical.push(curLevel);
    predicted.push(curLevel);
    // Live contract plots only the returned horizon (1 step, +9 s);
    // a historical snapshot payload keeps its stored +1…+6 axis.
    const chartSteps = state.historical ? 6 : Math.max(1, forecastList.length);
    for (let step = 1; step <= chartSteps; step++) {
        labels.push(`+${step * 9}s`);
        historical.push(null);
        const predVal = forecastList[step - 1]?.predicted_level != null
            ? Number(forecastList[step - 1].predicted_level) : null;
        predicted.push(predVal === null || !Number.isFinite(predVal) ? null : Math.round(predVal * 10) / 10);
    }
    const histAnchorIdx = histChrono.length;

    const histStale = hist?.data_source === 'stale';
    const backendReachable = effPred?.backend_reachable === true
        || effCurr?.backend_reachable === true;
    const syncPhrase = backendReachable
        ? 'sensor offline, backend reachable'
        : state.loading
            ? 'loading recorded data'
            : 'device currently switched off';
    const horizonPhrase = forecastList.length > 1
        ? `forecast steps +1…+${forecastList.length}`
        : 'next-step forecast (+9 s)';
    if (state.loading && histChrono.length === 0) {
        setText('predChartNote',
            'Recorded history and the next-step damped-persistence forecast (~9 s) are loading…');
    } else if (state.historical && histChrono.length === 0) {
        setText('predChartNote',
            `${lastKnownLabel(state)} historical LSTM snapshot (not the current method) — ${syncPhrase}. Only the stored snapshot endpoints are plotted; steps +2…+5 are not stored in the web app, so the dashed line connects the known points only.`);
    } else if (state.stale || histStale) {
        setText('predChartNote',
            `${lastKnownLabel(state)} — ${syncPhrase}. Dashed line: the last backend-computed ${horizonPhrase}, plotted as returned (not interpolated). Plotted exactly as recorded, including 0% stretches (e.g. 04:40–06:41 AM) and the ~59% spike before the drop to ~42.5%. A long flat 0% looks like a sensor dropout, not a verified empty tank — the backend does not flag dropouts, so the chart cannot distinguish them.`);
    } else {
        setText('predChartNote',
            `Dashed line: backend-computed ${horizonPhrase} (damped persistence, k=0.70), plotted as returned (not interpolated). Plotted exactly as recorded, including 0% stretches (e.g. 04:40–06:41 AM) and the ~59% spike before the drop to ~42.5%. A long flat 0% looks like a sensor dropout, not a verified empty tank — the backend does not flag dropouts, so the chart cannot distinguish them.`);
    }
    canvas.setAttribute('aria-label', state.loading
        ? 'Chart loading recorded water level with the next-step forecast'
        : state.historical
        ? `Chart of last known water level (${state.dateLabel || 'last reading'}) with the historical six-step LSTM snapshot forecast (not live)`
        : state.stale
            ? `Chart of last known water level (${state.dateLabel || 'last reading'}) with the ${horizonPhrase}`
            : `Chart of recorded water level with the ${horizonPhrase}`);

    const gradient = ctx.createLinearGradient(0, 0, 0, 280);
    gradient.addColorStop(0, 'rgba(34, 211, 238, 0.25)');
    gradient.addColorStop(1, 'rgba(34, 211, 238, 0.00)');

    const modelName = effPred?.prediction_model?.name || 'Smart Model';
    const colors = predChartThemeColors();
    const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

    trajectoryChartInstance = new Chart(ctx, {
        type: 'line',
        data: {
            labels,
            datasets: [
                {
                    label: state.stale ? `Past Levels (${lastKnownLabelLower(state)})` : 'Past Levels',
                    data: historical,
                    borderColor: '#22d3ee',
                    backgroundColor: gradient,
                    borderWidth: 2.5,
                    fill: true,
                    tension: 0.35,
                    pointRadius: (ctx) => (ctx.dataIndex === histAnchorIdx ? 6 : 3),
                    pointHoverRadius: 8,
                    pointBackgroundColor: (ctx) => (ctx.dataIndex === histAnchorIdx ? '#fff' : '#22d3ee'),
                    pointBorderColor: '#22d3ee',
                    pointBorderWidth: 2
                },
                {
                    label: state.stale
                        ? `${modelName} Forecast (${lastKnownLabelLower(state)})`
                        : `${modelName} Forecast (next readings)`,
                    data: predicted,
                    borderColor: '#f59e0b',
                    borderWidth: 2.5,
                    borderDash: [6, 5],
                    fill: false,
                    tension: 0.25,
                    pointRadius: 5,
                    pointHoverRadius: 8,
                    pointBackgroundColor: '#f59e0b',
                    pointBorderColor: '#fff',
                    pointBorderWidth: 2,
                    spanGaps: true
                }
            ]
        },
        options: {
            responsive: true,
            maintainAspectRatio: false,
            animation: reduceMotion ? false : undefined,
            interaction: { mode: 'index', intersect: false },
            plugins: {
                legend: {
                    display: true,
                    position: 'top',
                    align: 'end',
                    labels: { color: colors.tick, font: { size: 11, weight: '600' }, boxWidth: 12 }
                },
                tooltip: {
                    backgroundColor: colors.tooltipBg,
                    titleColor: colors.tooltipTitle,
                    bodyColor: colors.tooltipBody,
                    borderColor: colors.tooltipBorder,
                    borderWidth: 1,
                    padding: 10,
                    callbacks: {
                        label: (ctx) => {
                            if (ctx.datasetIndex === 1 && ctx.dataIndex === histAnchorIdx && ctx.raw != null) {
                                return ` Current level: ${Number(ctx.raw).toFixed(1)}%`;
                            }
                            return ` ${ctx.dataset.label}: ${ctx.raw != null ? Number(ctx.raw).toFixed(1) + '%' : '--'}`;
                        }
                    }
                }
            },
            scales: {
                y: {
                    min: 0, max: 100,
                    ticks: { color: colors.tick, callback: (v) => `${v}%` },
                    grid: { color: colors.grid }
                },
                x: {
                    ticks: { color: colors.tick, maxTicksLimit: 9 },
                    grid: { display: false }
                }
            }
        }
    });
}

function setText(id, val) {
    const el = document.getElementById(id);
    if (el) el.textContent = val;
}

function setMetricBadge(id, text) {
    const el = document.getElementById(id);
    if (el) {
        el.textContent = text;
        el.style.visibility = 'visible';
    }
}

function hideMetricBadge(id) {
    const el = document.getElementById(id);
    if (el) {
        el.textContent = '';
        el.style.visibility = 'hidden';
    }
}
