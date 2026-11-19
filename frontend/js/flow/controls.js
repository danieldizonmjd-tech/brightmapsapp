import { state, el } from "./state.js";
import { fmtLocalDateTimeValue } from "./lib.js";
import { toast } from "./ui.js";
import { hapticLight, hapticMedium, hapticSelection } from "./haptics.js";
import { setStart, setEnd, clearLayersIfOff, setMapType, setDarkMode, toggleGoogleLayer } from "./maps.js";
import { clearRoutesUiAndMap, findRoutes, hideRouteResults, queueRouteRefresh } from "./routing.js";
import { nominatimSearch } from "./places.js";
import { getBestUserPosition } from "./geo.js";
import { startNavigation, stopNavigation } from "./navigation.js";
import { toggleMute } from "./voice.js";
import { renderWeatherPanel, closeWeatherPanel } from "./weather.js";
import {
  openReportModal, submitReport, loadNearbyIncidents,
  startWalkSession, triggerSOS, triggerFakeCall, stopWalkSession,
  showCollectionsPanel, closeCollectionsPanel,
  openRateModal,
} from "./social.js";

function updateGoEnabled() {
  if (el.go) el.go.disabled = !(state.start && state.end);
  // Show edit-route FAB when we have a destination
  if (el.editRouteBtn) el.editRouteBtn.hidden = !state.end;
  // routeGo visibility handled by CSS (:placeholder-shown + :focus-within)
}

/** Auto-trigger route finding when both start and end are set */
export function autoRoute() {
  if (state.start && state.end) {
    queueRouteRefresh();
  }
}

// ── Multi-select mode handling ────────────────────────────────────

function toggleMode(mode) {
  hapticLight();
  const idx = state.modes.indexOf(mode);
  if (idx !== -1) {
    // Removing — but at least one must remain
    if (state.modes.length <= 1) return;
    state.modes.splice(idx, 1);
  } else {
    state.modes.push(mode);
  }

  // Primary mode is always the first selected
  state.mode = state.modes[0];
  state.includeTransit = state.modes.includes("transit");

  // Update tile visuals — support both old .wm-mode-tile and new .wm-mode-chip
  document.querySelectorAll(".wm-mode-tile, .wm-mode-chip").forEach((b) => {
    const active = state.modes.includes(b.dataset.mode);
    b.classList.toggle("is-active", active);
  });

  // Multimodal toast
  if (state.modes.length > 1) {
    const labels = { pedestrian: "Walk", cyclist: "Bike", transit: "Transit" };
    const names = state.modes.map((m) => labels[m] || m);
    toast(`Multimodal: ${names.join(" + ")}`, "info", 2200);
  }

  if (state.routes && state.start && state.end) queueRouteRefresh();
  else autoRoute();
}

// ── Stops management ──────────────────────────────────────────────

function addStopField() {
  if (!el.stopsContainer) return;
  const stopIdx = state.stops.length;
  const id = `wm-stop-${_stopCounter++}`;

  const field = document.createElement("div");
  field.className = "wm-field wm-stop-field";
  field.dataset.stopIdx = stopIdx;
  field.innerHTML = `
    <div class="wm-field-icon wm-field-icon-stop" aria-hidden="true">${stopIdx + 1}</div>
    <input id="${id}" class="wm-input wm-stop-input" placeholder="Stop ${stopIdx + 1}" autocomplete="off" />
    <button class="wm-mini-btn wm-stop-clear" type="button" aria-label="Remove stop" title="Remove stop">×</button>
  `;

  el.stopsContainer.appendChild(field);

  // Push placeholder into state.stops
  state.stops.push({ lat: null, lng: null, label: "", inputId: id });

  // Wire clear/remove
  field.querySelector(".wm-stop-clear").addEventListener("click", () => {
    const idx = state.stops.findIndex((s) => s.inputId === id);
    if (idx !== -1) {
      state.stops.splice(idx, 1);
      // Remove stop marker
      if (state.stopMarkers[idx]) {
        state.stopMarkers[idx].remove();
        state.stopMarkers.splice(idx, 1);
      }
    }
    field.remove();
    renumberStops();
    if (state.routes && state.start && state.end) queueRouteRefresh();
  });

  // Wire autocomplete for this stop input (Nominatim)
  const inp = field.querySelector(`#${id}`);
  inp.addEventListener("input", () => {
    const q = inp.value.trim();
    clearTimeout(state.suggestTimer);
    if (!q || q.length < 3) {
      el.suggest.hidden = true;
      el.suggest.innerHTML = "";
      state.suggestType = null;
      return;
    }
    state.suggestTimer = window.setTimeout(async () => {
      try {
        const results = await nominatimSearch(q, { limit: 6 });
        if (!results?.length) { el.suggest.hidden = true; return; }
        state.suggestType = `stop-${id}`;
        el.suggest.innerHTML = "";
        results.slice(0, 6).forEach((r) => {
          const item = document.createElement("div");
          item.className = "wm-suggest-item";
          const parts = String(r.display_name || "").split(",");
          const main = parts.slice(0, 2).join(",").trim();
          const sub = parts.slice(2).join(",").trim();
          item.innerHTML = `<div class="wm-suggest-main">${main || r.display_name || ""}</div>${sub ? `<div class="wm-suggest-sub">${sub}</div>` : ""}`;
          item.addEventListener("click", () => {
            el.suggest.hidden = true;
            el.suggest.innerHTML = "";
            state.suggestType = null;
            const lat = parseFloat(r.lat);
            const lng = parseFloat(r.lon);
            if (!Number.isFinite(lat) || !Number.isFinite(lng)) return;
            const sIdx = state.stops.findIndex((s) => s.inputId === id);
            if (sIdx !== -1) {
              state.stops[sIdx] = { lat, lng, label: r.display_name, inputId: id };
              inp.value = r.display_name;
            }
            if (state.routes && state.start && state.end) queueRouteRefresh();
          });
          el.suggest.appendChild(item);
        });
        el.suggest.hidden = false;
      } catch {
        el.suggest.hidden = true;
      }
    }, 300);
  });

  inp.addEventListener("blur", () => window.setTimeout(() => {
    if (state.suggestType === `stop-${id}`) {
      el.suggest.hidden = true;
      el.suggest.innerHTML = "";
      state.suggestType = null;
    }
  }, 120));

  inp.addEventListener("focus", () => {
    const q = inp.value.trim();
    if (q.length >= 3) inp.dispatchEvent(new Event("input"));
  });

  inp.focus();
}

function renumberStops() {
  if (!el.stopsContainer) return;
  const fields = el.stopsContainer.querySelectorAll(".wm-stop-field");
  fields.forEach((f, i) => {
    const icon = f.querySelector(".wm-field-icon-stop");
    if (icon) icon.textContent = i + 1;
    const inp = f.querySelector(".wm-stop-input");
    if (inp) inp.placeholder = `Stop ${i + 1}`;
    f.dataset.stopIdx = i;
  });
}

// ── Drag-to-dismiss for bottom sheets ────────────────────────────

function attachSheetDrag(sheetEl, onClose) {
  if (!sheetEl) return;
  const handle = sheetEl.querySelector(".wm-results-handle");
  if (!handle) return;

  let startY = 0;
  let currentDelta = 0;
  let dragging = false;

  handle.addEventListener("touchstart", (e) => {
    startY = e.touches[0].clientY;
    currentDelta = 0;
    dragging = true;
    sheetEl.style.transition = "none";
    sheetEl.classList.add("is-dragging");
  }, { passive: true });

  handle.addEventListener("touchmove", (e) => {
    if (!dragging) return;
    currentDelta = Math.max(0, e.touches[0].clientY - startY);
    sheetEl.style.transform = `translateY(${currentDelta}px)`;
  }, { passive: true });

  handle.addEventListener("touchend", () => {
    if (!dragging) return;
    dragging = false;
    sheetEl.classList.remove("is-dragging");
    sheetEl.style.transition = "";
    sheetEl.style.transform = "";

    if (currentDelta > sheetEl.offsetHeight * 0.32) {
      hapticMedium();
      onClose();
    } else {
      hapticLight();
    }
  });
}

// ── Main wire function ────────────────────────────────────────────

export function wireControls() {
  // Go button kept for backward compat but hidden — wire it just in case
  if (el.go) el.go.addEventListener("click", () => findRoutes());
  // Paper airplane route button — visible when destination is set
  if (el.routeGo) el.routeGo.addEventListener("click", () => { hapticMedium(); findRoutes(); });
  el.resultsClose.addEventListener("click", () => { hideRouteResults(); });

  el.swap.addEventListener("click", () => {
    if (!state.start && !state.end) return;
    const a = state.start;
    const b = state.end;
    const av = el.start.value;
    const bv = el.end.value;

    state.start = b;
    state.end = a;
    el.start.value = bv;
    el.end.value = av;

    if (state.start) setStart(state.start.lat, state.start.lng);
    else if (state.startMarker) { state.startMarker.remove(); state.startMarker = null; }

    if (state.end) setEnd(state.end.lat, state.end.lng);
    else if (state.endMarker) { state.endMarker.remove(); state.endMarker = null; }

    updateGoEnabled();
    if (state.routes && state.start && state.end) queueRouteRefresh();
  });

  // Pin-to-map buttons
  el.pinStart?.addEventListener("click", () => {
    state.pickTarget = "start";
    toast("Tap the map to set the start point.", "info", 2600);
  });

  el.pinEnd?.addEventListener("click", () => {
    state.pickTarget = "end";
    toast("Tap the map to drop the destination pin.", "info", 2600);
  });

  // Depart later toggle
  el.departLater?.addEventListener("click", () => {
    const menu = el.departMenu;
    if (!menu) return;
    const showing = !menu.hidden;
    menu.hidden = showing;
    el.departLater.classList.toggle("is-active", !showing);
    if (!showing && el.depart) {
      el.depart.value = fmtLocalDateTimeValue(new Date());
    }
  });

  el.now?.addEventListener("click", () => {
    el.depart.value = fmtLocalDateTimeValue(new Date());
    toast("Departure set to now.", "success", 1800);
    if (state.routes && state.start && state.end) queueRouteRefresh();
  });

  el.startClear.addEventListener("click", () => {
    el.start.value = "";
    state.start = null;
    if (state.startMarker) { state.startMarker.remove(); state.startMarker = null; }
    updateGoEnabled();
    clearRoutesUiAndMap();
  });

  el.endClear.addEventListener("click", () => {
    el.end.value = "";
    if (el.endEditor) el.endEditor.value = "";
    state.end = null;
    if (state.endMarker) { state.endMarker.remove(); state.endMarker = null; }
    updateGoEnabled();
    clearRoutesUiAndMap();
  });

  // Mode tile buttons — multi-select (support both old .wm-mode-tile and new .wm-mode-chip)
  document.querySelectorAll(".wm-mode-tile, .wm-mode-chip").forEach((b) => {
    b.addEventListener("click", () => toggleMode(b.dataset.mode));
  });

  el.depart?.addEventListener("change", () => {
    if (state.routes && state.start && state.end) queueRouteRefresh();
  });

  el.locate.addEventListener("click", async () => {
    hapticMedium();
    try {
      const pos = await getBestUserPosition();
      const lat = pos.coords.latitude;
      const lng = pos.coords.longitude;
      setStart(lat, lng);
      state.start = { lat, lng };
      el.start.value = "Current location";
      state.map.panTo({ lat, lng });
      state.map.setZoom(15);
      updateGoEnabled();
      toast("Locked start to your location.", "success", 2000);
    } catch {
      toast("Unable to get location. Check permissions.", "error");
    }
  });

  // Overlay buttons (shadows, crime, bike — custom layers via backend)
  // Plus Google-native overlay layers (traffic, transit, gmapsBike)
  document.querySelectorAll(".wm-overlay-btn[data-layer]").forEach((btn) => {
    btn.addEventListener("click", () => {
      const layer = btn.dataset.layer;

      // Google-native overlay layers
      const googleLayers = ["traffic", "transit", "gmapsBike"];
      if (googleLayers.includes(layer)) {
        const isActive = btn.classList.toggle("is-active");
        btn.setAttribute("aria-pressed", isActive ? "true" : "false");
        toggleGoogleLayer(layer, isActive);
        return;
      }

      // Backend-driven custom overlays
      const supportedLayers = ["shadows", "crime", "bike"];
      if (!supportedLayers.includes(layer)) return;

      state.layer[layer] = !state.layer[layer];
      btn.classList.toggle("is-active", state.layer[layer]);
      btn.setAttribute("aria-pressed", state.layer[layer] ? "true" : "false");
      clearLayersIfOff();
      // Trigger idle to reload layers
      if (state.map) google.maps.event.trigger(state.map, "idle");
    });
  });

  // Map type selector
  document.querySelectorAll(".wm-map-type").forEach((btn) => {
    btn.addEventListener("click", () => {
      setMapType(btn.dataset.maptype);
      document.querySelectorAll(".wm-map-type").forEach((b) => {
        const active = b.dataset.maptype === state.mapType;
        b.classList.toggle("is-active", active);
        b.setAttribute("aria-checked", active ? "true" : "false");
      });
    });
  });

  // Dark mode toggle
  el.darkToggle?.addEventListener("click", () => {
    state.darkMode = !state.darkMode;
    setDarkMode(state.darkMode);
    el.darkToggle.classList.toggle("is-active", state.darkMode);
    el.darkToggle.setAttribute("aria-pressed", state.darkMode ? "true" : "false");
  });

  // Weather orb click -> toggle forecast panel
  el.weatherOrb?.addEventListener("click", () => {
    const panel = document.getElementById("wm-weather-panel");
    if (panel && !panel.hidden) {
      closeWeatherPanel();
    } else {
      renderWeatherPanel();
    }
  });

  // Click outside weather panel closes it
  document.addEventListener("click", (e) => {
    const panel = document.getElementById("wm-weather-panel");
    if (panel && !panel.hidden && !panel.contains(e.target) && !el.weatherOrb?.contains(e.target)) {
      closeWeatherPanel();
    }
  });

  // Add stop button
  el.addStop?.addEventListener("click", () => addStopField());

  // ── Route editor panel (Apple Maps "Edit Route") ─────────────
  const openRouteEditor = () => {
    if (el.routeEditor) {
      el.routeEditor.hidden = false;
      requestAnimationFrame(() => el.routeEditor.classList.add("is-open"));
    }
    // Sync destination text into editor mirror field
    if (el.endEditor && el.end) el.endEditor.value = el.end.value;
  };

  const closeRouteEditor = () => {
    if (el.routeEditor) {
      el.routeEditor.classList.remove("is-open");
      setTimeout(() => { el.routeEditor.hidden = true; }, 260);
    }
  };

  el.editRouteBtn?.addEventListener("click", openRouteEditor);
  el.editRouteFromResults?.addEventListener("click", openRouteEditor);
  el.routeEditorClose?.addEventListener("click", closeRouteEditor);

  updateGoEnabled();

  // Navigation controls
  if (el.navStop) {
    el.navStop.addEventListener("click", () => stopNavigation());
  }
  if (el.navMute) {
    el.navMute.addEventListener("click", () => {
      const muted = toggleMute();
      el.navMute.textContent = muted ? "Unmuted" : "Muted";
      el.navMute.setAttribute("aria-label", muted ? "Unmute voice" : "Mute voice");
      toast(muted ? "Voice muted" : "Voice on", "info", 1500);
    });
  }

  // New nav controls: recenter + reroute
  if (el.navRecenter) {
    el.navRecenter.addEventListener("click", () => {
      if (state.nav?.active && state.nav.userMarker) {
        const pos = state.nav.userMarker.position;
        if (pos) state.map.panTo(pos);
      }
    });
  }
  if (el.navReroute) {
    el.navReroute.addEventListener("click", () => {
      toast("Rerouting from current position…", "info", 2000);
      if (state.nav?.active) findRoutes();
    });
  }

  // Carousel arrow navigation
  el.carouselPrev?.addEventListener("click", () => {
    const cards = el.cards;
    if (!cards?.children.length) return;
    const cardW = cards.children[0].offsetWidth + 12;
    cards.scrollBy({ left: -cardW, behavior: "smooth" });
  });
  el.carouselNext?.addEventListener("click", () => {
    const cards = el.cards;
    if (!cards?.children.length) return;
    const cardW = cards.children[0].offsetWidth + 12;
    cards.scrollBy({ left: cardW, behavior: "smooth" });
  });

  // ── Social / Safety (Sprint 5) ───────────────────────────────────

  // Safety reporting
  el.reportBtn?.addEventListener("click", () => openReportModal());

  el.reportModal?.addEventListener("submit", (e) => {
    e.preventDefault();
    const form = e.target.closest("form") || el.reportModal.querySelector("form");
    if (!form) return;
    const fd = new FormData(form);
    submitReport({
      lat: parseFloat(fd.get("lat")),
      lng: parseFloat(fd.get("lng")),
      category: fd.get("category"),
      description: fd.get("description"),
      severity: fd.get("severity") || "medium",
    });
  });

  // Walk with me
  el.walkWithMeBtn?.addEventListener("click", () => {
    if (state.walkSession) {
      stopWalkSession();
    } else {
      startWalkSession();
    }
  });

  document.getElementById("wm-sos-btn")?.addEventListener("click", () => triggerSOS());
  document.getElementById("wm-fake-call-btn")?.addEventListener("click", () => triggerFakeCall());
  document.getElementById("wm-walk-stop-btn")?.addEventListener("click", () => stopWalkSession());

  // Collections
  document.getElementById("wm-hub-btn")?.addEventListener("click", () => showCollectionsPanel("saved"));
  document.getElementById("wm-collections-btn")?.addEventListener("click", () => closeCollectionsPanel());

  // Ratings
  document.querySelectorAll("[data-action='rate']").forEach((btn) => {
    btn.addEventListener("click", () => {
      openRateModal(btn.dataset.targetType || "area", btn.dataset.targetId || "");
    });
  });

  // Drag-to-dismiss on results sheet
  attachSheetDrag(el.results, () => hideRouteResults());
}

export function applyPickedStart(lat, lng, label) {
  setStart(lat, lng);
  state.start = { lat, lng };
  el.start.value = label || `${lat.toFixed(5)}, ${lng.toFixed(5)}`;
  updateGoEnabled();
  if (state.routes && state.start && state.end) queueRouteRefresh();
  else autoRoute();
}

export function applyPickedEnd(lat, lng, label) {
  setEnd(lat, lng);
  state.end = { lat, lng };
  const displayLabel = label || `${lat.toFixed(5)}, ${lng.toFixed(5)}`;
  el.end.value = displayLabel;
  // Also sync editor mirror
  if (el.endEditor) el.endEditor.value = displayLabel;
  updateGoEnabled();
  // Auto-route: no Go button needed
  autoRoute();
}
