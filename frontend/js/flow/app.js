import { initDomRefs, state, el } from "./state.js";
import { fmtLocalDateTimeValue } from "./lib.js";
import { loadConfig, setToken } from "./api.js";
import { loadGoogleMaps, initMap, setStart } from "./maps.js";
import { wirePlacesInputs } from "./places.js";
import { restoreSession, restoreFirebaseIdentitySession, wireAuthUi } from "./auth.js";
import { wireControls, applyPickedEnd, applyPickedStart } from "./controls.js";
import { getBestUserPosition, getFastStartupPosition, getStoredUserPosition } from "./geo.js";
import { initLocalVibe } from "./local-vibe.js";
import { loadWeather } from "./weather.js";
import { toast, updateAccountLabel } from "./ui.js";

const STARTUP_FALLBACK = { lat: 33.749, lng: -84.388, label: "Atlanta, GA", zoom: 12 };
const STARTUP_GEO_TIMEOUT_MS = 2200;
const MOBILE_QUERY = "(max-width: 760px)";

/** Hide the Capacitor native splash screen as soon as the web layer is ready. */
function hideSplash() {
  try {
    if (window.Capacitor?.Plugins?.SplashScreen) {
      window.Capacitor.Plugins.SplashScreen.hide();
    }
  } catch (_) { /* non-Capacitor environments */ }
}

function setStartupLoadingVisible(visible) {
  if (el.loading) el.loading.hidden = !visible;
}

function setLocationSetupVisible(visible) {
  if (el.setup) el.setup.hidden = !visible;
}

function setLocationSetupStatus(message = "") {
  if (!el.setupStatus) return;
  el.setupStatus.hidden = !message;
  el.setupStatus.textContent = message;
}

function isMobileViewport() {
  return window.matchMedia?.(MOBILE_QUERY).matches ?? window.innerWidth <= 760;
}

async function getGeolocationPermissionState() {
  if (!navigator.permissions?.query) return "prompt";
  try {
    const status = await navigator.permissions.query({ name: "geolocation" });
    return status?.state || "prompt";
  } catch {
    return "prompt";
  }
}

function configureLocationSetup(permissionState, hasStoredPos) {
  if (el.setupTitle) {
    el.setupTitle.textContent = permissionState === "denied"
      ? "Location is blocked on this device"
      : "Start from where you actually are";
  }
  if (el.setupSub) {
    el.setupSub.textContent = permissionState === "denied"
      ? "BrightMaps can still open, but to start from your real spot you will need to re-enable location in your browser settings."
      : "Allow location on mobile so BrightMaps can open near your real position instead of a generic fallback.";
  }
  if (el.setupAllow) {
    el.setupAllow.textContent = permissionState === "denied" ? "Try location again" : "Use my location";
  }
  if (el.setupSkip) {
    el.setupSkip.textContent = hasStoredPos ? "Use recent area" : "Not now";
  }
  setLocationSetupStatus(permissionState === "denied"
    ? "If the browser cannot ask again, BrightMaps will fall back to your recent area or the default city."
    : "");
}

async function waitForMobileLocationSetup(permissionState, hasStoredPos) {
  configureLocationSetup(permissionState, hasStoredPos);
  setLocationSetupVisible(true);
  return new Promise((resolve) => {
    const finish = (choice) => {
      setLocationSetupVisible(false);
      el.setupAllow?.removeEventListener("click", onAllow);
      el.setupSkip?.removeEventListener("click", onSkip);
      resolve(choice);
    };
    const onAllow = () => finish("allow");
    const onSkip = () => finish("skip");
    el.setupAllow?.addEventListener("click", onAllow);
    el.setupSkip?.addEventListener("click", onSkip);
  });
}

async function init() {
  initDomRefs();

  // ── Testing bypass: auto-inject dev token so routing never returns 401 ──
  // Remove this line (and the setToken import) before production auth launch.
  setToken("dev-bypass");

  let didReportBootError = false;
  let bootComplete = false;
  const reportBootError = (title, err) => {
    if (bootComplete) return;
    if (didReportBootError) return;
    didReportBootError = true;
    const msg = err?.message
      ? err.message
      : typeof err === "string"
        ? err
        : "";
    const detail = msg ? ` ${msg}` : "";
    toast(`${title}.${detail}`, "error", 12000);
    if (el.weatherText) el.weatherText.textContent = "Map offline";
    setLocationSetupVisible(false);
    setStartupLoadingVisible(false);
  };

  window.addEventListener("unhandledrejection", (ev) => {
    const reason = ev?.reason instanceof Error ? ev.reason : new Error(String(ev?.reason || "Unknown error"));
    // Ignore opaque cross-origin errors — the specific boot handlers already cover those
    if (reason.message === "Script error" || reason.message === "Script error.") return;
    reportBootError("App error", reason);
  });
  window.addEventListener("error", (ev) => {
    // "Script error" is a sanitized cross-origin error (e.g. from Google Maps CDN).
    // The specific try-catch blocks below handle those failures with better messages.
    if (!ev.error && (!ev.message || ev.message === "Script error" || ev.message === "Script error.")) return;
    const err = ev?.error instanceof Error ? ev.error : new Error(String(ev?.message || "Unknown error"));
    reportBootError("App error", err);
  });

  if (window.location.protocol === "file:") {
    toast("Open via the backend (http://127.0.0.1:8000/). file:// mode blocks API calls.", "error", 12000);
    setStartupLoadingVisible(false);
    return;
  }
  if (window.location.hostname === "0.0.0.0") {
    toast("Tip: open http://127.0.0.1:8000/ or http://localhost:8000/ instead of 0.0.0.0.", "info", 9000);
  }

  if (el.depart) el.depart.value = fmtLocalDateTimeValue(new Date());

  const storedPos = getStoredUserPosition();
  const mobileViewport = isMobileViewport();
  const permissionStatePromise = getGeolocationPermissionState();
  const configLoadPromise = Promise.allSettled([
    loadConfig(),
    restoreSession(),
  ]);

  // Auto-request geolocation immediately — skip mobile location setup prompt
  let shouldRequestLiveLocation = Boolean(navigator.geolocation);
  let preciseStartupLocation = Boolean(navigator.geolocation);

  setStartupLoadingVisible(true);
  if (el.weatherText) {
    el.weatherText.textContent = shouldRequestLiveLocation
      ? "Finding your location…"
      : storedPos
        ? "Opening near your recent area…"
        : "Opening BrightMaps…";
  }

  try {
    const [configResult] = await configLoadPromise;
    if (configResult.status === "rejected") throw configResult.reason;
  } catch (e) {
    reportBootError("Failed to load config (/api/config)", e);
    return;
  }

  if (!state.config) {
    reportBootError("Config not loaded", "state.config is null after loadConfig.");
    setStartupLoadingVisible(false);
    return;
  }

  try {
    await loadGoogleMaps();
  } catch (e) {
    reportBootError("Google Maps JS API failed to load", e);
    return;
  }

  try {
    initMap();
    // Google Maps fires 'idle' after first tiles load
    google.maps.event.addListenerOnce(state.map, "idle", () => {
      if (didReportBootError) return;
      if (el.weatherText && el.weatherText.textContent === "Finding your location…") el.weatherText.textContent = "Map ready";
    });
  } catch (e) {
    reportBootError("Map failed to initialize", e);
    return;
  }

  wireAuthUi();
  await restoreFirebaseIdentitySession();
  wireControls();
  updateAccountLabel();
  el.authLogout.hidden = !(state.token && state.token !== "dev-bypass" && state.token !== "guest-bypass");

  wirePlacesInputs({
    onPickStart: applyPickedStart,
    onPickEnd: applyPickedEnd,
  });

  const applyGeo = (pos, { label = "Current location", zoom = 15 } = {}) => {
    const lat = pos.coords.latitude;
    const lng = pos.coords.longitude;
    setStart(lat, lng);
    state.start = { lat, lng };
    el.start.value = label;
    state.map?.setCenter({ lat, lng });
    state.map?.setZoom(zoom);
  };

  const fallbackGeo = () => {
    applyGeo(
      { coords: { latitude: STARTUP_FALLBACK.lat, longitude: STARTUP_FALLBACK.lng } },
      { label: STARTUP_FALLBACK.label, zoom: STARTUP_FALLBACK.zoom }
    );
  };

  // Hard outer timeout: iOS geolocation waits indefinitely for the permission dialog.
  // If the user doesn't respond (or Simulator auto-denies), we must not hang the boot.
  const GEO_HARD_TIMEOUT_MS = 7000;
  const geoRace = (p) => Promise.race([
    p,
    new Promise((_, rej) => setTimeout(() => rej(new Error("geo-timeout")), GEO_HARD_TIMEOUT_MS)),
  ]);

  const startupPos = shouldRequestLiveLocation
    ? await geoRace(preciseStartupLocation
      ? getBestUserPosition({
          desiredAccuracyM: 45,
          firstFixTimeoutMs: 3600,
          refineMaxMs: 1800,
        })
      : getFastStartupPosition({
          timeoutMs: STARTUP_GEO_TIMEOUT_MS,
          maximumAgeMs: 5 * 60 * 1000,
        })).catch(() => null)
    : null;

  if (startupPos) {
    applyGeo(startupPos);
  } else if (storedPos) {
    applyGeo(storedPos, { label: "Recent location", zoom: 14 });
  } else {
    fallbackGeo();
  }

  initLocalVibe();
  setStartupLoadingVisible(false);
  // Clear "Finding your location…" text now that boot is complete
  if (el.weatherText && el.weatherText.textContent === "Finding your location…") {
    el.weatherText.textContent = startupPos ? "Map ready" : "Map ready";
  }
  hideSplash();

  if (shouldRequestLiveLocation && (!startupPos || !preciseStartupLocation || Number(startupPos?.coords?.accuracy ?? 9999) > 35)) {
    getBestUserPosition({
      desiredAccuracyM: 35,
      firstFixTimeoutMs: 2400,
      refineMaxMs: 1800,
      allowCached: false,
    }).then((pos) => applyGeo(pos)).catch(() => {});
  }

  window.setTimeout(() => loadWeather(), 1100);
  bootComplete = true;
}

document.addEventListener("DOMContentLoaded", () => {
  init();
});
