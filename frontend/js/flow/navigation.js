/**
 * navigation.js — Turn-by-turn navigation engine for WalkMaps flow/ architecture.
 *
 * Ported from legacy NavigationMixin with enhancements:
 * - Modular ES module (no mixin/class inheritance)
 * - Voice navigation integration (via voice.js)
 * - Landmark-aware instructions
 * - Calorie tracking
 */

import { state, el } from "./state.js";
import { toast, setHud } from "./ui.js";
import { announce, cancelSpeech } from "./voice.js";

// ── Constants ──────────────────────────────────────────────────────

const OFF_ROUTE_THRESHOLD_M = 45;
const OFF_ROUTE_REROUTE_TICKS = 3;
const ANNOUNCE_SOON_M = 90;
const ANNOUNCE_NOW_M = 25;
const ARRIVAL_THRESHOLD_M = 20;
const NAV_ZOOM = 19;
const NAV_TILT = 45;
const CALORIES_PER_KM_WALK = 50; // ~50 kcal/km for 70kg person walking

// ── Maneuver → Icon mapping ────────────────────────────────────────

const MANEUVER_ICONS = {
  "depart":             "navigation",
  "arrive":             "map-pin",
  "turn-left":          "corner-down-left",
  "turn-right":         "corner-down-right",
  "turn-slight left":   "corner-down-left",
  "turn-slight right":  "corner-down-right",
  "turn-sharp left":    "corner-down-left",
  "turn-sharp right":   "corner-down-right",
  "continue-straight":  "arrow-up",
  "continue":           "arrow-up",
  "new name":           "arrow-up",
  "fork-left":          "git-branch",
  "fork-right":         "git-branch",
  "roundabout":         "rotate-cw",
  "exit roundabout":    "corner-up-right",
  "merge":              "git-merge",
};

function maneuverIcon(maneuver) {
  if (!maneuver) return "arrow-up";
  for (const [key, icon] of Object.entries(MANEUVER_ICONS)) {
    if (maneuver.startsWith(key)) return icon;
  }
  return "arrow-up";
}

// ── Step Generation ────────────────────────────────────────────────

function generateSteps(route) {
  const poly = route.polyline;
  if (!poly || poly.length < 2) return [];

  // If backend provided directions_steps, use them
  if (route.directions_steps && route.directions_steps.length > 1) {
    const steps = route.directions_steps.map((step, i) => ({
      icon: maneuverIcon(step.maneuver),
      instruction: step.landmark_instruction || step.instruction,
      fallbackInstruction: step.instruction,
      detail: step.duration_text || "",
      distanceText: step.distance_text || "",
      distanceM: step.distance_m || 0,
      lat: step.lat,
      lng: step.lng,
      polylineIndex: Math.round(
        (i / Math.max(route.directions_steps.length - 1, 1)) * (poly.length - 1)
      ),
    }));

    const last = poly[poly.length - 1];
    steps.push({
      icon: "map-pin",
      instruction: "Arrive at your destination",
      fallbackInstruction: "Arrive at your destination",
      detail: route.description || "You have reached your destination.",
      distanceText: "Finish",
      distanceM: 0,
      lat: last[1],
      lng: last[0],
      polylineIndex: poly.length - 1,
    });
    return steps;
  }

  // Fallback: generate steps from polyline geometry (angle-based turns)
  const steps = [];
  steps.push({
    icon: "navigation",
    instruction: "Start walking",
    fallbackInstruction: "Start walking",
    detail: `${Math.round(route.duration_min)} min`,
    distanceText: formatDistance(route.distance_m),
    distanceM: route.distance_m,
    lat: poly[0][1],
    lng: poly[0][0],
    polylineIndex: 0,
  });

  let accumDist = 0;
  for (let i = 1; i < poly.length - 1; i++) {
    const prev = { lat: poly[i - 1][1], lng: poly[i - 1][0] };
    const curr = { lat: poly[i][1], lng: poly[i][0] };
    const next = { lat: poly[i + 1][1], lng: poly[i + 1][0] };

    accumDist += haversineM(prev.lat, prev.lng, curr.lat, curr.lng);
    if (accumDist < 30) continue;

    const h1 = computeHeading(prev, curr);
    const h2 = computeHeading(curr, next);
    const diff = ((h2 - h1) + 540) % 360 - 180;

    if (Math.abs(diff) > 30) {
      const dir = diff > 0 ? "right" : "left";
      const sharp = Math.abs(diff) > 100 ? "Sharp " : Math.abs(diff) > 60 ? "" : "Slight ";
      steps.push({
        icon: dir === "right" ? "corner-down-right" : "corner-down-left",
        instruction: `${sharp}Turn ${dir}`,
        fallbackInstruction: `${sharp}Turn ${dir}`,
        detail: "",
        distanceText: formatDistance(accumDist),
        distanceM: accumDist,
        lat: curr.lat,
        lng: curr.lng,
        polylineIndex: i,
      });
      accumDist = 0;
    }
  }

  const last = poly[poly.length - 1];
  steps.push({
    icon: "map-pin",
    instruction: "Arrive at your destination",
    fallbackInstruction: "Arrive at your destination",
    detail: "",
    distanceText: "Finish",
    distanceM: 0,
    lat: last[1],
    lng: last[0],
    polylineIndex: poly.length - 1,
  });

  return steps;
}

// ── Geo Helpers ────────────────────────────────────────────────────

function haversineM(lat1, lng1, lat2, lng2) {
  const R = 6371000;
  const p1 = (lat1 * Math.PI) / 180;
  const p2 = (lat2 * Math.PI) / 180;
  const dp = ((lat2 - lat1) * Math.PI) / 180;
  const dl = ((lng2 - lng1) * Math.PI) / 180;
  const a = Math.sin(dp / 2) ** 2 + Math.cos(p1) * Math.cos(p2) * Math.sin(dl / 2) ** 2;
  return R * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

function computeHeading(from, to) {
  const dLng = ((to.lng - from.lng) * Math.PI) / 180;
  const lat1 = (from.lat * Math.PI) / 180;
  const lat2 = (to.lat * Math.PI) / 180;
  const y = Math.sin(dLng) * Math.cos(lat2);
  const x = Math.cos(lat1) * Math.sin(lat2) - Math.sin(lat1) * Math.cos(lat2) * Math.cos(dLng);
  return ((Math.atan2(y, x) * 180) / Math.PI + 360) % 360;
}

export function formatDistance(meters) {
  if (meters < 1000) return `${Math.round(meters)} m`;
  return `${(meters / 1000).toFixed(1)} km`;
}

function formatDuration(minutes) {
  if (minutes < 1) return "< 1 min";
  if (minutes < 60) return `${Math.round(minutes)} min`;
  const h = Math.floor(minutes / 60);
  const m = Math.round(minutes % 60);
  return m > 0 ? `${h}h ${m}m` : `${h}h`;
}

// ── Navigation Lifecycle ───────────────────────────────────────────

export function startNavigation() {
  if (!navigator.geolocation) {
    toast("Geolocation is required for navigation.", "error");
    return;
  }

  const route = state.routes?.[state.selectedRouteIdx];
  if (!route) {
    toast("Select a route first.", "error");
    return;
  }

  // Initialize navigation state
  const nav = state.nav;
  nav.active = true;
  nav.route = route;
  nav.steps = generateSteps(route);
  if (nav.steps.length === 0) {
    nav.active = false;
    toast("Cannot generate navigation steps for this route.", "error");
    return;
  }
  nav.currentStepIdx = 0;
  nav.startTime = Date.now();
  nav.totalDistM = route.distance_m;
  nav.durationMin = route.duration_min;
  nav.offRouteCount = 0;
  nav.isRerouting = false;
  nav.announceState = {};
  nav.prevMapType = state.mapType || "streets";
  nav.caloriesBurned = 0;

  // Show navigation overlay, hide dock
  const overlay = el.navOverlay;
  const dock = document.getElementById("wm-dock");
  if (overlay) overlay.hidden = false;
  if (dock) dock.classList.add("wm-dock-nav");
  document.body.classList.add("wm-nav-mode");

  // Sync mute button visual with state (navMute may be null in new layout)
  if (el.navMute) {
    const muted = nav.voiceMuted;
    el.navMute.textContent = muted ? "Unmuted" : "Muted";
    el.navMute.setAttribute("aria-label", muted ? "Unmute voice" : "Mute voice");
  }

  // Update initial UI
  updateNavUI(nav.steps[0], null, route.distance_m, route.duration_min, 0);

  // Switch to 3D navigation camera
  const start = route.polyline[0];
  const next = route.polyline[1];
  let heading = 0;
  if (next) {
    heading = computeHeading(
      { lat: start[1], lng: start[0] },
      { lat: next[1], lng: next[0] }
    );
  }

  state.map.setTilt(NAV_TILT);
  state.map.setHeading(heading);
  state.map.setZoom(NAV_ZOOM);
  state.map.setCenter({ lat: start[1], lng: start[0] });

  // Start GPS tracking
  let gpsErrorCount = 0;
  nav.watchId = navigator.geolocation.watchPosition(
    (pos) => { gpsErrorCount = 0; onPositionUpdate(pos); },
    (err) => {
      gpsErrorCount++;
      if (err.code === 1) {
        toast("Location permission denied.", "error");
        stopNavigation();
      } else if (gpsErrorCount >= 5) {
        toast("GPS signal lost. Stopping navigation.", "error");
        stopNavigation();
      } else {
        toast("Lost GPS signal.", "error");
      }
    },
    { enableHighAccuracy: true, maximumAge: 0 }
  );

  // Announce first step
  announce("Navigation started. " + nav.steps[0].instruction);
  toast("Navigation started", "success", 2000);
}

export function stopNavigation() {
  const nav = state.nav;
  if (!nav.active) return;

  // Stop GPS
  if (nav.watchId != null) {
    navigator.geolocation.clearWatch(nav.watchId);
    nav.watchId = null;
  }

  // Remove user marker
  if (nav.userMarker) {
    nav.userMarker.map = null;
    nav.userMarker = null;
  }

  cancelSpeech();

  // Hide overlay, show dock
  if (el.navOverlay) el.navOverlay.hidden = true;
  const dock = document.getElementById("wm-dock");
  if (dock) dock.classList.remove("wm-dock-nav");
  document.body.classList.remove("wm-nav-mode");

  // Restore map state
  state.map.setTilt(0);
  state.map.setHeading(0);

  // Fit bounds to route
  if (state.routes) {
    const bounds = new google.maps.LatLngBounds();
    state.routes.forEach((r) =>
      (r.polyline || []).forEach(([lng, lat]) => bounds.extend({ lat, lng }))
    );
    if (!bounds.isEmpty()) {
      state.map.fitBounds(bounds, { top: 80, left: 60, right: 60, bottom: 80 });
    }
  }

  // Reset state
  nav.active = false;
  nav.route = null;
  nav.steps = [];
  nav.currentStepIdx = 0;
  nav.offRouteCount = 0;

  toast("Navigation ended", "info", 2000);
}

// ── GPS Position Handler ───────────────────────────────────────────

function onPositionUpdate(pos) {
  const nav = state.nav;
  if (!nav.active || !nav.route) return;

  const lat = pos.coords.latitude;
  const lng = pos.coords.longitude;
  const poly = nav.route.polyline;

  // Update or create user marker (Google Maps AdvancedMarkerElement with arrow)
  if (!nav.userMarker) {
    const markerEl = document.createElement("div");
    markerEl.className = "wm-nav-user-marker";
    markerEl.innerHTML = `<svg width="24" height="24" viewBox="0 0 24 24"><path d="M12 2L4 20l8-4 8 4z" fill="#4ADE80" stroke="#FFFFFF" stroke-width="2"/></svg>`;
    nav.userMarker = new google.maps.marker.AdvancedMarkerElement({
      position: { lat, lng },
      map: state.map,
      content: markerEl,
    });
  } else {
    nav.userMarker.position = { lat, lng };
  }

  if (pos.coords.heading != null && nav.userMarker.content) {
    nav.userMarker.content.style.transform = `rotate(${pos.coords.heading}deg)`;
  }

  // Find nearest point on polyline
  let minDist = Infinity;
  let nearestIdx = 0;
  for (let i = 0; i < poly.length; i++) {
    const d = haversineM(lat, lng, poly[i][1], poly[i][0]);
    if (d < minDist) {
      minDist = d;
      nearestIdx = i;
    }
  }

  // Off-route detection
  if (minDist > OFF_ROUTE_THRESHOLD_M) {
    nav.offRouteCount++;
  } else {
    nav.offRouteCount = 0;
  }

  if (nav.offRouteCount >= OFF_ROUTE_REROUTE_TICKS && !nav.isRerouting) {
    nav.isRerouting = true;
    announce("Rerouting");
    toast("Rerouting from your position…", "info");
    rerouteDuringNav(lat, lng).finally(() => {
      nav.isRerouting = false;
      nav.offRouteCount = 0;
    });
  }

  // Camera: heading + pan
  let heading = pos.coords.heading || 0;
  if (nearestIdx < poly.length - 1) {
    heading = computeHeading(
      { lat: poly[nearestIdx][1], lng: poly[nearestIdx][0] },
      { lat: poly[nearestIdx + 1][1], lng: poly[nearestIdx + 1][0] }
    );
  }
  state.map.setHeading(heading);
  state.map.setTilt(NAV_TILT);
  state.map.setZoom(NAV_ZOOM);
  state.map.setCenter({ lat, lng });

  // Distance to destination
  const destLat = poly[poly.length - 1][1];
  const destLng = poly[poly.length - 1][0];
  const distToDest = haversineM(lat, lng, destLat, destLng);

  // Progress + ETA
  const elapsed = (Date.now() - nav.startTime) / 60000;
  const progress = Math.max(0, Math.min(1, 1 - distToDest / nav.totalDistM));
  const etaMin = Math.max(0, nav.durationMin - elapsed);

  // Calories: distance walked × rate
  const distWalked = nav.totalDistM * progress;
  nav.caloriesBurned = Math.round((distWalked / 1000) * CALORIES_PER_KM_WALK);

  // Arrival check
  if (distToDest < ARRIVAL_THRESHOLD_M) {
    announce("You have arrived at your destination.");
    updateNavUI(
      { icon: "check", instruction: "You've arrived!", distanceText: "0 m" },
      null,
      0,
      0,
      1
    );
    setTimeout(() => stopNavigation(), 3000);
    return;
  }

  // Find active step
  let nextStepIdx = nav.steps.findIndex(
    (step, i) => i > 0 && step.polylineIndex > nearestIdx
  );
  if (nextStepIdx === -1) nextStepIdx = nav.steps.length - 1;

  const activeStep = nav.steps[nextStepIdx] || nav.steps[nav.steps.length - 1];
  const followingStep = nav.steps[nextStepIdx + 1];
  const distToStep = haversineM(lat, lng, activeStep.lat, activeStep.lng);

  // Voice announcements
  maybeAnnounce(activeStep, distToStep, nextStepIdx);

  // Update UI
  updateNavUI(activeStep, followingStep, distToDest, etaMin, progress);
  nav.currentStepIdx = nextStepIdx;
}

// ── Voice Announcement Logic ───────────────────────────────────────

function maybeAnnounce(step, distToStep, stepIdx) {
  if (!step || step.instruction === "Arrive at your destination") return;
  const nav = state.nav;

  const stage = distToStep <= ANNOUNCE_NOW_M ? "now" : distToStep <= ANNOUNCE_SOON_M ? "soon" : null;
  if (!stage) return;

  const key = `${stepIdx}:${stage}`;
  if (nav.announceState[key]) return;
  nav.announceState[key] = true;

  const msg =
    stage === "now"
      ? `${step.instruction} now`
      : `In ${formatDistance(distToStep)}, ${step.instruction.charAt(0).toLowerCase()}${step.instruction.slice(1)}`;

  announce(msg);
  toast(msg, "info", 3000);
}

// ── UI Updates ─────────────────────────────────────────────────────

function updateNavUI(activeStep, followingStep, distToDest, etaMin, progress) {
  if (!el.navOverlay) return;

  const stepText = el.navOverlay.querySelector("#wm-nav-instruction");
  const stepDist = el.navOverlay.querySelector("#wm-nav-step-dist");
  const stepNext = el.navOverlay.querySelector("#wm-nav-next");
  const etaEl = el.navOverlay.querySelector("#wm-nav-eta");
  const remainEl = el.navOverlay.querySelector("#wm-nav-remain");
  const progressBar = el.navOverlay.querySelector("#wm-nav-progress-bar");
  const caloriesEl = el.navOverlay.querySelector("#wm-nav-calories"); // may be null
  const iconEl = el.navOverlay.querySelector("#wm-nav-icon");

  if (stepText) stepText.textContent = activeStep.instruction;
  if (stepDist) stepDist.textContent = formatDistance(distToDest);
  if (stepNext) {
    stepNext.textContent = followingStep
      ? `Then ${followingStep.instruction.charAt(0).toLowerCase()}${followingStep.instruction.slice(1)}`
      : "Final approach";
  }
  if (etaEl) etaEl.textContent = formatDuration(etaMin);
  if (remainEl) remainEl.textContent = formatDistance(distToDest);
  if (progressBar) progressBar.style.width = `${Math.round(progress * 100)}%`;
  if (caloriesEl) caloriesEl.textContent = `${state.nav.caloriesBurned} kcal`;

  if (iconEl) {
    const iconName = activeStep.icon || "arrow-up";
    iconEl.innerHTML = `<svg class="wm-nav-svg"><use href="#icon-${iconName}"/></svg>`;
    // Fallback: use text if SVG sprites aren't loaded
    if (!document.querySelector(`#icon-${iconName}`)) {
      const arrows = {
        "arrow-up": "↑", "corner-down-left": "↰", "corner-down-right": "↱",
        "navigation": "Go", "map-pin": "Pin", "check": "OK",
        "corner-up-right": "↳", "git-branch": "⑂", "rotate-cw": "↻", "git-merge": "⑃",
      };
      iconEl.textContent = arrows[iconName] || "→";
    }
  }
}

// ── Rerouting ──────────────────────────────────────────────────────

async function rerouteDuringNav(lat, lng) {
  try {
    state.start = { lat, lng };
    const { findRoutes } = await import("./routing.js");
    await findRoutes();
    const nav = state.nav;
    if (state.routes?.length) {
      const refreshed = state.routes[state.selectedRouteIdx] || state.routes[0];
      nav.route = refreshed;
      nav.steps = generateSteps(refreshed);
      nav.totalDistM = refreshed.distance_m;
      nav.durationMin = refreshed.duration_min;
      nav.currentStepIdx = 0;
      nav.announceState = {};
      announce("Route updated.");
    }
  } catch {
    toast("Could not reroute right now.", "error");
  }
}

export { generateSteps, haversineM, formatDuration };
