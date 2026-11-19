let _cachedPos = null;
let _cachedAt = 0;
const _CACHE_TTL_MS = 30_000;
const _STORED_POS_KEY = "brightmaps:last-position:v1";
const _STORED_POS_TTL_MS = 24 * 60 * 60 * 1000;

function rememberPosition(pos) {
  if (typeof window === "undefined" || !window.localStorage) return;
  try {
    window.localStorage.setItem(_STORED_POS_KEY, JSON.stringify({
      lat: Number(pos?.coords?.latitude),
      lng: Number(pos?.coords?.longitude),
      accuracy: Number(pos?.coords?.accuracy ?? 0),
      ts: Date.now(),
    }));
  } catch {}
}

function cachePosition(pos) {
  _cachedPos = pos;
  _cachedAt = Date.now();
  rememberPosition(pos);
}

export function getStoredUserPosition({ maxAgeMs = _STORED_POS_TTL_MS } = {}) {
  if (typeof window === "undefined" || !window.localStorage) return null;
  try {
    const raw = window.localStorage.getItem(_STORED_POS_KEY);
    if (!raw) return null;
    const stored = JSON.parse(raw);
    const age = Date.now() - Number(stored?.ts ?? 0);
    if (age > maxAgeMs) return null;
    const lat = Number(stored?.lat);
    const lng = Number(stored?.lng);
    const accuracy = Number(stored?.accuracy ?? 120);
    if (!Number.isFinite(lat) || !Number.isFinite(lng)) return null;
    return {
      coords: {
        latitude: lat,
        longitude: lng,
        accuracy: Number.isFinite(accuracy) ? accuracy : 120,
      },
      source: "stored",
      timestamp: Number(stored?.ts ?? Date.now()),
    };
  } catch {
    return null;
  }
}

export async function getFastStartupPosition({ timeoutMs = 2200, maximumAgeMs = 300_000 } = {}) {
  if (!navigator.geolocation) throw new Error("Geolocation not supported");

  if (_cachedPos && (Date.now() - _cachedAt) < maximumAgeMs) return _cachedPos;

  return new Promise((resolve, reject) => {
    navigator.geolocation.getCurrentPosition(
      (pos) => {
        cachePosition(pos);
        resolve(pos);
      },
      reject,
      { enableHighAccuracy: false, timeout: timeoutMs, maximumAge: maximumAgeMs }
    );
  });
}

export async function getBestUserPosition({
  desiredAccuracyM = 50,
  firstFixTimeoutMs = 5000,
  refineMaxMs = 4000,
  allowCached = true,
} = {}) {
  if (!navigator.geolocation) throw new Error("Geolocation not supported");

  // Return cached position if fresh enough
  if (allowCached && _cachedPos && (Date.now() - _cachedAt) < _CACHE_TTL_MS) return _cachedPos;

  return new Promise((resolve, reject) => {
    let resolved = false;
    let best = null;
    let watchId = null;
    let refineTimer = null;

    const finish = (pos) => {
      if (resolved) return;
      resolved = true;
      if (refineTimer) clearTimeout(refineTimer);
      if (watchId != null) navigator.geolocation.clearWatch(watchId);
      cachePosition(pos);
      resolve(pos);
    };

    const fail = (err) => {
      if (resolved) return;
      resolved = true;
      if (refineTimer) clearTimeout(refineTimer);
      if (watchId != null) navigator.geolocation.clearWatch(watchId);
      reject(err || new Error("Unable to retrieve location"));
    };

    const refine = (pos) => {
      best = pos;
      const acc = Number(pos?.coords?.accuracy ?? 9999);
      if (acc <= desiredAccuracyM) { finish(pos); return; }

      watchId = navigator.geolocation.watchPosition((p) => {
        const a = Number(p?.coords?.accuracy ?? 9999);
        const ba = Number(best?.coords?.accuracy ?? 9999);
        if (a < ba) best = p;
        if (a <= desiredAccuracyM) finish(best);
      }, () => finish(best), { enableHighAccuracy: true, maximumAge: 15000, timeout: Math.max(5000, firstFixTimeoutMs) });

      refineTimer = window.setTimeout(() => finish(best), refineMaxMs);
    };

    navigator.geolocation.getCurrentPosition(refine, fail, { enableHighAccuracy: true, timeout: firstFixTimeoutMs, maximumAge: 15000 });
  });
}
