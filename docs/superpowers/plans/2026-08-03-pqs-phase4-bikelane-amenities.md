# PQS Phase 4: Bike-Lane Protection Detail + Amenities Layer — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Two independent, small deliverables that close out the PQS build order (spec §9, phase 4 of 4): (1) bike-mode PQS detail strings mention whether the route uses protected/painted/shared/no bike infrastructure — data that's already computed and silently discarded today; (2) a Pro-gated "amenities" map layer (bicycle parking, benches, water, restrooms, shelters, cafes) extending the existing rest-stops system, per spec §7's explicit instruction that this is deliberately *not* a new system — it's one new POI kind plus one new bounds-based query added to code that already exists.

**Architecture:** Bike-lane detail: `backend/pqs/lts.py::classify_lts` already returns `effective_cycleway: Optional[str]` on every `LTSResult` (`"track"` = protected, `"lane"` = painted, `"shared_lane"` = shared, `None` = no bike infra) and this value is computed today but never read by either routing seam or `pqs_detail` — it's thrown away immediately after the tier is extracted. This task threads a route-level dominant classification through to the detail string for bike-mode routes only, following the exact same pattern Phase 3 Task 9 used for the surface/incline dominant-factor clause (new optional kwarg on `pqs_detail`/`build_path_quality_payload`, computed per-seam from data each seam already has in scope). Amenities layer: `backend/rest_stops.py` already classifies OSM POIs into `RestStopKind` (`bench`/`water`/`restroom`/`shelter`/`cafe`) via `_kind_from_tags`, with a PostGIS-first / Overpass-cold-path-fallback pattern already in place (`should_use_postgis_for_point`/`should_use_postgis_for_polylines`) and two entry points (route-corridor, point+radius). This task adds a fourth POI kind (`bicycle_parking`), adds a *bounds*-based entry point (the two existing entry points are route-corridor and point+radius; the map layer needs a viewport-bounds query, matching the existing `fetch_bike_infrastructure_postgis(city, south, west, north, east)` / `fetch_pedestrian_infrastructure_postgis(...)` bounds pattern in `backend/spatial_queries.py`), wraps it in `backend/infrastructure_service.py` next to `get_bike_infrastructure`/`get_pedestrian_infrastructure` (same caching pattern), exposes a FastAPI endpoint, and adds a Pro-gated toggle to the iOS map layer panel next to the existing bike/pedestrian infrastructure toggles. No scoring linkage to PQS anywhere in this task (spec §7 is explicit: amenities is a POI layer only).

**Tech Stack:** Python 3.11 / FastAPI backend (`backend/pqs/`, `backend/rest_stops.py`, `backend/spatial_queries.py`, `backend/infrastructure_service.py`, `backend/routers/`), Swift 5.9 / SwiftUI iOS (`FeatureGate.swift`, `AppState.swift`, `Components/MapLayerToggle.swift`, `BrightMapsMapView.swift`).

---

## Codebase facts this plan relies on (verified 2026-08-03, before writing this plan)

1. **`effective_cycleway` is computed and discarded today.** `backend/pqs/lts.py::classify_lts(tags, *, mode)` returns an `LTSResult` with an `effective_cycleway: Optional[str]` field (values: `"track"`, `"lane"`, `"shared_lane"`, or `None`), computed via the module-level `effective_cycleway(tags)` function. Grepping `effective_cycleway` across `backend/` confirms its only uses are inside `lts.py` itself — no routing-seam code or `pqs_detail` reads it. This is genuinely free data, not something requiring new ingestion or classification work.
2. **Phase 3 Task 9 established the exact pattern to follow** for adding a new dominant-factor clause to the detail string: new keyword-only param on `pqs_detail`/`build_path_quality_payload` (default value that's a no-op for existing callers), computed per-seam from data the seam already has, inserted into the composed sentence at a sensible position. Read `backend/pqs/strings.py::pqs_detail` and `backend/pqs/contract.py::build_path_quality_payload` in their current (post-Phase-3) state before touching them — they now also carry `avg_surface_mod`/`avg_incline_mod` kwargs from Task 9, follow that exact shape for the new one.
3. **`backend/rest_stops.py` is a complete, working POI-classification module already covering 5 kinds** (`bench`, `water`, `restroom`, `shelter`, `cafe`) via `_kind_from_tags`, `_display_name`, `_comfort_tags`, with two query entry points: `fetch_rest_stops_for_route` (route corridor, PostGIS via `fetch_pois_corridor_postgis` / Overpass fallback) and `fetch_rest_stops_nearby` (point + radius, PostGIS via `fetch_pois_near_point_postgis` / Overpass fallback). Both are PostGIS-first per CLAUDE.md §3.6/§3.7. Read this whole file before touching it — Task 1 below extends it in place, following its exact existing conventions (don't introduce a parallel classification scheme).
4. **No bounds-based POI query exists yet.** `backend/spatial_queries.py` has `fetch_bike_infrastructure_postgis(city, south, west, north, east)` and `fetch_pedestrian_infrastructure_postgis(city, south, west, north, east)` (bounds-based, used by the existing map-layer-toggle infrastructure) but only `fetch_pois_near_point_postgis` (point+radius) and `fetch_pois_corridor_postgis` (route corridor) for POIs — no `fetch_pois_bounds_postgis`. This plan adds one, mirroring the bike/pedestrian bounds functions' exact SQL shape (read both before writing the new one).
5. **`backend/infrastructure_service.py` is the existing "Pro infrastructure layer service" wrapper** — `get_bike_infrastructure(bounds)` and `get_pedestrian_infrastructure(bounds)` both follow: build a cache key from rounded bounds, check in-process TTLCache, check Redis, call the underlying fetch function, cache both layers, return. New `get_amenities_layer(bounds)` follows this exact shape.
6. **iOS already has a working map-layer-toggle system to extend, not build.** `FeatureGate.swift` has `bikeInfrastructureLayer`, `pedestrianInfrastructureLayer`, `comfortInfrastructureLayer` cases (PRO section) and a separate `restStops` case. `Components/MapLayerToggle.swift`, `BrightMapsMapView.swift`, and `AppState.swift` all already reference these — read how the existing bike/pedestrian infrastructure toggle is wired end-to-end (from the toggle UI through to the map overlay rendering) before adding a new one; mirror that exact chain for the new amenities layer rather than inventing a new pattern. The `restStops` case is a *different*, pre-existing feature (rest stops surfaced during active route navigation, per CLAUDE.md §5's Pro feature list) — do not conflate it with this task's new general-browsing amenities *map layer*; they can share backend data but are distinct UI surfaces. Confirm this distinction by reading how `restStops` is actually used in the iOS code before assuming.
7. **This phase has no database migration and no new ingestion pipeline.** `bicycle_parking` POIs come from the exact same already-ingested OSM POI data (`osm_pois` table or equivalent — check `fetch_pois_near_point_postgis`'s SQL for the actual table name) that already backs the existing rest-stops kinds; there's nothing to backfill.

---

### Task 1: Add `bicycle_parking` as a new rest-stop kind

**Files:**
- Modify: `backend/rest_stops.py`
- Test: `tests/test_rest_stops.py` (grep first to confirm this is the existing test file's real name/location — it should exist given `rest_stops.py` is a mature, already-tested module; if genuinely no test file exists, create one matching the module's actual public functions)

- [ ] **Step 1: Read first.** Read `backend/rest_stops.py` in full (already done during plan authoring, but re-confirm nothing has changed) and its existing test file in full to match established fixture/assertion style exactly.

- [ ] **Step 2: Write failing tests**, appended to the existing test file in its established style:

```python
def test_bicycle_parking_tag_classified():
    tags = {"amenity": "bicycle_parking"}
    assert _kind_from_tags(tags) == "bicycle_parking"

def test_bicycle_parking_display_name_default():
    assert _display_name("bicycle_parking", {}) == "Bike parking"

def test_bicycle_parking_display_name_uses_real_name_when_present():
    assert _display_name("bicycle_parking", {"name": "Station Plaza Racks"}) == "Station Plaza Racks"

def test_bicycle_parking_comfort_tags_covered_and_capacity():
    tags = {"covered": "yes", "capacity": "12"}
    result = _comfort_tags("bicycle_parking", tags)
    assert "covered" in result

def test_summary_by_kind_includes_bicycle_parking_bucket():
    stops = [{"kind": "bicycle_parking", "distance_along_route_m": 100.0, "distance_to_route_m": 5.0}]
    summary = _summary(stops, route_distance_m=1000.0)
    assert summary["by_kind"]["bicycle_parking"] == 1
```

Adjust these to whatever the file's real private-function-testing convention is (some codebases prefer only testing public entry points — check the existing test file's actual style before deciding whether to import `_kind_from_tags`/`_display_name`/`_comfort_tags`/`_summary` directly, which are private but already implicitly tested this way if the existing tests do the same for the other 5 kinds).

- [ ] **Step 3: Run to verify failure**, then implement:
  - Add `"bicycle_parking"` to the `RestStopKind` Literal type.
  - In `_kind_from_tags`, add: `if amenity == "bicycle_parking": return "bicycle_parking"`.
  - In `_display_name`'s fallback dict, add `"bicycle_parking": "Bike parking"`.
  - In `_comfort_tags`, add a branch: `if kind == "bicycle_parking": ...` — append `"covered"` when `tags.get("covered") == "yes"`, and if `tags.get("capacity")` is present and numeric, append e.g. `f"{capacity} spaces"` (use judgment on exact string, keep it short and consistent with the file's other comfort-tag phrasing like `"seat"`, `"water"`, `"indoor break"`).
  - In `_summary`'s `counts` dict initialization (`{kind: 0 for kind in (...)}`), add `"bicycle_parking"` to the tuple.
  - In both Overpass query strings (`fetch_rest_stops_for_route` and `fetch_rest_stops_nearby`), extend the `amenity~"^(...)$"` regex alternation to include `bicycle_parking`.

- [ ] **Step 4: Run to verify pass.** All tests in the file pass, including the 5 new ones and every pre-existing test for the other kinds (unaffected).

- [ ] **Step 5: Commit**

```bash
git add backend/rest_stops.py tests/test_rest_stops.py
git commit -m "Add bicycle parking as a rest-stop/amenity kind

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 2: Bounds-based POI query + amenities layer service + endpoint

**Files:**
- Modify: `backend/spatial_queries.py` (new `fetch_pois_bounds_postgis`)
- Modify: `backend/rest_stops.py` (new `fetch_amenities_for_bounds`, using the same PostGIS-first/Overpass-fallback shape as the two existing entry points)
- Modify: `backend/infrastructure_service.py` (new `get_amenities_layer(bounds)`)
- Modify: whichever router file exposes `/api/infrastructure/bike` and `/api/infrastructure/pedestrian` (grep those exact route paths across `backend/routers/` to find it) — add `/api/infrastructure/amenities`
- Test: `tests/test_rest_stops.py`, `tests/test_infrastructure_service.py` (grep to confirm the real name, matching whatever already tests `get_bike_infrastructure`)

- [ ] **Step 1: Read first.** Read `fetch_bike_infrastructure_postgis` and `fetch_pedestrian_infrastructure_postgis` in `backend/spatial_queries.py` in full — these are the exact SQL/structure to mirror. Read `fetch_pois_near_point_postgis` in the same file to see how POI rows are selected from whatever the underlying table is (confirm the real table name here, don't assume). Read `get_bike_infrastructure`/`get_pedestrian_infrastructure` in `backend/infrastructure_service.py` in full. Read whichever router file has the `/api/infrastructure/bike` and `/api/infrastructure/pedestrian` endpoints (grep those literal path strings) to see the exact endpoint pattern — auth, response model, Pro-gating (if enforced server-side vs. client-side only — check both `get_bike_infrastructure`'s endpoint and `FeatureGate` to see where Pro enforcement actually lives for these existing layers, then match it, since inconsistent enforcement between layers would be a real bug).

- [ ] **Step 2: Write failing tests** for `fetch_pois_bounds_postgis` (in whatever test file already covers `spatial_queries.py`'s bounds functions — grep `fetch_bike_infrastructure_postgis` across `tests/` to find it) and `fetch_amenities_for_bounds` (in `tests/test_rest_stops.py`). Mirror the exact mocking/fixture pattern the existing bounds-function tests already use (likely a mocked DB session/connection — read one existing test for `fetch_bike_infrastructure_postgis` first and copy its shape exactly, this plan will not guess at DB-mocking specifics that depend on reading real existing test infrastructure).

- [ ] **Step 3: Implement `fetch_pois_bounds_postgis`** in `backend/spatial_queries.py`, keyword-and-positional signature matching the bike/pedestrian bounds functions exactly: `async def fetch_pois_bounds_postgis(city: str, south: float, west: float, north: float, east: float, *, limit: int = 200) -> list[dict]`. Query the same table `fetch_pois_near_point_postgis` reads, filtered by a bounding-box `ST_MakeEnvelope`/`ST_Intersects` predicate (mirror whichever spatial predicate style `fetch_bike_infrastructure_postgis` already uses for its own bounds query — stay consistent with the file's established SQL idioms) instead of point+radius, and by the same `city` scoping every other function in this file uses. Cap `limit` sensibly (200 is a starting point — a full-viewport POI pull is naturally larger than a route-corridor or point-radius one; adjust if the existing bike/pedestrian bounds functions use a different convention worth matching).

- [ ] **Step 4: Implement `fetch_amenities_for_bounds`** in `backend/rest_stops.py`, following `fetch_rest_stops_nearby`'s exact structure (in-process cache check → Redis check → PostGIS-if-available via the new `fetch_pois_bounds_postgis` → Overpass bounds-query fallback → parse via the existing `_parse_elements`/`_poi_rows_to_elements` helpers, unchanged — no new parsing logic needed, Task 1 already extended `_kind_from_tags` etc. to cover `bicycle_parking`). Signature: `async def fetch_amenities_for_bounds(south: float, west: float, north: float, east: float, limit: int = 150) -> dict[str, Any]`. The Overpass fallback query needs a bounds-box filter (`(south,west,north,east)` Overpass QL bbox syntax) instead of `around:radius,lat,lng` — mirror `fetch_bike_infrastructure`'s Overpass query shape in `backend/bike_infra.py` for the bbox filter syntax if `rest_stops.py` doesn't already have a bbox example to copy from.

- [ ] **Step 5: Implement `get_amenities_layer(bounds)`** in `backend/infrastructure_service.py`, copying `get_pedestrian_infrastructure`'s exact body shape (cache key via `_bounds_key(bounds, "amenities")`, TTLCache check, Redis check, call `fetch_amenities_for_bounds(bounds["south"], bounds["west"], bounds["north"], bounds["east"])`, cache, return).

- [ ] **Step 6: Add the router endpoint.** In the file found during Step 1, add `/api/infrastructure/amenities` following the exact same handler shape as the existing `/api/infrastructure/bike`/`/api/infrastructure/pedestrian` endpoints — same request/response model pattern, same Pro-gating mechanism (whatever Step 1 found the existing layers actually use — match it exactly, don't invent a different enforcement path for this one layer).

- [ ] **Step 7: Run tests.** New tests pass; run the full existing test files for `spatial_queries`, `rest_stops`, and `infrastructure_service` (whatever their real names are) to confirm zero regressions in the 5 pre-existing rest-stop kinds or the 2 pre-existing infrastructure layers.

- [ ] **Step 8: Full regression, twice.** `.venv/bin/python -m pytest tests/ -q --ignore=tests/test_cache.py`. Compare failing test IDs between the two runs and against the current known baseline of 18 pre-existing failures (aqi, crime_pittsburgh x2, elevation, feedback, green_scorer x2, lighting_scorer x2, perf_budget x2 — note `test_route_id_persisted_in_envelope_cache` is part of this 18, confirmed pre-existing during Phase 3 Task 8 — phase45_platform, surface_scorer x3, traffic_speed_scorer x3). No new failures.

- [ ] **Step 9: Commit**

```bash
git add backend/spatial_queries.py backend/rest_stops.py backend/infrastructure_service.py backend/routers/ tests/
git commit -m "Add bounds-based amenities map layer (extends existing rest-stops system)

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 3: iOS — Pro-gated amenities map layer toggle

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/FeatureGate.swift` (new `Feature` case)
- Modify: `ios-native/BrightMaps/BrightMaps v2/AppState.swift`
- Modify: `ios-native/BrightMaps/BrightMaps v2/Components/MapLayerToggle.swift`
- Modify: `ios-native/BrightMaps/BrightMaps v2/BrightMapsMapView.swift`
- Modify: `ios-native/BrightMaps/BrightMaps v2/BrightMapsAPI.swift` (new endpoint call, mirroring whatever function already calls `/api/infrastructure/bike`)
- Build: `cd ios-native && xcodebuild -workspace "BrightMaps v2.xcworkspace" -scheme "BrightMaps" -destination "id=980E70AD-3DE8-4C12-AE12-9911ED144F22" -configuration Debug build 2>&1 | tail -5` (boot the simulator first if needed: `xcrun simctl boot 980E70AD-3DE8-4C12-AE12-9911ED144F22`, ignore error if already booted)

- [ ] **Step 1: Read first.** Read the complete existing chain for the bike/pedestrian infrastructure map layer, end to end: the `FeatureGate` case, the `AppState` property that tracks whether that layer is toggled on, the `MapLayerToggle.swift` UI entry, the `BrightMapsMapView.swift` code that fetches and renders the overlay when toggled, and the `BrightMapsAPI.swift` function that calls `/api/infrastructure/bike`. This is the single pattern to replicate exactly for amenities — do not deviate from its structure.

- [ ] **Step 2: Add the Feature case.** In `FeatureGate.swift`, add `case amenitiesLayer` (or match whatever naming convention the existing `bikeInfrastructureLayer`/`pedestrianInfrastructureLayer` cases use precisely — if they're named `xInfrastructureLayer`, consider `amenitiesInfrastructureLayer` for consistency; use judgment matching the file's real convention) in the PRO section near those two. Update the header doc-comment enumeration to include it, per the established convention from Phases 2-3.

- [ ] **Step 3: iOS wiring.** Add the `AppState` toggle-state property, the `MapLayerToggle.swift` entry (icon + label — pick something like a bicycle-parking SF Symbol, e.g. `"bicycle"` or `"parkingsign"`, check what's actually available and matches the app's existing icon style for other layer toggles), the `BrightMapsMapView.swift` fetch-and-render logic (calling the new `BrightMapsAPI.swift` function when the toggle is on and the map bounds change, rendering pins/markers the same way the existing bike/pedestrian layer or the existing rest-stops feature already renders point annotations — reuse whatever marker-rendering helper already exists rather than writing a new one), and the `BrightMapsAPI.swift` function hitting `/api/infrastructure/amenities`, all wrapped in the new `FeatureGate.isEnabled(...)` check.

- [ ] **Step 4: Build.** Must see real `** BUILD SUCCEEDED **` output. If the sandbox can't run a simulator build, do the best static verification (grep every new/modified call site for consistent signatures) and report `BUILD_NOT_ATTEMPTED` honestly.

- [ ] **Step 5: Commit**

```bash
git add "ios-native/BrightMaps/BrightMaps v2/FeatureGate.swift" "ios-native/BrightMaps/BrightMaps v2/AppState.swift" "ios-native/BrightMaps/BrightMaps v2/Components/MapLayerToggle.swift" "ios-native/BrightMaps/BrightMaps v2/BrightMapsMapView.swift" "ios-native/BrightMaps/BrightMaps v2/BrightMapsAPI.swift"
git commit -m "Add Pro-gated amenities map layer toggle (iOS)

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 4: Bike-lane protection detail in the PQS detail string

**Files:**
- Modify: `backend/pqs/strings.py`
- Modify: `backend/pqs/contract.py`
- Modify: `backend/pqs/corridor.py` (Google seam — thread dominant `effective_cycleway` through)
- Modify: `backend/routers/routing.py` (graph seam — same, plus both `build_path_quality_payload` call sites)
- Test: `tests/test_pqs_strings.py` (created in Phase 3 Task 9 — extend it)

- [ ] **Step 1: Read first.** Read the CURRENT `pqs_detail`/`build_path_quality_payload` (post-Phase-3, with `avg_surface_mod`/`avg_incline_mod`/`crossing_street_name` kwargs already present) in full. Read `backend/pqs/lts.py::classify_lts`/`effective_cycleway` to confirm the exact values (`"track"`, `"lane"`, `"shared_lane"`, `None`). Read the CURRENT `evaluate_polyline` in `backend/pqs/corridor.py` and `_graph_route_path_quality` in `backend/routers/routing.py` (both changed significantly across Phase 3 — work from their real current state, not any earlier description) to find where each seam already calls `classify_lts(...)` per way/edge and currently only reads `.tier` — this is where you'll also read `.effective_cycleway`.

- [ ] **Step 2: Write failing tests** in `tests/test_pqs_strings.py`, following that file's established `_capped_result()`-style fixture pattern (check exactly how it was defined in Phase 3 Task 9 and reuse/adapt it):

```python
def test_bike_mode_protected_lane_mentions_protection():
    payload = build_path_quality_payload(
        _capped_result(), total_m=1000.0, mode="bike", dominant_cycleway="track",
    )
    assert "protected" in payload["detail"].lower()

def test_bike_mode_no_infra_mentions_unprotected():
    payload = build_path_quality_payload(
        _capped_result(), total_m=1000.0, mode="bike", dominant_cycleway=None,
    )
    assert "unprotected" in payload["detail"].lower() or "no dedicated" in payload["detail"].lower() or "street" in payload["detail"].lower()

def test_walk_mode_never_mentions_bike_lanes_regardless_of_cycleway_value():
    payload = build_path_quality_payload(
        _capped_result(), total_m=1000.0, mode="walk", dominant_cycleway="track",
    )
    assert "protected" not in payload["detail"].lower() and "bike lane" not in payload["detail"].lower()

def test_default_kwargs_backward_compatible_for_bike_clause():
    # Existing call sites that don't pass mode/dominant_cycleway at all keep working.
    payload = build_path_quality_payload(_capped_result(), total_m=1000.0)
    assert "score" in payload and "detail" in payload
```

Adjust exact wording assertions once you've written the real implementation string — these are behavior contracts (bike mode + protected → mentions protection; bike mode + none → mentions the lack of dedicated infra; walk mode → never mentions bike lanes at all, regardless of what `dominant_cycleway` happens to be, since it's meaningless for a walking route) not literal strings to hardcode blindly.

- [ ] **Step 3: Run to verify failure**, then implement:
  - Add keyword-only `mode: str = "walk"` and `dominant_cycleway: Optional[str] = None` to `pqs_detail` and `build_path_quality_payload` (defaults make every existing call site backward compatible).
  - In `pqs_detail`, only when `mode == "bike"`, append a clause based on `dominant_cycleway`:
    ```python
    if mode == "bike":
        if dominant_cycleway == "track":
            base += " Mostly protected bike lanes."
        elif dominant_cycleway == "lane":
            base += " Mostly painted bike lanes."
        elif dominant_cycleway is None:
            base += " Limited dedicated bike infrastructure."
        # "shared_lane" intentionally gets no clause — it's a middling case
        # not worth calling out either positively or negatively; only the
        # clearly-good (track) and clearly-notable-gap (None) cases add a
        # sentence, matching Task 9's Phase 3 threshold philosophy of only
        # speaking up when there's something informative to say.
    ```
  - Decide clause ordering relative to the existing crossing/terrain clauses — append it last, after any Phase 2/3 clauses, so bike-specific detail doesn't interrupt the walk-relevant sentence structure for the (more common) walking case. Write 2-3 manual example combined strings to sanity check readability, same discipline as Phase 3 Task 9.

- [ ] **Step 4: Thread `dominant_cycleway` from both seams.** In `evaluate_polyline` (Google seam), alongside the existing per-step tier lookup (which already calls `classify_lts(tags, mode=mode)` per way), also collect each matched way's `effective_cycleway` weighted by length, and compute the single most-common (by length) non-null value across the route — or, simpler and sufficient: track the length-weighted "best" cycleway classification seen (`track` > `lane` > `shared_lane` > `None`, matching the rank order `_CYCLE_RANK` already uses in `lts.py` — reuse that existing rank dict rather than inventing a new one) and pass that as `dominant_cycleway` into `CorridorResult` (new optional field, default `None`, same pattern as `avg_surface_mod` etc.) then into `build_path_quality_payload` at the `routing.py` call site, along with `mode=pqs_mode` (already computed in that function as `"bike" if req.mode == "cyclist" else "walk"`). In `_graph_route_path_quality` (graph seam), do the equivalent using its own per-edge loop — check whether `effective_cycleway` needs to be baked as a new per-edge field the way `pqs_surface_mod_walk`/`bike` were in Phase 3 Task 6 (it likely does, since `_graph_route_path_quality` reads pre-baked edge dicts, not raw tags — if so, this is a smaller version of Task 6's pattern: add `pqs_cycleway: Optional[str]` to the tag-classification function in `pedestrian_graph.py`, thread it through the CSR arrays as a small-int-coded field since numpy arrays don't hold strings well — e.g. `0=None, 1=shared_lane, 2=lane, 3=track` — and decode back to a string in `get_edge_data`). This is architecturally the same shape as Phase 3 Task 6/7 — read those commits (`git show 1b20ea8` and `git show dc6fc2b`) for the exact pattern to replicate if you need to bake a new graph field.

- [ ] **Step 5: Run tests.** New tests pass. Run `tests/test_pqs_strings.py tests/test_pqs_corridor.py tests/test_pqs_graph_seam.py tests/test_pqs_seam_agreement.py tests/test_pqs_response_contract.py -v` — no regressions, and confirm walk-mode routes never show a bike-lane clause (this is the one behavior most likely to leak incorrectly if `mode` threading has a bug).

- [ ] **Step 6: Full regression, twice.** Same 18-failure baseline comparison as Task 2.

- [ ] **Step 7: Commit**

```bash
git add backend/pqs/strings.py backend/pqs/contract.py backend/pqs/corridor.py backend/routers/routing.py backend/pedestrian_graph.py tests/test_pqs_strings.py tests/test_pqs_graph_seam.py
git commit -m "Surface bike-lane protection level in the PQS detail string (bike mode)

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 5: Full regression + close-out

- [ ] **Step 1:** `.venv/bin/python -m pytest tests/ -q --ignore=tests/test_cache.py`, twice, compare against the 18-failure baseline. No new failures.
- [ ] **Step 2:** iOS workspace build green (re-run if any task after Task 3 touched Swift files).
- [ ] **Step 3:** Grep guard: `grep -rn "overpass" backend/pqs/*.py -i | grep -vi "postgis only"` returns nothing new. Separately confirm the new `fetch_pois_bounds_postgis`/`fetch_amenities_for_bounds` follow the same PostGIS-first/Overpass-cold-path-only pattern as every other spatial fetch in this codebase (CLAUDE.md §3.6/§3.7) — this is a map-layer feature, not a hot routing path, so Overpass-as-fallback is fine here (same as the existing rest-stops/bike-infra/pedestrian-infra layers already do), just confirm it's fallback-only, not primary.
- [ ] **Step 4:** Confirm this phase introduced zero PQS *scoring* changes — bike-lane detail is a detail-string addition only (mode-gated, backward-compatible defaults), and the amenities layer has no scoring linkage at all per spec §7. Unlike Phase 3, this phase should NOT require the same "scoring changed, get fresh authorization" caveat — but still report completion and hold before deploying, since deploy authorization itself (Railway push) is a separate explicit-permission action per this session's standing safety rules regardless of scoring-risk level.
- [ ] **Step 5: STOP.** Report Phase 4 (and thus the full 4-phase PQS build) complete, and wait for explicit user go-ahead before deploying anything to Railway.

---

## Self-review notes (completed during plan authoring)

- **Spec coverage:** §9 phase 4 line item covers exactly two things — "bike-lane protection detail" (Task 4) and "amenities layer" (Tasks 1-3). §7's explicit constraints (POI layer only, extends `rest_stops.py`/`infrastructure_service.py`, no scoring linkage, Pro map-layer toggle) are respected throughout: Task 1 extends the existing classification function rather than creating a parallel one, Task 2 mirrors the existing bounds-infrastructure pattern rather than inventing a new caching/query shape, Task 4 never touches `aggregate_route_pqs`/`RoutePQS`/`TIER_BASE_POINTS` — it's purely a detail-string addition, confirmed no scoring linkage anywhere in the plan.
- **Placeholder scan:** Task 2 Steps 2-3 (bounds-query SQL shape) and Task 4 Step 4 (whether graph-seam cycleway needs a new baked field) are flagged as behavior contracts rather than literal code, for the same reason earlier phases' plans flagged similar spots — the exact SQL predicate style and whether `_graph_route_path_quality`'s per-edge dict already happens to carry enough raw tag info to skip a new baked field can't be pinned down without the implementer having the real current file open. Both are scoped tightly with explicit fallback instructions (mirror an existing sibling function; if in doubt, replicate Phase 3 Task 6/7's exact pattern) so this isn't open-ended guessing.
- **Type consistency:** `RestStopKind` Literal, `_kind_from_tags`/`_display_name`/`_comfort_tags`/`_summary` signatures are used identically across Tasks 1-2. `pqs_detail`/`build_path_quality_payload`'s new `mode`/`dominant_cycleway` kwargs in Task 4 follow the exact same optional-kwarg-with-neutral-default shape established by `is_pro`/`crossing_street_name` (Phase 2) and `avg_surface_mod`/`avg_incline_mod` (Phase 3 Task 9) — no new pattern introduced.
- **Scope boundary respected:** this plan does not touch PQS scoring math, does not add a database migration, does not revive the dead Google-seam candidate-ranking block (backlog #86), and does not modify the unrelated `comfort_weights`/CPCS-profile mismatch (separately flagged backlog item). All three are explicitly out of scope per the spec and per this session's established backlog tracking.
