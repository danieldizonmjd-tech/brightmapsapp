import { state } from "./state.js";
import { safeJson } from "./lib.js";

function runtimeConfig() {
  if (typeof window === "undefined") return {};
  const cfg = window.BRIGHTMAPS_RUNTIME;
  return cfg && typeof cfg === "object" ? cfg : {};
}

function normalizedApiBase() {
  const raw = String(runtimeConfig().apiBaseUrl || "").trim();
  if (!raw) return "";
  return raw.endsWith("/") ? raw : `${raw}/`;
}

export function apiUrl(path) {
  if (/^[a-z]+:\/\//i.test(path)) return path;
  const apiBase = normalizedApiBase();
  if (!apiBase) return path;
  const normalizedPath = path.startsWith("/") ? path.slice(1) : path;
  return new URL(normalizedPath, apiBase).toString();
}

export async function loadConfig() {
  // If there is no apiBase (Capacitor/device mode), use a minimal config
  // without attempting a network call to the Python backend.
  const apiBase = normalizedApiBase();
  if (!apiBase) {
    const data = { map_provider: "google", firebase: null };
    state.config = data;
    return data;
  }

  try {
    const res = await fetch(apiUrl("/api/config"));
    const data = await safeJson(res);
    state.config = data;
    // Store Google Maps API key in runtime config for the loader
    if (data.googleMapsApiKey && window.BRIGHTMAPS_RUNTIME) {
      window.BRIGHTMAPS_RUNTIME.googleMapsApiKey = data.googleMapsApiKey;
    }
    return data;
  } catch (err) {
    // Backend unreachable — fall back to minimal config so the map still loads.
    const data = { map_provider: "google", firebase: null };
    state.config = data;
    return data;
  }
}

export function setToken(token) {
  state.token = token || null;
  if (state.token) localStorage.setItem("wm-auth-token", state.token);
  else localStorage.removeItem("wm-auth-token");
}

export async function apiFetch(url, options = {}) {
  const headers = { ...(options.headers || {}) };
  if (state.token) headers.Authorization = `Bearer ${state.token}`;
  return fetch(apiUrl(url), { ...options, headers });
}

async function checkedFetch(url, options) {
  const res = await apiFetch(url, options);
  if (!res.ok) {
    const body = await res.text().catch(() => "");
    throw new Error(`HTTP ${res.status}: ${body.slice(0, 200)}`);
  }
  return safeJson(res);
}

export async function apiGet(url) {
  return checkedFetch(url);
}

export async function apiPost(url, body) {
  return checkedFetch(url, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
}

export async function apiPut(url, body) {
  return checkedFetch(url, {
    method: "PUT",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  });
}

export async function apiDelete(url) {
  return checkedFetch(url, { method: "DELETE" });
}

export async function restoreSessionFromStorage() {
  const token = localStorage.getItem("wm-auth-token");
  if (token) setToken(token);
  if (location.hostname === "localhost" || location.hostname === "127.0.0.1") {
    const url = new URL(window.location.href);
    if (url.searchParams.has("dev")) setToken("dev-bypass");
  }
}
