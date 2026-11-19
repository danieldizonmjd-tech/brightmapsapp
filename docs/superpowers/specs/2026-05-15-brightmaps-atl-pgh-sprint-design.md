# BrightMaps Atlanta + Pittsburgh Sprint — Design Spec

**Date:** 2026-05-15
**Scope:** Two cities (Atlanta, Pittsburgh). Single sprint. Replaces the previous "rank Google's routes" pseudo-routing with a real OSM-graph comfort router, deletes all fabricated data, fixes navigation bugs, and streams enrichment.

---

## Goals

1. BrightMaps tells the truth: no synthetic shade, no fake elevation, no hardcoded place fallbacks.
2. BrightMaps does what it advertises for Atlanta and Pittsburgh: weighted-graph comfort routing that generates paths (not re-ranks).
3. Regular route load is fast: **<3s p95 for route preview, <8s p95 for full enrichment, 10s hard ceiling.**
4. The supported-city list reflects reality: cities are gated by a startup data-availability probe.
5. Code is maintainable: `AppState.swift` and `BrightMapsAPI.swift` split into focused modules.

## Non-Goals

- Other cities. Coverage list shrinks to ATL+PGH; the rest are demoted to "unsupported" until data work is done.
- Driving mode. Platform stays car-free per existing design.
- ML personalization. Feedback moves to backend storage but no learning loop in this sprint.
- PostGIS production deployment. The 2-city graph fits in process memory; PostGIS is documented as the scaling boundary for future cities.
- WeatherKit entitlement provisioning. iOS code wires WeatherKit correctly; the user provisions the Apple Developer capability.

---

## Performance Budget (Hard Contract)

| Phase | Target p50 | Target p95 | Hard ceiling |
|---|---|---|---|
| Backend `/routes/shaded` (geometry + summary scores) | 400ms | 1500ms | 3000ms |
| Backend `/routes/{id}/details` (enrichment) | 1500ms | 5000ms | 8000ms |
| iOS route-preview render after response | 200ms | 500ms | 1000ms |
| **Total user-perceived "route shown"** | 600ms | 2000ms | **3000ms** |
| **Total user-perceived "fully enriched"** | 2100ms | 5500ms | **10000ms** |

Enforcement:
- Per-phase timing logged on every request
- New `GET /api/health/perf` exposes rolling p50/p95/p99 per phase
- If any per-request phase exceeds its hard ceiling, fall back to cached or Google-shaped path; never block past 10s
- Pytest perf assertion: `tests/test_perf_budget.py` runs a synthetic ATL route and asserts <3s for `/routes/shaded`

---

## Architecture

### New: In-Memory Pedestrian Graph

`backend/pedestrian_graph.py`:
- At backend startup, downloads OSM extracts for ATL+PGH bounding boxes (one-time per deploy, cached on disk at `data/osm_extracts/`)
- Builds a `networkx.MultiDiGraph` per city: nodes = OSM ways' endpoints, edges = walkable ways (highway in {`footway`, `path`, `pedestrian`, `residential`, `service`, `living_street`, `unclassified`, `tertiary`, `secondary`, `steps`})
- Each edge stores **static weights** baked in at load: length_m, elevation_gain_m, surface_score, lighting_score, sidewalk_score, crime_density_score, traffic_adjacency_score, has_steps
- **Dynamic weights** (shade_score per hour-of-day) computed by a background job hourly per city — stored on edges as a 24-element array
- Total RAM: ~1.5GB combined for both cities

Cold load: ~30–60s per city. Happens at backend boot, NOT per-request.

### New: Comfort Router v2

`backend/comfort_router_v2.py`:
- A* over the loaded graph with user-weighted edge costs
- Edge cost = `length_m * (1 + weighted_discomfort_penalty)` where penalty combines user preferences (shade weight, safety weight, etc.) against the edge's static + dynamic scores
- Returns top-3 paths via **k-shortest-paths with overlap penalty** (Yen's algorithm variant — penalize edges already used in prior paths) to ensure diverse alternatives
- Per-request runtime target: <200ms for typical 2–5km walks

### New: Streaming Enrichment

Current: `/api/routes/shaded` blocks on building/tree/infra/crime/elevation/Google. New shape:

- **`POST /api/routes/shaded`** — runs graph router, returns geometry + summary scores + a `route_id`. **<1s.**
- **`GET /api/routes/{route_id}/details`** — returns landmarks, transit, per-segment shade timeline, full elevation profile. Server-Sent Events stream as each enrichment completes; client renders progressively.

Route data is cached server-side for 10 min keyed by `route_id`.

### Coverage Gating

`backend/city_coverage.py` rewrite:
- At startup, runs probe queries against Overpass for each candidate city (small bbox, `way[highway=footway]` count)
- City status enum: `ACTIVE | DEGRADED | UNAVAILABLE`
- ATL+PGH are ACTIVE if probes pass; everything else is UNAVAILABLE
- New `GET /api/cities/coverage` returns the live status — iOS uses this to render the supported-city list

### Crime — Per-City Dispatch

`backend/safety.py` refactored:
- `fetch_crime_incidents(lat, lng, radius_m)` dispatches by region to:
  - `crime_atlanta.py` (existing COBRA dataset)
  - `crime_pittsburgh.py` (new — WPRDC Police Blotter, public CSV API, no key needed)
- For coordinates outside ATL+PGH bboxes, returns empty list + neutral score (honest)

### iOS Refactor

`AppState.swift` (2140 LOC) → split into:
- `AppState.swift` (orchestration only, ~400 LOC)
- `RouteState.swift` (route fetching, selection, departure time)
- `SearchState.swift` (destination, origin, waypoint)
- `NavigationState.swift` (active navigation session)
- `PersonalizationState.swift` (feedback, preferences, now synced to backend)
- `LocationState.swift` (CLLocation publishing)

`BrightMapsAPI.swift` (1564 LOC) → split into:
- `BrightMapsAPI.swift` (base client, auth, backendURL — ~200 LOC)
- `RoutesAPI.swift` (route fetching only; **stops bypassing backend**)
- `PlacesAPI.swift` (autocomplete, search, nearby, detail)
- `NavigationAPI.swift` (start/stop nav, websocket)

### Feedback Sync

Backend gains `backend/routers/feedback.py` + table `route_feedback`:
- `POST /api/feedback` — auth-scoped, stores route_id, rating, comfort_dimension, lat/lng
- `GET /api/feedback/me` — returns user's feedback history (no 50-row cap)
- iOS `PersonalizationState` calls these instead of UserDefaults

---

## Per-Issue Resolution Mapping (the 15 findings)

| # | Finding | Resolution |
|---|---|---|
| 1 | Google-first routing, iOS bypasses backend | New graph router replaces backend route generation; iOS stops bypassing (calls `/api/routes/shaded`); Google kept only as out-of-coverage fallback |
| 2 | Routes labeled by index, not score | Graph router returns paths with computed scores; labels assigned by score, not order |
| 3 | iOS fabricates shade sine waves | Delete `AppState.swift:1561` fabrication; surface real per-edge shade from graph or render "unknown" |
| 4 | iOS synthesizes elevation | Delete `AppState.swift:1601`; use real elevation from graph edges (computed via Open-Elevation at graph build time, cached) |
| 5 | Approved cities are metadata only | `city_coverage.py` rewrite probes Overpass; only ATL+PGH pass |
| 6 | Google Places + fixture + iOS hardcoded fallback | Delete `places_service.py:63` fixtures and iOS fallback at `BrightMapsAPI.swift:720`; backend uses Google Places (acknowledged in spec as Tier-2 work to replace with Nominatim+Overpass POI in a later sprint — this sprint is honest about it) |
| 7 | Nav uses direct distance, not polyline projection | Rewrite `NavigationSessionManager` distance/advancement to project onto route polyline |
| 8 | Traffic ratio bug | Fix `BrightMapsAPI.swift:234,253` to store `stepTrafficRatio`, not `1.0` |
| 9 | Sequential enrichment blocking | Two-endpoint split + SSE streaming as described above |
| 10 | Weather is MockWeatherService | Wire real WeatherKit in `WeatherConditionsLayer.swift`; user provisions entitlement |
| 11 | ElevationIntelligencePanel uses random data | Delete random generator at `ElevationIntelligencePanel.swift:229`; show empty state when no data |
| 12 | Segment-detail endpoint is mock | Real implementation in `comfort.py:829` that re-runs per-segment scorer aggregation for the tapped segment |
| 13 | Feedback local + 50-cap | Backend table + endpoints; iOS state syncs |
| 14 | Infra skipped for routes >6.5km | Remove skip at `routing.py:463`; instead stream sidewalk/lighting/surface via details endpoint |
| 15 | Monolithic files | Split AppState + BrightMapsAPI as described above |

---

## Risks & Blockers

| Risk | Mitigation |
|---|---|
| Initial graph load (~30–60s × 2) blocks backend boot | Async background load; `/health` returns "ok" once one city is loaded; routes fall back to Google if requested city not yet loaded |
| OSM extract download fragility | Cache extracts on disk under `data/osm_extracts/{city}.osm.pbf`; refresh weekly via background job |
| RAM ~1.5GB exceeds small Railway instance | Document min instance size (Pro 2GB minimum); spec includes this constraint |
| WeatherKit entitlement unavailable | iOS code wraps WeatherKit calls in availability check; falls back to OpenWeather (existing path) if entitlement missing |
| Pittsburgh crime dataset format unknown until probed | Phase 3 first task is data probe; spec is flexible on column names |
| Tests break during refactor | Each phase ends with `pytest tests/` green before next phase begins |

---

## Testing Strategy

- **Unit:** New tests for `pedestrian_graph.py` (graph build correctness), `comfort_router_v2.py` (path finds, k-diverse paths, weight responsiveness), `crime_pittsburgh.py` (fetch shape).
- **Integration:** `tests/test_routes_atl.py` and `tests/test_routes_pgh.py` — real route requests against test backend, assert geometry + scores + p95 timing.
- **Perf:** `tests/test_perf_budget.py` — hard assertion on `<3s` for `/routes/shaded`.
- **iOS:** Existing snapshot tests run after refactor; manual sim check that ATL and PGH routes display correctly.
- **Regression:** Existing pytest suite must stay green through every phase.

---

## Phases (overview; detailed plan in writing-plans output)

1. **Tier A — Bugs & data-lie deletion** (2-8, 11). Low risk, immediate honesty gains.
2. **Tier B — Streaming + monolith split + feedback sync** (9, 13, 14, 15). Architecture prep for the router.
3. **Tier C — City pipeline & Pittsburgh crime** (5). Foundation for the router.
4. **Tier D — Pedestrian graph + comfort router v2** (1, the core deliverable).
5. **Tier E — WeatherKit + segment intelligence** (10, 12). Final polish.

Each phase ends with: `pytest tests/` green, manual sim check, commit.

---

## What stays acknowledged-imperfect

- Places search remains Google Places–backed in this sprint. Replacing with Nominatim+Overpass POI is its own multi-day project — flagged for next sprint.
- WeatherKit requires user-side Apple Developer provisioning; if not done, app falls back to OpenWeather (existing).
- Scaling past ~5 cities will hit the in-memory graph RAM ceiling and require PostGIS migration.
- Personalization is sync'd storage only; ML preference modeling is future work.
