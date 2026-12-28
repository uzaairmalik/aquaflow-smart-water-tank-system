document.addEventListener("DOMContentLoaded", () => {
    const loader = document.getElementById("pageLoader");
    setTimeout(() => loader?.classList.add("loaded"), 650);

    initParticles();
    initRevealAnimations();
    initTiltCards();
    initTankScene();
    initRealtimeChart();
    initPumpSwitch();
    refreshLandingData();
    setInterval(refreshLandingData, 30000);
});

function initParticles() {
    const canvas = document.getElementById("particleCanvas");
    if (!canvas) return;

    const ctx = canvas.getContext("2d");
    const reduceMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    const isMobile = Math.min(window.innerWidth, window.innerHeight) < 640;
    const COUNT = reduceMotion ? 0 : (isMobile ? 36 : 80);
    const particles = Array.from({ length: COUNT }, () => ({
        x: Math.random(),
        y: Math.random(),
        r: Math.random() * 2.8 + 0.8,
        s: Math.random() * 0.35 + 0.08
    }));

    function resize() {
        canvas.width = window.innerWidth;
        canvas.height = window.innerHeight;
    }

    function draw() {
        ctx.clearRect(0, 0, canvas.width, canvas.height);
        particles.forEach((p) => {
            p.y -= p.s / canvas.height;
            if (p.y < -0.05) p.y = 1.05;
            const x = p.x * canvas.width;
            const y = p.y * canvas.height;
            const gradient = ctx.createRadialGradient(x, y, 0, x, y, p.r * 5);
            gradient.addColorStop(0, "rgba(0,229,255,0.55)");
            gradient.addColorStop(1, "rgba(0,229,255,0)");
            ctx.fillStyle = gradient;
            ctx.beginPath();
            ctx.arc(x, y, p.r * 5, 0, Math.PI * 2);
            ctx.fill();
        });
        if (!document.hidden) requestAnimationFrame(draw);
        else setTimeout(draw, 1000);
    }

    if (COUNT === 0) return;
    resize();
    draw();
    window.addEventListener("resize", resize);
}

function initRevealAnimations() {
    const observer = new IntersectionObserver((entries) => {
        entries.forEach((entry) => {
            if (entry.isIntersecting) { entry.target.classList.add("is-visible"); observer.unobserve(entry.target); }
        });
    }, { threshold: 0.16 });

    document.querySelectorAll(".reveal").forEach((el) => observer.observe(el));
}

function initTiltCards() {
    if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;
    if (window.matchMedia('(hover: none), (pointer: coarse)').matches) return;
    document.querySelectorAll(".tilt-card").forEach((card) => {
        card.addEventListener("mousemove", (event) => {
            const rect = card.getBoundingClientRect();
            const x = event.clientX - rect.left;
            const y = event.clientY - rect.top;
            const rotateY = ((x / rect.width) - 0.5) * 12;
            const rotateX = ((y / rect.height) - 0.5) * -12;
            card.style.transform = `perspective(900px) rotateX(${rotateX}deg) rotateY(${rotateY}deg) translateY(-8px)`;
        });

        card.addEventListener("mouseleave", () => {
            card.style.transform = "";
        });
    });
}

function initTankScene() {
    const mount = document.getElementById("tankScene");
    if (!mount || typeof THREE === "undefined") return;
    if (window.matchMedia('(prefers-reduced-motion: reduce)').matches) return;

    const scene = new THREE.Scene();
    const camera = new THREE.PerspectiveCamera(45, mount.clientWidth / mount.clientHeight, 0.1, 100);
    camera.position.set(0, 2.2, 7);

    const renderer = new THREE.WebGLRenderer({ alpha: true, antialias: true });
    renderer.setSize(mount.clientWidth, mount.clientHeight);
    renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
    mount.appendChild(renderer.domElement);

    const group = new THREE.Group();
    scene.add(group);

    const glassMaterial = new THREE.MeshPhysicalMaterial({
        color: 0x00e5ff,
        transparent: true,
        opacity: 0.18,
        roughness: 0.12,
        metalness: 0.05,
        transmission: 0.5
    });

    const waterMaterial = new THREE.MeshStandardMaterial({
        color: 0x28f5c6,
        transparent: true,
        opacity: 0.62,
        emissive: 0x063f47,
        roughness: 0.25
    });

    const tank = new THREE.Mesh(new THREE.BoxGeometry(2.2, 3.2, 2.2), glassMaterial);
    const water = new THREE.Mesh(new THREE.BoxGeometry(2.02, 1.9, 2.02), waterMaterial);
    water.position.y = -0.52;
    group.add(tank, water);

    const pipeMaterial = new THREE.MeshStandardMaterial({ color: 0x00e5ff, emissive: 0x003b48 });
    const pipe = new THREE.Mesh(new THREE.CylinderGeometry(0.12, 0.12, 4.2, 32), pipeMaterial);
    pipe.rotation.z = Math.PI / 2;
    pipe.position.set(0, -2.05, 0);
    group.add(pipe);

    const ringMaterial = new THREE.MeshBasicMaterial({ color: 0x00e5ff, transparent: true, opacity: 0.34 });
    for (let i = 0; i < 3; i += 1) {
        const ring = new THREE.Mesh(new THREE.TorusGeometry(1.65 + i * 0.45, 0.01, 8, 96), ringMaterial);
        ring.rotation.x = Math.PI / 2;
        ring.position.y = -1.75;
        group.add(ring);
    }

    scene.add(new THREE.AmbientLight(0xffffff, 1.3));
    const light = new THREE.PointLight(0x00e5ff, 3.4, 12);
    light.position.set(3, 4, 5);
    scene.add(light);

    function animate(time) {
        group.rotation.y = Math.sin(time * 0.0007) * 0.32;
        group.rotation.x = Math.sin(time * 0.0005) * 0.08;
        water.scale.y = 1 + Math.sin(time * 0.002) * 0.035;
        renderer.render(scene, camera);
        requestAnimationFrame(animate);
    }

    animate(0);

    window.addEventListener("resize", () => {
        camera.aspect = mount.clientWidth / mount.clientHeight;
        camera.updateProjectionMatrix();
        renderer.setSize(mount.clientWidth, mount.clientHeight);
    });
}

let landingChart = null;

function initRealtimeChart() {
    const canvas = document.getElementById("realtimeChart");
    if (!canvas || typeof Chart === "undefined") return;

    // No invented series: the chart starts empty and only real
    // /api/web/current points are appended by refreshLandingData().
    const labels = [];
    const level = [];
    const quality = [];

    landingChart = new Chart(canvas, {
        type: "line",
        data: {
            labels,
            datasets: [
                {
                    label: "Water Level (%)",
                    data: level,
                    borderColor: "#00e5ff",
                    backgroundColor: "rgba(0,229,255,0.12)",
                    tension: 0.42,
                    fill: true,
                    pointRadius: 0
                },
                {
                    label: "Quality Score (%)",
                    data: quality,
                    borderColor: "#28f5c6",
                    backgroundColor: "rgba(40,245,198,0.10)",
                    tension: 0.42,
                    fill: true,
                    pointRadius: 0
                }
            ]
        },
        options: {
            responsive: true,
            maintainAspectRatio: false,
            animation: { duration: window.matchMedia('(prefers-reduced-motion: reduce)').matches ? 0 : 450 },
            plugins: {
                legend: { position: 'top', labels: { color: "#ccecff", boxWidth: 12, font: { size: 11 } } }
            },
            scales: {
                x: { display: false },
                y: { 
                    min: 0, 
                    max: 100,
                    ticks: { color: "#9bb7d7", font: { size: 10 } }, 
                    grid: { color: "rgba(155,183,215,0.08)" } 
                }
            }
        }
    });
}

function updatePumpUI(isOn) {
    const button = document.getElementById("pumpToggle");
    const text = document.getElementById("pumpSwitchText");
    const flow = document.getElementById("pumpFlow");
    const pumpStateMeta = document.getElementById("pumpStateMeta");
    const cardPump = document.getElementById("cardPump");

    if (button) button.classList.toggle("is-on", isOn);
    if (flow) flow.classList.toggle("is-active", isOn);
    if (text) text.textContent = isOn ? "PUMP ON" : "PUMP OFF";
    if (pumpStateMeta) pumpStateMeta.textContent = isOn ? "ON" : "OFF";
    if (cardPump) cardPump.textContent = isOn ? "ON" : "OFF";
}

function initPumpSwitch() {
    const button = document.getElementById("pumpToggle");
    if (!button) return;

    button.addEventListener("click", () => {
        // Local preview only — this legacy landing switch sends no pump
        // command (real control lives in the portal Pump Control page).
        const currentlyOn = button.classList.contains("is-on");
        updatePumpUI(!currentlyOn);
        button.setAttribute("aria-pressed", String(!currentlyOn));
    });
}

async function refreshLandingData() {
    let timeout;
    try {
        const controller = new AbortController();
        timeout = setTimeout(() => controller.abort(), 15000);
        const response = await fetch("/api/web/current", { signal: controller.signal });
        clearTimeout(timeout);
        if (!response.ok) return;
        const data = await response.json();
        const sensors = data.sensors || {};
        const ml = {
            status: data.ml?.status || "Unknown",
            prediction: data.ml?.prediction || "Unknown",
            confidence: (typeof data.ml?.confidence === "number") ? data.ml.confidence : null
        };
        const conn = data.connections || {};

        const num = (v) => (typeof v === "number" && Number.isFinite(v)) ? v : null;
        const wl = num(sensors.water_level);
        const waterLevel = wl == null ? null : Math.round(wl);
        setText("heroLevel", waterLevel == null ? "—" : `${waterLevel}%`);
        setText("heroTankReadout", waterLevel == null ? "—" : `${waterLevel}%`);
        setText("cardWaterLevel", waterLevel == null ? "—" : `${waterLevel}%`);
        setText("cardQuality", num(sensors.quality_score) == null ? "—" : `${Math.round(sensors.quality_score)}%`);
        setText("cardTds", num(sensors.tds_ppm) == null ? "—" : `${Math.round(sensors.tds_ppm)} ppm`);
        setText("cardTurbidity", num(sensors.turbidity_ntu) == null ? "—" : `${Number(sensors.turbidity_ntu).toFixed(1)} NTU`);
        setText("cardTemperature", sensors.temperature_c == null ? "—" : `${Number(sensors.temperature_c).toFixed(1)} C`);
        
        // Update Pump
        updatePumpUI(sensors.pump_state);

        // Update ML
        setText("cardMl", ml.status);
        setText("cardAnomaly", ml.prediction);
        setText("mlStatusText", ml.status);
        const conf = ml.confidence == null ? null : Math.round(ml.confidence);
        setText("mlConfidenceText", conf == null ? "—" : `${conf}%`);
        setText("mlConfidenceTextSmall", conf == null ? "—" : `${conf}%`);
        
        const normalRow = document.getElementById("mlStatusNormal");
        const anomalyRow = document.getElementById("mlStatusAnomaly");
        if (normalRow) normalRow.style.display = (ml.status === "Normal") ? "flex" : "none";
        if (anomalyRow) anomalyRow.style.display = (ml.status !== "Normal") ? "flex" : "none";
        
        const ring = document.getElementById("confidenceRing");
        if (ring) {
            ring.style.background = conf == null
                ? "rgba(255,255,255,0.08)"
                : `conic-gradient(var(--cyan) 0 ${conf}%, rgba(255,255,255,0.08) ${conf}% 100%)`;
        }

        // Update Cloud Connection
        const cardCloud = document.getElementById("cardCloud");
        if (cardCloud) {
            const landingCloudOnline = Boolean(conn.cloud_online);
            cardCloud.textContent = landingCloudOnline ? "Online" : "Offline";
            const statusEl = cardCloud.nextElementSibling;
            if (statusEl) {
                statusEl.className = `card-status ${landingCloudOnline ? 'normal-dot' : 'anomaly-dot'}`;
            }
        }

        const heroTankFill = document.getElementById("heroTankFill");
        if (heroTankFill) heroTankFill.style.height = waterLevel == null ? '0%' : `${Math.max(4, Math.min(100, waterLevel))}%`;

        // Update Chart
        if (landingChart && data.data_available && data.sensors) {
            const now = new Date().toLocaleTimeString('en-US', { timeZone: 'Asia/Karachi', hour: '2-digit', minute: '2-digit', second: '2-digit' });
            landingChart.data.labels.push(now);
            landingChart.data.datasets[0].data.push(waterLevel); // null = gap, not fake 0
            landingChart.data.datasets[1].data.push(
                sensors.quality_score == null ? null : Math.round(sensors.quality_score));
            while (landingChart.data.labels.length > 18) {
                landingChart.data.labels.shift();
                landingChart.data.datasets[0].data.shift();
                landingChart.data.datasets[1].data.shift();
            }
            landingChart.update('none');
        }
    } catch (_) {
        // Keep demo values when the local API is unavailable.
    } finally {
        if (timeout) clearTimeout(timeout);
    }
}

function setText(id, value) {
    const el = document.getElementById(id);
    if (el) el.textContent = value;
}
