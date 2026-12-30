// AquaFlow Control Page JavaScript - High-Fidelity Hardware & Relay Controller
// Instant paint (17 Nov, Issue 1): whether this load painted last-known
// telemetry from the shared cache, and whether the shared poller (app.js)
// has delivered a fresh event yet. See dashboard.js for the same pattern.
let controlPaintedFromCache = false;
let controlGotFreshEvent = false;

document.addEventListener('DOMContentLoaded', async () => {
    // Instant paint: the last-known sensor values render at once instead
    // of "—" for 20 s while the cold backend wakes — but the relay
    // buttons stay DISABLED until a fresh fetch proves the backend is
    // reachable (see updateControlUI({ fromCache: true })). A cached
    // pump state must never authorize a live START/STOP.
    const cached = (typeof window.AquaFlow !== 'undefined' && window.AquaFlow.readLastKnown)
        ? window.AquaFlow.readLastKnown() : null;
    if (cached && cached.current && cached.current.data_available && cached.current.sensors) {
        controlPaintedFromCache = true;
        updateControlUI(window.AquaFlow.normalizeCachedCurrent ? window.AquaFlow.normalizeCachedCurrent(cached) : cached.current, { fromCache: true });
    }

    // Start Pump Button (Energize Coil)
    document.getElementById('startPumpBtn')?.addEventListener('click', async () => {
        await confirmPumpCommand('ON', 'Manual Control');
    });

    // Stop Pump Button (De-Energize Coil)
    document.getElementById('primaryControlBtn')?.addEventListener('click', async () => {
        await confirmPumpCommand('OFF', 'Manual Control');
    });

    // Emergency Stop Button
    document.getElementById('emergencyStop')?.addEventListener('click', () => confirmPumpCommand('OFF', 'Emergency Stop', true));

    // Auto / Manual Control Mode Toggle
    document.getElementById('autoControlToggle')?.addEventListener('change', toggleAutoControl);

    // Refresh Commands Log Button
    document.getElementById('btnRefreshCommands')?.addEventListener('click', async () => {
        await loadCommandHistory();
    });

    // Live updates arrive via the global poller (app.js dispatches 'aquaflow:data').
    // No per-page timer: a single 30s cadence keeps us clear of backend rate limits.
    window.addEventListener('aquaflow:data', (e) => {
        controlGotFreshEvent = true;
        if (e.detail) updateControlUI(e.detail);
        loadCommandHistory(); // same 30s cadence: picks up relay ACKs
    });
    window.addEventListener('aquaflow:offline', () => {
        controlGotFreshEvent = true;
        // Last-known data is already on screen: keep it (app.js only
        // dispatches this when nothing was ever painted).
        if (!controlPaintedFromCache) setControlAvailability(false, { hasData: false });
        // The poll failed, so whatever is on screen is now at least as
        // old as the last good reading — say so on the banner (once).
        const banner = document.getElementById('ctrlLastReading');
        if (banner && !banner.classList.contains('is-stale') && !banner.dataset.connLost) {
            banner.dataset.connLost = '1';
            banner.textContent += ' Sensor connection lost — these readings are now stale.';
            banner.classList.add('is-stale');
        }
    });

    // No shared poller (app.js never ran): fetch directly, as before.
    // Otherwise the poller owns refresh; the safety net below fires only
    // if it never delivered AND nothing was painted from cache. A cold
    // backend takes up to ~25 s to answer the poller, so the net waits
    // 30 s; with cached data on screen the poller's own 30 s tick retries.
    if (typeof window.AquaFlow === 'undefined' || !window.AquaFlow.readLastKnown) {
        await loadCurrentStatus();
    } else {
        setTimeout(() => {
            if (!controlGotFreshEvent && !controlPaintedFromCache) loadCurrentStatus();
        }, 30000);
    }

    // Command log loads last: it must never delay the button bindings or
    // the live-update listeners above (a cold backend can hold it 20 s).
    await loadCommandHistory();
});

let isPumpOn = false;
let manualOverrideActive = false;
let manualTimerInterval = null;
let overrideEndTime = null;
// Issue 3 (17 Nov): belt-and-braces guard for executeRelayAction /
// emergencyStop — the buttons are disabled in the HTML and only enabled
// here when live telemetry resumes, but a programmatic call must also
// refuse while offline.
let controlsAvailable = false; // START availability (fresh telemetry)
let dispatchInFlight = false;
let lastReadingTsMs = null;
let lastLevelPct = null;
// Matches api_current: a reading older than this is stale, ESP32 offline.
const STALE_AFTER_SECONDS = 120;

async function loadCurrentStatus() {
    // Safety-net / no-poller path only. 20 s timeout: the old fetch had
    // none, so a cold backend hung this call indefinitely.
    try {
        const controller = new AbortController();
        const timer = setTimeout(() => controller.abort(), 20000);
        let data;
        try {
            const response = await fetch('/api/web/current', { signal: controller.signal });
            data = await response.json();
        } finally {
            clearTimeout(timer);
        }
        updateControlUI(data);
    } catch (error) {
        console.warn("Could not get pump status:", error);
        setControlAvailability(false);
    }
}

// Issue 3 (17 Nov): age + date formatting for the last-reading banner.
// The age is computed live from the reading timestamp (or from the
// backend's last_reading_age_seconds) — never a hardcoded "39 days".
function formatPktDate(iso) {
    const d = new Date(iso);
    if (isNaN(d.getTime())) return null;
    const date = d.toLocaleDateString('en-GB', { timeZone: 'Asia/Karachi', day: '2-digit', month: 'short', year: 'numeric' });
    const time = d.toLocaleTimeString('en-US', { timeZone: 'Asia/Karachi', hour: '2-digit', minute: '2-digit' });
    return `${date}, ${time} PKT`;
}

function formatAge(ageSeconds, tsMs) {
    let secs = (typeof ageSeconds === 'number' && Number.isFinite(ageSeconds) && ageSeconds >= 0)
        ? Math.floor(ageSeconds) : null;
    if (secs === null && typeof tsMs === 'number' && Number.isFinite(tsMs)) {
        secs = Math.max(0, Math.floor((Date.now() - tsMs) / 1000));
    }
    if (secs === null) return null;
    if (secs < 60) return 'just now';
    if (secs < 3600) { const m = Math.floor(secs / 60); return `${m} minute${m === 1 ? '' : 's'} ago`; }
    if (secs < 86400) { const h = Math.floor(secs / 3600); return `${h} hour${h === 1 ? '' : 's'} ago`; }
    const d = Math.floor(secs / 86400);
    return `${d} day${d === 1 ? '' : 's'} ago`;
}

// Always-visible last-reading line: date + live-computed age. Stale
// readings are labelled stale here; no reading at all says so honestly.
function updateLastReading(timestampIso, ageSeconds) {
    const el = document.getElementById('ctrlLastReading');
    if (!el) return { dateStr: null, ageText: null };
    const parsed = timestampIso ? new Date(timestampIso) : null;
    const valid = parsed && !isNaN(parsed.getTime());
    if (!valid) {
        el.textContent = 'Last reading: none received — sensor offline.';
        el.classList.add('is-stale');
        return { dateStr: null, ageText: null };
    }
    const tsMs = Math.min(parsed.getTime(), Date.now());
    const dateStr = formatPktDate(new Date(tsMs).toISOString());
    const ageText = formatAge(ageSeconds, tsMs);
    const stale = (typeof ageSeconds === 'number' && ageSeconds >= STALE_AFTER_SECONDS)
        || (ageText !== null && ageText !== 'just now' && (Date.now() - tsMs) / 1000 >= STALE_AFTER_SECONDS);
    el.textContent = stale
        ? `Last reading ${dateStr} — ${ageText}. These readings are stale; the sensor is offline.`
        : `Last reading ${dateStr} — ${ageText}.`;
    el.classList.toggle('is-stale', stale);
    return { dateStr, ageText };
}

function updateControlUI(data, opts = {}) {
    if (!data.data_available || !data.sensors) {
        // No reading at all: unknown, not stale values.
        setControlAvailability(false, { hasData: false });
        clearTelemetry();
        updateLastReading(null, null);
        return;
    }

    if (opts.fromCache) {
        // Last-known values only: paint the sensor cards and the
        // last-known pump state, but leave the relay buttons DISABLED
        // until a fresh fetch proves the backend is reachable — a cached
        // reading must never authorize a live START/STOP, and the
        // subtitle says plainly that this is last-known data.
        const pumpRaw = data.sensors.pump_state ?? data.sensors.pump_on ?? data.sensors.pump;
        isPumpOn = (pumpRaw === null || pumpRaw === undefined) ? null : Boolean(pumpRaw);
        updateStatusDisplay(isPumpOn);
        const cachedReading = updateLastReading(data.timestamp, data.last_reading_age_seconds);
        updateSensorCards(data.sensors, { stale: true, dateStr: cachedReading.dateStr, ageText: cachedReading.ageText });
        const startB = document.getElementById('startPumpBtn');
        if (startB) startB.disabled = true;
        ['primaryControlBtn', 'emergencyStop'].forEach(id => {
            const button = document.getElementById(id);
            if (button) button.disabled = false; // OFF is never rejected
        });
        const subtitle = document.getElementById('statusSubtitle');
        if (subtitle) subtitle.textContent = 'Last known reading — refreshing…';
        const offlineNote = document.getElementById('ctrlOfflineNote');
        if (offlineNote) offlineNote.style.display = 'block';
        return;
    }


    // Issue 3 root cause: api_current returns data_available:true for a
    // stale reading (system_status 'stale', esp32_online false), so the
    // old code enabled the buttons and showed a 39-day-old reading as
    // live. Staleness is decided here, from the reading age — the
    // backend's esp32_online flag when no age is supplied.
    const ageSec = (typeof data.last_reading_age_seconds === 'number' && Number.isFinite(data.last_reading_age_seconds))
        ? data.last_reading_age_seconds : null;
    const espOnline = data.connections ? data.connections.esp32_online : undefined;
    const isLive = (ageSec !== null ? ageSec < STALE_AFTER_SECONDS : espOnline === true) && data.backend_reachable !== false && data.data_source !== 'stale' && data.data_source !== 'offline';
    lastReadingTsMs = data.timestamp ? new Date(data.timestamp).getTime() : null;
    lastLevelPct = Number(data.sensors.water_level);
    const reading = updateLastReading(data.timestamp, ageSec);
    const pumpRaw = data.sensors.pump_state ?? data.sensors.pump_on ?? data.sensors.pump;
    isPumpOn = (pumpRaw === null || pumpRaw === undefined) ? null : Boolean(pumpRaw);
    if (!isLive) {
        // Stale reading: values + last-known pump state stay visible,
        // labelled stale; buttons disabled. WAITING is only for no
        // data at all — with a reading, show its pump state (same
        // latest-reading source as the dashboard) as last known.
        setControlAvailability(false, { hasData: true });
        updateStatusDisplay(isPumpOn);
        const subtitle = document.getElementById('statusSubtitle');
        if (subtitle) subtitle.textContent = isPumpOn == null
            ? 'Pump state unknown — sensor offline'
            : `Last known pump state: ${isPumpOn ? 'ON' : 'OFF'} — sensor offline, controls disabled`;
        updateSensorCards(data.sensors, { stale: true, dateStr: reading.dateStr, ageText: reading.ageText });
        return;
    }
    setControlAvailability(true);
    updateStatusDisplay(isPumpOn);
    updateSensorCards(data.sensors, { stale: false });
}

function setControlAvailability(available, opts = {}) {
    controlsAvailable = available;
    // Issue 3: the AUTO/MANUAL toggle is part of manual control, so it
    // is disabled offline too — flipping to MANUAL must never imply a
    // manual START is possible while the sensor is offline.
    const startEl = document.getElementById('startPumpBtn');
    if (startEl) startEl.disabled = !available || dispatchInFlight
        || (Number.isFinite(lastLevelPct) && lastLevelPct >= 85) || isPumpOn === true;
    if (startEl) startEl.title = !available ? 'START needs a fresh reading (under 120 s)'
        : (Number.isFinite(lastLevelPct) && lastLevelPct >= 85) ? 'Tank at/above 85% — ON is rejected'
        : isPumpOn === true ? 'Pump already ON' : '';
    // OFF / Emergency are ALWAYS attemptable: backend never rejects OFF.
    ['primaryControlBtn', 'emergencyStop'].forEach(id => {
        const el = document.getElementById(id);
        if (el) el.disabled = dispatchInFlight;
    });
    const tog = document.getElementById('autoControlToggle');
    if (tog) tog.disabled = false;
    // The single manual-control rule, stated once: the offline note
    // while offline, the live note when live — never both, never a
    // second contradictory sentence elsewhere on the page.
    const offlineNote = document.getElementById('ctrlOfflineNote');
    if (offlineNote) offlineNote.style.display = available ? 'none' : 'block';
    const liveNote = document.getElementById('ctrlLiveNote');
    if (liveNote) liveNote.style.display = available ? 'block' : 'none';
    if (!available && opts.hasData === false) {
        const title = document.getElementById('statusTitle');
        const subtitle = document.getElementById('statusSubtitle');
        if (title) title.textContent = 'WAITING';
        if (subtitle) subtitle.textContent = 'Waiting for sensor data…';
        const timerEl = document.getElementById('manualTimer');
        if (timerEl) timerEl.style.display = 'none';
    }
}

// No reading at all (Defect 6): offline means unknown — never leave
// stale numbers or stale safety verdicts on screen. Called ONLY on the
// no-data path; the stale-reading path instead shows the last values
// explicitly labelled stale (see updateControlUI / updateSensorCards).
function clearTelemetry() {
    ['controlLevel', 'controlTds', 'controlTurbidity', 'controlTemp'].forEach(id => setText(id, '—'));
    ['ctrlLevelState', 'ctrlTdsState', 'ctrlTurbState', 'ctrlTempState'].forEach(id => setText(id, '• —'));
    setText('ctrlSafetyCheck', '—');
    setText('ctrlSafetyNext', 'Safety cannot be verified — no reading received. It clears when a fresh reading has TDS ≤ 450 ppm and turbidity < 5 NTU.');
    const safetyBadge = document.getElementById('ctrlSafetyBadge');
    if (safetyBadge) {
        safetyBadge.textContent = 'Safety: —';
        safetyBadge.style.color = 'var(--neutral, #94a3b8)';
    }
}

function updateStatusDisplay(pumpOn) {
    const orb = document.getElementById('relayStatusOrb');
    const title = document.getElementById('statusTitle');
    const subtitle = document.getElementById('statusSubtitle');

    if (orb) {
        if (pumpOn) {
            orb.classList.add('is-on');
        } else {
            orb.classList.remove('is-on');
        }
    }

    // Issue 3: a null pump state (no / stale reading) is UNKNOWN, never
    // "OFF (resting)" — the old fallback asserted the pump was resting
    // from a weeks-old reading while the last command was START.
    if (pumpOn === null || pumpOn === undefined) {
        if (title) {
            title.textContent = 'UNKNOWN';
            title.style.color = 'var(--neutral, #94a3b8)';
        }
        if (subtitle) subtitle.textContent = 'Pump state unknown — sensor offline';
        return;
    }

    if (title) {
        title.textContent = pumpOn ? 'ON (RUNNING)' : 'OFF';
        title.style.color = pumpOn ? '#34d399' : 'var(--text-primary, #fff)';
    }

    if (subtitle) {
        subtitle.textContent = pumpOn
            ? 'Pump: ON (running)'
            : 'Pump: OFF (resting)';
    }

    // "Last:" is set ONLY by loadCommandHistory, from the most recent real
    // command record. This function used to stamp "Last: START/STOP @ <now>"
    // on every poll — a fabricated event the operator never issued.
}

// Shared thresholds (same set on Quality + Predictions — defect 9):
//   TDS: <=450 OK, >450 high (envelope limit 450); 0 ppm is a sensor fault.
//   Turbidity: <5 NTU clear, >=5 cloudy.  Temp: <=45 C normal, >45 high.
function updateSensorCards(sensors, opts = {}) {
    const stale = !!opts.stale;
    const ageText = opts.ageText || null;
    const dateStr = opts.dateStr || null;
    const lvlRaw = sensors.water_level ?? sensors.level_pct;
    const lvl = (lvlRaw === null || lvlRaw === undefined || !Number.isFinite(Number(lvlRaw))) ? null : Number(lvlRaw);
    const tdsRaw = sensors.tds_ppm ?? sensors.tds_raw;
    const tds = (tdsRaw === null || tdsRaw === undefined || !Number.isFinite(Number(tdsRaw))) ? null : Math.round(Number(tdsRaw));
    const turbRaw = sensors.turbidity_ntu ?? sensors.turbidity_v;
    const turb = (turbRaw === null || turbRaw === undefined || !Number.isFinite(Number(turbRaw))) ? null : Number(turbRaw);
    const tempRaw = sensors.temperature_c;
    const temp = (tempRaw === null || tempRaw === undefined || !Number.isFinite(Number(tempRaw))) ? null : Number(tempRaw);

    setText('controlLevel', lvl === null ? '—' : lvl.toFixed(1));
    setText('controlTds', tds === null ? '—' : tds);
    setText('controlTurbidity', turb === null ? '—' : turb.toFixed(1));
    setText('controlTemp', temp === null ? '—' : temp.toFixed(1));

    const staleLabel = ageText ? `• Stale — ${ageText}` : '• Stale reading';
    const lvlState = document.getElementById('ctrlLevelState');
    if (lvlState) {
        if (stale) {
            lvlState.textContent = staleLabel;
            lvlState.style.color = '#fbbf24';
        } else if (lvl === null) {
            lvlState.textContent = '• Level unknown';
            lvlState.style.color = 'var(--neutral, #94a3b8)';
        } else if (lvl < 20) {
            lvlState.textContent = '• Dry-Run Caution (<20%)';
            lvlState.style.color = '#f87171';
        } else if (lvl !== null && lvl >= 85) {
            lvlState.textContent = '• Tank Full (≥85%) — pump ON rejected';
            lvlState.style.color = '#38bdf8';
        } else {
            lvlState.textContent = '· Nominal Capacity';
            lvlState.style.color = '#34d399';
        }
    }

    // Defect 9: every safety label is bound to the LIVE value — a 519 ppm
    // TDS can never again read "Safe", and a 6.30 NTU turbidity can never
    // again read "Clear".
    const tdsState = document.getElementById('ctrlTdsState');
    if (tdsState) {
        if (tds === 0) {
            tdsState.textContent = stale
                ? `${staleLabel} (sensor fault)`
                : '• Sensor fault (0 ppm is not a valid reading)';
            tdsState.style.color = '#f87171';
        } else if (stale) {
            tdsState.textContent = staleLabel;
            tdsState.style.color = '#fbbf24';
        } else if (tds === null) {
            tdsState.textContent = '• —';
            tdsState.style.color = 'var(--neutral, #94a3b8)';
        } else if (tds <= 450) {
            tdsState.textContent = '• OK (≤ 450 ppm)';
            tdsState.style.color = '#34d399';
        } else {
            tdsState.textContent = '• High (> 450 ppm)';
            tdsState.style.color = '#f87171';
        }
    }
    const turbState = document.getElementById('ctrlTurbState');
    if (turbState) {
        if (stale) {
            turbState.textContent = staleLabel;
            turbState.style.color = '#fbbf24';
        } else if (turb === null) {
            turbState.textContent = '• —';
            turbState.style.color = 'var(--neutral, #94a3b8)';
        } else if (turb < 5) {
            turbState.textContent = '• Clear (< 5 NTU)';
            turbState.style.color = '#34d399';
        } else {
            turbState.textContent = '• Cloudy (≥ 5 NTU)';
            turbState.style.color = '#f87171';
        }
    }
    const tempState = document.getElementById('ctrlTempState');
    if (tempState) {
        if (stale) {
            tempState.textContent = staleLabel;
            tempState.style.color = '#fbbf24';
        } else if (temp === null) {
            tempState.textContent = '• —';
            tempState.style.color = 'var(--neutral, #94a3b8)';
        } else if (temp <= 45) {
            tempState.textContent = '• Normal (≤ 45°C)';
            tempState.style.color = '#34d399';
        } else {
            tempState.textContent = '• High (> 45°C)';
            tempState.style.color = '#f87171';
        }
    }

    // Water Safety Check + Safety badge reflect the ACTUAL values (defect 9):
    // with TDS 519 ppm the check must say so, not "On (TDS < 450...)".
    const breaches = [];
    if (tds === 0) breaches.push('TDS 0 ppm (sensor fault)');
    else if (tds !== null && tds > 450) breaches.push(`TDS ${tds} ppm > 450 ppm`);
    if (turb !== null && turb >= 5) breaches.push(`Turbidity ${turb.toFixed(1)} NTU ≥ 5 NTU`);
    if (temp !== null && temp > 45) breaches.push(`Temp ${temp.toFixed(1)}°C > 45°C`);
    const safetyCheck = document.getElementById('ctrlSafetyCheck');
    const safetyBadge = document.getElementById('ctrlSafetyBadge');
    const safetyNext = document.getElementById('ctrlSafetyNext');
    // Issue 3: the safety panel always says WHAT is wrong AND what would
    // clear it — never a bare "CHECK REQUIRED" with no next step.
    // Envelope thresholds (TDS OK ≤450 / high >450, 0 ppm sensor fault;
    // turbidity <5 clear, ≥5 cloudy; temp ≤45 normal).
    const clearParts = ['TDS ≤ 450 ppm', 'turbidity < 5 NTU'];
    if (temp !== null && temp > 45) clearParts.push('temp ≤ 45 °C');
    const clearText = `To clear: a fresh reading with ${clearParts.join(', ')}.`;
    if (stale) {
        const when = dateStr ? ` (${dateStr})` : '';
        if (safetyCheck) {
            safetyCheck.textContent = breaches.length > 0
                ? `Stale — last check: ${breaches.join(' • ')}${when}`
                : `Stale — last check within limits${when}`;
            safetyCheck.style.color = '#fbbf24';
        }
        if (safetyBadge) {
            safetyBadge.textContent = breaches.length > 0
                ? 'Safety: CHECK REQUIRED (stale reading)'
                : 'Safety: OK (stale reading)';
            safetyBadge.style.color = '#fbbf24';
        }
        if (safetyNext) {
            safetyNext.textContent = breaches.length > 0
                ? `These readings are ${ageText || 'old'} and cannot be trusted — the sensor must reconnect. ${clearText}`
                : `This reading is ${ageText || 'old'}. To stay clear the sensor must reconnect; ${clearText.charAt(0).toLowerCase() + clearText.slice(1)}`;
        }
    } else if (breaches.length === 0 && tds !== null && turb !== null && temp !== null) {
        if (safetyCheck) {
            safetyCheck.textContent = 'On (TDS ≤ 450, Turbidity < 5, Temp ≤ 45°C)';
            safetyCheck.style.color = '#34d399';
        }
        if (safetyBadge) {
            safetyBadge.textContent = 'Safety limits: OK';
            safetyBadge.style.color = '#34d399';
        }
        if (safetyNext) safetyNext.textContent = 'Within limits — TDS ≤ 450 ppm, turbidity < 5 NTU, temp ≤ 45 °C.';
    } else if (breaches.length > 0) {
        if (safetyCheck) {
            safetyCheck.textContent = `Check required: ${breaches.join(' • ')}`;
            safetyCheck.style.color = '#f87171';
        }
        if (safetyBadge) {
            // "Safety: CHECK" said nothing about what failed — the badge now
            // names the state plainly; the reason sits in ctrlSafetyCheck
            // and the next step in ctrlSafetyNext.
            safetyBadge.textContent = 'Safety: CHECK REQUIRED';
            safetyBadge.style.color = '#fbbf24';
        }
        if (safetyNext) safetyNext.textContent = clearText;
    } else {
        if (safetyCheck) {
            safetyCheck.textContent = '—';
            safetyCheck.style.color = 'var(--neutral, #94a3b8)';
        }
        if (safetyBadge) {
            safetyBadge.textContent = 'Safety: —';
            safetyBadge.style.color = 'var(--neutral, #94a3b8)';
        }
        if (safetyNext) safetyNext.textContent = 'Safety cannot be verified — some readings are missing. It clears when a fresh reading has TDS ≤ 450 ppm and turbidity < 5 NTU.';
    }
}

// In-page notice (replaces native alert/confirm popups, which break
// the demo flow and are auto-dismissed by browser automation).
let emergencyStopArmed = false;
function showCtrlNotice(text, isError) {
    const note = document.getElementById('ctrlActionNotice');
    if (!note) return;
    note.textContent = text;
    note.className = 'ctrl-action-notice ' + (isError ? 'is-error' : 'is-ok');
    clearTimeout(showCtrlNotice._t);
    showCtrlNotice._t = setTimeout(() => { note.className = 'ctrl-action-notice'; }, 8000);
}

function setText(id, value) {
    const el = document.getElementById(id);
    if (el) el.textContent = value;
}

// Pump confirmation (17 Dec): START/STOP/Emergency all confirm first.
// Cancel is the default focus; Esc/backdrop cancel; the existing
// command is sent only after Confirm. No command on cancel.
let pumpConfirmPending = null;
function confirmPumpCommand(command, source, emergency) {
    if (command === 'ON' && !controlsAvailable) { showCtrlNotice('START blocked: reading is stale or offline. STOP remains available.', true); return Promise.resolve(false); }
    if (dispatchInFlight) return Promise.resolve(false);
    const dlg = document.getElementById('pumpConfirmDialog');
    if (!dlg || typeof dlg.showModal !== 'function') return Promise.resolve(false);
    const levelEl = document.getElementById('controlLevel');
    const level = levelEl ? levelEl.textContent.trim() : '—';
    const title = document.getElementById('pumpConfirmTitle');
    const text = document.getElementById('pumpConfirmText');
    const facts = document.getElementById('pumpConfirmFacts');
    const go = document.getElementById('pumpConfirmGo');
    const cancel = document.getElementById('pumpConfirmCancel');
    if (emergency) {
        title.textContent = 'Confirm emergency stop?';
        text.textContent = 'This sends an OFF command to the pump right now. Dispatch does not confirm the relay moved.';
        go.textContent = 'Yes, emergency stop';
    } else if (command === 'ON') {
        title.textContent = 'Start the pump?';
        text.textContent = 'This sends an ON command to the pump. Make sure someone is at the hardware and the tank has been checked. Dispatch does not confirm the relay moved.';
        go.textContent = 'Yes, start pump';
    } else {
        title.textContent = 'Stop the pump?';
        text.textContent = 'This sends an OFF command to the pump. Dispatch does not confirm the relay moved.';
        go.textContent = 'Yes, stop pump';
    }
    facts.textContent = `Current level: ${level}% · Pump: ${isPumpOn == null ? 'unknown' : isPumpOn ? 'ON' : 'OFF'} · Auto-refill starts below 20% and stops at 85% · Manual ON is rejected at 85% or above, or on stale readings. OFF is never rejected.`;
    go.classList.toggle('is-stop', command === 'OFF');
    return new Promise(resolve => {
        pumpConfirmPending = { command, source, emergency: !!emergency, resolve };
        const done = confirmed => {
            go.removeEventListener('click', onGo);
            cancel.removeEventListener('click', onCancel);
            dlg.removeEventListener('close', onClose);
            dlg.removeEventListener('click', onBackdrop);
            const pending = pumpConfirmPending; pumpConfirmPending = null;
            if (dlg.open) dlg.close();
            if (confirmed && pending) {
                (pending.emergency ? emergencyStop(true) : executeRelayAction(pending.command, pending.source))
                    .then(() => resolve(true), () => resolve(false));
            } else resolve(false);
        };
        const onGo = () => done(true);
        const onCancel = () => done(false);
        const onClose = () => { if (pumpConfirmPending) done(false); };
        const onBackdrop = e => { if (e.target === dlg) done(false); };
        go.addEventListener('click', onGo);
        cancel.addEventListener('click', onCancel);
        dlg.addEventListener('close', onClose);
        dlg.addEventListener('click', onBackdrop);
        dlg.showModal();
        cancel.focus();
    });
}

async function executeRelayAction(command, source) {
    // Issue 3: never dispatch while offline, even if called programmatically.
    if (command === 'ON' && !controlsAvailable) {
        showCtrlNotice('START blocked: reading is stale or offline.', true);
        return;
    }
    if (dispatchInFlight) return;
    dispatchInFlight = true; setControlAvailability(controlsAvailable);
    const btnText = document.getElementById('btnText');
    const startBtn = document.getElementById('startPumpBtn');
    const stopBtn = document.getElementById('primaryControlBtn');

    if (startBtn) startBtn.style.opacity = '0.7';
    if (stopBtn) stopBtn.style.opacity = '0.7';

    try {
        const ctl = new AbortController();
        const tmo = setTimeout(() => ctl.abort(), 35000);
        let response;
        try {
            response = await fetch('/api/web/command', {
                method: 'POST', signal: ctl.signal,
                headers: { 'Content-Type': 'application/json', ...(window.csrfHeaders ? window.csrfHeaders() : {}) },
                body: JSON.stringify({ command: command, source: source })
            });
        } finally { clearTimeout(tmo); }

        const data = await response.json();

        if (data.success) {
            // Dispatch is not relay confirmation: keep showing the
            // latest reading's pump state until telemetry/ACK proves
            // the relay moved. History shows dispatched vs confirmed.
            showCtrlNotice(`Pump ${command} dispatched — waiting for relay confirmation.`, false);
            if (command === 'ON') startManualOverride();
            await loadCommandHistory();
        } else {
            showCtrlNotice('Pump command rejected: ' + (data.message || 'safety check failed') + '.', true);
        }

    } catch (error) {
        console.error('Pump error:', error);
        showCtrlNotice("Outcome unknown — the backend did not confirm the result. Check command history before retrying.", true); loadCommandHistory();
    } finally {
        dispatchInFlight = false; setControlAvailability(controlsAvailable);
        if (startBtn) startBtn.style.opacity = '1';
        if (stopBtn) stopBtn.style.opacity = '1';
    }
}

async function emergencyStop(confirmed) {
    // Issue 3: emergency stop is disabled offline too — no command is
    // queued while the ESP32 is offline.
    if (dispatchInFlight) return;
    if (!confirmed && !emergencyStopArmed) {
        emergencyStopArmed = true;
        const btn = document.getElementById('emergencyStop');
        if (btn) btn.innerHTML = '&#9888; TAP AGAIN TO CONFIRM STOP';
        showCtrlNotice('Emergency stop turns the pump off right now. Tap EMERGENCY STOP again to confirm.', true);
        setTimeout(() => {
            emergencyStopArmed = false;
            const b = document.getElementById('emergencyStop');
            if (b) b.innerHTML = '&#9888; EMERGENCY STOP';
        }, 5000);
        return;
    }
    emergencyStopArmed = false;
    dispatchInFlight = true; setControlAvailability(controlsAvailable);
    const _eb = document.getElementById('emergencyStop');
    if (_eb) _eb.innerHTML = '&#9888; EMERGENCY STOP';

    try {
        const response = await fetch('/api/web/command', {
            method: 'POST',
            headers: { 'Content-Type': 'application/json', ...(window.csrfHeaders ? window.csrfHeaders() : {}) },
            body: JSON.stringify({ command: 'OFF', source: 'Emergency Stop', emergency: true })
        });

        const data = await response.json().catch(() => ({}));
        if (!response.ok || data.success !== true) throw new Error(data.message || ('Emergency stop returned HTTP ' + response.status));
        const timerEl = document.getElementById('manualTimer');
        if (timerEl) timerEl.style.display = 'none';
        await loadCommandHistory();
        showCtrlNotice('Emergency stop dispatched — waiting for relay confirmation.', false);

    } catch (error) {
        console.error('Stop failed:', error);
        showCtrlNotice("Emergency stop outcome unknown — check command history, and stop the pump by hand if needed.", true); loadCommandHistory();
    } finally { dispatchInFlight = false; setControlAvailability(controlsAvailable); }
}

function toggleAutoControl(e) {
    const isAuto = e.target.checked;
    const modeLabel = document.getElementById('modeLabelText');
    if (modeLabel) {
        // Single mode truth: backend interlock is always AUTO; this
        // toggle is only a local reminder and changes nothing server-side.
        modeLabel.textContent = isAuto ? 'Backend AUTO interlock (local reminder on)' : 'Backend AUTO interlock (local manual reminder)';
        modeLabel.style.color = isAuto ? '#38bdf8' : '#fbbf24';
    }
    if (!isAuto) {
        startManualOverride();
    } else {
        const timerEl = document.getElementById('manualTimer');
        if (timerEl) timerEl.style.display = 'none';
    }
}

function startManualOverride() {
    manualOverrideActive = true;
    overrideEndTime = new Date(Date.now() + 30 * 60 * 1000); // 30 minutes

    const timerEl = document.getElementById('manualTimer');
    const timerValue = document.getElementById('timerValue');

    if (timerEl) timerEl.style.display = 'block';

    if (manualTimerInterval) clearInterval(manualTimerInterval);
    const updateTimer = manualTimerInterval = setInterval(() => {
        const remaining = overrideEndTime - new Date();
        if (remaining <= 0) {
            manualOverrideActive = false;
            clearInterval(updateTimer); manualTimerInterval = null;
            if (timerEl) timerEl.style.display = 'none';
            const tog = document.getElementById('autoControlToggle');
            if (tog) { tog.checked = true; toggleAutoControl({ target: tog }); }
            return;
        }

        const minutes = Math.floor(remaining / 60000);
        const seconds = Math.floor((remaining % 60000) / 1000);

        if (timerValue) {
            timerValue.textContent = `${minutes.toString().padStart(2, '0')}:${seconds.toString().padStart(2, '0')}`;
        }
    }, 1000);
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

// Issue 13 (Dec 3): one whitelist for command status, shared by the log
// rows and the "Last:" line. A backend "accepted" (201) means the command
// reached the queue; the relay is NOT confirmed. Any other backend status
// (e.g. "sent", "completed", "executed") is unknown and says so. Never
// "SUCCESS", never "0ms" — see api_commands() in app.py.
function commandStatus(cmd) {
    const s = String((cmd && cmd.status) || cmd || 'unknown').toLowerCase();
    if (s === 'acked' || (cmd && cmd.ack_status === 'relay_confirmed')) {
        const ackD = cmd && cmd.acked_at ? new Date(cmd.acked_at) : null;
        const at = ackD && !isNaN(ackD.getTime()) ? formatCommandTime(ackD > new Date() ? new Date() : ackD) : '';
        return { text: `Relay confirmed ✓${at ? ' ' + at : ''}`, dot: '#34d399' };
    }
    if (s === 'accepted') return { text: 'Dispatched — relay not confirmed', dot: '#fbbf24' };
    if (s === 'expired') return { text: 'Expired — relay not confirmed', dot: '#94a3b8' };
    if (['failed', 'error', 'rejected'].includes(s)) return { text: 'Failed to dispatch', dot: '#f87171' };
    return { text: 'Status unknown — relay not confirmed', dot: '#94a3b8' };
}

// Issue 13 (Dec 3): command timestamps are minute-resolution, so several
// commands share one timestamp — format with the short date, or a time
// alone is ambiguous across days ("11:35:32 PM" could be any day).
function formatCommandTime(d) {
    if (isNaN(d.getTime())) return '—';
    const date = d.toLocaleDateString('en-GB', { timeZone: 'Asia/Karachi', day: '2-digit', month: 'short', year: 'numeric' });
    const time = d.toLocaleTimeString('en-US', { timeZone: 'Asia/Karachi', hour: '2-digit', minute: '2-digit', second: '2-digit' });
    return `${date}, ${time} PKT`;
}

let historySeq = 0;
async function loadCommandHistory() {
    const mySeq = ++historySeq;
    try {
        const ctl = new AbortController(); const tmo = setTimeout(() => ctl.abort(), 20000);
        let response; try { response = await fetch('/api/web/commands', { signal: ctl.signal }); } finally { clearTimeout(tmo); }
        const data = await response.json();
        if (mySeq !== historySeq) return; // newer fetch wins

        const tbody = document.getElementById('commandTableBody');
        if (!tbody) return;

        // Issue 3: an empty array is a real answer (log available, zero
        // rows) — it must not collapse to null, or a genuinely empty log
        // renders as "unavailable" while Last says "No command recorded".
        const commands = (data && Array.isArray(data.commands)) ? data.commands : null;

        // Backend rows only: app.py api_commands() serves the
        // pump_commands table — the old hard-coded seed rows were
        // removed 2026-11-16. This source filter is kept as
        // defence-in-depth: those three automatic sources never
        // happened as labelled rows and must never render as real
        // START/STOP events.
        const SEED_ONLY_SOURCES = ['Auto Cutoff (>85%)', 'Auto Refill (<20%)', 'Safety Interlock (TDS > 500)', 'Safety Interlock (TDS > 450)'];
        const realCommands = commands ? commands.filter(cmd => !SEED_ONLY_SOURCES.includes(String(cmd.source || ''))) : null;

        if (!realCommands || realCommands.length === 0) {
            // Honest empty state: never fabricate "ESP32 ACK" rows. An operator
            // must never believe a pump command was acknowledged when it wasn't.
            tbody.innerHTML = `
                <tr>
                    <td colspan="4" style="text-align: center; padding: 24px; color: var(--text-secondary, var(--neutral, #94a3b8));">
                        ${commands !== null
                            ? 'No commands recorded — the log shows only real commands from the pump_commands table.'
                            : 'Command log unavailable — no dispatch records received from the backend.'}
                    </td>
                </tr>`;
            const lastCmdEl0 = document.getElementById('ctrlLastCmd');
            if (lastCmdEl0) lastCmdEl0.textContent = commands !== null ? 'Last: No command recorded' : 'Last: command log unavailable';
            return;
        }

        // Issue 13 (Dec 3): #CMD-30002 rendered out of sequence. Backend
        // timestamps are minute-resolution, so commands inside one minute
        // tie on timestamp and a timestamp-only sort leaves them in
        // arbitrary arrival order. Sort client-side by (timestamp desc,
        // id desc) so the log is always in sequence whatever order the
        // API returns; "Last:" below reads the first row after this sort.
        const sortedCommands = [...realCommands].sort((a, b) => {
            const ta = new Date(a.timestamp).getTime();
            const tb = new Date(b.timestamp).getTime();
            const timeDiff = (isNaN(tb) ? 0 : tb) - (isNaN(ta) ? 0 : ta);
            if (timeDiff !== 0) return timeDiff;
            return (parseInt(b.id, 10) || 0) - (parseInt(a.id, 10) || 0);
        });

        tbody.innerHTML = sortedCommands.map(cmd => {
            // Defect 21: never show a future timestamp — clamp to now.
            const parsedTime = new Date(cmd.timestamp);
            const timeDate = (!isNaN(parsedTime.getTime()) && parsedTime > new Date()) ? new Date() : parsedTime;
            const timeStr = formatCommandTime(timeDate);
            const isStart = cmd.command === 'START' || cmd.command === 'ON';
            const actionBadge = isStart
                ? `<span class="badge-cmd-start">START PUMP</span>`
                : `<span class="badge-cmd-stop">STOP PUMP</span>`;
            const safeId = parseInt(cmd.id, 10) || 0;
            const safeSource = escapeHTML(cmd.source || 'web');
            const rtParsed = parseInt(cmd.response_time_ms, 10);
            // 2026-11-16: the backend stores status "accepted" (201) —
            // the command reached the queue, the relay is NOT confirmed.
            // Never render that as SUCCESS. A 0/missing round-trip is
            // unknown, never "(0ms)" — Issue 3 states it explicitly.
            const rtText = (Number.isFinite(rtParsed) && rtParsed > 0) ? ` (${rtParsed}ms)` : ' (response time unknown)';
            const cmdStatus = commandStatus(cmd);
            const statusDot = cmdStatus.dot;

            return `
                <tr>
                    <td class="cmd-id">#CMD-${safeId}</td>
                    <td>
                        ${actionBadge}
                        <span style="margin-left: 8px; font-size: 0.78rem; color: var(--text-secondary, var(--neutral, #94a3b8));">${safeSource}</span>
                    </td>
                    <td style="font-family: 'JetBrains Mono', monospace; font-size: 0.78rem; color: var(--text-secondary, var(--neutral, #94a3b8));">${timeStr}</td>
                    <td>
                        <span class="badge-cmd-exec">
                            <span style="width: 7px; height: 7px; border-radius: 50%; background: ${statusDot};"></span>
                            ${['accepted','acked'].includes(String(cmd.status||'').toLowerCase()) || cmd.ack_status==='relay_confirmed' ? 'Sent'+rtText+' &bull; ' : ''}${escapeHTML(cmdStatus.text)}
                        </span>
                    </td>
                </tr>
            `;
        }).join('');

        // "Last action" is the most recent real command record — never the
        // page-load clock (updateStatusDisplay used to stamp "now" here),
        // and never a filtered-out seed row.
        const last = sortedCommands[0];
        const lastCmdEl = document.getElementById('ctrlLastCmd');
        if (lastCmdEl && last) {
            const lastParsed = new Date(last.timestamp);
            const lastDate = (!isNaN(lastParsed.getTime()) && lastParsed > new Date()) ? new Date() : lastParsed;
            const lastStr = formatCommandTime(lastDate);
            // Issue 13 (Dec 3): the "Last:" line must agree with the pump
            // state — a START next to a pump that reads OFF / UNKNOWN must
            // say it was only dispatched, never imply it succeeded.
            const lastStatus = commandStatus(last).text;
            lastCmdEl.textContent = `Last: ${last.command === 'ON' || last.command === 'START' ? 'START' : 'STOP'} @ ${lastStr} — ${lastStatus}`;
        }

    } catch (error) {
        console.error("Could not load pump history:", error);
        const lastCmdEl = document.getElementById('ctrlLastCmd');
        if (lastCmdEl && lastCmdEl.textContent.indexOf('Last action:') === 0) {
            lastCmdEl.textContent = 'Last: unavailable — command log could not be loaded';
        }
    }
}

// Stale watchdog: if polling dies, age keeps ticking and START locks at 120 s (OFF stays available).
setInterval(() => {
    if (!lastReadingTsMs) return;
    const age = (Date.now() - lastReadingTsMs) / 1000;
    if (age >= STALE_AFTER_SECONDS && controlsAvailable) {
        setControlAvailability(false, { hasData: true });
        const banner = document.getElementById('ctrlLastReading');
        if (banner) { banner.classList.add('is-stale'); }
        const sub = document.getElementById('statusSubtitle');
        if (sub) sub.textContent = 'Reading stale — START disabled, STOP still available';
    }
}, 5000);
