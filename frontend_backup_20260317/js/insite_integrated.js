const INDEX_PATH = "/";

const state = {
    app: null,
    tab: "summary",
    liveNeighborhood: null,
    liveScorecard: null,
    centerFetchTimer: null,
    lastFetchKey: "",
    lastFetchAt: 0,
};

function esc(v) {
    return String(v ?? "").replace(/[&<>"']/g, (c) => ({
        "&": "&amp;",
        "<": "&lt;",
        ">": "&gt;",
        '"': "&quot;",
        "'": "&#39;",
    }[c]));
}

function pct(v) {
    const n = Number(v);
    if (!Number.isFinite(n)) return "—";
    return `${Math.round(n)}%`;
}

function num(v) {
    const n = Number(v);
    if (!Number.isFinite(n)) return "—";
    return `${Math.round(n)}`;
}

function km(m) {
    const n = Number(m);
    if (!Number.isFinite(n)) return "—";
    return `${(n / 1000).toFixed(1)} km`;
}

function usd(v) {
    const n = Number(v);
    if (!Number.isFinite(n) || n <= 0) return "—";
    return `$${n.toLocaleString()}`;
}

function loadScript(src, isModule = false) {
    return new Promise((resolve, reject) => {
        const s = document.createElement("script");
        s.src = src;
        if (isModule) s.type = "module";
        s.onload = resolve;
        s.onerror = reject;
        document.body.appendChild(s);
    });
}

async function mountWalkMapsShell() {
    const html = await fetch(INDEX_PATH).then((r) => r.text());
    const doc = new DOMParser().parseFromString(html, "text/html");
    const nodes = Array.from(doc.body.children);

    document.body.innerHTML = "";
    nodes
        .filter((n) => n.tagName.toLowerCase() !== "script")
        .forEach((n) => document.body.appendChild(n.cloneNode(true)));

    await loadScript("/dist/controls.bundle.js");
    await loadScript("/dist/app.bundle.js", true);
}

function panelMarkup() {
    return `
    <aside id="insite-intel" class="insite-intel" aria-label="Insite intelligence dashboard">
        <header class="ii-head">
            <h2 class="ii-title">Insite Intelligence</h2>
            <p class="ii-sub">WalkMaps routing with neighborhood context</p>
        </header>
        <div class="ii-tabs">
            <button class="ii-tab active" data-tab="summary">Summary</button>
            <button class="ii-tab" data-tab="neighborhood">Neighborhood</button>
            <button class="ii-tab" data-tab="mobility">Mobility</button>
        </div>
        <div class="ii-body">
            <section class="ii-pane active" data-pane="summary"></section>
            <section class="ii-pane" data-pane="neighborhood"></section>
            <section class="ii-pane" data-pane="mobility"></section>
        </div>
    </aside>`;
}

function getNeighborhood() {
    const fromRoute = state.app?.currentRoutes?.neighborhood || null;
    return fromRoute || state.liveNeighborhood;
}

function getInsiteScores() {
    return state.liveScorecard?.insite_scores || null;
}

function getSelectedRoute() {
    const routes = state.app?.currentRoutes?.routes || [];
    if (!routes.length) return null;
    const idx = state.app?.selectedRouteIndex ?? 0;
    return routes[idx] || routes[0];
}

function render() {
    const summaryPane = document.querySelector('[data-pane="summary"]');
    const neighborhoodPane = document.querySelector('[data-pane="neighborhood"]');
    const mobilityPane = document.querySelector('[data-pane="mobility"]');
    if (!summaryPane || !neighborhoodPane || !mobilityPane) return;

    const r = getSelectedRoute();
    const n = getNeighborhood() || {};
    const scorecard = getInsiteScores();
    const vibeTags = (n.vibe_tags || n.vibe?.tags || []);

    if (!r) {
        summaryPane.innerHTML = `<div class="ii-empty">Find a route to unlock integrated insights.</div>`;
    } else {
        summaryPane.innerHTML = `
            <div class="ii-grid">
                <article class="ii-metric"><div class="ii-metric-label">Distance</div><div class="ii-metric-value">${km(r.distance_m)}</div></article>
                <article class="ii-metric"><div class="ii-metric-label">ETA</div><div class="ii-metric-value">${num(r.duration_min)} min</div></article>
                <article class="ii-metric"><div class="ii-metric-label">Route Type</div><div class="ii-metric-value">${esc(r.route_type || "balanced")}</div></article>
                <article class="ii-metric"><div class="ii-metric-label">Composite</div><div class="ii-metric-value">${pct(r.composite_score)}</div></article>
            </div>
            <div class="ii-ring-row">
                <div>
                    <div class="ii-ring" style="--p:${Math.max(0, Math.min(100, Number(r.avg_shade_percent || 0)))};--c:var(--accent-green)">
                        <span class="ii-ring-val">${pct(r.avg_shade_percent)}</span>
                    </div>
                    <div class="ii-ring-name">Shade</div>
                </div>
                <div>
                    <div class="ii-ring" style="--p:${Math.max(0, Math.min(100, Number(r.safety_percent || 0)))};--c:var(--accent-blue)">
                        <span class="ii-ring-val">${pct(r.safety_percent)}</span>
                    </div>
                    <div class="ii-ring-name">Safety</div>
                </div>
                <div>
                    <div class="ii-ring" style="--p:${Math.max(0, Math.min(100, Number(n.pulse_score || 0)))};--c:var(--accent-amber)">
                        <span class="ii-ring-val">${num(n.pulse_score)}</span>
                    </div>
                    <div class="ii-ring-name">Pulse</div>
                </div>
            </div>`;
    }

    if (scorecard) {
        summaryPane.insertAdjacentHTML("beforeend", `
            <div class="ii-scorecards">
                <article class="ii-score-row">
                    <div class="ii-score-head"><span>Opportunity</span><strong>${num(scorecard.opportunity)}</strong></div>
                    <div class="ii-score-track"><div class="ii-score-fill" style="width:${Math.max(0, Math.min(100, scorecard.opportunity))}%"></div></div>
                </article>
                <article class="ii-score-row">
                    <div class="ii-score-head"><span>Movement</span><strong>${num(scorecard.movement)}</strong></div>
                    <div class="ii-score-track"><div class="ii-score-fill" style="width:${Math.max(0, Math.min(100, scorecard.movement))}%"></div></div>
                </article>
                <article class="ii-score-row">
                    <div class="ii-score-head"><span>Vitality</span><strong>${num(scorecard.vitality)}</strong></div>
                    <div class="ii-score-track"><div class="ii-score-fill" style="width:${Math.max(0, Math.min(100, scorecard.vitality))}%"></div></div>
                </article>
            </div>
        `);
    }

    neighborhoodPane.innerHTML = `
        <div class="ii-list">
            <div class="ii-row"><span>Walk Score</span><strong>${num(n.walk_score || n.walkability?.walk_score)}</strong></div>
            <div class="ii-row"><span>ZIP / ZCTA</span><strong>${esc(n.zcta || state.liveNeighborhood?.zcta || "—")}</strong></div>
            <div class="ii-row"><span>Median Income</span><strong>${usd(n.median_income || n.census?.median_income)}</strong></div>
            <div class="ii-row"><span>Transit Commute</span><strong>${pct(n.transit_commute_pct || n.census?.commute?.transit_pct)}</strong></div>
        </div>
        ${vibeTags.length ? `<div class="ii-vibes">${vibeTags.map((t) => `<span class="ii-tag">${esc(t)}</span>`).join("")}</div>` : `<div class="ii-empty" style="margin-top:8px;">No vibe tags yet — move the map or find a route.</div>`}
    `;

    mobilityPane.innerHTML = `
        <div class="ii-list">
            <div class="ii-row"><span>Mode</span><strong>${esc(window.Controls?.mode || "pedestrian")}</strong></div>
            <div class="ii-row"><span>Bike Support</span><strong>${pct(r?.bike_score_percent)}</strong></div>
            <div class="ii-row"><span>Walk Commute</span><strong>${pct(n.walk_commute_pct || n.census?.commute?.walk_pct)}</strong></div>
            <div class="ii-row"><span>Bike Commute</span><strong>${pct(n.bike_commute_pct || n.census?.commute?.bike_pct)}</strong></div>
            <div class="ii-row"><span>Car-light Living</span><strong>${num(scorecard?.car_light_living)}</strong></div>
            <div class="ii-row"><span>Stability</span><strong>${num(scorecard?.stability)}</strong></div>
        </div>
        <div class="ii-empty" style="margin-top:8px;">WalkMaps routes stay primary. This layer adds neighborhood intelligence from Insite.</div>
    `;
}

function setupTabs() {
    document.querySelectorAll(".ii-tab").forEach((btn) => {
        btn.addEventListener("click", () => {
            state.tab = btn.dataset.tab;
            document.querySelectorAll(".ii-tab").forEach((b) => b.classList.toggle("active", b === btn));
            document.querySelectorAll(".ii-pane").forEach((p) => p.classList.toggle("active", p.dataset.pane === state.tab));
        });
    });
}

function setupToggle() {
    const topbar = document.querySelector(".floating-topbar");
    const sidebarBtn = document.getElementById("sidebar-toggle");
    if (!topbar || !sidebarBtn) return;

    const btn = document.createElement("button");
    btn.id = "insite-intel-toggle";
    btn.className = "insite-intel-toggle glass-float";
    btn.setAttribute("aria-label", "Toggle Insite intelligence");
    btn.innerHTML = `<i data-lucide="radar"></i>`;
    sidebarBtn.insertAdjacentElement("afterend", btn);

    const panel = document.getElementById("insite-intel");
    btn.addEventListener("click", () => panel?.classList.toggle("open"));
}

async function fetchNeighborhoodAtCenter() {
    try {
        const center = state.app?.map?.getCenter?.();
        if (!center) return;
        const lat = center.lat();
        const lng = center.lng();
        const key = `${lat.toFixed(3)},${lng.toFixed(3)}`;
        const now = Date.now();
        if (state.lastFetchKey === key && now - state.lastFetchAt < 8000) return;
        state.lastFetchKey = key;
        state.lastFetchAt = now;
        const res = await fetch(`/api/neighborhood/insite-scorecard?lat=${lat}&lng=${lng}`);
        if (!res.ok) return;
        const data = await res.json();
        state.liveScorecard = data;
        state.liveNeighborhood = {
            zcta: data.zcta,
            walk_score: data.walkability?.walk_score,
            pulse_score: data.vibe?.pulse_score,
            vibe_tags: data.vibe?.tags || [],
            median_income: data.census?.median_income,
            transit_commute_pct: data.census?.commute?.transit_pct,
            walk_commute_pct: data.census?.commute?.walk_pct,
            bike_commute_pct: data.census?.commute?.bike_pct,
            census: data.census || {},
            walkability: data.walkability || {},
            vibe: data.vibe || {},
        };
        render();
    } catch {
        // no-op
    }
}

function setupMapSync() {
    const bind = () => {
        const app = state.app;
        if (!app?.map || !window.google?.maps?.event) return false;
        app.map.addListener("idle", () => {
            clearTimeout(state.centerFetchTimer);
            state.centerFetchTimer = setTimeout(fetchNeighborhoodAtCenter, 400);
        });
        return true;
    };
    if (bind()) return;
    const poll = setInterval(() => {
        if (bind()) clearInterval(poll);
    }, 300);
    setTimeout(() => clearInterval(poll), 12000);
}

function attachIntelPanel() {
    document.body.insertAdjacentHTML("beforeend", panelMarkup());
    document.body.classList.add("insite-integrated-ready");
    setupToggle();
    setupTabs();
    render();

    setInterval(render, 1200);
}

async function waitForApp() {
    for (let i = 0; i < 80; i++) {
        if (window.App && window.App.init) return window.App;
        await new Promise((r) => setTimeout(r, 100));
    }
    return null;
}

async function init() {
    await mountWalkMapsShell();
    state.app = await waitForApp();
    if (state.app && !state.app.map && typeof state.app.init === "function") {
        state.app.init();
    }
    attachIntelPanel();
    setupMapSync();
    await fetchNeighborhoodAtCenter();
    if (window.lucide) lucide.createIcons();
}

init();
