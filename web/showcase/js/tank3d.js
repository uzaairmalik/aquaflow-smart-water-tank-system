/* AquaFlow Showcase — lightweight Three.js 3D water tank (2026-11-16).
 *
 * The hero already has a CSS tank (.water-tank-mockup); this file adds a
 * real 3D tank beside it and swaps it in ONLY when everything works:
 * Three.js loads from the CDN (8 s timeout, non-blocking) AND the
 * browser creates a WebGL context. If either fails, this file does
 * nothing and the CSS tank stays — the page never breaks on a missing
 * CDN or a no-WebGL browser. prefers-reduced-motion renders one static
 * frame (no auto-rotate, no animation loop). Drag rotates the tank.
 * Level follows the gauge via window.AquaFlowSetTankLevel, called from
 * renderDashboardUI() in app.js; the starting level is the canonical
 * last real reading, 45.4%.
 */
(function () {
    'use strict';

    var CDN_URL = 'https://cdn.jsdelivr.net/npm/three@0.160.0/build/three.min.js';
    var CDN_TIMEOUT_MS = 8000;
    var CANONICAL_LEVEL = 45.4;

    var wrap = null;
    var mockup = null;
    var renderer = null;
    var scene = null;
    var camera = null;
    var tankGroup = null;
    var waterMesh = null;
    var waterTop = null;
    var hudLevel = null;
    var targetLevel = CANONICAL_LEVEL;
    var currentLevel = CANONICAL_LEVEL;
    var targetRotY = -0.55;
    var rotY = -0.55;
    var dragging = false;
    var lastPointerX = 0;
    var rafId = null;
    var reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    var onScreen = true;      // IntersectionObserver: pause the idle spin offscreen
    var userRotated = false;  // after a manual drag, stop auto-rotating away
    var lastHudLevel = null;

    // Interior of the glass tank, in scene units (tank is 2.6 tall).
    var TANK_INNER_HEIGHT = 2.4;
    var TANK_BASE_Y = 0.12;

    function waterHeightFor(levelPct) {
        return Math.max(0.02, (TANK_INNER_HEIGHT * Math.max(0, Math.min(100, levelPct))) / 100);
    }

    function applyLevel(levelPct) {
        var h = waterHeightFor(levelPct);
        if (waterMesh) {
            waterMesh.scale.y = h;
            waterMesh.position.y = TANK_BASE_Y + h / 2;
        }
        if (waterTop) waterTop.position.y = TANK_BASE_Y + h + 0.005;
        var label = Number(levelPct).toFixed(1) + '%';
        if (hudLevel && label !== lastHudLevel) {
            lastHudLevel = label;
            hudLevel.textContent = label;
            if (wrap) wrap.setAttribute('aria-label',
                '3D simulated tank showing the last real reading, ' + label +
                ', from 08 Oct 2026. Sensor offline. Drag, or use the left and right arrow keys, to rotate.');
        }
    }

    function renderOnce() {
        if (!renderer || !scene || !camera) return;
        if (tankGroup) tankGroup.rotation.y = rotY;
        applyLevel(currentLevel);
        renderer.render(scene, camera);
    }

    function animate() {
        rafId = null;
        if (!renderer) return;
        // Ease the water toward the gauge level; ease rotation toward
        // the drag target (plus a slow idle spin, unless reduced motion).
        currentLevel += (targetLevel - currentLevel) * 0.08;
        if (Math.abs(targetLevel - currentLevel) < 0.05) currentLevel = targetLevel;
        if (!dragging && !reducedMotion && !userRotated) targetRotY += 0.0018;
        rotY += (targetRotY - rotY) * 0.08;
        renderOnce();
        if (Math.abs(targetLevel - currentLevel) > 0.05 || Math.abs(targetRotY - rotY) > 0.0005 || (!dragging && !reducedMotion && !userRotated && onScreen && !document.hidden)) {
            rafId = requestAnimationFrame(animate);
        }
    }

    function kickAnimation() {
        if (!renderer) return; // no 3D scene — never spin an idle loop
        if (reducedMotion) { rotY = targetRotY; renderOnce(); return; }
        if (rafId === null) rafId = requestAnimationFrame(animate);
    }

    function buildScene() {
        var THREE = window.THREE;
        var w = wrap.clientWidth || 320;
        var h = wrap.clientHeight || 440;

        renderer = new THREE.WebGLRenderer({ antialias: true, alpha: true });
        renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
        renderer.setSize(w, h);
        wrap.appendChild(renderer.domElement);

        scene = new THREE.Scene();
        camera = new THREE.PerspectiveCamera(38, w / h, 0.1, 100);
        camera.position.set(0, 1.7, 5.4);
        camera.lookAt(0, 1.15, 0);

        scene.add(new THREE.AmbientLight(0xdbeafe, 0.85));
        var key = new THREE.DirectionalLight(0xffffff, 0.9);
        key.position.set(2.5, 4, 3);
        scene.add(key);
        var rim = new THREE.DirectionalLight(0x22d3ee, 0.5);
        rim.position.set(-3, 1.5, -2);
        scene.add(rim);

        tankGroup = new THREE.Group();
        scene.add(tankGroup);

        // Glass shell: open cylinder, faint blue, double-sided.
        var glass = new THREE.Mesh(
            new THREE.CylinderGeometry(1.15, 1.15, 2.6, 48, 1, true),
            new THREE.MeshPhongMaterial({ color: 0x9fd8ff, transparent: true, opacity: 0.16, side: THREE.DoubleSide, shininess: 90, specular: 0x99ccff })
        );
        glass.position.y = 1.42;
        tankGroup.add(glass);

        // Rim + base plinth so the tank reads as a vessel, not a tube.
        var rimRing = new THREE.Mesh(
            new THREE.TorusGeometry(1.15, 0.045, 12, 64),
            new THREE.MeshPhongMaterial({ color: 0x22d3ee, shininess: 100, specular: 0xffffff })
        );
        rimRing.rotation.x = Math.PI / 2;
        rimRing.position.y = 2.72;
        tankGroup.add(rimRing);
        var base = new THREE.Mesh(
            new THREE.CylinderGeometry(1.22, 1.28, 0.14, 48),
            new THREE.MeshPhongMaterial({ color: 0x0b2545, shininess: 40 })
        );
        base.position.y = 0.05;
        tankGroup.add(base);
        var floor = new THREE.Mesh(
            new THREE.CircleGeometry(1.15, 48),
            new THREE.MeshPhongMaterial({ color: 0x123a5c, transparent: true, opacity: 0.6 })
        );
        floor.rotation.x = -Math.PI / 2;
        floor.position.y = 0.12;
        tankGroup.add(floor);

        // Water: unit-height cylinder, scaled to the level; top disc is
        // the visible surface.
        waterMesh = new THREE.Mesh(
            new THREE.CylinderGeometry(1.02, 1.02, 1, 48),
            new THREE.MeshPhongMaterial({ color: 0x0ea5e9, transparent: true, opacity: 0.85, shininess: 70 })
        );
        tankGroup.add(waterMesh);
        waterTop = new THREE.Mesh(
            new THREE.CircleGeometry(1.02, 48),
            new THREE.MeshPhongMaterial({ color: 0x38bdf8, transparent: true, opacity: 0.95, shininess: 110 })
        );
        waterTop.rotation.x = -Math.PI / 2;
        tankGroup.add(waterTop);

        // Quarter-level tick rings, matching the CSS tank's ruler.
        [0.25, 0.5, 0.75].forEach(function (frac) {
            var tick = new THREE.Mesh(
                new THREE.TorusGeometry(1.16, 0.008, 8, 64),
                new THREE.MeshBasicMaterial({ color: 0x22d3ee, transparent: true, opacity: 0.35 })
            );
            tick.rotation.x = Math.PI / 2;
            tick.position.y = TANK_BASE_Y + TANK_INNER_HEIGHT * frac;
            tankGroup.add(tick);
        });

        applyLevel(currentLevel);

        // Drag to rotate (horizontal pointer movement only; vertical
        // scrolling still works via touch-action: pan-y in CSS).
        wrap.addEventListener('pointerdown', function (e) {
            dragging = true;
            userRotated = true;
            lastPointerX = e.clientX;
            try { wrap.setPointerCapture(e.pointerId); } catch (err) { /* mouse without capture still drags */ }
        });
        // Keyboard equivalent of dragging (the wrap is focusable).
        wrap.addEventListener('keydown', function (e) {
            if (e.key === 'ArrowLeft' || e.key === 'ArrowRight') {
                e.preventDefault();
                userRotated = true;
                targetRotY += e.key === 'ArrowLeft' ? -0.35 : 0.35;
                kickAnimation();
            } else if (e.key === 'Home') {
                e.preventDefault();
                targetRotY = -0.55;
                kickAnimation();
            }
        });
        // If the GPU context is lost, fall back to the CSS tank instead
        // of leaving a blank card in the hero.
        renderer.domElement.addEventListener('webglcontextlost', function (e) {
            e.preventDefault();
            wrap.hidden = true;
            if (mockup) mockup.style.display = '';
            renderer = null;
        });
        // Pause the idle spin when the hero is offscreen or the tab hidden.
        if ('IntersectionObserver' in window) {
            new IntersectionObserver(function (entries) {
                onScreen = entries[0].isIntersecting;
                if (onScreen) kickAnimation();
            }).observe(wrap);
        }
        document.addEventListener('visibilitychange', function () {
            if (!document.hidden) kickAnimation();
        });
        wrap.addEventListener('pointermove', function (e) {
            if (!dragging) return;
            targetRotY += (e.clientX - lastPointerX) * 0.006;
            lastPointerX = e.clientX;
            kickAnimation();
        });
        var endDrag = function () { dragging = false; kickAnimation(); };
        wrap.addEventListener('pointerup', endDrag);
        wrap.addEventListener('pointercancel', endDrag);

        if ('ResizeObserver' in window) {
            new ResizeObserver(function () {
                var nw = wrap.clientWidth || 320;
                var nh = wrap.clientHeight || 440;
                renderer.setSize(nw, nh);
                camera.aspect = nw / nh;
                camera.updateProjectionMatrix();
                renderOnce();
            }).observe(wrap);
        }
    }

    function init() {
        wrap = document.getElementById('tank3dWrap');
        mockup = document.querySelector('.water-tank-mockup');
        hudLevel = document.getElementById('tank3dLevel');
        if (!wrap || !mockup || typeof window.THREE === 'undefined') return;
        try {
            buildScene();
        } catch (err) {
            // No WebGL context (or any scene error): leave the CSS tank.
            console.warn('3D tank unavailable, keeping CSS tank:', err);
            if (renderer) { try { renderer.dispose(); } catch (e) { /* ignore */ } }
            renderer = null;
            return;
        }
        // Swap in: hide the CSS tank, show the 3D one.
        mockup.style.display = 'none';
        wrap.hidden = false;
        if (reducedMotion) renderOnce();
        else kickAnimation();
    }

    // Called by app.js renderDashboardUI() on every gauge update.
    // Guarded there, so a missing/failed 3D scene is a no-op.
    window.AquaFlowSetTankLevel = function (pct) {
        var v = Number(pct);
        if (!Number.isFinite(v)) return;
        targetLevel = Math.max(0, Math.min(100, v));
        if (reducedMotion) {
            currentLevel = targetLevel;
            renderOnce();
        } else {
            kickAnimation();
        }
    };

    function loadThree() {
        if (typeof window.THREE !== 'undefined') { init(); return; }
        var script = document.createElement('script');
        var done = false;
        var timer = setTimeout(function () {
            if (!done) { done = true; /* CDN too slow — keep the CSS tank. */ }
        }, CDN_TIMEOUT_MS);
        script.onload = function () {
            if (done) return;
            done = true;
            clearTimeout(timer);
            init();
        };
        script.onerror = function () {
            if (done) return;
            done = true;
            clearTimeout(timer);
            // CDN unreachable — the CSS tank stays. Nothing else to do.
        };
        script.src = CDN_URL;
        document.head.appendChild(script);
    }

    if (document.readyState === 'loading') {
        document.addEventListener('DOMContentLoaded', loadThree);
    } else {
        loadThree();
    }
})();
