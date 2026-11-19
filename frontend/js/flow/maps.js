import { state, el } from "./state.js";
import { apiUrl } from "./api.js";
import { clamp, escapeHtml, prefersReducedMotion } from "./lib.js";
import { toast } from "./ui.js";

// ── Google Maps loader ─────────────────────────────────────────────

let googleLoadPromise = null;

export function loadGoogleMaps() {
  if (window.google?.maps?.Map) return Promise.resolve();
  if (googleLoadPromise) return googleLoadPromise;

  const apiKey =
    window.BRIGHTMAPS_RUNTIME?.googleMapsApiKey ||
    state.config?.googleMapsApiKey ||
    "";

  if (!apiKey) {
    return Promise.reject(
      new Error("Google Maps API key is not configured. Set GOOGLE_MAPS_API_KEY in .env and restart the backend."),
    );
  }

  googleLoadPromise = new Promise((resolve, reject) => {
    const callbackName = "__bmGmapsInit";
    window[callbackName] = () => {
      delete window[callbackName];
      if (window.google?.maps) resolve();
      else reject(new Error("Google Maps loaded but google.maps is undefined."));
    };
    const script = document.createElement("script");
    script.async = true;
    script.src = `https://maps.googleapis.com/maps/api/js?key=${apiKey}&libraries=places,geometry,marker&callback=${callbackName}&v=weekly`;
    script.onerror = () => {
      googleLoadPromise = null;
      reject(new Error("Google Maps JS API failed to load."));
    };
    document.head.appendChild(script);
  });

  return googleLoadPromise;
}

// ── Map type helpers ───────────────────────────────────────────────

function currentMapTypeId() {
  switch (state.mapType) {
    case "satellite": return "hybrid";
    case "terrain":   return "terrain";
    case "hybrid":    return "hybrid";
    default:          return "roadmap";
  }
}

// ── Markers ────────────────────────────────────────────────────────

function createMarkerEl(label, isEnd) {
  const div = document.createElement("div");
  div.className = `wm-marker wm-marker-enter ${isEnd ? "is-end" : ""}`;
  div.textContent = label;
  return div;
}

export function setStart(lat, lng) {
  state.start = { lat, lng };
  if (state.startMarker) state.startMarker.map = null;
  state.startMarker = new google.maps.marker.AdvancedMarkerElement({
    position: { lat, lng },
    map: state.map,
    content: createMarkerEl("S", false),
  });
  if (el.go) el.go.disabled = !(state.start && state.end);
}

export function setEnd(lat, lng) {
  state.end = { lat, lng };
  if (state.endMarker) state.endMarker.map = null;
  state.endMarker = new google.maps.marker.AdvancedMarkerElement({
    position: { lat, lng },
    map: state.map,
    content: createMarkerEl("D", true),
  });
  state.pickTarget = null;
  if (el.go) el.go.disabled = !(state.start && state.end);
}

// ── Ripple effect ──────────────────────────────────────────────────

function spawnRipple(latLng) {
  if (!state.map || !latLng) return;
  if (prefersReducedMotion()) return;
  const now = performance.now();
  if ((now - state.rippleAt) < 120) return;
  state.rippleAt = now;
  const div = document.createElement("div");
  div.className = "wm-map-ripple wm-ripple-animate";
  const m = new google.maps.marker.AdvancedMarkerElement({
    position: latLng,
    map: state.map,
    content: div,
  });
  window.setTimeout(() => { m.map = null; }, 700);
}

// ── Helpers ────────────────────────────────────────────────────────

function bboxSafe(maxDelta = 0.3) {
  if (!state.map) return false;
  const b = state.map.getBounds();
  if (!b) return false;
  const ne = b.getNorthEast();
  const sw = b.getSouthWest();
  return (ne.lat() - sw.lat()) <= maxDelta && (ne.lng() - sw.lng()) <= maxDelta;
}

function departureISO() {
  const raw = el.depart?.value;
  if (raw) {
    const d = new Date(raw);
    if (Number.isFinite(d.getTime())) return d.toISOString();
  }
  return new Date().toISOString();
}

function queue(fn, key) {
  clearTimeout(state[key]);
  state[key] = window.setTimeout(fn, 240);
}

// ── Layer cleanup ──────────────────────────────────────────────────

export function clearLayersIfOff() {
  if (!state.layer.shadows && state.shadowLayer) {
    state.shadowLayer.forEach((o) => o.setMap(null));
    state.shadowLayer = null;
    state.shadowLastKey = null;
  }
  if (!state.layer.crime && state.crimeCells.length) {
    state.crimeCells.forEach((o) => o.setMap(null));
    state.crimeCells = [];
    state.crimeLastKey = null;
  }
  if (!state.layer.bike && state.bikeLayer) {
    state.bikeLayer.forEach((o) => o.setMap(null));
    state.bikeLayer = null;
    state.bikeLastKey = null;
  }
}

// ── Style switching ────────────────────────────────────────────────

export function setMapType(typeId) {
  if (!state.map) return;
  state.mapType = typeId;
  state.map.setMapTypeId(currentMapTypeId());
}

export function setDarkMode(on) {
  state.darkMode = on;
  document.documentElement.setAttribute("data-theme", on ? "dark" : "light");
  const meta = document.getElementById("theme-color-meta");
  if (meta) meta.content = on ? "#1a1a2e" : "#FAF7F1";
  if (state.map && state.mapType !== "satellite" && state.mapType !== "hybrid") {
    state.map.setOptions({ styles: on ? _DARK_STYLE : [] });
  }
}

const _DARK_STYLE = [
  { elementType: "geometry", stylers: [{ color: "#1d2c4d" }] },
  { elementType: "labels.text.fill", stylers: [{ color: "#8ec3b9" }] },
  { elementType: "labels.text.stroke", stylers: [{ color: "#1a3646" }] },
  { featureType: "water", elementType: "geometry.fill", stylers: [{ color: "#17263c" }] },
  { featureType: "road", elementType: "geometry", stylers: [{ color: "#304a7d" }] },
  { featureType: "road", elementType: "geometry.stroke", stylers: [{ color: "#255763" }] },
  { featureType: "poi", elementType: "geometry", stylers: [{ color: "#283d6a" }] },
  { featureType: "transit", elementType: "geometry", stylers: [{ color: "#2f3948" }] },
];

// Google overlay layers (traffic, transit, bike)
let _trafficLayer = null;
let _transitLayer = null;
let _bikeGoogleLayer = null;

export function toggleGoogleLayer(layerName, on) {
  if (!state.map) return;
  if (layerName === "traffic") {
    if (!_trafficLayer) _trafficLayer = new google.maps.TrafficLayer();
    _trafficLayer.setMap(on ? state.map : null);
  } else if (layerName === "transit") {
    if (!_transitLayer) _transitLayer = new google.maps.TransitLayer();
    _transitLayer.setMap(on ? state.map : null);
  } else if (layerName === "gmapsBike") {
    if (!_bikeGoogleLayer) _bikeGoogleLayer = new google.maps.BicyclingLayer();
    _bikeGoogleLayer.setMap(on ? state.map : null);
  }
}

// ── POI click → Google Places details ──────────────────────────────

export function handlePoiClick(placeId, latLng) {
  if (!latLng && !placeId) return;
  const lat = typeof latLng.lat === "function" ? latLng.lat() : latLng.lat;
  const lng = typeof latLng.lng === "function" ? latLng.lng() : latLng.lng;

  if (placeId && state.placesService) {
    state.placesService.getDetails(
      { placeId, fields: ["name", "formatted_address", "rating", "user_ratings_total", "formatted_phone_number", "website", "opening_hours", "photos", "price_level", "types", "geometry", "reviews"] },
      (place, status) => {
        if (status === google.maps.places.PlacesServiceStatus.OK && place) {
          showPoiPanel(place, { lat, lng }, true);
        } else {
          _reverseGeocode(lat, lng);
        }
      },
    );
  } else {
    _reverseGeocode(lat, lng);
  }
}

function _reverseGeocode(lat, lng) {
  fetch(
    `https://nominatim.openstreetmap.org/reverse?lat=${lat}&lon=${lng}&format=json&addressdetails=1&extratags=1`,
    { headers: { "User-Agent": "BrightMaps/1.0" } },
  )
    .then((r) => r.json())
    .then((data) => {
      if (!data || data.error) return;
      showPoiPanel(data, { lat, lng }, false);
    })
    .catch(() => {});
}

function _poiCategoryGradient(types) {
  const t = (types || []).join(" ").toLowerCase();
  if (/restaurant|food|meal|pizza|sushi|burger|cafe|bakery|bar|night_club/.test(t)) return "linear-gradient(145deg,#92400e,#1c0a00)";
  if (/coffee|tea|beverage/.test(t)) return "linear-gradient(145deg,#78350f,#1c1005)";
  if (/park|nature|trail|campground|zoo|botanical/.test(t)) return "linear-gradient(145deg,#064e3b,#0a2010)";
  if (/gym|fitness|sports|stadium|golf|pool|spa/.test(t)) return "linear-gradient(145deg,#1e3a5f,#0a1628)";
  if (/hotel|lodging|motel|hostel|resort/.test(t)) return "linear-gradient(145deg,#3730a3,#0f0e2a)";
  if (/store|shop|mall|market|supermarket|pharmacy|clothing/.test(t)) return "linear-gradient(145deg,#134e4a,#091e1d)";
  if (/museum|art|gallery|theater|cinema|library|university|church|temple/.test(t)) return "linear-gradient(145deg,#4a1d96,#1a0b36)";
  if (/transit|station|airport|subway|bus/.test(t)) return "linear-gradient(145deg,#1e3a5f,#0a1628)";
  return "linear-gradient(145deg,#1e3a5f,#0f172a)";
}

function _renderStars(rating) {
  const full = Math.round(rating);
  return Array.from({ length: 5 }, (_, i) =>
    `<svg width="12" height="12" viewBox="0 0 24 24" fill="${i < full ? "#f59e0b" : "none"}" stroke="#f59e0b" stroke-width="2" stroke-linejoin="round"><polygon points="12 2 15.09 8.26 22 9.27 17 14.14 18.18 21.02 12 17.77 5.82 21.02 7 14.14 2 9.27 8.91 8.26 12 2"/></svg>`
  ).join("");
}

function showPoiPanel(place, coords, isGoogle) {
  const el_ = {
    panel:        document.getElementById("wm-poi-panel"),
    hero:         document.getElementById("wm-poi-hero"),
    heroGrad:     document.getElementById("wm-poi-hero-gradient"),
    name:         document.getElementById("wm-poi-name"),
    category:     document.getElementById("wm-poi-category"),
    rating:       document.getElementById("wm-poi-rating"),
    photosScroll: document.getElementById("wm-poi-photos-scroll"),
    directions:   document.getElementById("wm-poi-directions"),
    price:        document.getElementById("wm-poi-price"),
    status:       document.getElementById("wm-poi-status"),
    statusInline: document.getElementById("wm-poi-status-inline"),
    hoursWrap:    document.getElementById("wm-poi-hours-wrap"),
    hours:        document.getElementById("wm-poi-hours"),
    addressRow:   document.getElementById("wm-poi-address-row"),
    address:      document.getElementById("wm-poi-address"),
    phoneRow:     document.getElementById("wm-poi-phone-row"),
    phone:        document.getElementById("wm-poi-phone"),
    websiteRow:   document.getElementById("wm-poi-website-row"),
    website:      document.getElementById("wm-poi-website"),
    reviews:      document.getElementById("wm-poi-reviews"),
  };
  if (!el_.panel) return;

  // Reset all optional rows
  [el_.price, el_.status, el_.rating, el_.photosScroll,
   el_.hoursWrap, el_.addressRow, el_.phoneRow, el_.websiteRow].forEach((e) => { if (e) e.hidden = true; });
  if (el_.reviews) el_.reviews.innerHTML = "";

  if (isGoogle) {
    el_.name.textContent = place.name || "";
    const categoryText = (place.types?.[0] || "").replace(/_/g, " ");
    if (el_.category) el_.category.textContent = categoryText;

    // Hero: photos first, gradient fallback
    if (el_.photosScroll && place.photos?.length) {
      el_.photosScroll.innerHTML = place.photos.slice(0, 6).map((p) =>
        `<img src="${p.getUrl({ maxWidth: 360, maxHeight: 240 })}" alt="" class="wm-poi-photo" loading="lazy" />`
      ).join("");
      el_.photosScroll.hidden = false;
      if (el_.heroGrad) el_.heroGrad.style.background = "";
    } else if (el_.heroGrad) {
      el_.heroGrad.style.background = _poiCategoryGradient(place.types);
      el_.heroGrad.hidden = false;
    }

    // Rating
    if (el_.rating && place.rating) {
      el_.rating.innerHTML = `
        <span class="wm-poi-stars">${_renderStars(place.rating)}</span>
        <span class="wm-poi-rating-val">${place.rating}</span>
        <span class="wm-poi-rating-count">(${(place.user_ratings_total || 0).toLocaleString()})</span>`;
      el_.rating.hidden = false;
    }

    // Price level
    if (el_.price && place.price_level != null) {
      el_.price.textContent = "$".repeat(place.price_level + 1);
      el_.price.hidden = false;
    }

    // Open/Closed + hours
    if (place.opening_hours) {
      const isOpen = place.opening_hours.isOpen?.();
      if (el_.statusInline) {
        el_.statusInline.textContent = isOpen ? "Open now" : "Closed";
        el_.statusInline.className = `wm-poi-status-inline ${isOpen ? "wm-poi-open" : "wm-poi-closed"}`;
      }
      if (el_.hours && place.opening_hours.weekday_text?.length) {
        const today = new Date().getDay();
        const todayIdx = today === 0 ? 6 : today - 1; // Mon=0 in weekday_text
        el_.hours.innerHTML = place.opening_hours.weekday_text.map((t, i) => {
          const parts = t.split(": ");
          return `<div class="wm-poi-hours-row${i === todayIdx ? " is-today" : ""}">
            <span class="wm-poi-hours-day">${escapeHtml(parts[0] || "")}</span>
            <span class="wm-poi-hours-time">${escapeHtml(parts[1] || "Closed")}</span>
          </div>`;
        }).join("");
      }
      if (el_.hoursWrap) el_.hoursWrap.hidden = false;
    }

    // Address
    if (el_.address && place.formatted_address) {
      el_.address.textContent = place.formatted_address;
      if (el_.addressRow) el_.addressRow.hidden = false;
    }

    // Phone
    if (el_.phone && place.formatted_phone_number) {
      el_.phone.innerHTML = `<a href="tel:${place.formatted_phone_number}" class="wm-poi-link">${escapeHtml(place.formatted_phone_number)}</a>`;
      if (el_.phoneRow) el_.phoneRow.hidden = false;
    }

    // Website
    if (el_.website && place.website) {
      let displayUrl;
      try { displayUrl = new URL(place.website).hostname; } catch { displayUrl = place.website; }
      el_.website.innerHTML = `<a href="${escapeHtml(place.website)}" target="_blank" rel="noopener" class="wm-poi-link">${escapeHtml(displayUrl)}</a>`;
      if (el_.websiteRow) el_.websiteRow.hidden = false;
    }

    // Reviews
    if (el_.reviews && place.reviews?.length) {
      el_.reviews.innerHTML = `<h3 class="wm-poi-reviews-title">Reviews</h3>` +
        place.reviews.slice(0, 3).map((rv) => {
          const initial = (rv.author_name || "?").charAt(0).toUpperCase();
          const shortText = rv.text?.length > 220 ? rv.text.slice(0, 220).trimEnd() + "…" : rv.text || "";
          return `<div class="wm-poi-review">
            <div class="wm-poi-review-header">
              <div class="wm-poi-review-avatar">${escapeHtml(initial)}</div>
              <div class="wm-poi-review-meta">
                <div class="wm-poi-review-author">${escapeHtml(rv.author_name || "")}</div>
                <div class="wm-poi-review-stars">${_renderStars(rv.rating || 0)}</div>
              </div>
              <div class="wm-poi-review-time">${escapeHtml(rv.relative_time_description || "")}</div>
            </div>
            <p class="wm-poi-review-text">${escapeHtml(shortText)}</p>
          </div>`;
        }).join("");
    }
  } else {
    // Nominatim fallback
    const name = place.name || place.display_name?.split(",")[0] || "";
    el_.name.textContent = name;
    if (el_.category) el_.category.textContent = (place.type || place.class || "").replace(/_/g, " ");
    if (el_.heroGrad) {
      el_.heroGrad.style.background = _poiCategoryGradient([place.type || "", place.class || ""]);
      el_.heroGrad.hidden = false;
    }
    if (el_.photosScroll) el_.photosScroll.hidden = true;

    if (el_.address && place.display_name) {
      el_.address.textContent = place.display_name;
      if (el_.addressRow) el_.addressRow.hidden = false;
    }

    const phone = place.extratags?.phone || place.extratags?.["contact:phone"] || "";
    if (el_.phone && phone) {
      el_.phone.innerHTML = `<a href="tel:${phone}" class="wm-poi-link">${escapeHtml(phone)}</a>`;
      if (el_.phoneRow) el_.phoneRow.hidden = false;
    }

    const website = place.extratags?.website || place.extratags?.["contact:website"] || "";
    if (el_.website && website) {
      let displayUrl;
      try { displayUrl = new URL(website).hostname; } catch { displayUrl = website; }
      el_.website.innerHTML = `<a href="${escapeHtml(website)}" target="_blank" rel="noopener" class="wm-poi-link">${escapeHtml(displayUrl)}</a>`;
      if (el_.websiteRow) el_.websiteRow.hidden = false;
    }

    const osmHours = place.extratags?.opening_hours || "";
    if (osmHours && el_.hours) {
      el_.hours.textContent = osmHours;
      if (el_.hoursWrap) el_.hoursWrap.hidden = false;
    }
  }

  el_.directions.onclick = () => {
    setEnd(coords.lat, coords.lng);
    const nm = isGoogle ? place.name : (place.name || place.display_name?.split(",")[0] || "");
    const label = nm || `${coords.lat.toFixed(5)}, ${coords.lng.toFixed(5)}`;
    document.getElementById("wm-end").value = label;
    const edMirror = document.getElementById("wm-end-editor");
    if (edMirror) edMirror.value = label;
    closePoiPanel();
    import("./routing.js").then(({ queueRouteRefresh }) => queueRouteRefresh());
  };

  const svBtn = document.getElementById("wm-poi-streetview");
  if (svBtn) {
    svBtn.hidden = false;
    svBtn.onclick = () => {
      window.open(`https://www.google.com/maps/@?api=1&map_action=pano&viewpoint=${coords.lat},${coords.lng}`, "_blank");
    };
  }

  const shareBtn = document.getElementById("wm-poi-share");
  if (shareBtn) {
    shareBtn.onclick = () => {
      const nm = isGoogle ? place.name : (place.name || place.display_name?.split(",")[0] || "");
      const url = `https://www.google.com/maps/search/?api=1&query=${coords.lat},${coords.lng}`;
      if (navigator.share) { navigator.share({ title: nm, url }).catch(() => {}); }
      else { navigator.clipboard?.writeText(url); toast("Link copied!", "success", 1800); }
    };
  }

  el_.panel.hidden = false;
  state.poiOpen = true;
  requestAnimationFrame(() => el_.panel.classList.add("is-open"));
}

export function closePoiPanel() {
  const panel = document.getElementById("wm-poi-panel");
  if (panel) { panel.classList.remove("is-open"); setTimeout(() => { panel.hidden = true; }, 300); }
  state.poiOpen = false;
}

// ── initMap ────────────────────────────────────────────────────────

export function initMap() {
  state.map = new google.maps.Map(el.map, {
    center: { lat: 33.749, lng: -84.388 },
    zoom: 14,
    mapTypeId: currentMapTypeId(),
    mapId: "BRIGHTMAPS_MAIN",
    disableDefaultUI: false,
    zoomControl: true,
    zoomControlOptions: { position: google.maps.ControlPosition.RIGHT_BOTTOM },
    mapTypeControl: false,
    streetViewControl: false,
    fullscreenControl: false,
    gestureHandling: "greedy",
    styles: state.darkMode ? _DARK_STYLE : [],
    clickableIcons: true,
  });

  state.placesService = new google.maps.places.PlacesService(state.map);

  state.map.addListener("click", (e) => {
    const latLng = e.latLng;
    if (!latLng) return;

    if (e.placeId) { e.stop(); handlePoiClick(e.placeId, latLng); return; }
    if (state.poiOpen) { closePoiPanel(); return; }
    spawnRipple(latLng);

    const lat = latLng.lat();
    const lng = latLng.lng();

    if (state.pickTarget === "start") {
      setStart(lat, lng); state.start = { lat, lng };
      el.start.value = `${lat.toFixed(5)}, ${lng.toFixed(5)}`;
      state.pickTarget = null; toast("Start point set.", "success", 2000);
      // Auto-route if destination is already set
      if (state.start && state.end) {
        import("./routing.js").then(({ queueRouteRefresh }) => queueRouteRefresh());
      }
      return;
    }
    if (state.pickTarget === "end") {
      setEnd(lat, lng); state.end = { lat, lng };
      el.end.value = `${lat.toFixed(5)}, ${lng.toFixed(5)}`;
      const edMirror = document.getElementById("wm-end-editor");
      if (edMirror) edMirror.value = el.end.value;
      state.pickTarget = null; toast("Destination set.", "success", 2000);
      // Auto-route
      if (state.start && state.end) {
        import("./routing.js").then(({ queueRouteRefresh }) => queueRouteRefresh());
      }
      return;
    }
    if (!state.end) {
      setEnd(lat, lng); state.end = { lat, lng };
      el.end.value = `${lat.toFixed(5)}, ${lng.toFixed(5)}`;
      const edMirror = document.getElementById("wm-end-editor");
      if (edMirror) edMirror.value = el.end.value;
      toast("Dropped destination pin.", "success", 2000);
      // Show edit button
      const editBtn = document.getElementById("wm-edit-route");
      if (editBtn) editBtn.hidden = false;
      // Auto-route
      if (state.start && state.end) {
        import("./routing.js").then(({ queueRouteRefresh }) => queueRouteRefresh());
      }
      return;
    }
  });

  state.map.addListener("idle", () => {
    if (state.layer.shadows) queue(loadShadowOverlay, "shadowDebounce");
    if (state.layer.crime) queue(loadCrimeOverlay, "crimeDebounce");
    if (state.layer.bike) queue(loadBikeOverlay, "bikeDebounce");
  });

  const poiClose = document.getElementById("wm-poi-close");
  if (poiClose) poiClose.addEventListener("click", closePoiPanel);
}

// ── Shadow overlay ─────────────────────────────────────────────────

async function loadShadowOverlay() {
  if (!state.layer.shadows) return;
  if (!bboxSafe(0.3)) return;
  const b = state.map.getBounds();
  const ne = b.getNorthEast(), sw = b.getSouthWest();
  const time = departureISO();

  const key = `${sw.lat().toFixed(4)},${sw.lng().toFixed(4)},${ne.lat().toFixed(4)},${ne.lng().toFixed(4)}|${time.slice(0, 16)}`;
  if (state.shadowLastKey === key && state.shadowLayer) return;

  if (state.shadowAbort) state.shadowAbort.abort();
  state.shadowAbort = new AbortController();

  try {
    const params = new URLSearchParams({
      south: sw.lat().toFixed(4), west: sw.lng().toFixed(4),
      north: ne.lat().toFixed(4), east: ne.lng().toFixed(4), time,
    });
    const res = await fetch(apiUrl(`/api/shadow-map?${params}`), { signal: state.shadowAbort.signal });
    if (!res.ok) return;
    const geo = await res.json();
    drawShadow(geo);
    state.shadowLastKey = key;
  } catch (e) { if (e?.name === "AbortError") return; }
}

function drawShadow(geo) {
  if (state.shadowLayer) state.shadowLayer.forEach((o) => o.setMap(null));
  const polys = [];
  for (const f of (geo.features || [])) {
    if (f.properties?.type !== "shadow") continue;
    const coords = f.geometry?.coordinates;
    if (!coords) continue;
    const rings = f.geometry.type === "Polygon" ? [coords] : f.geometry.type === "MultiPolygon" ? coords : [];
    for (const polygon of rings) {
      const paths = polygon.map((ring) => ring.map(([lng, lat]) => ({ lat, lng })));
      polys.push(new google.maps.Polygon({
        paths, map: state.map,
        fillColor: "#0EA5E9", fillOpacity: 0.28,
        strokeColor: "#0EA5E9", strokeOpacity: 0.22, strokeWeight: 0.6,
        clickable: false,
      }));
    }
  }
  state.shadowLayer = polys;
}

// ── Crime overlay ──────────────────────────────────────────────────

async function loadCrimeOverlay() {
  if (!state.layer.crime) return;
  if (!bboxSafe(0.3)) return;
  const b = state.map.getBounds();
  const ne = b.getNorthEast(), sw = b.getSouthWest();
  const key = `${sw.lat().toFixed(4)},${sw.lng().toFixed(4)},${ne.lat().toFixed(4)},${ne.lng().toFixed(4)}`;
  if (state.crimeLastKey === key && state.crimeCells.length) return;

  if (state.crimeAbort) state.crimeAbort.abort();
  state.crimeAbort = new AbortController();

  try {
    const params = new URLSearchParams({
      south: sw.lat().toFixed(4), west: sw.lng().toFixed(4),
      north: ne.lat().toFixed(4), east: ne.lng().toFixed(4),
    });
    const res = await fetch(apiUrl(`/api/crime-heatmap?${params}`), { signal: state.crimeAbort.signal });
    if (!res.ok) return;
    const data = await res.json();
    drawCrimeHeat(data);
    state.crimeLastKey = key;
  } catch (e) { if (e?.name === "AbortError") return; }
}

function drawCrimeHeat(data) {
  if (state.crimeCells.length) state.crimeCells.forEach((o) => o.setMap(null));
  const circles = [];
  const grid = data.grid || [];
  const bounds = data.bounds;
  if (!bounds || !grid.length) { state.crimeCells = []; return; }

  const latStep = (bounds.north - bounds.south) / data.grid_size;
  const lngStep = (bounds.east - bounds.west) / data.grid_size;

  for (let r = 0; r < grid.length; r++) {
    for (let c = 0; c < (grid[r]?.length || 0); c++) {
      const score = grid[r][c];
      if (score < 0.2) continue;
      const lat = bounds.south + (r + 0.5) * latStep;
      const lng = bounds.west + (c + 0.5) * lngStep;
      const clamped = clamp(score, 0, 1);
      let color = clamped < 0.45 ? "#22c55e" : clamped < 0.75 ? "#f59e0b" : "#ef4444";
      circles.push(new google.maps.Circle({
        center: { lat, lng }, radius: 80, map: state.map,
        fillColor: color, fillOpacity: clamped * 0.28, strokeWeight: 0, clickable: false,
      }));
    }
  }
  state.crimeCells = circles;
}

// ── Bike infra overlay ─────────────────────────────────────────────

async function loadBikeOverlay() {
  if (!state.layer.bike) return;
  if (!bboxSafe(0.3)) return;
  const b = state.map.getBounds();
  const ne = b.getNorthEast(), sw = b.getSouthWest();
  const key = `${sw.lat().toFixed(4)},${sw.lng().toFixed(4)},${ne.lat().toFixed(4)},${ne.lng().toFixed(4)}`;
  if (state.bikeLastKey === key && state.bikeLayer) return;

  if (state.bikeAbort) state.bikeAbort.abort();
  state.bikeAbort = new AbortController();

  try {
    const params = new URLSearchParams({
      south: sw.lat().toFixed(4), west: sw.lng().toFixed(4),
      north: ne.lat().toFixed(4), east: ne.lng().toFixed(4),
    });
    const res = await fetch(apiUrl(`/api/bike-infra?${params}`), { signal: state.bikeAbort.signal });
    if (!res.ok) return;
    const geo = await res.json();
    drawBikeInfra(geo);
    state.bikeLastKey = key;
  } catch (e) { if (e?.name === "AbortError") return; }
}

function drawBikeInfra(geo) {
  if (state.bikeLayer) state.bikeLayer.forEach((o) => o.setMap(null));
  const lines = [];
  for (const f of (geo.features || [])) {
    if (f.geometry?.type !== "LineString") continue;
    const path = f.geometry.coordinates.map(([lng, lat]) => ({ lat, lng }));
    lines.push(new google.maps.Polyline({
      path, map: state.map,
      strokeColor: "#22C55E", strokeOpacity: 0.78, strokeWeight: 3, clickable: false,
    }));
  }
  state.bikeLayer = lines;
}
