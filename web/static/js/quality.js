// AquaFlow Water Quality Hub — Live Sensor Calibration & WQI Gauge Controller
//
// Shared thresholds (same set on Control + Predictions — defect 9):
//   TDS: <=450 ppm OK, 450-500 caution, >500 high (envelope limit 450).
//   Turbidity: <5 NTU clear, >=5 cloudy.  Temp: <=45 C normal, >45 high.
// Canonical last-real reading (2026-10-08, id 11221) used ONLY as the
// labelled demo fallback: level 45.4%, TDS 519 ppm, turbidity 6.30 NTU,
// temp 23.3 C, pump OFF.
document.addEventListener('DOMContentLoaded', () => {
    initWaterQuality();
    window.addEventListener('aquaflow:data', event => {
        qualityGotFreshEvent = true;
        renderQualityData(event.detail);
    });
    window.addEventListener('aquaflow:offline', () => {
        qualityGotFreshEvent = true;
        // Last-known data is already on screen: keep it (app.js only
        // dispatches this when nothing was ever painted).
        if (!qualityPaintedFromCache) renderQualityFallback();
    });
    // Dec 3 fix 15: repaint on a theme toggle so the stale/demo badge
    // follows the new theme's amber (light #92400e, dark #fbbf24).
    window.addEventListener('themeChanged', () => {
        if (lastQualityData) renderQualityData(lastQualityData);
    });
});

// Instant paint (17 Nov, Issue 1): whether this load painted last-known
// telemetry from the shared cache, and whether the shared poller (app.js)
// has delivered a fresh event yet. See dashboard.js for the same pattern.
let qualityPaintedFromCache = false;
let qualityGotFreshEvent = false;
// Dec 3 fix 15: last render, so a theme toggle can repaint the stale
// badge in the new theme's amber instead of keeping the old one.
let lastQualityData = null;

/* Age formatting is shared — window.AquaFlowFormatAge (app.js), the same
   "30 days 11h ago" the portal pill and dashboard use. The local copy
   ("30 days ago") was deleted so the three can never disagree again. */
const formatAge = (typeof window.AquaFlowFormatAge === 'function')
    ? window.AquaFlowFormatAge
    : (s => `${Math.round(Number(s) || 0)}s`);

async function initWaterQuality() {
    // Instant paint (17 Nov, Issue 1): render the last-known reading
    // from the shared cache at once — the badge says "Stale Data — last
    // reading … ago" from the payload itself — instead of "—" for 20 s
    // while the cold backend wakes. The global poller (app.js) refreshes
    // in the background and dispatches 'aquaflow:data'; this page no
    // longer makes its own duplicate /current request on load.
    const cached = (typeof window.AquaFlow !== 'undefined' && window.AquaFlow.readLastKnown)
        ? window.AquaFlow.readLastKnown() : null;
    if (cached && cached.current && cached.current.sensors) {
        qualityPaintedFromCache = true;
        renderQualityData(cached.current);
    } else {
        // Instant paint: canonical last-known reading, labelled stale,
        // instead of dashes while the poller/backend wakes. The poller
        // replaces it with fresher real data when it answers.
        renderQualityFallback();
    }

    // No shared poller (app.js never ran): fetch directly, as before.
    if (typeof window.AquaFlow === 'undefined' || !window.AquaFlow.readLastKnown) {
        await fetchCurrentDirect();
        return;
    }

    // Safety net — only if the shared poller never delivered AND nothing
    // was painted from cache. A cold backend takes up to ~25 s to answer
    // the poller, so the net waits 30 s. With cached data on screen the
    // poller's own 30 s tick retries.
    setTimeout(() => {
        if (!qualityGotFreshEvent && !qualityPaintedFromCache) fetchCurrentDirect();
    }, 30000);
}

// The old init body, kept for the no-poller / safety-net path only, now
// with a 20 s timeout (the old fetch had none — a cold backend hung it
// indefinitely while the page showed the demo fallback).
async function fetchCurrentDirect() {
    try {
        const data = await fetchCurrentJson('/api/web/current', 20000);
        if (data) {
            renderQualityData(data);
        } else {
            renderQualityFallback();
        }
    } catch (e) {
        renderQualityFallback();
    }
}

async function fetchCurrentJson(url, ms) {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), ms || 20000);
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

function renderQualityData(data) {
    // Dec 3 fix 15: remember the render for the theme-toggle repaint.
    lastQualityData = data;
    // Stale/live state is shown once, by the shared portal pill
    // (#portalDataModeBadge in components/portal_nav.html), which
    // applies the >120 s stale rule. The old per-page
    // qualitySyncBadge/Dot/Text elements were removed from
    // quality.html on 2026-12-11; painting them here was dead code
    // (removed 2026-12-19).

    if (!data || !data.sensors) {
        renderQualityFallback();
        return;
    }
    const s = data.sensors;

    // TDS — shared thresholds (defect 9): <=450 OK, 450-500 caution, >500 high.
    const tds = (s.tds_ppm != null && Number.isFinite(Number(s.tds_ppm))) ? Math.round(s.tds_ppm) : null;
    setText('qTdsValue', tds === null ? '—' : tds);
    const sensorFaults = Array.isArray(data.sensor_faults) ? data.sensor_faults
        : (Array.isArray(s.sensor_faults) ? s.sensor_faults : []);
    const tdsFault = tds === 0 || sensorFaults.some(f => String(f).includes('tds'));
    const tempFault = sensorFaults.some(f => String(f).includes('temp'));
    const tdsBadge = document.getElementById('qTdsBadge');
    if (tdsBadge) {
        if (tdsFault) {
            tdsBadge.textContent = 'Sensor fault — 0 ppm is not a valid reading';
            tdsBadge.className = 'badge-alert'; tdsBadge.style.color = '#f87171';
        } else if (tds === null) {
            tdsBadge.textContent = '—';
            tdsBadge.className = 'badge-potable';
        } else if (tds <= 450) {
            tdsBadge.textContent = 'OK ≤ 450 ppm';
            tdsBadge.className = 'badge-potable';
        } else if (tds <= 500) {
            tdsBadge.textContent = 'Above envelope 450 ppm';
            tdsBadge.className = 'badge-digital';
            tdsBadge.style.color = '#fbbf24';
        } else {
            tdsBadge.textContent = 'Above envelope 450 · WHO > 500 ppm';
            tdsBadge.className = 'badge-alert';
            tdsBadge.style.color = '#f87171';
        }
    }

    // Turbidity — shared thresholds: <5 NTU clear, >=5 cloudy.
    const turb = (s.turbidity_ntu != null && Number.isFinite(Number(s.turbidity_ntu))) ? Number(s.turbidity_ntu) : null;
    setText('qTurbValue', turb === null ? '—' : turb.toFixed(2));
    const turbBadge = document.getElementById('qTurbBadge');
    if (turbBadge) {
        if (turb === null) {
            turbBadge.textContent = '—';
            turbBadge.className = 'badge-clear';
        } else if (turb < 5) {
            turbBadge.textContent = 'Clear < 5 NTU';
            turbBadge.className = 'badge-clear';
        } else {
            turbBadge.textContent = 'Cloudy ≥ 5 NTU';
            turbBadge.className = 'badge-alert';
            turbBadge.style.color = '#f87171';
        }
    }

    // Temp — A-05 (2026-10-27): no fallback temperature as a reading.
    const temp = (s.temperature_c != null && Number.isFinite(Number(s.temperature_c))) ? Number(s.temperature_c) : null;
    setText('qTempValue', temp === null ? '—' : temp.toFixed(1));
    const tempBadge = document.getElementById('qTempBadge');
    if (tempBadge) {
        if (tempFault) {
            tempBadge.textContent = 'Sensor fault';
            tempBadge.className = 'badge-alert'; tempBadge.style.color = '#f87171';
        } else if (temp === null) {
            tempBadge.textContent = '—';
            tempBadge.className = 'badge-digital';
        } else if (temp <= 45) {
            tempBadge.textContent = 'Normal ≤ 45°C';
            tempBadge.className = 'badge-potable';
        } else {
            tempBadge.textContent = 'High > 45°C';
            tempBadge.className = 'badge-alert';
            tempBadge.style.color = '#f87171';
        }
    }

    // WHO reference table (defect 6): same live values as the tiles above,
    // judged against the same thresholds — never a frozen 322 / 0.44 / 22.8.
    const whoTds = document.getElementById('whoTdsState');
    if (whoTds) {
        if (tdsFault) {
            whoTds.textContent = tds === null ? 'Sensor fault' : `${tds} ppm • Sensor fault`;
            whoTds.style.color = '#f87171';
        } else if (tds === null) {
            whoTds.textContent = '—';
            whoTds.style.color = '#94a3b8';
        } else if (tds <= 450) {
            whoTds.textContent = `${tds} ppm • OK`;
            whoTds.style.color = '#34d399';
        } else if (tds <= 500) {
            whoTds.textContent = `${tds} ppm • Caution (above 450 ppm envelope)`;
            whoTds.style.color = '#fbbf24';
        } else {
            whoTds.textContent = `${tds} ppm • High (above 450 ppm envelope)`;
            whoTds.style.color = '#f87171';
        }
    }
    const whoTurb = document.getElementById('whoTurbState');
    if (whoTurb) {
        if (turb === null) {
            whoTurb.textContent = '—';
            whoTurb.style.color = '#94a3b8';
        } else if (turb < 5) {
            whoTurb.textContent = `${turb.toFixed(2)} NTU • Clear`;
            whoTurb.style.color = '#34d399';
        } else {
            whoTurb.textContent = `${turb.toFixed(2)} NTU • Cloudy (above 5 NTU)`;
            whoTurb.style.color = '#f87171';
        }
    }
    const whoTemp = document.getElementById('whoTempState');
    if (whoTemp) {
        if (temp === null) {
            whoTemp.textContent = '—';
            whoTemp.style.color = '#94a3b8';
        } else if (temp <= 45) {
            whoTemp.textContent = `${temp.toFixed(1)}°C • Normal`;
            whoTemp.style.color = '#22d3ee';
        } else {
            whoTemp.textContent = `${temp.toFixed(1)}°C • High (above 45°C)`;
            whoTemp.style.color = '#f87171';
        }
    }
    // Water level (envelope 20–85%): the WHO table's 4th row names the real
    // level sensor (JSN-SR04T). Level is not a WHO potability parameter, so
    // the row says so instead of inventing a standard.
    const whoLevel = document.getElementById('whoLevelState');
    // 1 dp everywhere (45.4%, not 45%) so this table agrees with every other tile.
    const level = (s.water_level != null && Number.isFinite(Number(s.water_level))) ? Number(s.water_level) : null;
    if (whoLevel) {
        if (level === null) {
            whoLevel.textContent = '—';
            whoLevel.style.color = '#94a3b8';
        } else if (level < 20) {
            whoLevel.textContent = `${level.toFixed(1)}% • Low (dry-run risk)`;
            whoLevel.style.color = '#f87171';
        } else if (level > 85) {
            whoLevel.textContent = `${level.toFixed(1)}% • High (overflow risk)`;
            whoLevel.style.color = '#38bdf8';
        } else {
            whoLevel.textContent = `${level.toFixed(1)}% · Nominal`;
            whoLevel.style.color = '#34d399';
        }
    }

    // Sensor faults suppress the score: never 94 EXCELLENT next to
    // TDS 0 / fault alerts (17 Dec 2026 live-audit contradiction).
    if (tdsFault || tempFault || data.quality_status === 'sensor_fault'
            || s.quality_status === 'sensor_fault') {
        setText('wqiScoreNumber', '—');
        const classElF = document.getElementById('wqiClassification');
        if (classElF) { classElF.textContent = 'Sensor fault — score unavailable'; classElF.style.color = '#f87171'; }
        const circleF = document.getElementById('wqiGaugeCircle');
        if (circleF) { circleF.style.strokeDashoffset = 471.24; circleF.style.stroke = '#ef4444'; }
        const noteF = document.getElementById('wqiFaultNote');
        if (noteF) { noteF.hidden = false; noteF.textContent = 'Quality score unavailable: ' + (sensorFaults.length ? sensorFaults.join(', ') : 'sensor fault') + '. Turbidity is sensed by the SEN0189 sensor on GPIO 35, as demonstrated; the score is an estimate against WHO-based bands.'; }
        return;
    }
    // Calculate WQI (0-100). No TDS and no turbidity = no score:
    // never paint 100 EXCELLENT from missing sensors.
    if (tds === null && turb === null) {
        setText('wqiScoreNumber', '—');
        const classEl0 = document.getElementById('wqiClassification');
        if (classEl0) { classEl0.textContent = 'No data'; classEl0.style.color = '#94a3b8'; }
        const circle0 = document.getElementById('wqiGaugeCircle');
        if (circle0) { circle0.style.strokeDashoffset = 471.24; circle0.style.stroke = '#64748b'; }
        return;
    }
    let wqi = 100;
    if (tds !== null && tds > 300) wqi -= Math.min(35, ((tds - 300) / 500) * 35);
    if (turb !== null && turb > 0.5) wqi -= Math.min(30, (turb / 3.0) * 30);
    wqi = Math.max(10, Math.min(100, Math.round(wqi)));

    setText('wqiScoreNumber', wqi);
    const classEl = document.getElementById('wqiClassification');
    if (classEl) {
        classEl.textContent = wqi >= 85 ? 'EXCELLENT' : (wqi >= 65 ? 'GOOD' : 'FAIR');
        classEl.style.color = wqi >= 85 ? '#34d399' : (wqi >= 65 ? '#38bdf8' : '#fbbf24');
    }

    // Animate circular WQI gauge (circumference = 471.24)
    const circle = document.getElementById('wqiGaugeCircle');
    if (circle) {
        const offset = 471.24 - (wqi / 100) * 471.24;
        circle.style.strokeDashoffset = offset;
        circle.style.stroke = wqi >= 85 ? '#10b981' : (wqi >= 65 ? '#0ea5e9' : '#f59e0b');
    }

    // The "Smart Health Check" card was removed from quality.html (it read
    // "Offline" while the WQI gauge above it showed a live 55 FAIR from
    // the same values). The anomaly state now lives only on the Predictions
    // page (envelope flag + IF score, separately labelled).
}

function renderQualityFallback() {
    // No reading available: explicit no-data state, never pinned
    // canonical values that contradict newer real readings.
    // 2026-12-19 fix: this used the wrong ids ('qTurbidityValue' for
    // the template's 'qTurbValue', plus a non-existent 'qLevelValue'
    // and the removed 'qualitySyncText'), so turbidity kept its
    // hard-coded 6.30 NTU. It also left the badges, WHO table and WQI
    // gauge painted from the previous/canonical values. Clear every
    // element renderQualityData can paint.
    lastQualityData = null;
    ['qTdsValue', 'qTurbValue', 'qTempValue',
     'whoTdsState', 'whoTurbState', 'whoTempState', 'whoLevelState',
     'wqiScoreNumber'].forEach(id => setText(id, '—'));
    [['qTdsBadge', 'badge-potable'], ['qTurbBadge', 'badge-clear'],
     ['qTempBadge', 'badge-digital']].forEach(([id, cls]) => {
        const el = document.getElementById(id);
        if (el) { el.textContent = '—'; el.className = cls; el.style.color = ''; }
    });
    ['whoTdsState', 'whoTurbState', 'whoTempState', 'whoLevelState'].forEach(id => {
        const el = document.getElementById(id);
        if (el) el.style.color = '#94a3b8';
    });
    const classEl = document.getElementById('wqiClassification');
    if (classEl) { classEl.textContent = 'No data'; classEl.style.color = '#94a3b8'; }
    const circle = document.getElementById('wqiGaugeCircle');
    if (circle) { circle.style.strokeDashoffset = 471.24; circle.style.stroke = '#64748b'; }
}

function setText(id, val) {
    const el = document.getElementById(id);
    if (el) el.textContent = val;
}