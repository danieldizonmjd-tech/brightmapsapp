import { state, el } from "./state.js";
import { toast } from "./ui.js";
import { apiGet, apiPost, apiPut, apiDelete } from "./api.js";
import { escapeHtml, fmtLocalDateTimeValue } from "./lib.js";
import { setStart, setEnd } from "./maps.js";
import { findRoutes } from "./routing.js";
import { continueAsGuest, openAuthModal, signOut } from "./auth.js";

// ── Severity colour helpers ───────────────────────────────────────

const SEVERITY_COLORS = { high: "#e53e3e", medium: "#ed8936", low: "#ecc94b" };
const CATEGORIES = ["unsafe_area", "poor_lighting", "blocked_path", "harassment", "construction", "other"];

function severityColor(severity) {
  return SEVERITY_COLORS[severity] || SEVERITY_COLORS.medium;
}

function categoryLabel(cat) {
  return (cat || "other").replace(/_/g, " ").replace(/\b\w/g, (c) => c.toUpperCase());
}

// ════════════════════════════════════════════════════════════════════
//  A.  Safety Reporting
// ════════════════════════════════════════════════════════════════════

export function openReportModal() {
  if (!el.reportModal) return;
  el.reportModal.hidden = false;
  el.reportModal.classList.add("is-open");

  // Pre-fill lat/lng from map centre or last known position
  const center = state.map?.getCenter?.();
  const lat = center ? (typeof center.lat === "function" ? center.lat() : center.lat) : 0;
  const lng = center ? (typeof center.lng === "function" ? center.lng() : center.lng) : 0;

  const latIn = el.reportModal.querySelector("[name='lat']");
  const lngIn = el.reportModal.querySelector("[name='lng']");
  if (latIn) latIn.value = lat.toFixed(6);
  if (lngIn) lngIn.value = lng.toFixed(6);
}

function closeReportModal() {
  if (!el.reportModal) return;
  el.reportModal.hidden = true;
  el.reportModal.classList.remove("is-open");
}

export async function submitReport(data) {
  if (data.lat == null || data.lng == null || !Number.isFinite(data.lat) || !Number.isFinite(data.lng) || !data.category) {
    toast("Please fill in all required fields.", "error");
    return;
  }
  try {
    const res = await apiPost("/api/social/incidents", data);
    toast("Incident reported — thank you!", "success");
    closeReportModal();
    if (res && res.id) addIncidentMarker(res);
  } catch (err) {
    toast("Failed to submit report.", "error");
  }
}

export async function loadNearbyIncidents(lat, lng, radiusKm = 2) {
  try {
    const data = await apiGet(
      `/api/social/incidents?lat=${lat}&lng=${lng}&radius_km=${radiusKm}`,
    );
    const incidents = Array.isArray(data) ? data : data?.incidents || [];
    clearIncidentMarkers();
    incidents.forEach((inc) => addIncidentMarker(inc));
    return incidents;
  } catch (err) {
    toast("Could not load nearby incidents.", "error");
    return [];
  }
}

function addIncidentMarker(incident) {
  if (!state.map) return;
  const color = severityColor(incident.severity);

  // Create SVG circle marker element
  const markerEl = document.createElement("div");
  markerEl.style.cssText = `width:18px;height:18px;border-radius:50%;background:${color};opacity:0.85;border:2px solid #fff;cursor:pointer;`;
  markerEl.title = categoryLabel(incident.category);

  const marker = new google.maps.marker.AdvancedMarkerElement({
    position: { lat: incident.lat, lng: incident.lng },
    map: state.map,
    content: markerEl,
  });

  const popupContent = `
    <div style="font-family:system-ui;max-width:220px">
      <strong>${escapeHtml(categoryLabel(incident.category))}</strong>
      <div style="font-size:12px;color:#666;margin:4px 0">
        Severity: <span style="color:${color};font-weight:600">${escapeHtml(incident.severity || "medium")}</span>
      </div>
      ${incident.description ? `<p style="font-size:13px;margin:6px 0 0">${escapeHtml(incident.description)}</p>` : ""}
    </div>`;
  const infoWindow = new google.maps.InfoWindow({ content: popupContent });
  marker.addListener("click", () => infoWindow.open({ anchor: marker, map: state.map }));

  state.incidentMarkers.push(marker);
}

function clearIncidentMarkers() {
  state.incidentMarkers.forEach((m) => { m.map = null; });
  state.incidentMarkers = [];
}

export async function upvoteIncident(id) {
  try {
    await apiPost(`/api/social/incidents/${id}/upvote`);
    toast("Upvoted", "success", 1500);
  } catch {
    toast("Could not upvote.", "error");
  }
}

// ════════════════════════════════════════════════════════════════════
//  B.  Walk With Me
// ════════════════════════════════════════════════════════════════════

export async function startWalkSession(emergencyContacts = []) {
  if (state.walkSession) {
    toast("Walk session already active.", "info");
    return;
  }
  try {
    const data = await apiPost("/api/social/walkwithme/start", { emergency_contacts: emergencyContacts });
    state.walkSession = data;
    toast("Walk session started — stay safe!", "success");

    // Show share panel
    if (el.walkWithMePanel) {
      el.walkWithMePanel.hidden = false;
      el.walkWithMePanel.classList.add("is-active");
      const linkEl = el.walkWithMePanel.querySelector(".wm-share-link");
      if (linkEl) linkEl.textContent = data.share_url || data.share_token || "";
    }

    // Start position updates every 10 seconds
    state.walkWatchInterval = window.setInterval(async () => {
      try {
        const pos = await new Promise((resolve, reject) =>
          navigator.geolocation.getCurrentPosition(resolve, reject, { enableHighAccuracy: true, timeout: 8000 }),
        );
        await updateWalkPosition(pos.coords.latitude, pos.coords.longitude);
      } catch { /* silent — next tick will retry */ }
    }, 10_000);
  } catch (err) {
    toast("Could not start walk session.", "error");
  }
}

export async function updateWalkPosition(lat, lng) {
  try {
    await apiPut("/api/social/walkwithme/update", { lat, lng });
  } catch { /* non-critical */ }
}

export async function triggerSOS() {
  try {
    const data = await apiPost("/api/social/walkwithme/sos");
    const contacts = data?.emergency_contacts || [];

    // Full-screen red SOS overlay
    let overlay = document.getElementById("wm-sos-overlay");
    if (!overlay) {
      overlay = document.createElement("div");
      overlay.id = "wm-sos-overlay";
      Object.assign(overlay.style, {
        position: "fixed", inset: "0", zIndex: "99999",
        background: "#e53e3e", color: "#fff",
        display: "flex", flexDirection: "column",
        alignItems: "center", justifyContent: "center",
        fontSize: "2rem", fontWeight: "700",
        fontFamily: "system-ui, sans-serif",
      });
      document.body.appendChild(overlay);
    }
    overlay.innerHTML = `
      <div style="font-size:4rem;margin-bottom:16px">🚨 SOS</div>
      <p>Emergency alert sent</p>
      ${contacts.length ? `<p style="font-size:1rem;margin-top:12px">Contacting: ${escapeHtml(contacts.join(", "))}</p>` : ""}
      <button id="wm-sos-dismiss" style="margin-top:24px;padding:12px 32px;font-size:1.2rem;
        border:2px solid #fff;border-radius:12px;background:transparent;color:#fff;cursor:pointer">
        Dismiss
      </button>`;
    overlay.hidden = false;

    document.getElementById("wm-sos-dismiss")?.addEventListener("click", () => { overlay.hidden = true; });

    // Vibrate
    if (navigator.vibrate) navigator.vibrate([300, 100, 300, 100, 600]);

    // Flash effect
    let flashes = 0;
    const flashInterval = window.setInterval(() => {
      overlay.style.opacity = overlay.style.opacity === "0.4" ? "1" : "0.4";
      if (++flashes >= 10) { clearInterval(flashInterval); overlay.style.opacity = "1"; }
    }, 300);

    // Try to call the first emergency contact
    if (contacts.length) {
      const tel = contacts[0].replace(/[^+\d]/g, "");
      if (tel) window.open(`tel:${tel}`, "_self");
    }
  } catch {
    toast("SOS failed — try calling emergency services directly.", "error");
  }
}

export function triggerFakeCall() {
  // Create overlay
  let overlay = document.getElementById("wm-fake-call-overlay");
  if (!overlay) {
    overlay = document.createElement("div");
    overlay.id = "wm-fake-call-overlay";
    Object.assign(overlay.style, {
      position: "fixed", inset: "0", zIndex: "99998",
      background: "linear-gradient(135deg, #1a1a2e 0%, #16213e 100%)",
      color: "#fff", display: "flex", flexDirection: "column",
      alignItems: "center", justifyContent: "center",
      fontFamily: "system-ui, sans-serif",
    });
    document.body.appendChild(overlay);
  }

  overlay.innerHTML = `
    <div style="font-size:1rem;opacity:0.7;margin-bottom:8px">incoming call</div>
    <div style="font-size:2.4rem;font-weight:700;margin-bottom:32px">Mom</div>
    <div style="display:flex;gap:48px">
      <button id="wm-fake-decline" style="width:64px;height:64px;border-radius:50%;
        background:#e53e3e;border:none;font-size:1.6rem;cursor:pointer" aria-label="Decline">✕</button>
      <button id="wm-fake-answer" style="width:64px;height:64px;border-radius:50%;
        background:#38a169;border:none;font-size:1.6rem;cursor:pointer" aria-label="Answer">📞</button>
    </div>`;
  overlay.hidden = false;

  // Vibrate pattern (ring-like)
  if (navigator.vibrate) navigator.vibrate([400, 200, 400, 200, 400, 200, 400, 200, 400]);

  // Generate ringtone via Web Audio API
  let audioCtx = null;
  let oscillator = null;
  let gainNode = null;
  try {
    audioCtx = new (window.AudioContext || window.webkitAudioContext)();
    oscillator = audioCtx.createOscillator();
    gainNode = audioCtx.createGain();
    oscillator.type = "sine";
    oscillator.frequency.value = 440;
    gainNode.gain.value = 0.15;
    oscillator.connect(gainNode).connect(audioCtx.destination);
    oscillator.start();

    // Ring pattern: on 1s, off 2s
    let ringOn = true;
    const ringInterval = window.setInterval(() => {
      ringOn = !ringOn;
      gainNode.gain.value = ringOn ? 0.15 : 0;
    }, 1000);

    // Store for cleanup
    overlay._ringCleanup = () => {
      clearInterval(ringInterval);
      try { oscillator.stop(); } catch { /* already stopped */ }
      try { audioCtx.close(); } catch { /* ok */ }
    };
  } catch { /* Web Audio not available */ }

  function dismiss() {
    overlay.hidden = true;
    if (navigator.vibrate) navigator.vibrate(0);
    if (overlay._ringCleanup) overlay._ringCleanup();
  }

  document.getElementById("wm-fake-answer")?.addEventListener("click", dismiss);
  document.getElementById("wm-fake-decline")?.addEventListener("click", dismiss);

  // Auto-dismiss after 15 seconds
  window.setTimeout(() => {
    if (!overlay.hidden) dismiss();
  }, 15_000);
}

export async function stopWalkSession() {
  try {
    await apiDelete("/api/social/walkwithme/stop");
  } catch { /* ok if already stopped */ }

  if (state.walkWatchInterval) {
    clearInterval(state.walkWatchInterval);
    state.walkWatchInterval = null;
  }
  state.walkSession = null;

  if (el.walkWithMePanel) {
    el.walkWithMePanel.hidden = true;
    el.walkWithMePanel.classList.remove("is-active");
  }
  toast("Walk session ended.", "info", 2000);
}

// ════════════════════════════════════════════════════════════════════
//  C.  Save Places / Collections
// ════════════════════════════════════════════════════════════════════

const HUB_STORAGE_KEY = "wm-places-hub-v1";
const HUB_DEFAULT = {
  home: null,
  work: null,
  places: [],
  commute: {
    morningTime: "08:15",
    eveningTime: "17:30",
  },
};

function defaultHubState() {
  return {
    home: null,
    work: null,
    places: [],
    commute: {
      morningTime: HUB_DEFAULT.commute.morningTime,
      eveningTime: HUB_DEFAULT.commute.eveningTime,
    },
  };
}

function hasSyncedAccount() {
  return !!(state.token && state.token !== "guest-bypass");
}

function loadHubState() {
  if (state.savedHub) return state.savedHub;
  try {
    const raw = localStorage.getItem(HUB_STORAGE_KEY);
    if (!raw) {
      state.savedHub = defaultHubState();
      return state.savedHub;
    }
    const parsed = JSON.parse(raw);
    state.savedHub = {
      ...defaultHubState(),
      ...parsed,
      commute: {
        ...HUB_DEFAULT.commute,
        ...(parsed?.commute || {}),
      },
      places: Array.isArray(parsed?.places) ? parsed.places : [],
    };
  } catch {
    state.savedHub = defaultHubState();
  }
  return state.savedHub;
}

function persistHubState(next) {
  state.savedHub = {
    ...defaultHubState(),
    ...next,
    commute: {
      ...HUB_DEFAULT.commute,
      ...(next?.commute || {}),
    },
    places: Array.isArray(next?.places) ? next.places : [],
  };
  localStorage.setItem(HUB_STORAGE_KEY, JSON.stringify(state.savedHub));
  return state.savedHub;
}

function placeFromCurrent(which) {
  const coords = which === "start" ? state.start : state.end;
  const label = (which === "start" ? el.start?.value : el.end?.value)?.trim();
  if (!coords || !Number.isFinite(coords.lat) || !Number.isFinite(coords.lng)) return null;
  return {
    id: `local-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`,
    label: label || (which === "start" ? "Current start" : "Current destination"),
    lat: coords.lat,
    lng: coords.lng,
    source: which,
    updatedAt: new Date().toISOString(),
  };
}

function slotCopy(place, fallback) {
  if (!place) {
    return {
      name: "Not set yet",
      meta: fallback,
      startDisabled: true,
      endDisabled: true,
    };
  }
  return {
    name: place.label,
    meta: `${place.lat.toFixed(4)}, ${place.lng.toFixed(4)}`,
    startDisabled: false,
    endDisabled: false,
  };
}

function nextOccurrence(timeStr) {
  const [rawHour = "8", rawMinute = "15"] = String(timeStr || "08:15").split(":");
  const hour = Number.parseInt(rawHour, 10);
  const minute = Number.parseInt(rawMinute, 10);
  const next = new Date();
  next.setSeconds(0, 0);
  next.setHours(Number.isFinite(hour) ? hour : 8, Number.isFinite(minute) ? minute : 15, 0, 0);
  if (next.getTime() <= Date.now()) next.setDate(next.getDate() + 1);
  return next;
}

function applyStoredPlace(place, target) {
  if (!place) return false;
  if (target === "start") {
    setStart(place.lat, place.lng);
    state.start = { lat: place.lat, lng: place.lng };
    if (el.start) el.start.value = place.label;
  } else {
    setEnd(place.lat, place.lng);
    state.end = { lat: place.lat, lng: place.lng };
    if (el.end) el.end.value = place.label;
  }
  if (el.go) el.go.disabled = !(state.start && state.end);
  return true;
}

function localSavedPlacesMarkup(model) {
  if (!model.places.length) {
    return `<div class="wm-hub-empty">Save current starts or destinations here for one-tap routing later.</div>`;
  }
  return model.places.map((place) => `
    <div class="wm-hub-place-row" data-place-id="${place.id}">
      <div class="wm-hub-place-copy">
        <div class="wm-hub-place-name">${escapeHtml(place.label)}</div>
        <div class="wm-hub-place-meta">${escapeHtml(place.source === "start" ? "Saved from start" : "Saved from destination")}</div>
      </div>
      <div class="wm-hub-place-actions">
        <button class="wm-hub-mini" type="button" data-hub-action="use-place-start" data-place-id="${place.id}">Start</button>
        <button class="wm-hub-mini" type="button" data-hub-action="use-place-end" data-place-id="${place.id}">Go</button>
        <button class="wm-hub-mini is-danger" type="button" data-hub-action="remove-place" data-place-id="${place.id}">Remove</button>
      </div>
    </div>`).join("");
}

function syncedCollectionsMarkup(collections) {
  if (!collections.length) {
    return `<div class="wm-hub-empty">No synced collections yet. Sign in to keep places across devices.</div>`;
  }
  return collections.map((col) => {
    const places = Array.isArray(col.places) ? col.places : [];
    return `
      <div class="wm-collection-card" data-id="${col.id}">
        <div class="wm-collection-head" data-hub-action="toggle-synced" data-id="${col.id}">
          <div class="wm-collection-icon">
            <svg viewBox="0 0 24 24"><path d="M5 5h14v14H5z"/><path d="M9 9h6v6H9z"/></svg>
          </div>
          <div class="wm-collection-info">
            <div class="wm-collection-name">${escapeHtml(col.name || "Untitled")}</div>
            <div class="wm-collection-count">${places.length || (col.place_count ?? 0)} saved</div>
          </div>
          <div class="wm-collection-arrow">
            <svg viewBox="0 0 24 24"><polyline points="9 6 15 12 9 18"/></svg>
          </div>
        </div>
        <div class="wm-collection-body">
          ${places.length
            ? places.map((place) => `
              <div class="wm-collection-place">
                <span class="wm-collection-place-dot"></span>
                <span>${escapeHtml(place.name || "Unnamed place")}</span>
              </div>`).join("")
            : `<div class="wm-collection-place"><span class="wm-collection-place-dot"></span><span>No synced places yet</span></div>`}
        </div>
      </div>`;
  }).join("");
}

export async function loadCollections() {
  if (!hasSyncedAccount()) {
    state.collections = [];
    return [];
  }
  try {
    const data = await apiGet("/api/social/collections");
    state.collections = Array.isArray(data) ? data : data?.collections || [];
    return state.collections;
  } catch {
    state.collections = [];
    return [];
  }
}

export async function createCollection(name, description = "") {
  if (!hasSyncedAccount()) {
    toast("You can save places locally as a guest. Sign in to sync collections.", "info", 2400);
    return null;
  }
  try {
    const col = await apiPost("/api/social/collections", { name, description });
    toast(`Collection "${name}" created`, "success", 2000);
    state.collections.push(col);
    return col;
  } catch {
    toast("Failed to create collection.", "error");
    return null;
  }
}

export async function savePlace(collectionId, placeData) {
  if (!hasSyncedAccount()) {
    toast("Sign in to sync places to collections. Guest saves stay on this device.", "info", 2600);
    return null;
  }
  try {
    const place = await apiPost(`/api/social/collections/${collectionId}/places`, placeData);
    toast("Place saved!", "success", 2000);
    return place;
  } catch {
    toast("Could not save place.", "error");
    return null;
  }
}

export async function removePlace(collectionId, placeId) {
  if (!hasSyncedAccount()) return;
  try {
    await apiDelete(`/api/social/collections/${collectionId}/places/${placeId}`);
    // Update local state
    const col = state.collections.find((c) => String(c.id) === String(collectionId));
    if (col?.places) {
      col.places = col.places.filter((p) => String(p.id || p.place_id) !== String(placeId));
    }
    toast("Place removed.", "info", 1800);
  } catch {
    toast("Could not remove place.", "error");
  }
}

function renderSavedTab(model) {
  const savedPanel = el.collectionsPanel?.querySelector('[data-hub-panel="saved"]');
  if (!savedPanel) return;
  const home = slotCopy(model.home, "Set home from your current start or destination.");
  const work = slotCopy(model.work, "Set work from your current route context.");
  savedPanel.innerHTML = `
    <div class="wm-hub-hero">
      <div class="wm-hub-hero-copy">
        <span class="wm-hub-kicker">Everyday places</span>
        <h3>Home, work, and repeat stops.</h3>
        <p>Keep the places you return to most just above the map instead of buried in search history.</p>
      </div>
      <div class="wm-hub-hero-badge">${model.places.length + (model.home ? 1 : 0) + (model.work ? 1 : 0)} saved</div>
    </div>

    <div class="wm-hub-slot-grid">
      <div class="wm-hub-slot">
        <div class="wm-hub-slot-eyebrow">Home</div>
        <div class="wm-hub-slot-name">${escapeHtml(home.name)}</div>
        <div class="wm-hub-slot-meta">${escapeHtml(home.meta)}</div>
        <div class="wm-hub-slot-actions">
          <button class="wm-hub-mini" type="button" data-hub-action="use-home-start" ${home.startDisabled ? "disabled" : ""}>Start</button>
          <button class="wm-hub-mini" type="button" data-hub-action="use-home-end" ${home.endDisabled ? "disabled" : ""}>Go</button>
        </div>
      </div>
      <div class="wm-hub-slot">
        <div class="wm-hub-slot-eyebrow">Work</div>
        <div class="wm-hub-slot-name">${escapeHtml(work.name)}</div>
        <div class="wm-hub-slot-meta">${escapeHtml(work.meta)}</div>
        <div class="wm-hub-slot-actions">
          <button class="wm-hub-mini" type="button" data-hub-action="use-work-start" ${work.startDisabled ? "disabled" : ""}>Start</button>
          <button class="wm-hub-mini" type="button" data-hub-action="use-work-end" ${work.endDisabled ? "disabled" : ""}>Go</button>
        </div>
      </div>
    </div>

    <div class="wm-hub-action-row">
      <button class="wm-primary wm-hub-action-main" type="button" data-hub-action="set-home-start">Set home from start</button>
      <button class="wm-primary wm-hub-action-main" type="button" data-hub-action="set-work-end">Set work from destination</button>
    </div>

    <div class="wm-hub-composer">
      <div class="wm-hub-section-head">
        <span>Save another common place</span>
        <span class="wm-weather-pill">${hasSyncedAccount() ? "device + sync" : "device only"}</span>
      </div>
      <input id="wm-hub-place-label" class="wm-hub-input" type="text" placeholder="Label this place (Gym, Grocery, Studio)">
      <div class="wm-hub-action-row">
        <button class="wm-hub-btn-secondary" type="button" data-hub-action="save-place-start">Save current start</button>
        <button class="wm-hub-btn-secondary" type="button" data-hub-action="save-place-end">Save current destination</button>
      </div>
    </div>

    <div class="wm-hub-section">
      <div class="wm-hub-section-head">
        <span>Quick places</span>
        <span class="wm-weather-pill">${model.places.length} local</span>
      </div>
      <div class="wm-hub-places">${localSavedPlacesMarkup(model)}</div>
    </div>

    <div class="wm-hub-section">
      <div class="wm-hub-section-head">
        <span>Synced collections</span>
        <span class="wm-weather-pill">${hasSyncedAccount() ? `${state.collections.length} collections` : "sign in to sync"}</span>
      </div>
      <div class="wm-hub-sync-list">${syncedCollectionsMarkup(state.collections)}</div>
    </div>`;
}

function renderCommuteTab(model) {
  const commutePanel = el.collectionsPanel?.querySelector('[data-hub-panel="commute"]');
  if (!commutePanel) return;
  const hasCore = !!(model.home && model.work);
  commutePanel.innerHTML = `
    <div class="wm-hub-hero commute">
      <div class="wm-hub-hero-copy">
        <span class="wm-hub-kicker">Daily rhythm</span>
        <h3>Plan the next commute in one tap.</h3>
        <p>${hasCore ? "Home and work are set. Use these presets to populate the route instantly." : "Set home and work first, then this tab becomes your daily launchpad."}</p>
      </div>
      <div class="wm-hub-hero-badge">${hasCore ? "ready" : "needs home + work"}</div>
    </div>

    <div class="wm-hub-commute-card">
      <div class="wm-hub-commute-head">
        <div>
          <div class="wm-hub-slot-eyebrow">Morning</div>
          <div class="wm-hub-slot-name">${hasCore ? `${escapeHtml(model.home.label)} → ${escapeHtml(model.work.label)}` : "Home → Work"}</div>
        </div>
        <input class="wm-hub-time-input" type="time" value="${escapeHtml(model.commute.morningTime)}" data-hub-action="commute-time" data-commute="morning">
      </div>
      <button class="wm-primary wm-hub-action-main" type="button" data-hub-action="plan-morning" ${hasCore ? "" : "disabled"}>Plan morning commute</button>
    </div>

    <div class="wm-hub-commute-card">
      <div class="wm-hub-commute-head">
        <div>
          <div class="wm-hub-slot-eyebrow">Evening</div>
          <div class="wm-hub-slot-name">${hasCore ? `${escapeHtml(model.work.label)} → ${escapeHtml(model.home.label)}` : "Work → Home"}</div>
        </div>
        <input class="wm-hub-time-input" type="time" value="${escapeHtml(model.commute.eveningTime)}" data-hub-action="commute-time" data-commute="evening">
      </div>
      <button class="wm-hub-btn-secondary" type="button" data-hub-action="plan-evening" ${hasCore ? "" : "disabled"}>Plan return trip</button>
    </div>

    <div class="wm-hub-note">
      <strong>Tip:</strong> commute plans use the currently selected travel mode and still respect your later departure time picker.
    </div>`;
}

function renderAccountTab(model) {
  const accountPanel = el.collectionsPanel?.querySelector('[data-hub-panel="account"]');
  if (!accountPanel) return;
  const guest = state.token === "guest-bypass";
  const signedIn = hasSyncedAccount();
  const title = signedIn
    ? escapeHtml(state.user?.email || "Signed in")
    : guest
      ? "Guest mode active"
      : "Not signed in";
  const subtitle = signedIn
    ? "Collections and account features sync with your session."
    : guest
      ? "Your saved places stay on this device until you sign in."
      : "You can browse as a guest or sign in to sync everything.";
  accountPanel.innerHTML = `
    <div class="wm-hub-account-card">
      <div class="wm-hub-slot-eyebrow">Account</div>
      <div class="wm-hub-slot-name">${title}</div>
      <div class="wm-hub-slot-meta">${subtitle}</div>
      <div class="wm-hub-account-stats">
        <div class="wm-hub-account-stat"><span>Saved places</span><strong>${model.places.length + (model.home ? 1 : 0) + (model.work ? 1 : 0)}</strong></div>
        <div class="wm-hub-account-stat"><span>Synced collections</span><strong>${signedIn ? state.collections.length : 0}</strong></div>
      </div>
      <div class="wm-hub-account-actions">
        ${signedIn
          ? `
            <button class="wm-primary wm-hub-action-main" type="button" data-hub-action="open-auth">Manage account</button>
            <button class="wm-hub-btn-secondary" type="button" data-hub-action="sign-out">Sign out</button>`
          : guest
            ? `
              <button class="wm-primary wm-hub-action-main" type="button" data-hub-action="open-auth">Create or sign in</button>
              <button class="wm-hub-btn-secondary" type="button" data-hub-action="stay-guest">Keep browsing as guest</button>`
            : `
              <button class="wm-primary wm-hub-action-main" type="button" data-hub-action="open-auth">Sign in or register</button>
              <button class="wm-hub-btn-secondary" type="button" data-hub-action="continue-guest">Continue as guest</button>`}
      </div>
    </div>`;
}

function activateHubTab(tab) {
  if (!el.collectionsPanel) return;
  el.collectionsPanel.querySelectorAll(".wm-hub-tab").forEach((btn) => {
    btn.classList.toggle("is-active", btn.dataset.hubTab === tab);
  });
  el.collectionsPanel.querySelectorAll(".wm-hub-panel").forEach((panel) => {
    panel.classList.toggle("is-active", panel.dataset.hubPanel === tab);
  });
  el.collectionsPanel.dataset.activeTab = tab;
}

async function renderPlacesHub(activeTab = "saved") {
  const model = loadHubState();
  state.collections = await loadCollections();
  renderSavedTab(model);
  renderCommuteTab(model);
  renderAccountTab(model);
  activateHubTab(activeTab);

  el.collectionsPanel?.querySelectorAll('[data-hub-action="toggle-synced"]').forEach((btn) => {
    btn.addEventListener("click", () => {
      const card = btn.closest(".wm-collection-card");
      card?.classList.toggle("is-expanded");
    });
  });
}

export function closeCollectionsPanel() {
  if (!el.collectionsPanel) return;
  el.collectionsPanel.classList.remove("is-open");
  const hubBtn = document.getElementById("wm-hub-btn");
  hubBtn?.classList.remove("is-active");
  window.setTimeout(() => {
    if (!el.collectionsPanel.classList.contains("is-open")) el.collectionsPanel.hidden = true;
  }, 340);
}

function updateHubTime(which, value) {
  const model = loadHubState();
  model.commute[which === "morning" ? "morningTime" : "eveningTime"] = value || model.commute[which === "morning" ? "morningTime" : "eveningTime"];
  persistHubState(model);
}

function setHubSlot(slot, from) {
  const place = placeFromCurrent(from);
  if (!place) {
    toast(`Set a ${from === "start" ? "start" : "destination"} first.`, "error");
    return;
  }
  const model = loadHubState();
  model[slot] = place;
  persistHubState(model);
  renderPlacesHub("saved");
  toast(`${slot === "home" ? "Home" : "Work"} updated.`, "success", 1800);
}

function addHubPlace(from) {
  const place = placeFromCurrent(from);
  if (!place) {
    toast(`Set a ${from === "start" ? "start" : "destination"} first.`, "error");
    return;
  }
  const input = el.collectionsPanel?.querySelector("#wm-hub-place-label");
  const custom = input?.value.trim();
  if (custom) place.label = custom;
  const model = loadHubState();
  model.places.unshift(place);
  model.places = model.places.slice(0, 8);
  persistHubState(model);
  if (input) input.value = "";
  renderPlacesHub("saved");
  toast(`${place.label} saved locally.`, "success", 1800);
}

function removeHubPlace(id) {
  const model = loadHubState();
  model.places = model.places.filter((place) => place.id !== id);
  persistHubState(model);
  renderPlacesHub("saved");
}

async function planCommute(which) {
  const model = loadHubState();
  const start = which === "morning" ? model.home : model.work;
  const end = which === "morning" ? model.work : model.home;
  if (!start || !end) {
    toast("Set both home and work first.", "error");
    return;
  }

  applyStoredPlace(start, "start");
  applyStoredPlace(end, "end");

  const timeKey = which === "morning" ? "morningTime" : "eveningTime";
  if (el.depart) el.depart.value = fmtLocalDateTimeValue(nextOccurrence(model.commute[timeKey]));
  if (el.departMenu) el.departMenu.hidden = false;
  if (el.departLater) el.departLater.classList.add("is-active");

  closeCollectionsPanel();
  await findRoutes();
}

function wireCollectionsPanel() {
  if (!el.collectionsPanel || el.collectionsPanel.dataset.wired === "true") return;
  el.collectionsPanel.dataset.wired = "true";

  el.collectionsPanel.addEventListener("click", async (event) => {
    const btn = event.target.closest("[data-hub-action]");
    if (!btn) return;
    const action = btn.dataset.hubAction;
    if (action === "toggle-tab") {
      activateHubTab(btn.dataset.hubTab);
      return;
    }
    if (action === "set-home-start") return setHubSlot("home", "start");
    if (action === "set-work-end") return setHubSlot("work", "end");
    if (action === "save-place-start") return addHubPlace("start");
    if (action === "save-place-end") return addHubPlace("end");
    if (action === "use-home-start") return applyStoredPlace(loadHubState().home, "start");
    if (action === "use-home-end") return applyStoredPlace(loadHubState().home, "end");
    if (action === "use-work-start") return applyStoredPlace(loadHubState().work, "start");
    if (action === "use-work-end") return applyStoredPlace(loadHubState().work, "end");
    if (action === "use-place-start") return applyStoredPlace(loadHubState().places.find((place) => place.id === btn.dataset.placeId), "start");
    if (action === "use-place-end") return applyStoredPlace(loadHubState().places.find((place) => place.id === btn.dataset.placeId), "end");
    if (action === "remove-place") return removeHubPlace(btn.dataset.placeId);
    if (action === "plan-morning") return planCommute("morning");
    if (action === "plan-evening") return planCommute("evening");
    if (action === "open-auth") {
      closeCollectionsPanel();
      return openAuthModal();
    }
    if (action === "continue-guest") {
      continueAsGuest();
      return renderPlacesHub("account");
    }
    if (action === "sign-out") {
      await signOut();
      return renderPlacesHub("account");
    }
    if (action === "stay-guest") {
      toast("Guest mode stays active on this device.", "info", 1800);
    }
  });

  el.collectionsPanel.addEventListener("change", (event) => {
    const input = event.target.closest('[data-hub-action="commute-time"]');
    if (!input) return;
    updateHubTime(input.dataset.commute, input.value);
  });
}

export function showCollectionsPanel(tab = "saved") {
  if (!el.collectionsPanel) return;
  wireCollectionsPanel();
  el.collectionsPanel.hidden = false;
  el.collectionsPanel.classList.add("is-open");
  document.getElementById("wm-hub-btn")?.classList.add("is-active");
  renderPlacesHub(tab);
}

export function renderCollections(collections) {
  state.collections = Array.isArray(collections) ? collections : [];
  return renderPlacesHub(el.collectionsPanel?.dataset.activeTab || "saved");
}

// ════════════════════════════════════════════════════════════════════
//  D.  Ratings
// ════════════════════════════════════════════════════════════════════

export function openRateModal(targetType, targetId) {
  if (!el.rateModal) return;
  el.rateModal.hidden = false;
  el.rateModal.classList.add("is-open");

  // Store target context
  el.rateModal.dataset.targetType = targetType;
  el.rateModal.dataset.targetId = targetId;

  // Build UI if not already populated
  if (!el.rateModal.querySelector(".wm-rate-form")) {
    const dims = ["safety", "comfort", "vibe"];
    el.rateModal.innerHTML = `
      <form class="wm-rate-form">
        <h3 style="margin:0 0 16px">Rate this ${targetType}</h3>
        ${dims
          .map(
            (dim) => `
          <div class="wm-rate-dim" data-dim="${dim}">
            <label>${dim.charAt(0).toUpperCase() + dim.slice(1)}</label>
            <div class="wm-rate-circles">
              ${[1, 2, 3, 4, 5]
                .map(
                  (v) =>
                    `<button type="button" class="wm-rate-circle" data-value="${v}" aria-label="${dim} ${v}">${v}</button>`,
                )
                .join("")}
            </div>
          </div>`,
          )
          .join("")}
        <textarea name="comment" class="wm-rate-comment" placeholder="Optional comment…" rows="3"></textarea>
        <div style="display:flex;gap:8px;margin-top:12px">
          <button type="submit" class="wm-btn wm-btn-primary">Submit</button>
          <button type="button" class="wm-btn wm-rate-cancel">Cancel</button>
        </div>
      </form>`;

    // Circle selection
    el.rateModal.querySelectorAll(".wm-rate-dim").forEach((dim) => {
      dim.querySelectorAll(".wm-rate-circle").forEach((circle) => {
        circle.addEventListener("click", () => {
          dim.querySelectorAll(".wm-rate-circle").forEach((c) => c.classList.remove("is-selected"));
          circle.classList.add("is-selected");
        });
      });
    });

    // Cancel
    el.rateModal.querySelector(".wm-rate-cancel")?.addEventListener("click", () => closeRateModal());

    // Submit
    el.rateModal.querySelector(".wm-rate-form")?.addEventListener("submit", (e) => {
      e.preventDefault();
      const values = {};
      el.rateModal.querySelectorAll(".wm-rate-dim").forEach((dim) => {
        const sel = dim.querySelector(".wm-rate-circle.is-selected");
        values[dim.dataset.dim] = sel ? parseInt(sel.dataset.value, 10) : null;
      });
      const comment = el.rateModal.querySelector(".wm-rate-comment")?.value || "";
      submitRating({
        target_type: el.rateModal.dataset.targetType,
        target_id: el.rateModal.dataset.targetId,
        safety: values.safety || null,
        comfort: values.comfort || null,
        vibe: values.vibe || null,
        comment,
      });
    });
  }
}

function closeRateModal() {
  if (!el.rateModal) return;
  el.rateModal.hidden = true;
  el.rateModal.classList.remove("is-open");
}

export async function submitRating(data) {
  if (!data.safety && !data.comfort && !data.vibe) {
    toast("Please rate at least one dimension.", "error");
    return;
  }
  try {
    await apiPost("/api/social/ratings", data);
    toast("Rating submitted — thanks!", "success");
    closeRateModal();
  } catch {
    toast("Could not submit rating.", "error");
  }
}

export async function loadAreaRatings(bounds) {
  try {
    const { south, west, north, east } = bounds;
    const data = await apiGet(
      `/api/social/ratings/area?south=${south}&west=${west}&north=${north}&east=${east}`,
    );
    return Array.isArray(data) ? data : data?.grid || data?.ratings || [];
  } catch {
    toast("Could not load area ratings.", "error");
    return [];
  }
}
