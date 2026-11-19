import { apiGet } from "./api.js";
import { getBestUserPosition } from "./geo.js";
import { escapeHtml } from "./lib.js";
import { setEnd } from "./maps.js";
import { nominatimSearch } from "./places.js";
import { state, el } from "./state.js";
import { toast } from "./ui.js";

const MAP_DEBOUNCE_MS = 850;
const SAME_AREA_COOLDOWN_MS = 12_000;
const SEARCH_MIN = 3;

let initialized = false;
let searchTimer = 0;
let latestRequestId = 0;
let latestSpotsRequestId = 0;

function currentMapTarget() {
  const center = state.map?.getCenter?.();
  if (!center) return null;
  return {
    lat: typeof center.lat === "function" ? center.lat() : center.lat,
    lng: typeof center.lng === "function" ? center.lng() : center.lng,
    label: "Current map area",
  };
}

function hideSuggestions() {
  if (!el.localVibeSuggest) return;
  el.localVibeSuggest.hidden = true;
  el.localVibeSuggest.innerHTML = "";
}

function setStatus(message = "", kind = "info") {
  if (!el.localVibeStatus) return;
  el.localVibeStatus.hidden = !message;
  el.localVibeStatus.dataset.kind = kind;
  el.localVibeStatus.textContent = message;
}

function fmtDistance(distanceM) {
  const value = Number(distanceM);
  if (!Number.isFinite(value)) return "Area-wide";
  if (value < 1000) return `${Math.round(value)}m away`;
  return `${(value / 1609.34).toFixed(1)} mi away`;
}

function fmtRating(rating, total) {
  const score = Number(rating);
  const reviews = Number(total);
  if (!Number.isFinite(score)) return "Fresh find";
  if (!Number.isFinite(reviews) || reviews <= 0) return `${score.toFixed(1)} stars`;
  return `${score.toFixed(1)} stars · ${reviews.toLocaleString()} ratings`;
}

function currentRecommendationKey(lat, lng) {
  return `${Number(lat).toFixed(3)},${Number(lng).toFixed(3)}`;
}

function activeCategoryPayload() {
  const categories = Array.isArray(state.localVibe.recommendations?.categories)
    ? state.localVibe.recommendations.categories
    : [];
  return categories.find((category) => category.key === state.localVibe.activeCategory) || categories[0] || null;
}

function findRecommendation(placeId) {
  const categories = Array.isArray(state.localVibe.recommendations?.categories)
    ? state.localVibe.recommendations.categories
    : [];
  for (const category of categories) {
    const hit = (category.items || []).find((item) => item.place_id === placeId);
    if (hit) return hit;
  }
  return null;
}

function setPanelOpen(open) {
  state.localVibe.open = open;
  if (!el.localVibePanel || !el.localVibePeek) return;

  el.localVibePeek.hidden = open;
  if (open) el.localVibePeek.removeAttribute("aria-expanded");
  else el.localVibePeek.setAttribute("aria-expanded", "false");

  if (open) {
    el.localVibePanel.hidden = false;
    requestAnimationFrame(() => {
      el.localVibePanel.classList.add("is-open");
    });
    el.localVibeBody?.scrollTo?.({ top: 0, behavior: "auto" });
    if (state.localVibe.snapshot && Number.isFinite(state.localVibe.lat) && Number.isFinite(state.localVibe.lng)) {
      void loadSpotRecommendations({
        lat: state.localVibe.lat,
        lng: state.localVibe.lng,
        quiet: true,
      });
    }
  } else {
    el.localVibePanel.classList.remove("is-open");
    window.setTimeout(() => {
      if (!state.localVibe.open && el.localVibePanel) el.localVibePanel.hidden = true;
    }, 240);
  }
}

function renderPeek() {
  if (!el.localVibePeekTitle || !el.localVibePeekMeta || !el.localVibePeekPills) return;

  const snapshot = state.localVibe.snapshot;
  const loading = state.localVibe.loading;
  const summary = snapshot?.summary || {};
  const pills = Array.isArray(summary.pills) && summary.pills.length
    ? summary.pills
    : Array.isArray(summary.tags)
      ? summary.tags.slice(0, 4)
      : [];

  el.localVibePeekTitle.textContent = loading && !snapshot
    ? "Reading your current area…"
    : summary.headline || "Open Local Vibe";
  el.localVibePeekMeta.textContent = state.localVibe.pinned
    ? `Pinned · ${state.localVibe.label || "Selected place"}`
    : state.localVibe.label || "Current map area";

  const pillMarkup = (pills.length ? pills : ["Walkability loading", "Area feel", "Nearby anchors"])
    .map((pill) => `<span class="wm-local-vibe-pill">${escapeHtml(pill)}</span>`)
    .join("");

  el.localVibePeekPills.innerHTML = pillMarkup;
}

function renderLoadingState() {
  if (!el.localVibeBody) return;
  el.localVibeBody.innerHTML = `
    <div class="wm-local-vibe-loading">
      <div class="wm-local-vibe-loading-orb"></div>
      <div>
        <strong>Building your area snapshot</strong>
        <p>Pulling BrightMaps, transit, Census, walkability, and local context together.</p>
      </div>
    </div>
  `;
}

function renderErrorState(message) {
  if (!el.localVibeBody) return;
  el.localVibeBody.innerHTML = `
    <div class="wm-local-vibe-empty">
      <strong>Local Vibe hit a snag</strong>
      <p>${escapeHtml(message)}</p>
    </div>
  `;
}

function renderSpotCard(item, { featured = false } = {}) {
  const status = item?.is_open === true
    ? `<span class="wm-local-vibe-spot-status is-open">Open now</span>`
    : item?.is_open === false
      ? `<span class="wm-local-vibe-spot-status">Closed now</span>`
      : "";

  return `
    <article class="wm-local-vibe-spot-card${featured ? " wm-local-vibe-spot-card--featured" : ""}">
      <div class="wm-local-vibe-spot-head">
        <span class="wm-local-vibe-spot-category">${escapeHtml(item.category_label || "Local spot")}</span>
        ${status}
      </div>
      <h5 class="wm-local-vibe-spot-title">${escapeHtml(item.name || "Nearby spot")}</h5>
      <p class="wm-local-vibe-spot-note">${escapeHtml(item.note || "Worth a stop while you're nearby.")}</p>
      <div class="wm-local-vibe-spot-meta">
        <span>${escapeHtml(fmtRating(item.rating, item.user_ratings_total))}</span>
        <span>${escapeHtml(fmtDistance(item.distance_m))}</span>
        ${item.price_label ? `<span>${escapeHtml(item.price_label)}</span>` : ""}
      </div>
      <div class="wm-local-vibe-spot-foot">
        <span>${escapeHtml(item.vicinity || item.distance_label || "Local area")}</span>
        <button class="wm-local-vibe-spot-go" type="button" data-vibe-go="${escapeHtml(item.place_id || "")}">
          Set destination
        </button>
      </div>
    </article>
  `;
}

function renderRecommendations() {
  const recommendations = state.localVibe.recommendations;
  const categories = Array.isArray(recommendations?.categories) ? recommendations.categories : [];
  const featured = Array.isArray(recommendations?.featured) ? recommendations.featured : [];
  const activeCategory = activeCategoryPayload();

  let spotlightMarkup = "";
  if (featured.length) {
    spotlightMarkup = featured.map((item) => renderSpotCard(item, { featured: true })).join("");
  } else if (state.localVibe.spotsLoading) {
    spotlightMarkup = `
      <div class="wm-local-vibe-empty wm-local-vibe-empty--soft">
        <strong>Curating nearby spots</strong>
        <p>BrightMaps is ranking the best coffee, parks, groceries, and more around this location.</p>
      </div>
    `;
  } else {
    spotlightMarkup = `
      <div class="wm-local-vibe-empty wm-local-vibe-empty--soft">
        <strong>No standout spots yet</strong>
        <p>BrightMaps has the area read, but nearby place coverage is still light here.</p>
      </div>
    `;
  }

  const selectorMarkup = categories.length
    ? categories.map((category) => `
        <button
          class="wm-local-vibe-filter${category.key === activeCategory?.key ? " is-active" : ""}"
          type="button"
          data-vibe-category="${escapeHtml(category.key)}"
        >
          ${escapeHtml(category.label)}
        </button>
      `).join("")
    : `<span class="wm-local-vibe-filter wm-local-vibe-filter--static">Spot categories warming up</span>`;

  const activeItemsMarkup = activeCategory?.items?.length
    ? activeCategory.items.map((item) => renderSpotCard(item)).join("")
    : `
      <div class="wm-local-vibe-empty wm-local-vibe-empty--soft">
        <strong>Still looking for local anchors</strong>
        <p>Try panning or searching a slightly denser area for more spot recommendations.</p>
      </div>
    `;

  return `
    <section class="wm-local-vibe-section">
      <div class="wm-local-vibe-section-head">
        <h4>Start here</h4>
        <span>${escapeHtml(recommendations?.prompt || "Best nearby stops, ranked by BrightMaps.")}</span>
      </div>
      <div class="wm-local-vibe-spot-grid wm-local-vibe-spot-grid--featured">
        ${spotlightMarkup}
      </div>
    </section>

    <section class="wm-local-vibe-section">
      <div class="wm-local-vibe-section-head">
        <h4>Local spots</h4>
        <span>${escapeHtml(activeCategory?.eyebrow || "Browse the strongest nearby categories.")}</span>
      </div>
      <div class="wm-local-vibe-filter-row">
        ${selectorMarkup}
      </div>
      <div class="wm-local-vibe-spot-grid">
        ${activeItemsMarkup}
      </div>
    </section>
  `;
}

function renderBody() {
  if (!el.localVibeBody) return;
  if (state.localVibe.loading && !state.localVibe.snapshot) {
    renderLoadingState();
    return;
  }

  const snapshot = state.localVibe.snapshot;
  if (!snapshot) {
    renderErrorState("Move the map or search a place to load the first snapshot.");
    return;
  }

  const summary = snapshot.summary || {};
  const narrative = snapshot.narrative || {};
  const sources = snapshot.sources || {};
  const tags = Array.isArray(summary.pills) && summary.pills.length
    ? summary.pills
    : Array.isArray(summary.tags)
      ? summary.tags.slice(0, 5)
      : [];
  const bestFor = Array.isArray(narrative.best_for) ? narrative.best_for : [];
  const watchFors = Array.isArray(narrative.watch_fors) ? narrative.watch_fors : [];
  const coverageNotes = Array.isArray(sources.coverage_notes) ? sources.coverage_notes : [];
  const currentContext = state.localVibe.pinned ? "Pinned place" : "Following the map";

  const badgeMarkup = [
    `<span class="wm-local-vibe-chip">${escapeHtml(currentContext)}</span>`,
    snapshot.location?.zcta
      ? `<span class="wm-local-vibe-chip wm-local-vibe-chip--soft">ZCTA ${escapeHtml(snapshot.location.zcta)}</span>`
      : `<span class="wm-local-vibe-chip wm-local-vibe-chip--soft">Live area read</span>`,
  ].join("");

  const tagsMarkup = tags.length
    ? tags.map((tag) => `<span class="wm-local-vibe-tag">${escapeHtml(tag)}</span>`).join("")
    : `<span class="wm-local-vibe-tag wm-local-vibe-tag--muted">Collecting more local signals</span>`;

  const bestForMarkup = bestFor.length
    ? bestFor.map((item) => `<span class="wm-local-vibe-pill">${escapeHtml(item)}</span>`).join("")
    : `<span class="wm-local-vibe-pill">Building a stronger area read</span>`;

  const watchMarkup = watchFors.length
    ? watchFors.map((item) => `<div class="wm-local-vibe-note">${escapeHtml(item)}</div>`).join("")
    : `<div class="wm-local-vibe-note">Nothing major is overpowering the rest of the neighborhood story here.</div>`;

  const noteMarkup = coverageNotes.length
    ? `<div class="wm-local-vibe-coverage">${coverageNotes.map((note) => `<span>${escapeHtml(note)}</span>`).join("")}</div>`
    : "";

  el.localVibeBody.innerHTML = `
    <section class="wm-local-vibe-hero">
      <div class="wm-local-vibe-hero-copy">
        <div class="wm-local-vibe-badge-row">${badgeMarkup}</div>
        <h3 class="wm-local-vibe-hero-title">${escapeHtml(summary.headline || "Local vibe snapshot")}</h3>
        <p class="wm-local-vibe-hero-sub">${escapeHtml(summary.subhead || "BrightMaps is reading the neighborhood context around you.")}</p>
        <p class="wm-local-vibe-hero-voice">${escapeHtml(narrative.snapshot || "This area has its own rhythm; BrightMaps is translating it into plain language.")}</p>
        <div class="wm-local-vibe-tags">${tagsMarkup}</div>
      </div>
      <aside class="wm-local-vibe-hero-panel">
        <span class="wm-local-vibe-hero-kicker">What it is good for</span>
        <p class="wm-local-vibe-hero-panel-copy">${escapeHtml(bestFor[0] || "Getting a quick feel for whether this area wants a wander, an errand run, or a short stop.")}</p>
      </aside>
    </section>

    <section class="wm-local-vibe-story-grid">
      <article class="wm-local-vibe-story-card">
        <span>Walking here</span>
        <p>${escapeHtml(narrative.walkability || "BrightMaps is still forming the walking read.")}</p>
      </article>
      <article class="wm-local-vibe-story-card">
        <span>Transit & movement</span>
        <p>${escapeHtml(narrative.transit || "Transit context is still loading.")}</p>
      </article>
      <article class="wm-local-vibe-story-card">
        <span>Safety & comfort</span>
        <p>${escapeHtml(narrative.safety || "Safety context is still loading.")}</p>
      </article>
    </section>

    <section class="wm-local-vibe-duo">
      <article class="wm-local-vibe-card wm-local-vibe-card--pillbox">
        <div class="wm-local-vibe-card-head">
          <span>Best for</span>
          <strong>${escapeHtml(state.localVibe.label || "Current area")}</strong>
        </div>
        <div class="wm-local-vibe-pill-row">${bestForMarkup}</div>
      </article>
      <article class="wm-local-vibe-card wm-local-vibe-card--watch">
        <div class="wm-local-vibe-card-head">
          <span>What to watch</span>
          <strong>BrightMaps note</strong>
        </div>
        <div class="wm-local-vibe-stack">
          ${watchMarkup}
        </div>
      </article>
    </section>

    ${renderRecommendations()}
    ${noteMarkup}
  `;
}

async function loadSpotRecommendations({ lat, lng, force = false, quiet = true } = {}) {
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) return null;
  const key = currentRecommendationKey(lat, lng);
  if (
    !force
    && state.localVibe.recommendations
    && state.localVibe.recommendationsKey === key
  ) {
    return state.localVibe.recommendations;
  }

  const requestId = ++latestSpotsRequestId;
  state.localVibe.spotsLoading = true;
  if (state.localVibe.recommendationsKey !== key) {
    state.localVibe.recommendations = null;
    state.localVibe.activeCategory = null;
  }
  renderBody();

  try {
    const data = await apiGet(`/api/neighborhood/local-vibe/spots?lat=${lat}&lng=${lng}`);
    if (requestId !== latestSpotsRequestId) return null;

    state.localVibe.recommendations = data;
    state.localVibe.recommendationsKey = key;
    const categories = Array.isArray(data?.categories) ? data.categories : [];
    if (!state.localVibe.activeCategory || !categories.some((item) => item.key === state.localVibe.activeCategory)) {
      state.localVibe.activeCategory = categories[0]?.key || null;
    }
    renderBody();
    return data;
  } catch (err) {
    if (requestId !== latestSpotsRequestId) return null;
    if (!quiet) {
      toast(err?.message || "Unable to rank nearby spots right now.", "error", 3600);
    }
    return null;
  } finally {
    if (requestId !== latestSpotsRequestId) return;
    state.localVibe.spotsLoading = false;
    renderBody();
  }
}

async function loadSnapshot({ lat, lng, label, pinned, force = false, quiet = false } = {}) {
  if (!Number.isFinite(lat) || !Number.isFinite(lng)) return null;
  const requestId = ++latestRequestId;

  const key = currentRecommendationKey(lat, lng);
  if (
    !force
    && state.localVibe.lastKey === key
    && state.localVibe.snapshot
    && (Date.now() - state.localVibe.lastLoadedAt) < SAME_AREA_COOLDOWN_MS
  ) {
    state.localVibe.label = label || state.localVibe.label;
    if (typeof pinned === "boolean") state.localVibe.pinned = pinned;
    renderPeek();
    renderBody();
    if (state.localVibe.open) {
      void loadSpotRecommendations({ lat, lng, quiet: true });
    }
    return state.localVibe.snapshot;
  }

  state.localVibe.loading = true;
  state.localVibe.lat = lat;
  state.localVibe.lng = lng;
  state.localVibe.label = label || state.localVibe.label || "Current map area";
  if (typeof pinned === "boolean") state.localVibe.pinned = pinned;
  if (state.localVibe.recommendationsKey !== key) {
    state.localVibe.recommendations = null;
    state.localVibe.recommendationsKey = "";
    state.localVibe.activeCategory = null;
  }
  setStatus(state.localVibe.pinned ? "Loading the pinned place…" : "Reading the current map area…");
  renderPeek();
  renderBody();

  try {
    const snapshot = await apiGet(`/api/neighborhood/local-vibe?lat=${lat}&lng=${lng}`);
    if (requestId !== latestRequestId) return null;
    state.localVibe.snapshot = snapshot;
    state.localVibe.lastKey = key;
    state.localVibe.lastLoadedAt = Date.now();
    setStatus(state.localVibe.pinned ? "Pinned place snapshot is live." : "Following the current map area.");
    renderPeek();
    renderBody();
    if (state.localVibe.open) {
      void loadSpotRecommendations({ lat, lng, force: true, quiet: true });
    }
    return snapshot;
  } catch (err) {
    if (requestId !== latestRequestId) return null;
    const message = err?.message || "Unable to load the Local Vibe snapshot.";
    setStatus("Local Vibe couldn't refresh just now.", "error");
    renderErrorState(message);
    renderPeek();
    if (!quiet) toast(message, "error", 4200);
    return null;
  } finally {
    if (requestId !== latestRequestId) return;
    state.localVibe.loading = false;
    renderPeek();
    renderBody();
  }
}

async function loadFromMap({ force = false, quiet = true } = {}) {
  const target = currentMapTarget();
  if (!target) return null;
  return loadSnapshot({
    lat: target.lat,
    lng: target.lng,
    label: "Current map area",
    pinned: false,
    force,
    quiet,
  });
}

function showPredictions(predictions) {
  if (!el.localVibeSuggest) return;
  if (!predictions?.length) {
    hideSuggestions();
    return;
  }

  el.localVibeSuggest.innerHTML = "";
  predictions.slice(0, 6).forEach((prediction) => {
    const item = document.createElement("button");
    item.type = "button";
    item.className = "wm-local-vibe-suggest-item";
    const displayName = prediction.display_name || "";
    const parts = displayName.split(",");
    const main = parts.slice(0, 2).join(",").trim();
    const sub = parts.slice(2).join(",").trim();
    item.innerHTML = `
      <strong>${escapeHtml(main || displayName)}</strong>
      ${sub ? `<span>${escapeHtml(sub)}</span>` : ""}
    `;
    item.addEventListener("click", () => {
      hideSuggestions();
      const lat = parseFloat(prediction.lat);
      const lng = parseFloat(prediction.lon);
      if (!Number.isFinite(lat) || !Number.isFinite(lng)) {
        toast("BrightMaps couldn't open that place yet.", "error", 3200);
        return;
      }
      const label = displayName;
      if (el.localVibeSearch) el.localVibeSearch.value = label;
      state.map?.panTo?.({ lat, lng });
      state.map?.setZoom?.(14);
      setPanelOpen(true);
      void loadSnapshot({ lat, lng, label, pinned: true, force: true, quiet: false });
    });
    el.localVibeSuggest.appendChild(item);
  });

  el.localVibeSuggest.hidden = false;
}

function queueSearch(query) {
  window.clearTimeout(searchTimer);
  if (!query || query.length < SEARCH_MIN) {
    hideSuggestions();
    return;
  }

  searchTimer = window.setTimeout(async () => {
    try {
      const results = await nominatimSearch(query);
      if (!results?.length) {
        hideSuggestions();
        return;
      }
      showPredictions(results);
    } catch {
      hideSuggestions();
    }
  }, 220);
}

async function useMyLocation() {
  try {
    setStatus("Getting your precise location…");
    const pos = await getBestUserPosition({
      desiredAccuracyM: 45,
      firstFixTimeoutMs: 2600,
      refineMaxMs: 1600,
    });
    const lat = pos.coords.latitude;
    const lng = pos.coords.longitude;
    state.map?.panTo?.({ lat, lng });
    state.map?.setZoom?.(15);
    setPanelOpen(true);
    await loadSnapshot({
      lat,
      lng,
      label: "My location",
      pinned: true,
      force: true,
      quiet: false,
    });
  } catch {
    setStatus("BrightMaps couldn't grab your location.", "error");
    toast("Unable to get your location right now.", "error", 3600);
  }
}

function wireMapFollow() {
  // Google Maps "idle" fires after the map finishes panning/zooming
  const eventName = "idle";
  state.map?.addListener?.(eventName, () => {
    if (state.localVibe.pinned) return;
    if (state.nav?.active) return;
    if (!state.localVibe.open && state.localVibe.snapshot) return;
    window.clearTimeout(state.localVibe.mapIdleTimer);
    state.localVibe.mapIdleTimer = window.setTimeout(() => {
      void loadFromMap({ quiet: true });
    }, MAP_DEBOUNCE_MS);
  });
}

function applyRecommendationAsDestination(place) {
  if (!place || !Number.isFinite(Number(place.lat)) || !Number.isFinite(Number(place.lng))) return;
  const lat = Number(place.lat);
  const lng = Number(place.lng);
  state.end = { lat, lng };
  setEnd(lat, lng);
  if (el.end) el.end.value = place.name || place.vicinity || "Selected place";
  state.map?.panTo?.({ lat, lng });
  toast(`Destination set to ${place.name || "that spot"}.`, "success", 2200);
}

function handleBodyClick(event) {
  const categoryButton = event.target.closest("[data-vibe-category]");
  if (categoryButton) {
    state.localVibe.activeCategory = categoryButton.dataset.vibeCategory || null;
    renderBody();
    return;
  }

  const goButton = event.target.closest("[data-vibe-go]");
  if (goButton) {
    const place = findRecommendation(goButton.dataset.vibeGo);
    if (place) applyRecommendationAsDestination(place);
  }
}

export function initLocalVibe() {
  if (initialized) return;
  initialized = true;
  if (!el.localVibePeek || !el.localVibePanel) return;

  renderPeek();
  renderLoadingState();

  el.localVibePeek.addEventListener("click", () => {
    setPanelOpen(true);
    if (state.localVibe.pinned && state.localVibe.snapshot) {
      renderBody();
      return;
    }
    void loadFromMap({ force: true, quiet: false });
  });
  el.localVibeClose?.addEventListener("click", () => setPanelOpen(false));
  el.localVibeScrim?.addEventListener("click", () => setPanelOpen(false));
  el.localVibeFollow?.addEventListener("click", () => {
    state.localVibe.pinned = false;
    setStatus("Following the current map area.");
    void loadFromMap({ force: true, quiet: false });
  });
  el.localVibeLocate?.addEventListener("click", () => {
    void useMyLocation();
  });

  el.localVibeSearch?.addEventListener("input", () => {
    queueSearch(el.localVibeSearch.value.trim());
  });
  el.localVibeSearch?.addEventListener("blur", () => {
    window.setTimeout(() => hideSuggestions(), 120);
  });
  el.localVibeSearch?.addEventListener("focus", () => {
    const value = el.localVibeSearch?.value?.trim() || "";
    if (value.length >= SEARCH_MIN) queueSearch(value);
  });
  el.localVibeBody?.addEventListener("click", handleBodyClick);

  document.addEventListener("click", (event) => {
    if (!event.target.closest("#wm-local-vibe-search") && !event.target.closest("#wm-local-vibe-suggest")) {
      hideSuggestions();
    }
  });
  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && state.localVibe.open) {
      setPanelOpen(false);
    }
  });

  wireMapFollow();
  void loadFromMap({ force: true, quiet: true });
}
