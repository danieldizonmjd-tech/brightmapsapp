import { state, el } from "./state.js";
import { apiFetch } from "./api.js";
import { clamp, escapeHtml, prefersReducedMotion, safeJson } from "./lib.js";
import { toast, setHud, setLoading } from "./ui.js";
import { startNavigation } from "./navigation.js";
import { hapticSelection, hapticSuccess } from "./haptics.js";

// ── Route response cache ─────────────────────────────────────────
const _routeCache = new Map();
const _CACHE_MAX = 12;
const _CACHE_TTL_MS = 90_000;

function _routeCacheKey(body) {
  return [
    body.start_lat.toFixed(5), body.start_lng.toFixed(5),
    body.end_lat.toFixed(5), body.end_lng.toFixed(5),
    body.mode,
    body.departure_time?.slice(0, 16),
    body.include_transit ? "1" : "0",
  ].join("|");
}

function _routeCacheGet(key) {
  const entry = _routeCache.get(key);
  if (!entry) return null;
  if (Date.now() - entry.ts > _CACHE_TTL_MS) { _routeCache.delete(key); return null; }
  return entry.data;
}

function _routeCacheSet(key, data) {
  if (_routeCache.size >= _CACHE_MAX) {
    const oldest = _routeCache.keys().next().value;
    _routeCache.delete(oldest);
  }
  _routeCache.set(key, { data, ts: Date.now() });
}

function departureISO() {
  const raw = el.depart.value;
  if (raw) {
    const d = new Date(raw);
    if (Number.isFinite(d.getTime())) return d.toISOString();
  }
  return new Date().toISOString();
}

function clearPulse() {
  if (state.activePulseLine) {
    state.activePulseLine.setMap(null);
    state.activePulseLine = null;
  }
  if (state.pulseTimer) { clearInterval(state.pulseTimer); state.pulseTimer = null; }
}

function syncRouteResultsChrome() {
  document.body.classList.toggle("wm-route-results-active", !!el.results && !el.results.hidden);
}

export function hideRouteResults() {
  if (!el.results) return;
  el.results.hidden = true;
  syncRouteResultsChrome();
}

export function clearRoutesUiAndMap() {
  // Remove Google Maps route polylines
  state.routeLines.forEach((pl) => { try { pl.setMap(null); } catch { /* already removed */ } });
  state.routeLines = [];
  clearPulse();
  state.routes = null;
  setHud("");
  hideRouteResults();
  el.cards.innerHTML = "";
}

// ── Human-language helpers ────────────────────────────────────────

function safetyLabel(pct) {
  if (pct < 40) return { text: "Low safety", color: "#ef4444" };
  if (pct < 60) return { text: "Moderately safe", color: "#f59e0b" };
  if (pct < 80) return { text: "Safe", color: "#10b981" };
  return { text: "Very safe", color: "#22c55e" };
}

function shadeLabel(pct) {
  if (pct < 20) return { text: "Exposed", color: "#ef4444" };
  if (pct < 50) return { text: "Partial shade", color: "#f59e0b" };
  if (pct < 75) return { text: "Well shaded", color: "#10b981" };
  return { text: "Heavily shaded", color: "#166534" };
}

function effortLabel(score) {
  if (score >= 75) return { text: "Easy, flat terrain", color: "#10b981" };
  if (score >= 45) return { text: "Some hills", color: "#f59e0b" };
  return { text: "Hilly, challenging", color: "#ef4444" };
}

function routeSummary(shade, safety, effort) {
  const parts = [];
  if (shade.text.includes("shaded") || shade.text === "Partial shade") parts.push(shade.text.toLowerCase());
  else parts.push(shade.text.toLowerCase());
  parts.push(safety.text.toLowerCase());
  if (effort.text.includes("flat")) parts.push("with gentle terrain");
  else if (effort.text.includes("hills")) parts.push("with moderate climbs");
  else parts.push("with challenging elevation");
  const sentence = parts[0].charAt(0).toUpperCase() + parts[0].slice(1);
  return `A ${sentence}, ${parts[1]} route ${parts[2]}.`;
}

// ── Route card scene SVGs (one per route type) ────────────────────
const _SCENES = {
  fastest: `<svg class="wm-card-scene" viewBox="0 0 280 48" fill="none"><path d="M0 48 C70 34 140 30 280 40 L280 48Z" fill="rgba(255,255,255,0.05)"/><line x1="18" y1="43" x2="42" y2="42.5" stroke="rgba(255,255,255,0.22)" stroke-width="1.5" stroke-linecap="round"/><line x1="62" y1="41.5" x2="86" y2="41" stroke="rgba(255,255,255,0.22)" stroke-width="1.5" stroke-linecap="round"/><line x1="106" y1="40.5" x2="130" y2="40" stroke="rgba(255,255,255,0.22)" stroke-width="1.5" stroke-linecap="round"/><line x1="150" y1="39.5" x2="174" y2="39" stroke="rgba(255,255,255,0.22)" stroke-width="1.5" stroke-linecap="round"/><line x1="194" y1="39" x2="218" y2="38.5" stroke="rgba(255,255,255,0.22)" stroke-width="1.5" stroke-linecap="round"/><line x1="238" y1="38.5" x2="262" y2="38" stroke="rgba(255,255,255,0.22)" stroke-width="1.5" stroke-linecap="round"/></svg>`,
  safest: `<svg class="wm-card-scene" viewBox="0 0 280 48" fill="none"><path d="M8 48 L8 30 L2 33 L8 19 L14 33 L8 30Z" fill="rgba(16,185,129,0.45)"/><path d="M36 48 L36 26 L28 30 L36 14 L44 30 L36 26Z" fill="rgba(16,185,129,0.4)"/><path d="M66 48 L66 30 L60 33 L66 20 L72 33 L66 30Z" fill="rgba(16,185,129,0.35)"/><path d="M98 48 L98 24 L90 28 L98 10 L106 28 L98 24Z" fill="rgba(16,185,129,0.45)"/><path d="M130 48 L130 30 L124 33 L130 20 L136 33 L130 30Z" fill="rgba(16,185,129,0.38)"/><path d="M162 48 L162 26 L154 30 L162 13 L170 30 L162 26Z" fill="rgba(16,185,129,0.42)"/><path d="M194 48 L194 30 L188 33 L194 20 L200 33 L194 30Z" fill="rgba(16,185,129,0.35)"/><path d="M228 48 L228 24 L220 28 L228 10 L236 28 L228 24Z" fill="rgba(16,185,129,0.45)"/><path d="M260 48 L260 30 L254 33 L260 20 L266 33 L260 30Z" fill="rgba(16,185,129,0.38)"/></svg>`,
  scenic: `<svg class="wm-card-scene" viewBox="0 0 280 48" fill="none"><path d="M0 48 L55 14 L85 30 L130 4 L170 26 L210 8 L250 22 L280 12 L280 48Z" fill="rgba(245,158,11,0.18)"/><path d="M0 48 L55 22 L85 36 L130 14 L170 32 L210 18 L250 30 L280 22 L280 48Z" fill="rgba(245,158,11,0.10)"/></svg>`,
  easiest: `<svg class="wm-card-scene" viewBox="0 0 280 48" fill="none"><path d="M0 48 Q55 18 112 32 Q168 46 222 22 Q252 8 280 28 L280 48Z" fill="rgba(139,92,246,0.2)"/><path d="M0 48 Q55 26 112 38 Q168 48 222 30 Q252 17 280 35 L280 48Z" fill="rgba(139,92,246,0.10)"/></svg>`,
  accessible: `<svg class="wm-card-scene" viewBox="0 0 280 48" fill="none"><path d="M0 42 Q140 36 280 40 L280 48 L0 48Z" fill="rgba(236,72,153,0.18)"/><path d="M5 43 Q140 38 275 41" stroke="rgba(236,72,153,0.4)" stroke-width="2" fill="none" stroke-dasharray="6,4"/></svg>`,
  balanced: `<svg class="wm-card-scene" viewBox="0 0 280 48" fill="none"><g fill="rgba(99,102,241,0.28)"><rect x="4" y="30" width="12" height="18"/><rect x="6" y="24" width="8" height="6"/><rect x="20" y="20" width="14" height="28"/><rect x="23" y="14" width="8" height="6"/><rect x="38" y="28" width="10" height="20"/><rect x="52" y="16" width="16" height="32"/><rect x="55" y="10" width="10" height="6"/><rect x="72" y="26" width="10" height="22"/><rect x="86" y="18" width="14" height="30"/><rect x="89" y="12" width="8" height="6"/><rect x="104" y="30" width="10" height="18"/><rect x="118" y="20" width="14" height="28"/><rect x="121" y="14" width="8" height="6"/><rect x="136" y="26" width="12" height="22"/><rect x="152" y="16" width="16" height="32"/><rect x="155" y="10" width="10" height="6"/><rect x="172" y="26" width="10" height="22"/><rect x="186" y="18" width="14" height="30"/><rect x="189" y="12" width="8" height="6"/><rect x="204" y="28" width="12" height="20"/><rect x="220" y="16" width="16" height="32"/><rect x="223" y="10" width="10" height="6"/><rect x="240" y="24" width="12" height="24"/><rect x="256" y="20" width="14" height="28"/><rect x="259" y="14" width="8" height="6"/></g></svg>`,
};
const _WAVE = `<svg class="wm-card-wave" viewBox="0 0 280 60" preserveAspectRatio="none"><path d="M0 22 C55 0 100 50 165 18 C215 -4 255 44 280 20 L280 60 L0 60Z" fill="#0f172a"/></svg>`;
const _ICON = {
  shade: `<svg width="13" height="13" viewBox="0 0 14 14" fill="none"><circle cx="7" cy="7" r="2.5" fill="currentColor"/><line x1="7" y1="0.5" x2="7" y2="2.5" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/><line x1="7" y1="11.5" x2="7" y2="13.5" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/><line x1="0.5" y1="7" x2="2.5" y2="7" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/><line x1="11.5" y1="7" x2="13.5" y2="7" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/><line x1="2.6" y1="2.6" x2="4" y2="4" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/><line x1="10" y1="10" x2="11.4" y2="11.4" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/><line x1="11.4" y1="2.6" x2="10" y2="4" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/><line x1="4" y1="10" x2="2.6" y2="11.4" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/></svg>`,
  safety: `<svg width="13" height="13" viewBox="0 0 14 14" fill="none"><path d="M7 1.5 L12 3.8 L12 8.5 C12 10.8 9.8 12.8 7 13.5 C4.2 12.8 2 10.8 2 8.5 L2 3.8 Z" stroke="currentColor" stroke-width="1.4" stroke-linejoin="round"/><polyline points="4.5 7.2 6.2 9 9.5 5.2" stroke="currentColor" stroke-width="1.4" stroke-linecap="round" stroke-linejoin="round"/></svg>`,
  elev: `<svg width="13" height="13" viewBox="0 0 14 14" fill="none"><polyline points="1 12 5 5 8 9 11 4 13 6" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></svg>`,
};

function routeCardHtml(r) {
  const minutes = Math.round(r.duration_min || 0);
  const km = (r.distance_m || 0) / 1000;
  const shade = Math.round(r.avg_shade_percent || 0);
  const safety = Math.round(r.safety_percent || 0);
  const elevGain = Math.round(r.elevation?.elevation_gain ?? r.elevation?.gain ?? 0);
  const effortScore = Math.round(r.effort_score ?? 50);
  const routeType = r.route_type || "balanced";
  const calories = r.calories_estimate || Math.round(km * 50);

  const _TYPE = {
    fastest:    { label: "Fastest",     accent: "#3b82f6", glow: "59,130,246"  },
    safest:     { label: "Safest",      accent: "#10b981", glow: "16,185,129"  },
    scenic:     { label: "Most Scenic", accent: "#f59e0b", glow: "245,158,11"  },
    easiest:    { label: "Easiest",     accent: "#8b5cf6", glow: "139,92,246"  },
    accessible: { label: "Accessible",  accent: "#ec4899", glow: "236,72,153"  },
    balanced:   { label: "Balanced",    accent: "#6366f1", glow: "99,102,241"  },
  };
  const tm = _TYPE[routeType] || _TYPE.balanced;
  const sLabel  = safetyLabel(safety);
  const shLabel = shadeLabel(shade);
  const eLabel  = effortLabel(effortScore);

  const html = `
    <div class="wm-card-hero">
      ${_SCENES[routeType] || _SCENES.balanced}
      ${_WAVE}
      <div class="wm-card-hero-overlay"></div>
      <div class="wm-card-hero-content">
        <span class="wm-card-badge" style="background:${tm.accent}">${escapeHtml(tm.label.toUpperCase())}</span>
        <div class="wm-card-time-block">
          <span class="wm-card-time-big">${minutes}<small>min</small></span>
          <span class="wm-card-dist-pill">${km.toFixed(1)} km</span>
        </div>
      </div>
    </div>
    <div class="wm-card-content">
      <div class="wm-card-insights">
        <div class="wm-card-insight">
          <span class="wm-card-insight-icon" style="color:${shLabel.color}">${_ICON.shade}</span>
          <span class="wm-card-insight-text" style="color:${shLabel.color}">${escapeHtml(shLabel.text)}</span>
        </div>
        <div class="wm-card-insight">
          <span class="wm-card-insight-icon" style="color:${sLabel.color}">${_ICON.safety}</span>
          <span class="wm-card-insight-text" style="color:${sLabel.color}">${escapeHtml(sLabel.text)}</span>
        </div>
        <div class="wm-card-insight">
          <span class="wm-card-insight-icon" style="color:#64748b">${_ICON.elev}</span>
          <span class="wm-card-insight-text">+${elevGain}m &nbsp;·&nbsp; ${calories} kcal</span>
        </div>
      </div>
      <div class="wm-card-bars">
        <div class="wm-card-bar-row">
          <span class="wm-card-bar-label">${_ICON.shade} <span class="wm-card-bar-key">Shade</span> <span class="wm-card-bar-val">${shade}%</span></span>
          <div class="wm-card-bar-track">
            <div class="wm-card-bar-fill" style="width:${shade}%;background:${shade >= 75 ? '#10b981' : shade >= 50 ? '#22c55e' : shade >= 20 ? '#f59e0b' : '#ef4444'}"></div>
          </div>
        </div>
        <div class="wm-card-bar-row">
          <span class="wm-card-bar-label">${_ICON.safety} <span class="wm-card-bar-key">Safety</span> <span class="wm-card-bar-val">${safety}%</span></span>
          <div class="wm-card-bar-track">
            <div class="wm-card-bar-fill" style="width:${safety}%;background:${safety >= 80 ? '#22c55e' : safety >= 60 ? '#10b981' : safety >= 40 ? '#f59e0b' : '#ef4444'}"></div>
          </div>
        </div>
      </div>
    </div>`;

  return { html, accent: tm.accent, glow: tm.glow };
}

function renderCards(routes) {
  el.cards.innerHTML = "";
  routes.forEach((r, idx) => {
    const card = document.createElement("div");
    card.className = `wm-card wm-slide ${idx === state.selectedRouteIdx ? "is-selected" : ""}`;
    const { html, accent, glow } = routeCardHtml(r);
    card.style.setProperty("--card-accent", accent);
    card.style.setProperty("--card-glow", glow);
    card.innerHTML = html;
    card.addEventListener("click", () => selectRoute(idx));
    el.cards.appendChild(card);
  });

  // Dot indicators
  let dotsDiv = el.cards.parentElement.querySelector(".wm-dots");
  if (dotsDiv) dotsDiv.remove();
  if (routes.length > 1) {
    dotsDiv = document.createElement("div");
    dotsDiv.className = "wm-dots";
    routes.forEach((_, i) => {
      const dot = document.createElement("button");
      dot.className = `wm-dot ${i === state.selectedRouteIdx ? "is-active" : ""}`;
      dot.addEventListener("click", () => {
        selectRoute(i);
        const slide = el.cards.children[i];
        if (slide) slide.scrollIntoView({ behavior: "smooth", inline: "center", block: "nearest" });
      });
      dotsDiv.appendChild(dot);
    });
    // Insert dots after the carousel-wrap, inside results
    const wrap = el.cards.closest(".wm-carousel-wrap");
    if (wrap) wrap.after(dotsDiv);
    else el.cards.after(dotsDiv);

    // Update dots on scroll
    el.cards.addEventListener("scroll", () => {
      const scrollLeft = el.cards.scrollLeft;
      const cardWidth = el.cards.children[0]?.offsetWidth || 1;
      const active = Math.round(scrollLeft / (cardWidth + 12));
      dotsDiv.querySelectorAll(".wm-dot").forEach((d, i) => d.classList.toggle("is-active", i === active));
    }, { passive: true });
  }

  // Navigation button outside carousel
  let navBtn = el.results.querySelector(".wm-go-nav");
  if (navBtn) navBtn.remove();
  navBtn = document.createElement("button");
  navBtn.className = "wm-go wm-go-nav";
  navBtn.type = "button";
  navBtn.innerHTML = `<span class="wm-go-glow" aria-hidden="true"></span><span class="wm-go-text">Start navigation</span>`;
  navBtn.addEventListener("click", () => startNavigation());
  const dotsEl = el.results.querySelector(".wm-dots");
  if (dotsEl) dotsEl.after(navBtn);
  else {
    const wrap = el.cards.closest(".wm-carousel-wrap");
    if (wrap) wrap.after(navBtn);
    else el.cards.after(navBtn);
  }
}

function startRoutePulse(route) {
  if (!route?.polyline?.length) return;
  if (prefersReducedMotion()) return;
  clearPulse();

  const path = route.polyline.map(([lng, lat]) => ({ lat, lng }));
  const pulseLine = new google.maps.Polyline({
    path,
    map: state.map,
    strokeColor: "#FFFFFF",
    strokeWeight: 2,
    strokeOpacity: 0.7,
    icons: [{
      icon: { path: "M 0,-1 0,1", strokeOpacity: 1, scale: 3 },
      offset: "0",
      repeat: "20px",
    }],
  });
  state.activePulseLine = pulseLine;

  // Animate offset
  let step = 0;
  state.pulseTimer = setInterval(() => {
    step = (step + 1) % 200;
    const icons = pulseLine.get("icons");
    if (icons?.[0]) {
      icons[0].offset = `${step / 2}%`;
      pulseLine.set("icons", icons);
    }
  }, 80);
}

export function selectRoute(idx) {
  hapticSelection();
  state.selectedRouteIdx = idx;
  document.querySelectorAll(".wm-card").forEach((c, i) => c.classList.toggle("is-selected", i === idx));

  const r = state.routes?.[idx];
  if (!r) return;

  // Emphasize selected route via polyline options
  state.routeLines.forEach((pl, i) => {
    try {
      pl.setOptions({
        strokeOpacity: i === idx ? 0.95 : 0.7,
        strokeWeight: i === idx ? 6 : 4,
      });
    } catch { /* polyline may not exist yet */ }
  });

  const shade = Math.round(r.avg_shade_percent || 0);
  const safety = Math.round(r.safety_percent || 0);
  const minutes = Math.round(r.duration_min || 0);
  setHud(`${r.name || "Route"}  |  ${minutes}m  |  ${shade}% shade  |  ${safety}% safety`);
  startRoutePulse(r);
}

function drawRoutes(routes) {
  // Clear old route polylines
  state.routeLines.forEach((pl) => { try { pl.setMap(null); } catch { /* already removed */ } });
  state.routeLines = [];
  clearPulse();

  // Compute bounds from all routes and fit
  const bounds = new google.maps.LatLngBounds();
  routes.forEach((r) => (r.polyline || []).forEach(([lng, lat]) => bounds.extend({ lat, lng })));
  if (!bounds.isEmpty()) {
    state.map.fitBounds(bounds, { top: 80, left: 60, right: 60, bottom: 80 });
  }

  const palette = ["#0EA5E9", "#22C55E", "#F97316", "#EF4444"];
  routes.forEach((r, idx) => {
    const path = (r.polyline || []).map(([lng, lat]) => ({ lat, lng }));
    const isSel = idx === state.selectedRouteIdx;

    // Walking: render shade segments (green=shaded, yellow=partial, gray=exposed)
    if (state.mode === "walking" && r.shade_segments) {
      const segments = r.shade_segments;
      for (const seg of segments) {
        if (!seg.start || !seg.end) continue;
        const shade = seg.shade_level ?? seg.shade ?? 0;
        const segColor = shade >= 0.7 ? "#10B981" : shade >= 0.3 ? "#F59E0B" : "#94A3B8";
        const segLine = new google.maps.Polyline({
          path: [
            { lat: seg.start[1], lng: seg.start[0] },
            { lat: seg.end[1],   lng: seg.end[0]   },
          ],
          map: state.map,
          strokeColor: segColor,
          strokeOpacity: 0.55,
          strokeWeight: 3,
          clickable: false,
          zIndex: isSel ? 8 : 3,
        });
        state.routeLines.push(segLine);
      }
    }

    const polyline = new google.maps.Polyline({
      path,
      map: state.map,
      strokeColor: isSel ? "#0EA5E9" : palette[idx % palette.length],
      strokeOpacity: isSel ? 0.95 : 0.7,
      strokeWeight: isSel ? 6 : 4,
      clickable: true,
      zIndex: isSel ? 10 : 5,
    });

    polyline.addListener("click", () => selectRoute(idx));
    state.routeLines.push(polyline);
  });

  selectRoute(state.selectedRouteIdx);
}

export async function findRoutes() {
  if (!state.start || !state.end) return;
  if (!state.map) return;

  if (!state.nav?.active) setLoading(true);
  try {
    const body = {
      start_lat: state.start.lat,
      start_lng: state.start.lng,
      end_lat: state.end.lat,
      end_lng: state.end.lng,
      departure_time: departureISO(),
      shade_preference: 0.5,
      safety_preference: 0.5,
      mode: state.mode,
      include_transit: !!state.includeTransit,
    };

    // Include waypoint stops if any have lat/lng
    const validStops = (state.stops || []).filter((s) => s.lat != null && s.lng != null);
    if (validStops.length > 0) {
      body.waypoints = validStops.map((s) => ({ lat: s.lat, lng: s.lng }));
    }

    const cacheKey = _routeCacheKey(body);
    const cached = _routeCacheGet(cacheKey);

    let routes;
    if (cached) {
      routes = cached;
    } else {
      const res = await apiFetch("/api/routes/shaded", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body),
      });

      if (res.status === 401) {
        toast("Sign in to route (or open /?dev).", "error", 4200);
        // Auth dialog temporarily deactivated for testing — re-enable for production
        // document.getElementById("wm-auth")?.showModal?.();
        return;
      }
      if (res.status === 402) {
        toast("Trial ended. Unlock to keep routing.", "error", 4200);
        document.getElementById("wm-billing")?.showModal?.();
        return;
      }
      if (!res.ok) {
        const err = await safeJson(res);
        throw new Error(err.detail || `Routing failed (HTTP ${res.status}).`);
      }

      let data;
      try {
        data = await res.json();
      } catch {
        throw new Error("Server returned an invalid response. Is the backend running?");
      }
      routes = data.routes || [];
      if (!routes.length) throw new Error("No routes found.");
      _routeCacheSet(cacheKey, routes);
    }

    state.selectedRouteIdx = 0;
    state.routes = routes;
    el.results.hidden = false;
    syncRouteResultsChrome();
    renderCards(routes);
    drawRoutes(routes);
    toast(`${routes.length} route${routes.length === 1 ? "" : "s"} composed.`, "success");
  } catch (e) {
    toast(e?.message || "Route error.", "error");
  } finally {
    setLoading(false);
  }
}

export function queueRouteRefresh() {
  clearTimeout(state.refreshTimer);
  state.refreshTimer = window.setTimeout(() => {
    findRoutes();
  }, 420);
}
