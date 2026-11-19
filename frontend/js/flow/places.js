// filepath: /Users/ilyessmoudden/Downloads/Insite WalkMaps 1/Insite Maps/www/js/flow/places.js
import { state, el } from "./state.js";
import { escapeHtml } from "./lib.js";

const NOMINATIM_SEARCH = "https://nominatim.openstreetmap.org/search";
const NOMINATIM_HEADERS = { "User-Agent": "BrightMaps/1.0", Accept: "application/json" };

// ── Recent searches (stored in localStorage) ────────────────────
const RECENTS_KEY = "wm_recents";
const MAX_RECENTS = 5;

function saveRecent(lat, lng, label) {
  const recents = getRecents().filter((r) => r.label !== label);
  recents.unshift({ lat, lng, label, ts: Date.now() });
  try { localStorage.setItem(RECENTS_KEY, JSON.stringify(recents.slice(0, MAX_RECENTS))); } catch { /* storage unavailable */ }
}

function getRecents() {
  try { return JSON.parse(localStorage.getItem(RECENTS_KEY) || "[]"); } catch { return []; }
}

function hasGooglePlaces() {
  return !!(window.google?.maps?.places?.AutocompleteService);
}

let _autocompleteSvc = null;
function getAutocompleteSvc() {
  if (!_autocompleteSvc && hasGooglePlaces()) {
    _autocompleteSvc = new google.maps.places.AutocompleteService();
  }
  return _autocompleteSvc;
}

export function wirePlacesInputs({ onPickStart, onPickEnd }) {
  const hideSuggest = () => {
    el.suggest.hidden = true;
    el.suggest.innerHTML = "";
    state.suggestType = null;
  };

  const pickGoogleResult = (prediction, type) => {
    hideSuggest();
    if (!state.placesService) return;
    state.placesService.getDetails(
      { placeId: prediction.place_id, fields: ["geometry", "name", "formatted_address"] },
      (place, status) => {
        if (status !== google.maps.places.PlacesServiceStatus.OK || !place?.geometry?.location) return;
        const lat = place.geometry.location.lat();
        const lng = place.geometry.location.lng();
        const label = place.name || place.formatted_address || prediction.description;
        saveRecent(lat, lng, label);
        if (type === "start") onPickStart(lat, lng, label);
        else if (type === "end") onPickEnd(lat, lng, label);
        state.map?.panTo({ lat, lng });
        state.map?.setZoom(15);
      },
    );
  };

  const pickNominatimResult = (result, type) => {
    hideSuggest();
    const lat = parseFloat(result.lat);
    const lng = parseFloat(result.lon);
    if (!Number.isFinite(lat) || !Number.isFinite(lng)) return;
    const label = result.display_name || `${lat.toFixed(5)}, ${lng.toFixed(5)}`;
    saveRecent(lat, lng, label);
    if (type === "start") onPickStart(lat, lng, label);
    else if (type === "end") onPickEnd(lat, lng, label);
    state.map?.panTo({ lat, lng });
    state.map?.setZoom(15);
  };

  const showRecents = (type) => {
    const recents = getRecents();
    if (!recents.length) return;
    state.suggestType = type;
    el.suggest.innerHTML = `<div class="wm-suggest-header">Recent</div>`;
    recents.forEach((r) => {
      const item = document.createElement("div");
      item.className = "wm-suggest-item wm-suggest-recent";
      const nameParts = r.label.split(",");
      const main = nameParts[0].trim();
      const sub = nameParts.slice(1, 3).join(",").trim();
      item.innerHTML = `
        <svg class="wm-suggest-recent-icon" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="10"/><polyline points="12 6 12 12 16 14"/></svg>
        <div class="wm-suggest-text"><div class="wm-suggest-main">${escapeHtml(main)}</div>${sub ? `<div class="wm-suggest-sub">${escapeHtml(sub)}</div>` : ""}</div>`;
      item.addEventListener("click", () => {
        hideSuggest();
        if (type === "start") onPickStart(r.lat, r.lng, r.label);
        else if (type === "end") onPickEnd(r.lat, r.lng, r.label);
        state.map?.panTo({ lat: r.lat, lng: r.lng });
        state.map?.setZoom(15);
      });
      el.suggest.appendChild(item);
    });
    el.suggest.hidden = false;
  };

  const showNoResults = (type) => {
    state.suggestType = type;
    el.suggest.innerHTML = "";
    const empty = document.createElement("div");
    empty.className = "wm-suggest-empty";
    empty.textContent = "No places found";
    el.suggest.appendChild(empty);
    el.suggest.hidden = false;
  };

  const showGoogleSuggest = (predictions, type) => {
    if (!predictions?.length) { showNoResults(type); return; }
    state.suggestType = type;
    el.suggest.innerHTML = "";
    const items = [];
    predictions.slice(0, 5).forEach((p, i) => {
      const item = document.createElement("div");
      item.className = "wm-suggest-item";
      const main = p.structured_formatting?.main_text || p.description?.split(",")[0] || "";
      const sub = p.structured_formatting?.secondary_text || p.description?.split(",").slice(1).join(",").trim() || "";
      item.innerHTML = `
        <div class="wm-suggest-text">
          <div class="wm-suggest-main-row">
            <span class="wm-suggest-main">${escapeHtml(main)}</span>
            <span class="wm-suggest-hours-badge" id="wm-shb-${i}"></span>
          </div>
          ${sub ? `<div class="wm-suggest-sub">${escapeHtml(sub)}</div>` : ""}
        </div>`;
      item.addEventListener("click", () => pickGoogleResult(p, type));
      el.suggest.appendChild(item);
      items.push({ prediction: p, idx: i });
    });
    el.suggest.hidden = false;

    // Async: fetch opening_hours for first 3 items (non-blocking)
    if (state.placesService) {
      items.slice(0, 3).forEach(({ prediction, idx }) => {
        state.placesService.getDetails(
          { placeId: prediction.place_id, fields: ["opening_hours"] },
          (place, status) => {
            if (status !== google.maps.places.PlacesServiceStatus.OK) return;
            const badge = document.getElementById(`wm-shb-${idx}`);
            if (!badge) return;
            if (place.opening_hours?.isOpen?.()) {
              badge.textContent = "Open";
              badge.className = "wm-suggest-hours-badge wm-suggest-open";
            } else if (place.opening_hours) {
              badge.textContent = "Closed";
              badge.className = "wm-suggest-hours-badge wm-suggest-closed";
            }
          },
        );
      });
    }
  };

  const showNominatimSuggest = (results, type) => {
    if (!results?.length) { showNoResults(type); return; }
    state.suggestType = type;
    el.suggest.innerHTML = "";
    results.slice(0, 6).forEach((r) => {
      const item = document.createElement("div");
      item.className = "wm-suggest-item";
      const parts = String(r.display_name || "").split(",");
      const main = parts.slice(0, 2).join(",").trim();
      const sub = parts.slice(2, 4).join(",").trim();
      item.innerHTML = `<div class="wm-suggest-text"><div class="wm-suggest-main">${escapeHtml(main || r.display_name || "")}</div>${sub ? `<div class="wm-suggest-sub">${escapeHtml(sub)}</div>` : ""}</div>`;
      item.addEventListener("click", () => pickNominatimResult(r, type));
      el.suggest.appendChild(item);
    });
    el.suggest.hidden = false;
  };

  const runSuggest = async (query, type) => {
    const svc = getAutocompleteSvc();
    if (svc) {
      // Google Places Autocomplete
      try {
        const center = state.map?.getCenter?.();
        const request = {
          input: query,
          ...(center ? { location: center, radius: 50000 } : {}),
        };
        svc.getPlacePredictions(request, (predictions, status) => {
          if (status === google.maps.places.PlacesServiceStatus.OK) {
            showGoogleSuggest(predictions, type);
          } else {
            // Fallback to Nominatim
            _runNominatimSuggest(query, type);
          }
        });
      } catch {
        _runNominatimSuggest(query, type);
      }
    } else {
      _runNominatimSuggest(query, type);
    }
  };

  const _runNominatimSuggest = async (query, type) => {
    try {
      const params = new URLSearchParams({ q: query, format: "json", addressdetails: "1", limit: "6" });
      if (state.map) {
        const b = state.map.getBounds();
        if (b) {
          params.set("viewbox", `${b.getSouthWest().lng()},${b.getSouthWest().lat()},${b.getNorthEast().lng()},${b.getNorthEast().lat()}`);
          params.set("bounded", "0");
        }
      }
      const res = await fetch(`${NOMINATIM_SEARCH}?${params}`, { headers: NOMINATIM_HEADERS });
      if (!res.ok) { hideSuggest(); return; }
      const results = await res.json();
      showNominatimSuggest(results || [], type);
    } catch { hideSuggest(); }
  };

  const scheduleSuggest = (query, type) => {
    clearTimeout(state.suggestTimer);
    if (!query || query.length < 3) { hideSuggest(); return; }
    state.suggestTimer = window.setTimeout(() => runSuggest(query, type), 300);
  };

  el.start.addEventListener("input", () => scheduleSuggest(el.start.value.trim(), "start"));
  el.end.addEventListener("input", () => scheduleSuggest(el.end.value.trim(), "end"));

  [el.start, el.end].forEach((inp) => {
    inp.addEventListener("blur", () => window.setTimeout(() => hideSuggest(), 200));
    inp.addEventListener("focus", () => {
      const q = inp.value.trim();
      const type = inp === el.start ? "start" : "end";
      if (q.length >= 3) scheduleSuggest(q, type);
      else showRecents(type);
    });
    // On Enter key, run search immediately
    inp.addEventListener("keydown", (e) => {
      if (e.key === "Enter") {
        e.preventDefault();
        const q = inp.value.trim();
        if (q.length >= 2) {
          clearTimeout(state.suggestTimer);
          runSuggest(q, inp === el.start ? "start" : "end");
        }
      }
    });
  });

  document.addEventListener("click", (e) => {
    if (!e.target.closest("#wm-suggest") && !e.target.closest("#wm-start") && !e.target.closest("#wm-end") && !e.target.closest(".wm-stop-input")) hideSuggest();
  });
}

/**
 * Search for places. Uses Google Places Autocomplete first, Nominatim fallback.
 * Used by controls.js for stop autocomplete and local-vibe.js for place search.
 */
export async function nominatimSearch(query, { viewbox, limit = 6 } = {}) {
  // Try Google first
  const svc = getAutocompleteSvc();
  if (svc) {
    try {
      const predictions = await new Promise((resolve, reject) => {
        const center = state.map?.getCenter?.();
        svc.getPlacePredictions(
          { input: query, ...(center ? { location: center, radius: 50000 } : {}) },
          (preds, status) => {
            if (status === google.maps.places.PlacesServiceStatus.OK && preds?.length) {
              resolve(preds);
            } else {
              reject(new Error("No Google results"));
            }
          },
        );
      });

      // Convert to Nominatim-compatible format for consumers
      const results = await Promise.all(
        predictions.slice(0, limit).map((p) =>
          new Promise((resolve) => {
            if (!state.placesService) {
              resolve({
                display_name: p.description,
                lat: "0",
                lon: "0",
                place_id: p.place_id,
              });
              return;
            }
            state.placesService.getDetails(
              { placeId: p.place_id, fields: ["geometry", "name", "formatted_address"] },
              (place, status) => {
                if (status === google.maps.places.PlacesServiceStatus.OK && place?.geometry?.location) {
                  resolve({
                    display_name: place.formatted_address || p.description,
                    lat: String(place.geometry.location.lat()),
                    lon: String(place.geometry.location.lng()),
                    place_id: p.place_id,
                    name: place.name,
                  });
                } else {
                  resolve({
                    display_name: p.description,
                    lat: "0",
                    lon: "0",
                    place_id: p.place_id,
                  });
                }
              },
            );
          }),
        ),
      );
      return results.filter((r) => r.lat !== "0");
    } catch {
      // Fall through to Nominatim
    }
  }

  // Nominatim fallback
  const params = new URLSearchParams({
    q: query,
    format: "json",
    addressdetails: "1",
    limit: String(limit),
  });
  if (viewbox) {
    params.set("viewbox", viewbox);
    params.set("bounded", "0");
  } else if (state.map) {
    const b = state.map.getBounds();
    if (b) {
      params.set("viewbox", `${b.getSouthWest().lng()},${b.getSouthWest().lat()},${b.getNorthEast().lng()},${b.getNorthEast().lat()}`);
      params.set("bounded", "0");
    }
  }
  const res = await fetch(`${NOMINATIM_SEARCH}?${params}`, { headers: NOMINATIM_HEADERS });
  if (!res.ok) return [];
  return res.json();
}
