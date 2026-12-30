/**
 * AquaFlow Showcase Website - Application Logic
 * Senior Design Project: COMSATS University Islamabad, Abbottabad Campus
 * Authors: Uzair Malik, Usman Ali Khan, Syed Faraz Ahmad Shah
 * Supervisor: Ms. Ayesha Irshad
 */

document.addEventListener('DOMContentLoaded', () => {
  // One failing module must not kill the rest of the page wiring.
  const safe = (name, fn) => { try { fn(); } catch (e) { console.warn(name, e); } };
  safe('theme', initTheme);
  safe('navigation', initNavigation);
  safe('hero', initHeroWaterLevel);
  safe('liveDemo', initLiveDemo);
  safe('staleAge', initStaleAgeLabels);
  safe('visualizer', initIsolationForestVisualizer);
  safe('scrollReveal', initScrollReveal);
});

/* ==========================================================================
   0. Theme Management (Dark / Light with localStorage & prefers-color-scheme)
   ========================================================================== */
function initTheme() {
  const toggleBtn = document.getElementById('themeToggleBtn');
  // ONE shared key ('aquaflow-theme') with portal + login. Legacy keys
  // are a read-once fallback (login honoured them, showcase/portal did
  // not — pages could disagree); the pre-paint script in index.html
  // applies the same key, and data-theme is the click-time truth.
  let storedTheme = null;
  try {
    storedTheme = localStorage.getItem('aquaflow-theme')
      || localStorage.getItem('aquaflow_theme')
      || localStorage.getItem('theme');
    if ((storedTheme === 'light' || storedTheme === 'dark')
        && localStorage.getItem('aquaflow-theme') !== storedTheme) {
      localStorage.setItem('aquaflow-theme', storedTheme);
    }
  } catch (e) { storedTheme = null; }
  const currentTheme = storedTheme === 'light' ? 'light'
    : storedTheme === 'dark' ? 'dark'
    : (document.documentElement.getAttribute('data-theme') === 'light' ? 'light' : 'dark');
  document.documentElement.setAttribute('data-theme', currentTheme);
  updateThemeIcon(currentTheme);

  // Guard against double-binding: two click handlers flip twice per
  // click and the toggle looks stuck in dark (deep-audit bug 3).
  if (toggleBtn && toggleBtn.dataset.themeBound !== '1') {
    toggleBtn.dataset.themeBound = '1';
    toggleBtn.addEventListener('click', () => {
      const activeTheme = document.documentElement.getAttribute('data-theme');
      const newTheme = activeTheme === 'light' ? 'dark' : 'light';
      document.documentElement.setAttribute('data-theme', newTheme);
      try { localStorage.setItem('aquaflow-theme', newTheme); } catch (e) { /* private mode */ }
      updateThemeIcon(newTheme);
      // Chart repaint must never break the toggle itself.
      try {
        if (window.aquaFlowChart) updateChartTheme(newTheme);
      } catch (e) { console.warn('chart theme update failed', e); }
    });
  }
  // Follow theme changes from another tab (portal/login/showcase).
  window.addEventListener('storage', (e) => {
    if (e.key !== 'aquaflow-theme') return;
    const next = e.newValue === 'light' ? 'light' : 'dark';
    document.documentElement.setAttribute('data-theme', next);
    updateThemeIcon(next);
    try { if (window.aquaFlowChart) updateChartTheme(next); } catch (err) { /* chart only */ }
  });
}

function updateThemeIcon(theme) {
  const icon = document.getElementById('themeToggleIcon');
  const toggleBtn = document.getElementById('themeToggleBtn');
  const label = theme === 'light' ? 'Switch to dark theme' : 'Switch to light theme';
  if (toggleBtn) {
    toggleBtn.setAttribute('aria-label', label);
    toggleBtn.title = label;
    // aria-pressed=true means "dark theme is on" (same semantics as portal).
    toggleBtn.setAttribute('aria-pressed', String(theme === 'dark'));
  }
  const meta = document.querySelector('meta[name="theme-color"]');
  if (meta) meta.setAttribute('content', theme === 'light' ? '#F0F6FC' : '#04101F');
  if (!icon) return;
  if (theme === 'light') {
    // Show moon icon for switching back to dark
    icon.innerHTML = `<path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z"></path>`;
  } else {
    // Show sun icon for switching to light
    icon.innerHTML = `
      <circle cx="12" cy="12" r="5"></circle>
      <line x1="12" y1="1" x2="12" y2="3"></line>
      <line x1="12" y1="21" x2="12" y2="23"></line>
      <line x1="4.22" y1="4.22" x2="5.64" y2="5.64"></line>
      <line x1="18.36" y1="18.36" x2="19.78" y2="19.78"></line>
      <line x1="1" y1="12" x2="3" y2="12"></line>
      <line x1="21" y1="12" x2="23" y2="12"></line>
      <line x1="4.22" y1="19.78" x2="5.64" y2="18.36"></line>
      <line x1="18.36" y1="5.64" x2="19.78" y2="4.22"></line>
    `;
  }
}

/* ==========================================================================
   1. Navigation & Smooth Scroll
   ========================================================================== */
function initNavigation() {
  const hamburgerBtn = document.getElementById('hamburgerBtn');
  const mobileDrawer = document.getElementById('mobileNavDrawer');
  const navLinks = document.querySelectorAll('.nav-link, .mobile-nav-link');

  const setDrawer = (open) => {
    if (!mobileDrawer || !hamburgerBtn) return;
    mobileDrawer.classList.toggle('open', open);
    mobileDrawer.hidden = !open;
    hamburgerBtn.setAttribute('aria-expanded', String(open));
    hamburgerBtn.setAttribute('aria-label', open ? 'Close menu' : 'Open menu');
  };

  if (hamburgerBtn && mobileDrawer) {
    setDrawer(false);
    hamburgerBtn.addEventListener('click', () => {
      setDrawer(!mobileDrawer.classList.contains('open'));
    });
    document.addEventListener('keydown', (e) => {
      if (e.key === 'Escape' && mobileDrawer.classList.contains('open')) {
        setDrawer(false);
        hamburgerBtn.focus();
      }
    });
    // Growing past the drawer breakpoint must not leave a stale open menu.
    window.addEventListener('resize', () => {
      if (window.innerWidth > 900 && mobileDrawer.classList.contains('open')) setDrawer(false);
    }, { passive: true });
  }

  navLinks.forEach(link => {
    link.addEventListener('click', () => setDrawer(false));
  });

  // Scrollspy without a scroll handler doing layout reads every frame.
  const spyLinks = document.querySelectorAll('.nav-link');
  if ('IntersectionObserver' in window && spyLinks.length) {
    const byId = {};
    spyLinks.forEach(l => { byId[l.getAttribute('href').slice(1)] = l; });
    const observer = new IntersectionObserver((entries) => {
      entries.forEach(entry => {
        if (!entry.isIntersecting) return;
        spyLinks.forEach(l => { l.classList.remove('active'); l.removeAttribute('aria-current'); });
        const link = byId[entry.target.id];
        if (link) { link.classList.add('active'); link.setAttribute('aria-current', 'true'); }
      });
    }, { rootMargin: '-40% 0px -55% 0px' });
    Object.keys(byId).forEach(id => {
      const section = document.getElementById(id);
      if (section) observer.observe(section);
    });
  }
}

/* ==========================================================================
   2. Hero Water Animation
   ========================================================================== */
function initHeroWaterLevel() {
  const heroWaterFill = document.getElementById('heroWaterFill');
  const heroTankVal = document.getElementById('heroTankVal');
  if (!heroWaterFill || !heroTankVal) return;

  // Canonical last-real reading (2026-10-08): 45.4%. Pinned — no
  // simulated drift, so the hero tank always agrees with the demo gauge.
  heroWaterFill.style.height = '45.4%';
  heroTankVal.textContent = '45.4%';
}

/* ==========================================================================
   3. Live Demo & Fallback Simulation Engine
   Canonical schema: level_pct, tds_raw, turbidity_ntu, temperature_c, pump
   ========================================================================== */
// Set window.AQUAFLOW_API_BASE_URL before this script to point the demo at a
// deployed backend; empty = same origin, with labelled simulation fallback.
const API_BASE_URL = (window.AQUAFLOW_API_BASE_URL || '').replace(/\/$/, '');
let isLiveApiConnected = false;
let pollingInterval = null;

// Baseline simulation state. These are the CANONICAL last-real-reading
// values (2026-10-08, id 11221) — the sensor has been offline since
// 08 Oct 2026, so the demo replays them as explicitly labelled simulated
// data, never as live telemetry. Turbidity is shown in NTU, the unit the
// whole portal uses (the backend stores the raw number; there is no
// V->NTU conversion).
// anomaly_flag is the ENVELOPE flag: TDS 519 > 450 ppm, so the canonical
// reading is envelope-flagged (1), and the AI Health card honestly shows
// Anomaly (-1) for this baseline.
const simulatedState = {
  level_pct: 45.4,
  tds_raw: 519,       // ppm (above the 450 ppm envelope bound)
  turbidity_ntu: 6.30, // NTU (above the 5 NTU envelope bound)
  temperature_c: 23.3,// DS18B20 measurement
  pump: 0,            // 0 = OFF, 1 = ON
  anomaly_flag: 1     // envelope flag for the canonical reading
};

// Canonical last real reading: 08 Oct 2026, 12:50:46 PM PKT (id 11221).
// The sensor has been offline since. Every "offline for …" / "… ago"
// label on the showcase is computed from this timestamp at page load
// (see formatOfflineAge / initStaleAgeLabels), so it stays true as days
// pass — never a hardcoded "~30 days" or "12m ago". (Dec 3 audit: both
// strings were false at 56 days.) If the sensor ever reconnects and a
// newer reading exists, the live API path (attemptFetchDashboard /
// fetchLatestLiveReading) supersedes this fallback.
const CANONICAL_LAST_READING_TS = '2026-10-08T12:50:46';

function initLiveDemo() {
  const retryBtn = document.getElementById('retryApiBtn');
  const startPumpBtn = document.getElementById('startPumpBtn');
  const stopPumpBtn = document.getElementById('stopPumpBtn');
  const pushCloseBtn = document.getElementById('pushCloseBtn');

  // Initial chart setup
  setupChart();

  // Initial fetch attempt with server wake-up notification
  attemptFetchDashboard();

  if (retryBtn) {
    retryBtn.addEventListener('click', () => {
      // Manual ping: cancel any pending automatic retry and start the
      // backoff sequence fresh, so the button always re-pings at once.
      attemptFetchDashboard(true);
    });
  }

  if (startPumpBtn) {
    startPumpBtn.addEventListener('click', () => handlePumpCommand(1));
  }

  if (stopPumpBtn) {
    stopPumpBtn.addEventListener('click', () => handlePumpCommand(0));
  }

  if (pushCloseBtn) {
    pushCloseBtn.addEventListener('click', () => {
      const toast = document.getElementById('mockPushToast');
      if (toast) toast.classList.remove('visible');
    });
  }

  // Periodic polling / tick (every 4 seconds)
  pollingInterval = setInterval(() => {
    if (document.hidden) return; // no work (or fake motion) in a hidden tab
    if (isLiveApiConnected) {
      fetchLatestLiveReading();
    } else {
      tickSimulation();
    }
  }, 4000);
}

/* Ping status (Ping API button + #pingResult line).
   A failed ping is an expected, calm state here — the backend sleeps
   and the sensor has been offline since 08 Oct 2026 — so the line says
   that plainly instead of printing the raw fetch error ("Failed to
   fetch"). It never claims success it did not get: "Backend awake"
   only follows a real OK response, and even then stale data is called
   stale. After a failure we retry quietly a few times with backoff
   (the first ping itself starts waking the backend, so a later retry
   can succeed); the button always re-pings immediately and resets the
   sequence. */
let pingInFlight = false;
let pingRetryTimer = null;
let pingAutoRetries = 0;
const PING_RETRY_DELAYS_MS = [20000, 45000, 90000];

/* Shared backend proof (micro-polish): the portal persists the last
   time the backend answered in localStorage 'aquaflow:backendProof'
   (app.js/dashboard.js, 180 s expiry). The showcase reads and writes
   the same proof, so its ping line can never say "not answering"
   while the dashboard — seconds earlier in the same browser — proved
   the backend reachable. */
function backendProofFresh() {
  try {
    const proof = JSON.parse(localStorage.getItem('aquaflow:backendProof') || 'null');
    return !!(proof && proof.cloud && Date.now() - proof.cloud < 180000);
  } catch (e) { return false; }
}
function stampBackendProof() {
  try {
    const prev = JSON.parse(localStorage.getItem('aquaflow:backendProof') || '{}');
    prev.cloud = Date.now();
    localStorage.setItem('aquaflow:backendProof', JSON.stringify(prev));
  } catch (e) { /* private mode */ }
}
function checkedAtPkt() {
  return new Date().toLocaleTimeString('en-GB', {
    timeZone: 'Asia/Karachi', hour: '2-digit', minute: '2-digit', second: '2-digit'
  }) + ' PKT';
}

function setPingResult(text) {
  const pingResult = document.getElementById('pingResult');
  if (pingResult) pingResult.textContent = text;
}

function describePingFailure(err) {
  if (err && err.name === 'AbortError') return 'no answer within 30 s';
  if (err && /^HTTP \d+$/.test(err.message || '')) return `backend answered ${err.message}`;
  return 'no answer from the backend';
}

function schedulePingRetry(err) {
  const checkedAt = checkedAtPkt();
  const lead = err && /^HTTP \d+$/.test(err.message || '')
    ? 'Backend answered with an error'
    : backendProofFresh()
      ? 'Backend reachable moments ago — re-checking'
      : 'Backend not answering yet (it may be waking from sleep)';
  const base = `${lead} — showing last real reading, 08 Oct 2026 · ${describePingFailure(err)} · checked ${checkedAt}`;
  // Never latch "asleep": after the backoff steps, keep re-checking
  // quietly every ~90 s so the line clears itself when the backend
  // wakes (it used to stop retrying and contradict pages that already
  // said reachable — deep-audit bug 5).
  const delayMs = pingAutoRetries < PING_RETRY_DELAYS_MS.length
    ? PING_RETRY_DELAYS_MS[pingAutoRetries] : 90000;
  pingAutoRetries += 1;
  if (pingRetryTimer) clearTimeout(pingRetryTimer);
  pingRetryTimer = setTimeout(() => {
    pingRetryTimer = null;
    attemptFetchDashboard();
  }, delayMs);
  setPingResult(`${base} · retrying automatically in ~${Math.round(delayMs / 1000)} s`);
}

async function attemptFetchDashboard(manual = false) {
  if (pingInFlight) return;
  if (manual) {
    pingAutoRetries = 0;
    if (pingRetryTimer) { clearTimeout(pingRetryTimer); pingRetryTimer = null; }
  }
  pingInFlight = true;
  const wakingSkeleton = document.getElementById('wakingSkeleton');
  const retryBtn = document.getElementById('retryApiBtn');
  if (retryBtn) retryBtn.disabled = true;
  setPingResult(backendProofFresh()
    ? 'Backend reachable · stale data — last reading 08 Oct 2026 · re-checking…'
    : 'Checking the backend… demo shows the last real reading, 08 Oct 2026.');

  // Nits fix 1: the "waking up" banner only appears when the backend
  // is actually not answering. With fresh backend proof (a ping just
  // succeeded / dashboard proved it reachable moments ago) a manual
  // re-ping is a calm re-check — flashing the waking banner for ~6 s
  // contradicted the settled "Backend awake" line. Proof is re-read
  // when the timer fires, not when the ping starts.
  const wakingTimer = setTimeout(() => {
    if (wakingSkeleton && !backendProofFresh()) wakingSkeleton.classList.add('active');
  }, 1200);

  const controller = new AbortController();
  // Audit P0/P1-1: 30 s timeout, not 8 s. The Render free tier needs up to
  // ~50 s to spin up, so an 8 s abort failed the first attempt on every cold
  // start and the page sat on "Pinging…" for 15–25 s.
  const timeoutId = setTimeout(() => controller.abort(), 30000); // 30s timeout before fallback

  try {
    const response = await fetch(`${API_BASE_URL}/api/dashboard`, {
      method: 'GET',
      headers: { 'Accept': 'application/json' },
      signal: controller.signal
    });

    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    const data = await response.json();

    // Connected successfully to live API — but "live" means FRESH data,
    // not just a responding API: the last reading may be weeks old.
    isLiveApiConnected = true;
    stampBackendProof();
    pollFailures = 0;
    pingAutoRetries = 0;
    if (pingRetryTimer) { clearTimeout(pingRetryTimer); pingRetryTimer = null; }
    const latestTs = data.latest?.timestamp || data.latest_reading?.timestamp;
    const latestAge = readingAgeSeconds(latestTs);
    const isFresh = latestAge !== null && latestAge <= STALE_AFTER_SECONDS;
    updateStatusPill(isFresh ? 'live' : 'stale', latestTs);
    applyApiDataToDashboard(data);
    const checkedAt = checkedAtPkt();
    if (isFresh) {
      setPingResult(`Backend awake · API reachable · live data · checked ${checkedAt}`);
    } else if (latestTs) {
      setPingResult(`Backend awake · API reachable · stale data — last reading ${formatReadingDate(latestTs)} · checked ${checkedAt}`);
    } else {
      setPingResult(`Backend awake · API reachable · no reading timestamp in the response · checked ${checkedAt}`);
    }
  } catch (err) {
    // Cold-start timeout or network failure -> fall back cleanly to the
    // labelled simulation of the last real reading, and retry quietly.
    console.warn('Backend did not answer; showing last-real-reading simulation:', err.message);
    isLiveApiConnected = false;
    updateStatusPill('simulated');
    renderDashboardUI(simulatedState);
    schedulePingRetry(err);
  } finally {
    clearTimeout(timeoutId);
    clearTimeout(wakingTimer);
    if (wakingSkeleton) wakingSkeleton.classList.remove('active');
    pingInFlight = false;
    if (retryBtn) retryBtn.disabled = false;
  }
}

let pollInFlight = false;
let pollFailures = 0;
async function fetchLatestLiveReading() {
  if (pollInFlight) return;
  pollInFlight = true;
  const controller = new AbortController();
  const timeoutId = setTimeout(() => controller.abort(), 15000);
  try {
    const response = await fetch(`${API_BASE_URL}/api/readings/latest`, {
      method: 'GET',
      headers: { 'Accept': 'application/json' },
      signal: controller.signal
    });
    if (!response.ok) throw new Error(`HTTP ${response.status}`);
    const data = await response.json();
    
    // /api/readings/latest returns DB column names (water_level, tds,
    // turbidity, temperature, pump_status, anomaly_flag). Accept the
    // simulator-style keys too, and always use the REAL API values here.
    const level = data.level_pct ?? data.water_level;
    if (data && typeof level !== 'undefined') {
      const reading = {
        level_pct: Number(level),
        tds_raw: Number(data.tds_raw ?? data.tds),
        turbidity_ntu: Number(data.turbidity_ntu ?? data.turbidity ?? data.turbidity_v),
        temperature_c: Number(data.temperature_c ?? data.temperature),
        pump: Number(data.pump ?? data.pump_status ?? 0),
        anomaly_flag: Number(data.anomaly_flag ?? data.is_anomaly ?? 0)
      };
      pollFailures = 0;
      renderDashboardUI(reading);
      updateChartWithNewPoint(reading.level_pct);
      // Same freshness rule as the first load: a responding API serving
      // an old reading is stale, not live.
      const pollAge = readingAgeSeconds(data.timestamp);
      updateStatusPill(pollAge !== null && pollAge <= STALE_AFTER_SECONDS ? 'live' : 'stale', data.timestamp);
    }
  } catch (err) {
    // One slow/failed poll does not prove the backend went to sleep
    // (it was answering seconds ago): keep the last state and say we
    // are re-checking. Only a second consecutive failure flips to
    // simulated + the retry sequence, so the ping line does not
    // flap awake/asleep between loads or polls.
    pollFailures += 1;
    console.warn('Periodic live poll failed (' + pollFailures + '):', err.message);
    if (pollFailures < 2) {
      setPingResult('Backend check delayed — re-checking… showing the last known reading, 08 Oct 2026.');
    } else {
      isLiveApiConnected = false;
      updateStatusPill('simulated');
      renderDashboardUI(simulatedState);
      schedulePingRetry(err);
    }
  } finally {
    clearTimeout(timeoutId);
    pollInFlight = false;
  }
}

/* Demo status pill — driven by DATA FRESHNESS, not API reachability.
   (2026-11-07: the old version showed "Live from API" whenever the API
   answered, even though the reading it served was 30 days old.)
   States: 'live' (reading age <= 120 s), 'stale' (API up, age > 120 s),
   'simulated' (API unreachable — local fallback values). */
const STALE_AFTER_SECONDS = 120;

function parseBackendTimestamp(ts) {
  if (!ts) return null;
  // Backend timestamps are naive PKT ("2026-10-08T07:50:46") — pin them
  // to Asia/Karachi so the age is right in any browser timezone.
  const s = String(ts);
  const d = /(Z|[+-]\d{2}:?\d{2})$/.test(s) ? new Date(s) : new Date(s + '+05:00');
  return isNaN(d.getTime()) ? null : d;
}

function readingAgeSeconds(timestamp) {
  const d = parseBackendTimestamp(timestamp);
  if (!d) return null;
  return Math.max(0, (Date.now() - d.getTime()) / 1000);
}

function formatReadingDate(timestamp) {
  const d = parseBackendTimestamp(timestamp);
  if (!d) return 'unknown date';
  return d.toLocaleDateString('en-GB', { timeZone: 'Asia/Karachi', day: '2-digit', month: 'short', year: 'numeric' });
}

// Human age of a reading timestamp, e.g. "56 days" / "3 hours" /
// "12 minutes" — computed from Date.now() at call time, so a label built
// from it is current on every page load. Dec 3 fix: the showcase used to
// hardcode "~30 days" and "12m ago" in the HTML, which went false as the
// outage lengthened (56 days on 3 Dec).
function formatOfflineAge(timestamp) {
  const d = parseBackendTimestamp(timestamp);
  if (!d) return null;
  const secs = Math.max(0, (Date.now() - d.getTime()) / 1000);
  if (secs < 60) return 'under a minute';
  if (secs < 3600) { const m = Math.floor(secs / 60); return m === 1 ? '1 minute' : `${m} minutes`; }
  if (secs < 86400) { const h = Math.floor(secs / 3600); return h === 1 ? '1 hour' : `${h} hours`; }
  const days = Math.floor(secs / 86400);
  return days === 1 ? '1 day' : `${days} days`;
}

// Fill the two static showcase age labels from the canonical last-reading
// timestamp (CANONICAL_LAST_READING_TS). The HTML ships an honest
// fallback (the reading date, not an age) so the labels are never blank
// or wrong if this script fails; JS replaces it with the live-computed
// age. Recomputed hourly so a long-open tab rolls over to the next day.
// The forecast trend was computed from that same last reading, so its
// "observed" time is the last-reading time too — not "12m ago".
function initStaleAgeLabels() {
  const fill = () => {
    const age = formatOfflineAge(CANONICAL_LAST_READING_TS);
    if (!age) return;
    const offlineEl = document.getElementById('sensorOfflineAge');
    if (offlineEl) offlineEl.textContent = `Sensor offline ${age}`;
    const trendEl = document.getElementById('forecastTrendAge');
    if (trendEl) trendEl.textContent = `${age} ago`;
  };
  fill();
  setInterval(fill, 3600000);
}

function updateStatusPill(state, timestamp) {
  const pill = document.getElementById('demoStatusPill');
  if (!pill) return;
  const dot = document.createElement('span');
  dot.className = 'status-pulse-dot';
  dot.setAttribute('aria-hidden', 'true');
  const text = document.createElement('span');
  if (state === 'live') {
    pill.className = 'demo-status-pill pill-live';
    text.textContent = 'Live from API';
  } else if (state === 'stale') {
    pill.className = 'demo-status-pill pill-stale';
    text.textContent = `Stale data — last reading ${formatReadingDate(timestamp)}`;
  } else {
    pill.className = 'demo-status-pill pill-simulated';
    text.textContent = 'Simulated demo · sensor offline';
  }
  pill.replaceChildren(dot, text);
}

function applyApiDataToDashboard(apiData) {
  // /api/dashboard returns { latest: {...DB row...} } — map the DB column
  // names to the dashboard shape so real API values actually render
  // (the old code looked for apiData.latest_reading / level_pct keys the
  // API never sends, so the demo silently stayed on simulator values).
  const latest = apiData.latest_reading || apiData.latest;
  if (latest) {
    const level = Number(latest.level_pct ?? latest.water_level);
    renderDashboardUI({
      level_pct: level,
      tds_raw: Number(latest.tds_raw ?? latest.tds),
      turbidity_ntu: Number(latest.turbidity_ntu ?? latest.turbidity ?? latest.turbidity_v),
      temperature_c: Number(latest.temperature_c ?? latest.temperature),
      pump: Number(latest.pump ?? latest.pump_status ?? 0),
      anomaly_flag: Number(latest.anomaly_flag ?? 0)
    });
    if (level) {
      updateChartWithNewPoint(level);
    }
  }
  if (apiData.alerts && Array.isArray(apiData.alerts)) {
    renderAlertsList(apiData.alerts);
  }
}

function tickSimulation() {
  // The demo replays the last real reading, so the sensor values stay
  // pinned at the canonical reading — no invented drift. Only the level
  // moves, and only as the visible effect of a demo pump command: it
  // rises while the simulated pump runs and settles back to the last
  // real reading (45.4%) after STOP, so the gauge, hero tank and chart
  // never sit on a fabricated level labelled as the last reading.
  const before = simulatedState.level_pct;
  if (simulatedState.pump === 1) {
    simulatedState.level_pct = Number(Math.min(99, simulatedState.level_pct + 0.6).toFixed(1));
  } else if (simulatedState.level_pct > 45.4) {
    simulatedState.level_pct = Number(Math.max(45.4, simulatedState.level_pct - 0.6).toFixed(1));
  }
  if (simulatedState.level_pct !== before) {
    renderDashboardUI(simulatedState);
    updateChartWithNewPoint(simulatedState.level_pct);
  }
}

/* Semantic status pill: ok (emerald) / warn (amber) / bad (crimson). */
function setPill(el, state, text) {
  el.textContent = text;
  el.classList.remove('pill-ok', 'pill-warn', 'pill-bad', 'pill-neutral');
  el.classList.add(state === 'bad' ? 'pill-bad' : state === 'warn' ? 'pill-warn' : 'pill-ok');
}

/* Anomaly flag card: the deployed envelope flag.
   Flagged when the live reading carries anomaly_flag/is_anomaly. NOTE:
   the backend anomaly_flag is the envelope flag (outside safe bounds);
   the raw IF score is separate — the card shows the deployed flag,
   labelled as such by the tile's "Envelope flag" badge. */
function updateAiHealthCard(data) {
  const statusEl = document.getElementById('tileAiStatus');
  const barEl = document.getElementById('tileAiBar');
  if (!statusEl) return;
  const flagged = data.anomaly_flag === 1 || data.anomaly === 1
    || data.is_anomaly === true;
  if (flagged) {
    statusEl.textContent = 'Anomaly (-1)';
    statusEl.className = 'param-val ai-status-anomaly';
    if (barEl) { barEl.style.width = '100%'; barEl.className = 'param-bar-fill ai-bar-anomaly'; }
  } else {
    statusEl.textContent = 'Normal (+1)';
    statusEl.className = 'param-val ai-status-normal';
    if (barEl) { barEl.style.width = '100%'; barEl.className = 'param-bar-fill ai-bar-normal'; }
  }
}

function renderDashboardUI(data) {
  // 1. Update Circular Gauge
  const gaugeValEl = document.getElementById('gaugeLevelVal');
  const gaugeCircle = document.getElementById('gaugeCircleProg');
  if (gaugeValEl && gaugeCircle && Number.isFinite(Number(data.level_pct))) {
    const pct = Math.max(0, Math.min(100, Number(data.level_pct)));
    gaugeValEl.textContent = pct.toFixed(1);
    
    // Circumference = 2 * PI * 90 = ~565.48
    const circumference = 565.48;
    const offset = circumference - (pct / 100) * circumference;
    gaugeCircle.style.strokeDashoffset = offset;
    
    if (pct < 20) {
      gaugeCircle.style.stroke = 'var(--danger-coral)';
    } else if (pct < 35) {
      gaugeCircle.style.stroke = 'var(--warning-amber)';
    } else {
      gaugeCircle.style.stroke = 'var(--primary-aqua)';
    }
    // 2026-11-16: drive the Three.js hero tank (tank3d.js) when it is
    // active; a no-op when WebGL/the CDN is unavailable and the CSS
    // tank is showing instead.
    if (typeof window.AquaFlowSetTankLevel === 'function') window.AquaFlowSetTankLevel(pct);
  }

  // 2. Canonical parameter tiles (+ semantic status pills & threshold bars)
  const tdsValEl = document.getElementById('tileTdsVal');
  const tdsBarEl = document.getElementById('tileTdsBar');
  const tdsPillEl = document.getElementById('tileTdsPill');
  if (tdsValEl && tdsBarEl && Number.isFinite(Number(data.tds_raw))) {
    tdsValEl.textContent = data.tds_raw;
    const tdsWidth = Math.min(100, (data.tds_raw / 1500) * 100);
    tdsBarEl.style.width = `${tdsWidth}%`;
    // Canonical TDS bands (shared with Quality / Control / Predictions):
    // envelope OK <= 450 ppm, caution 450–500, high > 500. The old
    // 500/1000 bands called 519 ppm "Elevated" while Quality called it
    // "High" — one reading, two verdicts. WHO's <500 ppm limit is a
    // separate drinking-water guideline, not the envelope.
    const tdsState = data.tds_raw > 500 ? 'bad' : data.tds_raw > 450 ? 'warn' : 'ok';
    tdsBarEl.style.background = tdsState === 'bad' ? 'var(--danger-coral)'
      : tdsState === 'warn' ? 'var(--warning-amber)' : 'var(--primary-aqua)';
    if (tdsPillEl) setPill(tdsPillEl, tdsState,
      tdsState === 'bad' ? 'High TDS' : tdsState === 'warn' ? 'Elevated' : 'Within bound');
  }

  const turbValEl = document.getElementById('tileTurbVal');
  const turbBarEl = document.getElementById('tileTurbBar');
  const turbPillEl = document.getElementById('tileTurbPill');
  if (turbValEl && turbBarEl && Number.isFinite(Number(data.turbidity_ntu ?? data.turbidity_v))) {
    // Turbidity is displayed in NTU (portal-wide unit). Accept the legacy
    // turbidity_v key as the same stored number if present.
    // Display precision matches the portal: app.py /api/web/current
    // rounds turbidity_ntu to 1 decimal before the portal formats it
    // with toFixed(2), so the last reading shows 6.30 there. This page
    // fetches the backend directly and used to show the raw 6.28 —
    // same reading, two numbers. Round to 1 decimal first, then the
    // toFixed(2) below renders the portal's 6.30.
    const turb = Math.round(Number(data.turbidity_ntu ?? data.turbidity_v) * 10) / 10;
    turbValEl.textContent = turb.toFixed(2);
    const turbWidth = Math.min(100, (turb / 20) * 100);
    turbBarEl.style.width = `${turbWidth}%`;
    // Clear <= 5 NTU (envelope), elevated 5-10 NTU, high > 10 NTU.
    const turbState = turb > 10 ? 'bad' : turb > 5 ? 'warn' : 'ok';
    turbBarEl.style.background = turbState === 'bad' ? 'var(--danger-coral)'
      : turbState === 'warn' ? 'var(--warning-amber)' : 'var(--primary-aqua)';
    if (turbPillEl) setPill(turbPillEl, turbState,
      turbState === 'bad' ? 'High Turbidity' : turbState === 'warn' ? 'Elevated' : 'Clear \u2022 Low NTU');
  }

  const tempValEl = document.getElementById('tileTempVal');
  const tempBarEl = document.getElementById('tileTempBar');
  const tempPillEl = document.getElementById('tileTempPill');
  if (tempValEl && tempBarEl && Number.isFinite(Number(data.temperature_c))) {
    tempValEl.textContent = Number(data.temperature_c).toFixed(1);
    const tempWidth = Math.min(100, ((data.temperature_c - 10) / 40) * 100);
    tempBarEl.style.width = `${Math.max(5, tempWidth)}%`;
    // Normal 10-35 C, warm 35-45 C, out of range otherwise.
    const tempState = (data.temperature_c < 10 || data.temperature_c > 45) ? 'bad'
      : data.temperature_c > 35 ? 'warn' : 'ok';
    tempBarEl.style.background = tempState === 'bad' ? 'var(--danger-coral)'
      : tempState === 'warn' ? 'var(--warning-amber)' : 'var(--primary-aqua)';
    if (tempPillEl) setPill(tempPillEl, tempState,
      tempState === 'bad' ? 'Out of Range' : tempState === 'warn' ? 'Warm' : 'Normal Range');
  }

  // 2b. Anomaly flag card (envelope flag).
  updateAiHealthCard(data);

  // 3. Pump Status Indicator
  const pumpBadge = document.getElementById('pumpStateBadge');
  const pumpStateText = document.getElementById('pumpStateText');
  if (pumpBadge && pumpStateText) {
    if (data.pump === 1) {
      pumpBadge.className = 'pump-state-badge pump-badge-on';
      pumpStateText.textContent = 'RUNNING (ACTIVE)';
    } else {
      pumpBadge.className = 'pump-state-badge pump-badge-off';
      pumpStateText.textContent = 'IDLE (OFF)';
    }
  }
}

function handlePumpCommand(newState) {
  // Audit P0-1: a demo START/STOP must visibly change the PUMP STATE label
  // and gauge, and it must stick. Two defects made it inert before:
  // (1) rapid clicks stacked duplicate alerts — both buttons are now
  // disabled for 900 ms per command; (2) the 4 s poll called
  // fetchLatestLiveReading() while isLiveApiConnected was true and
  // re-rendered the API's pump=0 over the demo command within seconds.
  // A demo command therefore drops back to local simulation, so the
  // relay state the visitor just set is what the gauge keeps showing.
  // "Ping API" re-enables live polling. No hardware is actuated.
  const startBtn = document.getElementById('startPumpBtn');
  const stopBtn = document.getElementById('stopPumpBtn');
  if (startBtn && startBtn.disabled) return;
  if (stopBtn && stopBtn.disabled) return;
  if (startBtn) startBtn.disabled = true;
  if (stopBtn) stopBtn.disabled = true;
  setTimeout(() => {
    if (startBtn) startBtn.disabled = false;
    if (stopBtn) stopBtn.disabled = false;
  }, 900);
  isLiveApiConnected = false;
  simulatedState.pump = newState;
  renderDashboardUI(simulatedState);

  const actionName = newState === 1 ? 'START' : 'STOP';
  const pumpMsg = `Public demo mode: ${actionName} simulated locally in your browser — no hardware was actuated. Live commands require operator sign-in.`;
  
  // Show brief feedback notification
  triggerMockPushNotification(`Pump Command: ${actionName}`, pumpMsg);

  addAlertItem({
    title: `Pump Command: ${actionName}`,
    desc: pumpMsg,
    time: 'Just now',
    severity: newState === 1 ? 'info' : 'warning'
  });
}

const ALERT_ICONS = {
  danger: '<path d="M10.29 3.86L1.82 18a2 2 0 0 0 1.71 3h16.94a2 2 0 0 0 1.71-3L13.71 3.86a2 2 0 0 0-3.42 0z"></path><line x1="12" y1="9" x2="12" y2="13"></line><line x1="12" y1="17" x2="12.01" y2="17"></line>',
  warning: '<polygon points="13 2 3 14 12 14 11 22 21 10 12 10 13 2"></polygon>',
  info: '<circle cx="12" cy="12" r="10"></circle><line x1="12" y1="16" x2="12" y2="12"></line><line x1="12" y1="8" x2="12.01" y2="8"></line>'
};

function addAlertItem(alert, append) {
  const alertsList = document.getElementById('alertsListContainer');
  if (!alertsList) return;
  const severity = ['danger', 'warning', 'info'].includes(alert.severity) ? alert.severity : 'info';

  // Built with textContent throughout: alert titles/messages come from
  // the API and must never be parsed as HTML.
  const item = document.createElement('div');
  item.className = `alert-item severity-${severity}`;

  const iconWrap = document.createElement('div');
  iconWrap.style.flexShrink = '0';
  iconWrap.innerHTML = `<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${ALERT_ICONS[severity]}</svg>`;

  const body = document.createElement('div');
  body.style.flexGrow = '1';
  const meta = document.createElement('div');
  meta.className = 'alert-meta';
  const title = document.createElement('span');
  title.textContent = alert.title || 'System notification';
  const time = document.createElement('span');
  time.className = 'alert-time';
  time.textContent = alert.time || '';
  meta.append(title, time);
  const desc = document.createElement('div');
  desc.textContent = alert.desc || '';
  body.append(meta, desc);
  item.append(iconWrap, body);

  if (append) alertsList.appendChild(item);
  else alertsList.insertBefore(item, alertsList.firstChild);

  while (alertsList.children.length > 6) {
    alertsList.removeChild(alertsList.lastChild);
  }
}

function renderAlertsList(alerts) {
  const container = document.getElementById('alertsListContainer');
  if (!container || !alerts.length) return;
  container.replaceChildren();
  // API order is preserved (newest first) and every alert carries its
  // date, so an October alert can never read as today's.
  alerts.slice(0, 5).forEach(a => {
    const d = a.timestamp ? parseBackendTimestamp(a.timestamp) : null;
    addAlertItem({
      title: a.title || 'System notification',
      desc: a.message || a.desc,
      time: d ? d.toLocaleString('en-GB', { timeZone: 'Asia/Karachi', day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: true }) + ' PKT' : 'Date not recorded',
      severity: a.severity || 'info'
    }, true);
  });
}

let pushToastTimer = null;
function triggerMockPushNotification(title, body) {
  const toast = document.getElementById('mockPushToast');
  const titleEl = document.getElementById('pushToastTitle');
  const bodyEl = document.getElementById('pushToastBody');
  if (!toast || !titleEl || !bodyEl) return;
  titleEl.textContent = title;
  bodyEl.textContent = body;
  toast.classList.add('visible');
  const dismiss = () => { toast.classList.remove('visible'); pushToastTimer = null; };
  const arm = () => {
    if (pushToastTimer) clearTimeout(pushToastTimer);
    pushToastTimer = setTimeout(dismiss, 8000);
  };
  arm(); // a second toast restarts the clock instead of inheriting it
  toast.onmouseenter = () => { if (pushToastTimer) clearTimeout(pushToastTimer); };
  toast.onmouseleave = arm;
  toast.onfocusin = () => { if (pushToastTimer) clearTimeout(pushToastTimer); };
  toast.onfocusout = arm;
}

/* ==========================================================================
   4. Chart.js Implementation: Level History + Historical Oct Snapshot
   ========================================================================== */
// Past points are reading steps (-6 … Now), NOT hours of history. The
// shape is illustrative only and is labelled as such in the legend and
// subtitle; the anchor point ("Now", 45.4%) is the real last reading.
// Every label carries the 08 Oct 2026 date: 'Now' read as today/live
// for a reading that is weeks old (deep-audit bug 7).
const pastSteps = ['08 Oct 2026 · −6', '08 Oct · −5', '08 Oct · −4', '08 Oct · −3', '08 Oct · −2', '08 Oct · −1', '08 Oct 2026 12:50 PM PKT (last reading)'];
const historicalLevels = [33.6, 36.3, 42.2, 49.7, 47.4, 45.0, 45.4];

// Historical 6-step Oct LSTM snapshot (~54 s, 08 Oct 2026) — labelled
// not-live; the live forecast is next-step damped persistence (~9 s).
const forecastHours = ['08 Oct · +9s', '08 Oct · +18s', '08 Oct · +27s', '08 Oct · +36s', '08 Oct · +45s', '08 Oct · +54s'];
// Only the stored forecast endpoints exist in the web app (+1 = 44.8%,
// +6 = 44.5%, same values the Predictions page plots). Steps +2..+5 are
// not stored, so they stay null — no invented intermediate values.
// spanGaps:true still draws one dashed segment straight across the
// +2..+5 gap between the +1 and +6 points: that segment is a visual
// connection only, NOT interpolated forecast data, and the chart note
// under the canvas says so.
const forecastLevels = [44.8, null, null, null, null, 44.5];

function setupChart() {
  const ctx = document.getElementById('levelTelemetryChart');
  // 2026-12-03: guard the Chart.js CDN — without it, `new Chart(...)`
  // threw ReferenceError and aborted the init chain before
  // initResourceModal() ran, so the resource modal had no Escape handler.
  if (!ctx || typeof Chart === 'undefined') return;

  // Readability defaults (2026-12-11): Inter everywhere, no chart
  // animation under reduced-motion, larger tooltip hit targets.
  if (Chart.defaults) {
    Chart.defaults.font.family = "'Inter', system-ui, sans-serif";
    Chart.defaults.font.size = 12;
    if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
      Chart.defaults.animation = false;
    }
  }

  const combinedLabels = [...pastSteps, ...forecastHours];

  // Past dataset (null after 'Now')
  const historicalData = [...historicalLevels, null, null, null, null, null, null];

  // Predicted dataset (null before 'Now', starts connected at 'Now')
  const forecastData = [null, null, null, null, null, null, 45.4, ...forecastLevels];

  const isLight = document.documentElement.getAttribute('data-theme') === 'light';
  const gridColor = isLight ? 'rgba(0, 0, 0, 0.06)' : 'rgba(255, 255, 255, 0.06)';
  const textColor = isLight ? '#4B6382' : '#8FA8C4';
  // Line colours clear 3:1 against their card in both themes
  // (#22D3EE/#34D399 on white are only ~1.9-2.0:1).
  const pastColor = isLight ? '#0E7490' : '#22D3EE';
  const forecastColor = isLight ? '#047857' : '#34D399';

  window.aquaFlowChart = new Chart(ctx, {
    type: 'line',
    data: {
      labels: combinedLabels,
      datasets: [
        {
          label: 'Past shape (illustrative)',
          data: historicalData,
          borderColor: pastColor,
          backgroundColor: isLight ? 'rgba(14, 116, 144, 0.10)' : 'rgba(34, 211, 238, 0.1)',
          fill: true,
          tension: 0.35,
          borderWidth: 2.5,
          pointBackgroundColor: pastColor,
          pointRadius: 3,
          pointHoverRadius: 6,
          spanGaps: false
        },
        {
          label: 'Historical Oct LSTM snapshot points (not live)',
          data: forecastData,
          borderColor: forecastColor,
          borderDash: [6, 6],
          backgroundColor: 'transparent',
          fill: false,
          tension: 0.2,
          borderWidth: 2.5,
          pointBackgroundColor: forecastColor,
          pointRadius: 4,
          pointHoverRadius: 7,
          spanGaps: true
        }
      ]
    },
    options: {
      responsive: true,
      maintainAspectRatio: false,
      interaction: {
        mode: 'index',
        intersect: false
      },
      plugins: {
        legend: {
          display: false // Using custom accessible legend
        },
        tooltip: {
          backgroundColor: 'rgba(4, 16, 31, 0.92)',
          titleColor: '#22D3EE',
          bodyColor: '#E6F1FF',
          borderColor: 'rgba(34, 211, 238, 0.3)',
          borderWidth: 1,
          padding: 10,
          callbacks: {
            title: function(items) {
              const label = items && items[0] ? items[0].label : '';
              return label.includes('last reading')
                ? 'Last real reading — 08 Oct 2026, 12:50 PM PKT'
                : label + ' (08 Oct 2026, sensor offline since)';
            },
            label: function(context) {
              const val = context.parsed.y;
              if (val === null || typeof val === 'undefined') return null;
              return `${context.dataset.label}: ${val.toFixed(1)}%`;
            }
          }
        }
      },
      scales: {
        x: {
          title: { display: true, text: '08 Oct 2026 reading steps (illustrative past) → stored forecast points (9 s per step)', color: textColor, font: { family: "'JetBrains Mono', monospace", size: 10 } },
          grid: { color: gridColor },
          ticks: { color: textColor, font: { family: "'JetBrains Mono', monospace", size: 11 } }
        },
        y: {
          min: 0,
          max: 100,
          grid: { color: gridColor },
          ticks: {
            color: textColor,
            font: { family: "'JetBrains Mono', monospace", size: 11 },
            callback: value => `${value}%`
          }
        }
      }
    }
  });
}

function updateChartWithNewPoint(latestVal) {
  if (!window.aquaFlowChart) return;
  const chart = window.aquaFlowChart;
  // Update 'Now' point in historical series
  chart.data.datasets[0].data[6] = latestVal;
  // Update connection point for prediction series
  chart.data.datasets[1].data[6] = latestVal;
  chart.update('none'); // silent fast update
}

function updateChartTheme(theme) {
  if (!window.aquaFlowChart) return;
  const isLight = theme === 'light';
  const gridColor = isLight ? 'rgba(0, 0, 0, 0.06)' : 'rgba(255, 255, 255, 0.06)';
  const textColor = isLight ? '#4B6382' : '#8FA8C4';

  const chart = window.aquaFlowChart;
  chart.options.scales.x.grid.color = gridColor;
  chart.options.scales.x.ticks.color = textColor;
  chart.options.scales.x.title.color = textColor;
  chart.options.scales.y.grid.color = gridColor;
  chart.options.scales.y.ticks.color = textColor;
  const pastColor = isLight ? '#0E7490' : '#22D3EE';
  const forecastColor = isLight ? '#047857' : '#34D399';
  chart.data.datasets[0].borderColor = pastColor;
  chart.data.datasets[0].pointBackgroundColor = pastColor;
  chart.data.datasets[0].backgroundColor = isLight ? 'rgba(14, 116, 144, 0.10)' : 'rgba(34, 211, 238, 0.1)';
  chart.data.datasets[1].borderColor = forecastColor;
  chart.data.datasets[1].pointBackgroundColor = forecastColor;
  chart.update();
}

/* ==========================================================================
   5. Isolation Forest Interactive Split Visualizer
   Demonstrates how random partition cuts isolate outliers in far fewer splits
   ========================================================================== */
function initIsolationForestVisualizer() {
  const canvas = document.getElementById('iforestCanvas');
  const splitBtn = document.getElementById('iforestSplitBtn');
  const resetBtn = document.getElementById('iforestResetBtn');
  const splitCountEl = document.getElementById('iforestSplitCount');
  const statusMsgEl = document.getElementById('iforestStatusMsg');

  if (!canvas) return;
  const ctx = canvas.getContext('2d');
  // Crisp on retina: draw in CSS pixels, back the canvas at device ratio.
  const dpr = Math.min(window.devicePixelRatio || 1, 2);
  if (dpr > 1) {
    canvas.width = 360 * dpr;
    canvas.height = 160 * dpr;
    ctx.scale(dpr, dpr);
  }

  let splits = [];
  let splitCount = 0;
  let outlierIsolated = false;

  // Clustered normal points vs single clear outlier
  // Cluster sits in the right half so the drawing uses the whole canvas
  // (it used to huddle at x=130-175, leaving the right half empty).
  const normalPoints = [
    { x: 240, y: 80 }, { x: 258, y: 92 }, { x: 232, y: 97 },
    { x: 268, y: 74 }, { x: 284, y: 88 }, { x: 250, y: 82 },
    { x: 272, y: 100 }, { x: 226, y: 85 }, { x: 292, y: 78 },
    { x: 254, y: 108 }, { x: 244, y: 70 }
  ];
  const anomalyPoint = { x: 45, y: 35 }; // Outlier situated far from dense cluster

  function drawScene() {
    ctx.clearRect(0, 0, 360, 160);

    // Draw normal cluster points
    ctx.fillStyle = '#22D3EE';
    normalPoints.forEach(p => {
      ctx.beginPath();
      ctx.arc(p.x, p.y, 4, 0, Math.PI * 2);
      ctx.fill();
    });

    // Draw anomaly point
    ctx.fillStyle = '#F87171';
    ctx.beginPath();
    ctx.arc(anomalyPoint.x, anomalyPoint.y, 6, 0, Math.PI * 2);
    ctx.fill();

    // Draw label below the anomaly point, centred: the old right-hand
    // label ran into the first dashed split line (x = 95) once drawn.
    ctx.fillStyle = '#F87171';
    ctx.font = '10px monospace';
    ctx.textAlign = 'center';
    ctx.fillText('Anomaly', anomalyPoint.x, anomalyPoint.y + 18);
    ctx.textAlign = 'left';

    // Draw partition split lines
    ctx.lineWidth = 1.5;
    ctx.setLineDash([4, 4]);
    splits.forEach(s => {
      ctx.strokeStyle = s.color || 'rgba(255, 255, 255, 0.4)';
      ctx.beginPath();
      if (s.type === 'v') {
        ctx.moveTo(s.coord, 0);
        ctx.lineTo(s.coord, 160);
      } else {
        ctx.moveTo(0, s.coord);
        ctx.lineTo(360, s.coord);
      }
      ctx.stroke();
    });
    ctx.setLineDash([]);
  }

  function handleSplit() {
    if (outlierIsolated) return;
    splitCount++;
    if (splitCountEl) splitCountEl.textContent = splitCount;

    // Step 1: Vertical cut separating anomaly
    if (splitCount === 1) {
      splits.push({ type: 'v', coord: 95, color: '#D97706' });
      if (statusMsgEl) statusMsgEl.textContent = 'Split 1: Cut x = 95 splits space into two regions.';
    } 
    // Step 2: Horizontal cut isolating anomaly in its own bounding box!
    else if (splitCount === 2) {
      splits.push({ type: 'h', coord: 58, color: '#059669' });
      outlierIsolated = true;
      if (statusMsgEl) {
        statusMsgEl.innerHTML = '<strong style="color:var(--accent-mint)">Isolated in 2 splits!</strong> Points inside the dense cluster need many more cuts to separate.';
      }
      if (splitBtn) splitBtn.disabled = true;
    }
    drawScene();
  }

  function resetVisualizer() {
    splits = [];
    splitCount = 0;
    outlierIsolated = false;
    if (splitCountEl) splitCountEl.textContent = '0';
    if (statusMsgEl) statusMsgEl.textContent = 'Click "Step Split" to simulate tree cuts.';
    if (splitBtn) splitBtn.disabled = false;
    drawScene();
  }

  if (splitBtn) splitBtn.addEventListener('click', handleSplit);
  if (resetBtn) resetBtn.addEventListener('click', resetVisualizer);

  // Initial draw
  drawScene();
}

/* ==========================================================================
   6. Scroll Reveal (2026-12-11)
   Progressive enhancement only: elements are visible by default in CSS
   until this runs and adds .reveal, so no-JS / old browsers / reduced
   motion all see the full page immediately. Hero is excluded (it is the
   first impression, never animated in late).
   ========================================================================== */
function initScrollReveal() {
  if (!('IntersectionObserver' in window)) return;
  if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
  const targets = document.querySelectorAll(
    'main section:not(#hero) .section-header, main section:not(#hero) .glass-card'
  );
  if (!targets.length) return;
  const observer = new IntersectionObserver((entries) => {
    entries.forEach((entry) => {
      if (entry.isIntersecting) {
        entry.target.classList.add('is-visible');
        observer.unobserve(entry.target);
        // The stagger delay is for the reveal only; left in place it
        // would delay every later hover transition on the card.
        setTimeout(() => { entry.target.style.transitionDelay = ''; }, 750);
      }
    });
  }, { threshold: 0.12, rootMargin: '0px 0px -6% 0px' });
  targets.forEach((el, i) => {
    // Already on screen (e.g. deep-link landing): show at once, no flash.
    if (el.getBoundingClientRect().top < window.innerHeight) return;
    el.classList.add('reveal');
    el.style.transitionDelay = `${Math.min(i % 4, 3) * 60}ms`;
    observer.observe(el);
  });
}
