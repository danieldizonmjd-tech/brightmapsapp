# BrightMaps Atlanta + Pittsburgh Sprint — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deliver honest, fast, weighted-graph pedestrian routing for Atlanta + Pittsburgh, replacing fabricated data and "rank Google's routes" with real comfort routing over an in-memory OSM graph.

**Architecture:** Backend builds NetworkX pedestrian graphs at startup (ATL+PGH bbox OSM extracts), bakes static comfort weights into edges, recomputes shade hourly. Route requests run A* + Yen's k-shortest-paths returning geometry + summary scores in <1s, then a streaming details endpoint enriches landmarks/transit/full shade timeline. iOS stops bypassing the backend; both `AppState` and `BrightMapsAPI` split into focused modules.

**Tech Stack:** FastAPI · networkx · osmium / pyrosm · numpy · shapely · pysolar · NetworkX A* · WeatherKit · SwiftUI · Google Maps iOS SDK · Pittsburgh WPRDC Police Blotter CSV · Overpass · SSE.

---

## Spec Reference

See `docs/superpowers/specs/2026-05-15-brightmaps-atl-pgh-sprint-design.md` for goals, performance budget, risks.

---

## Phase 1 — Tier A: Bug Fixes & Data-Lie Deletion

### Task 1.1: Fix traffic ratio bug (Finding #8)

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/BrightMapsAPI.swift:234,253`

The code currently computes `stepTrafficRatio` then discards it, storing `trafficRatio: 1.0`. Replace with the computed value.

- [ ] **Step 1:** Read `BrightMapsAPI.swift` lines 220–270 to locate the bug.
- [ ] **Step 2:** Replace the `trafficRatio: 1.0` literal with the computed `stepTrafficRatio` value. If `stepTrafficRatio` is local to a branch, surface it to the struct init.
- [ ] **Step 3:** Build the iOS target in Xcode (or `xcodebuild` via CLI) and verify compilation.
- [ ] **Step 4:** Commit: `fix(ios): store computed traffic ratio instead of hardcoded 1.0`

### Task 1.2: Score-based route labels (Finding #2)

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/BrightMapsAPI.swift:184` (and any helper that labels routes "fastest/greenest/shadiest" by array index)

- [ ] **Step 1:** Locate the function that labels the first three routes by index.
- [ ] **Step 2:** Replace index labeling with score-based assignment:
  - "fastest" = route with min `duration`
  - "shadiest" = route with max `shadeScore`
  - "comfort" = route with max composite comfort score (`(shadeScore + safetyScore + sidewalkScore) / 3` if available, else max `shadeScore`)
  - If two routes tie, prefer the one with shorter duration.
- [ ] **Step 3:** Build and commit: `fix(ios): label routes by score, not array index`

### Task 1.3: Delete iOS shade fabrication (Finding #3)

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/AppState.swift:1561` (and surrounding fabrication function)

- [ ] **Step 1:** Read `AppState.swift` lines 1540–1600 to identify the fabrication function (sine wave + route-type bias).
- [ ] **Step 2:** Delete the function entirely. Where it was called, instead use `route.shadeSegments` from backend response directly; if that is empty, render an empty/unknown state in UI (no synthetic fill-in).
- [ ] **Step 3:** Grep for callers: `grep -n "fabricateShade\|synthesizeShadeSegments\|generateShadeVariation" ios-native/`. Replace each call site with `route.shadeSegments ?? []`.
- [ ] **Step 4:** Build, fix any compile errors by deleting now-orphaned helpers.
- [ ] **Step 5:** Commit: `fix(ios): remove fabricated shade segments; surface backend data only`

### Task 1.4: Delete iOS synthetic elevation (Finding #4)

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/AppState.swift:1601`

- [ ] **Step 1:** Read lines 1590–1660 to identify the elevation synthesis function.
- [ ] **Step 2:** Delete it. Callers use `route.elevationProfile ?? []`. If empty, UI shows "no elevation data" placeholder (no curve).
- [ ] **Step 3:** Grep for callers, update.
- [ ] **Step 4:** Build, commit: `fix(ios): remove synthetic elevation profile`

### Task 1.5: Remove iOS hardcoded place fallbacks (Finding #6, iOS half)

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/BrightMapsAPI.swift:720`

- [ ] **Step 1:** Read lines 700–760 to locate the hardcoded place dictionary.
- [ ] **Step 2:** Delete the fallback. When the network call fails, surface the error to the caller (return `[]` and let UI show "no results"). Do not synthesize results.
- [ ] **Step 3:** Build, commit: `fix(ios): remove hardcoded place fallbacks`

### Task 1.6: Remove backend places fixture mocks (Finding #6, backend half)

**Files:**
- Modify: `backend/places_service.py:63`

- [ ] **Step 1:** Read lines 50–120 to find Atlanta fixture data.
- [ ] **Step 2:** Delete fixture entries from the module. If `PLACES_MOCK_MODE=1` env var is set, return `[]` with a clear log (don't fabricate real-looking results). If unset (production), proceed with Google Places normally.
- [ ] **Step 3:** Run `pytest tests/ -k place` to ensure no test depended on fixtures. Fix any test that did.
- [ ] **Step 4:** Commit: `fix(backend): remove Atlanta fixture mocks from places service`

### Task 1.7: Fix ElevationIntelligencePanel random data (Finding #11)

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/Views/ElevationIntelligencePanel.swift:229`

- [ ] **Step 1:** Read the file around line 229 to find the random shade/sinusoidal elevation generator.
- [ ] **Step 2:** Delete the sample-data generator. The panel only renders when `route.elevationProfile` and `route.shadeSegments` exist and have data. Empty state: "Elevation data not available for this route."
- [ ] **Step 3:** Build, commit: `fix(ios): remove random sample data from ElevationIntelligencePanel`

### Task 1.8: Real polyline projection in NavigationSessionManager (Finding #7)

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/NavigationSessionManager.swift:151,391,508`

- [ ] **Step 1:** Read the full file to understand existing structure.
- [ ] **Step 2:** Add a helper `private func projectOntoPolyline(_ point: CLLocationCoordinate2D, polyline: [CLLocationCoordinate2D]) -> (segmentIndex: Int, t: Double, projected: CLLocationCoordinate2D, distanceFromStart: CLLocationDistance)` that:
  - Iterates segments of the polyline
  - For each segment, projects the point onto the segment (clamped t ∈ [0,1])
  - Returns the closest projection
- [ ] **Step 3:** Replace `currentStepDistance` calculation (line ~151) to use `projectOntoPolyline` distance-from-start subtracted from step end position.
- [ ] **Step 4:** Replace "distance to turn" (line ~391) with polyline-arc distance from projected position to next step start.
- [ ] **Step 5:** Replace step advancement (line ~508) — advance when projected position passes the step's end point along the polyline (not 20m radius).
- [ ] **Step 6:** Add unit test `tests/iOS/NavigationSessionManagerTests.swift` (Swift Testing) with a synthetic polyline + position, asserting projection correctness. If iOS test target doesn't exist or is hard to add quickly, skip the test and verify by manual sim run.
- [ ] **Step 7:** Build, sim-test the navigation flow with NavigationSimulator. Commit: `fix(ios): project nav position onto route polyline instead of using direct distance`

### Task 1.9: Phase 1 verification

- [ ] **Step 1:** Run full pytest suite: `pytest tests/ -v`
- [ ] **Step 2:** Build iOS in Xcode, run on simulator, exercise: fetch routes for Atlanta destination, start nav with simulator, observe step advancement.
- [ ] **Step 3:** Commit any final cleanup: `chore: phase 1 cleanup`

---

## Phase 2 — Tier B: Streaming Enrichment, Monolith Split, Feedback Sync

### Task 2.1: Add route_id + cache + new details endpoint

**Files:**
- Modify: `backend/routers/routing.py`
- Create: `backend/route_cache.py`

- [ ] **Step 1:** Create `backend/route_cache.py` with an in-process LRU cache: `RouteCache(max_size=200, ttl_seconds=600)`. Stores `RouteEnvelope` by `route_id` (uuid4). Methods: `put(route_id, envelope)`, `get(route_id) -> Optional[envelope]`.
- [ ] **Step 2:** Modify `backend/routers/routing.py` `/api/routes/shaded` to:
  - Generate `route_id` per returned route (uuid4)
  - Skip the >6.5km enrichment skip (Finding #14) for this fast path — instead always return basic geometry + shade + safety summary; defer landmarks/transit/segment-shade-timeline to the details endpoint
  - Store route data in `route_cache` keyed by route_id
  - Include `route_id` in each route response
- [ ] **Step 3:** Add new endpoint `GET /api/routes/{route_id}/details` (still in same router file) that:
  - Looks up route from cache
  - Returns full enrichment (landmarks via `enrich_steps_with_landmarks`, transit, segment shade timeline, full elevation profile)
  - 404 if cache miss
- [ ] **Step 4:** Add `@limiter.limit("60/minute")` to the details endpoint.
- [ ] **Step 5:** Add test `tests/test_route_streaming.py`:
```python
import pytest
from fastapi.testclient import TestClient
from backend.main import app

def test_shaded_returns_route_id(monkeypatch):
    monkeypatch.setenv("WALKMAPS_ENABLE_DEV_BYPASS", "1")
    client = TestClient(app)
    resp = client.post("/api/routes/shaded",
        json={"origin": {"lat": 33.749, "lng": -84.388}, "destination": {"lat": 33.755, "lng": -84.39}, "mode": "walking"},
        headers={"Authorization": "Bearer dev-bypass"})
    assert resp.status_code == 200
    body = resp.json()
    assert "routes" in body
    for r in body["routes"]:
        assert "route_id" in r and len(r["route_id"]) > 0

def test_details_returns_enrichment(monkeypatch):
    monkeypatch.setenv("WALKMAPS_ENABLE_DEV_BYPASS", "1")
    client = TestClient(app)
    resp = client.post("/api/routes/shaded",
        json={"origin": {"lat": 33.749, "lng": -84.388}, "destination": {"lat": 33.755, "lng": -84.39}, "mode": "walking"},
        headers={"Authorization": "Bearer dev-bypass"})
    route_id = resp.json()["routes"][0]["route_id"]
    detail = client.get(f"/api/routes/{route_id}/details",
        headers={"Authorization": "Bearer dev-bypass"})
    assert detail.status_code == 200
```
- [ ] **Step 6:** Run: `pytest tests/test_route_streaming.py -v`. Expected: PASS.
- [ ] **Step 7:** Commit: `feat(backend): split routes endpoint into fast geometry + streaming details`

### Task 2.2: Remove the 6.5km infra skip (Finding #14)

**Files:**
- Modify: `backend/routers/routing.py:463-466`

- [ ] **Step 1:** Find `infra_enabled = max_distance_m <= 6500` and remove the conditional. Infra enrichment moves entirely to the new `/details` endpoint (Task 2.1 already routes it there).
- [ ] **Step 2:** Wherever `infra_enabled` is checked, replace with `True` (always run in details endpoint) or remove the variable entirely.
- [ ] **Step 3:** Run `pytest tests/ -k route`.
- [ ] **Step 4:** Commit: `fix(backend): remove 6.5km enrichment skip; infra now in /details endpoint`

### Task 2.3: Backend feedback table + endpoints (Finding #13)

**Files:**
- Create: `backend/routers/feedback.py`
- Modify: `backend/db.py` (add table)
- Modify: `backend/api.py` (mount router)

- [ ] **Step 1:** Modify `backend/db.py` `init_db()` to create table:
```python
cur.execute("""
CREATE TABLE IF NOT EXISTS route_feedback (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    user_id TEXT NOT NULL,
    route_id TEXT,
    rating INTEGER NOT NULL CHECK(rating BETWEEN 1 AND 5),
    comfort_dimension TEXT,
    lat REAL,
    lng REAL,
    note TEXT,
    created_at TEXT DEFAULT CURRENT_TIMESTAMP
)
""")
cur.execute("CREATE INDEX IF NOT EXISTS idx_feedback_user ON route_feedback(user_id, created_at DESC)")
```
- [ ] **Step 2:** Create `backend/routers/feedback.py`:
```python
from fastapi import APIRouter, Request, Depends
from pydantic import BaseModel, Field
from typing import Optional, List
from slowapi import Limiter
from slowapi.util import get_remote_address
from backend.deps import require_user
from backend.db import get_conn

router = APIRouter(prefix="/api/feedback", tags=["feedback"])
limiter = Limiter(key_func=get_remote_address)

class FeedbackIn(BaseModel):
    route_id: Optional[str] = None
    rating: int = Field(ge=1, le=5)
    comfort_dimension: Optional[str] = None
    lat: Optional[float] = None
    lng: Optional[float] = None
    note: Optional[str] = None

class FeedbackOut(BaseModel):
    id: int
    route_id: Optional[str]
    rating: int
    comfort_dimension: Optional[str]
    lat: Optional[float]
    lng: Optional[float]
    note: Optional[str]
    created_at: str

@router.post("", response_model=FeedbackOut)
@limiter.limit("30/minute")
def create_feedback(request: Request, body: FeedbackIn, user=Depends(require_user)):
    with get_conn() as conn:
        cur = conn.execute(
            "INSERT INTO route_feedback (user_id, route_id, rating, comfort_dimension, lat, lng, note) VALUES (?, ?, ?, ?, ?, ?, ?)",
            (user["uid"], body.route_id, body.rating, body.comfort_dimension, body.lat, body.lng, body.note),
        )
        new_id = cur.lastrowid
        row = conn.execute("SELECT id, route_id, rating, comfort_dimension, lat, lng, note, created_at FROM route_feedback WHERE id=?", (new_id,)).fetchone()
    return FeedbackOut(**dict(row))

@router.get("/me", response_model=List[FeedbackOut])
@limiter.limit("60/minute")
def my_feedback(request: Request, limit: int = 200, user=Depends(require_user)):
    with get_conn() as conn:
        rows = conn.execute(
            "SELECT id, route_id, rating, comfort_dimension, lat, lng, note, created_at FROM route_feedback WHERE user_id=? ORDER BY created_at DESC LIMIT ?",
            (user["uid"], limit),
        ).fetchall()
    return [FeedbackOut(**dict(r)) for r in rows]
```
- [ ] **Step 3:** In `backend/api.py`, add `from backend.routers import feedback as feedback_router` and `app.include_router(feedback_router.router)` (or whatever the existing pattern is in api.py).
- [ ] **Step 4:** Test `tests/test_feedback.py`:
```python
import pytest
from fastapi.testclient import TestClient
from backend.main import app

def test_post_then_list_feedback(monkeypatch):
    monkeypatch.setenv("WALKMAPS_ENABLE_DEV_BYPASS", "1")
    client = TestClient(app)
    resp = client.post("/api/feedback",
        json={"rating": 5, "comfort_dimension": "shade", "note": "great route"},
        headers={"Authorization": "Bearer dev-bypass"})
    assert resp.status_code == 200, resp.text
    assert resp.json()["rating"] == 5
    listed = client.get("/api/feedback/me", headers={"Authorization": "Bearer dev-bypass"})
    assert listed.status_code == 200
    assert len(listed.json()) >= 1
```
- [ ] **Step 5:** Run: `pytest tests/test_feedback.py -v`. PASS.
- [ ] **Step 6:** Commit: `feat(backend): persist route feedback to SQLite with auth-scoped endpoints`

### Task 2.4: Split BrightMapsAPI.swift (Finding #15, part 1)

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/BrightMapsAPI.swift`
- Create: `ios-native/BrightMaps/BrightMaps v2/RoutesAPI.swift`
- Create: `ios-native/BrightMaps/BrightMaps v2/PlacesAPI.swift`
- Create: `ios-native/BrightMaps/BrightMaps v2/NavigationAPI.swift`

Files use `PBXFileSystemSynchronizedRootGroup` so new Swift files are auto-included.

- [ ] **Step 1:** Read `BrightMapsAPI.swift` fully to identify clusters: routes-related, places-related, navigation-related, auth/base.
- [ ] **Step 2:** Create `RoutesAPI.swift` with route fetching extension on `BrightMapsAPI`. Move `fetchRoutes`, `fetchBackendRoutes`, route-merging helpers.
- [ ] **Step 3:** Create `PlacesAPI.swift`. Move autocomplete, textSearch, fetchNearbyPlaces, fetchPlaceDetail.
- [ ] **Step 4:** Create `NavigationAPI.swift`. Move startNavigation, stopNavigation, websocket helpers.
- [ ] **Step 5:** Leave in `BrightMapsAPI.swift`: backendURL, auth header construction, base URLSession, error types.
- [ ] **Step 6:** Build target. Resolve any visibility / `private` issues by promoting needed members to `internal`.
- [ ] **Step 7:** Commit: `refactor(ios): split BrightMapsAPI.swift into RoutesAPI, PlacesAPI, NavigationAPI`

### Task 2.5: Split AppState.swift (Finding #15, part 2)

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/AppState.swift`
- Create: `ios-native/BrightMaps/BrightMaps v2/State/RouteState.swift`
- Create: `ios-native/BrightMaps/BrightMaps v2/State/SearchState.swift`
- Create: `ios-native/BrightMaps/BrightMaps v2/State/NavigationState.swift`
- Create: `ios-native/BrightMaps/BrightMaps v2/State/PersonalizationState.swift`
- Create: `ios-native/BrightMaps/BrightMaps v2/State/LocationState.swift`

- [ ] **Step 1:** Read AppState.swift to map state by domain.
- [ ] **Step 2:** Create the 5 sub-state classes, each a `@MainActor` `class … : ObservableObject` with its slice of `@Published var`s.
- [ ] **Step 3:** `AppState` becomes a container that owns each sub-state as `let routes = RouteState()` etc., and re-exposes commonly-accessed @Published values via computed properties OR views reach in directly via `appState.routes.someValue`. Pick the second pattern (less plumbing).
- [ ] **Step 4:** Update Views that previously used `appState.someValue` to `appState.routes.someValue` (etc.). Mass-replace per domain.
- [ ] **Step 5:** Move route-fetching methods to `RouteState`, feedback to `PersonalizationState`, location publishing to `LocationState`, etc.
- [ ] **Step 6:** Build. Fix the inevitable cascade of compile errors view-by-view.
- [ ] **Step 7:** Commit: `refactor(ios): split AppState.swift into RouteState/SearchState/NavigationState/PersonalizationState/LocationState`

### Task 2.6: PersonalizationState syncs to backend (Finding #13, iOS half)

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/State/PersonalizationState.swift`

- [ ] **Step 1:** Remove UserDefaults storage + 50-row cap.
- [ ] **Step 2:** Add `submitFeedback(...) async throws` calling `POST /api/feedback`. On success, append to local `@Published var feedbackHistory: [Feedback]`.
- [ ] **Step 3:** On app launch (and on auth change), call `loadFeedback()` from `GET /api/feedback/me` and replace `feedbackHistory`.
- [ ] **Step 4:** Build, smoke-test from sim that submitting feedback hits the backend.
- [ ] **Step 5:** Commit: `feat(ios): sync personalization feedback to backend`

### Task 2.7: Phase 2 verification

- [ ] **Step 1:** `pytest tests/ -v` — all green.
- [ ] **Step 2:** Build iOS, exercise full flow (search → routes → nav → feedback).
- [ ] **Step 3:** Commit: `chore: phase 2 cleanup`

---

## Phase 3 — Tier C: City Coverage Gating + Pittsburgh Crime

### Task 3.1: Pittsburgh crime data integration

**Files:**
- Create: `backend/crime_pittsburgh.py`
- Modify: `backend/safety.py`

WPRDC Police Blotter is a public dataset at `https://data.wprdc.org/api/3/action/datastore_search` (CKAN resource id `1797ead8-8262-41cc-9099-cbc8a161924b` — the "Police Blotter (30 day)" current dataset). No API key required.

- [ ] **Step 1:** Create `backend/crime_pittsburgh.py`:
```python
"""Pittsburgh crime via WPRDC Police Blotter (30-day rolling).

Public CKAN API. Returns incidents with INCIDENTNEIGHBORHOOD, INCIDENTTIME, INCIDENTLOCATION,
X (lng), Y (lat). Coverage: Pittsburgh city limits only.
"""
from __future__ import annotations
import logging
from typing import List, Tuple
import httpx
from cachetools import TTLCache

logger = logging.getLogger(__name__)

WPRDC_RESOURCE_ID = "1797ead8-8262-41cc-9099-cbc8a161924b"
WPRDC_URL = "https://data.wprdc.org/api/3/action/datastore_search"
_CACHE: TTLCache = TTLCache(maxsize=64, ttl=3600)

# Pittsburgh bbox: approx 40.36–40.50 lat, -80.10 – -79.85 lng
PGH_BBOX = (40.36, -80.10, 40.50, -79.85)

def in_pittsburgh(lat: float, lng: float) -> bool:
    s, w, n, e = PGH_BBOX
    return s <= lat <= n and w <= lng <= e

async def fetch_pittsburgh_incidents(
    center_lat: float, center_lng: float, radius_m: float
) -> List[Tuple[float, float]]:
    """Returns [(lat, lng), ...] of incidents within radius. Cached 1h."""
    key = (round(center_lat, 3), round(center_lng, 3), int(radius_m // 500))
    if key in _CACHE:
        return _CACHE[key]
    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            resp = await client.get(WPRDC_URL, params={"resource_id": WPRDC_RESOURCE_ID, "limit": 5000})
            resp.raise_for_status()
            records = resp.json().get("result", {}).get("records", [])
    except Exception as e:
        logger.warning("WPRDC fetch failed: %s", e)
        _CACHE[key] = []
        return []
    incidents: List[Tuple[float, float]] = []
    for r in records:
        try:
            lat = float(r.get("Y") or r.get("INCIDENTLATITUDE") or 0)
            lng = float(r.get("X") or r.get("INCIDENTLONGITUDE") or 0)
            if lat and lng:
                incidents.append((lat, lng))
        except (TypeError, ValueError):
            continue
    _CACHE[key] = incidents
    return incidents
```
- [ ] **Step 2:** Modify `backend/safety.py` to add a per-city dispatcher:
```python
from backend.crime_pittsburgh import in_pittsburgh, fetch_pittsburgh_incidents

ATL_BBOX = (33.65, -84.55, 33.89, -84.30)
def in_atlanta(lat: float, lng: float) -> bool:
    s, w, n, e = ATL_BBOX
    return s <= lat <= n and w <= lng <= e

async def fetch_crime_incidents_for(lat: float, lng: float, radius_m: float):
    if in_atlanta(lat, lng):
        return await fetch_atlanta_incidents(lat, lng, radius_m)  # existing
    if in_pittsburgh(lat, lng):
        return await fetch_pittsburgh_incidents(lat, lng, radius_m)
    return []
```
- [ ] **Step 3:** Update existing callers of the Atlanta-specific function to use `fetch_crime_incidents_for`.
- [ ] **Step 4:** Test `tests/test_crime_pittsburgh.py`:
```python
import pytest
from backend.crime_pittsburgh import in_pittsburgh

def test_pittsburgh_bbox():
    assert in_pittsburgh(40.4406, -79.9959)  # downtown
    assert not in_pittsburgh(33.749, -84.388)  # atlanta

@pytest.mark.asyncio
async def test_fetch_returns_list():
    from backend.crime_pittsburgh import fetch_pittsburgh_incidents
    incidents = await fetch_pittsburgh_incidents(40.4406, -79.9959, 1000)
    assert isinstance(incidents, list)
```
- [ ] **Step 5:** Run: `pytest tests/test_crime_pittsburgh.py -v`. (Network-skipping the live test is acceptable if offline; mark the live one `@pytest.mark.network`.)
- [ ] **Step 6:** Commit: `feat(backend): add Pittsburgh crime data via WPRDC + per-city dispatcher`

### Task 3.2: City coverage probe (Finding #5)

**Files:**
- Rewrite: `backend/city_coverage.py`
- Create: `backend/routers/coverage.py`
- Modify: `backend/main.py` (startup hook)
- Modify: `backend/approved_cities.py` (data, not logic)

- [ ] **Step 1:** Read current `backend/city_coverage.py` and `backend/approved_cities.py` to understand existing shape.
- [ ] **Step 2:** Rewrite `city_coverage.py` to expose:
```python
from enum import Enum
from dataclasses import dataclass
from typing import Dict, Tuple
import httpx
import asyncio
import logging

logger = logging.getLogger(__name__)

class CityStatus(str, Enum):
    ACTIVE = "active"
    DEGRADED = "degraded"
    UNAVAILABLE = "unavailable"

@dataclass
class CityCoverage:
    slug: str
    name: str
    bbox: Tuple[float, float, float, float]  # (s, w, n, e)
    center: Tuple[float, float]
    status: CityStatus = CityStatus.UNAVAILABLE
    has_crime_data: bool = False
    has_canopy_data: bool = False
    osm_way_count: int = 0

CANDIDATE_CITIES = [
    CityCoverage("atlanta", "Atlanta", (33.65, -84.55, 33.89, -84.30), (33.749, -84.388), has_crime_data=True),
    CityCoverage("pittsburgh", "Pittsburgh", (40.36, -80.10, 40.50, -79.85), (40.4406, -79.9959), has_crime_data=True),
]

_coverage_state: Dict[str, CityCoverage] = {c.slug: c for c in CANDIDATE_CITIES}

async def probe_city(city: CityCoverage) -> CityCoverage:
    """Probe Overpass for footway/canopy counts in a small sub-bbox. Mutates and returns city."""
    s, w, n, e = city.bbox
    cs, cw, cn, ce = max(s, city.center[0]-0.01), max(w, city.center[1]-0.01), min(n, city.center[0]+0.01), min(e, city.center[1]+0.01)
    query = f"""
    [out:json][timeout:20];
    (
      way[highway~"footway|path|residential|pedestrian"]({cs},{cw},{cn},{ce});
    );
    out count;
    """
    try:
        async with httpx.AsyncClient(timeout=25.0) as client:
            resp = await client.post("https://overpass-api.de/api/interpreter", data={"data": query})
            resp.raise_for_status()
            count = int(resp.json()["elements"][0]["tags"]["ways"])
        city.osm_way_count = count
        # canopy probe (separate, lighter)
        canopy_query = f'[out:json][timeout:15];(node[natural=tree]({cs},{cw},{cn},{ce}););out count;'
        async with httpx.AsyncClient(timeout=20.0) as client:
            resp = await client.post("https://overpass-api.de/api/interpreter", data={"data": canopy_query})
            tree_count = int(resp.json()["elements"][0]["tags"]["nodes"]) if resp.status_code == 200 else 0
        city.has_canopy_data = tree_count >= 50
        if count >= 500:
            city.status = CityStatus.ACTIVE
        elif count >= 100:
            city.status = CityStatus.DEGRADED
        else:
            city.status = CityStatus.UNAVAILABLE
    except Exception as e:
        logger.warning("Coverage probe failed for %s: %s", city.slug, e)
        city.status = CityStatus.UNAVAILABLE
    return city

async def run_startup_probe() -> None:
    """Run all candidate city probes in parallel at startup."""
    await asyncio.gather(*(probe_city(c) for c in _coverage_state.values()))
    for c in _coverage_state.values():
        logger.info("Coverage probe: %s = %s (ways=%d, canopy=%s)", c.slug, c.status.value, c.osm_way_count, c.has_canopy_data)

def get_coverage() -> Dict[str, CityCoverage]:
    return _coverage_state

def get_city_for(lat: float, lng: float) -> CityCoverage | None:
    for c in _coverage_state.values():
        s, w, n, e = c.bbox
        if s <= lat <= n and w <= lng <= e:
            return c
    return None
```
- [ ] **Step 3:** Create `backend/routers/coverage.py`:
```python
from fastapi import APIRouter, Request
from slowapi import Limiter
from slowapi.util import get_remote_address
from backend.city_coverage import get_coverage

router = APIRouter(prefix="/api/cities", tags=["coverage"])
limiter = Limiter(key_func=get_remote_address)

@router.get("/coverage")
@limiter.limit("60/minute")
def coverage(request: Request):
    cov = get_coverage()
    return {
        "cities": [
            {
                "slug": c.slug, "name": c.name, "status": c.status.value,
                "bbox": list(c.bbox), "center": list(c.center),
                "osm_way_count": c.osm_way_count,
                "has_crime_data": c.has_crime_data, "has_canopy_data": c.has_canopy_data,
            }
            for c in cov.values()
        ]
    }
```
- [ ] **Step 4:** Mount in `backend/api.py`.
- [ ] **Step 5:** In `backend/main.py`, add startup event:
```python
@app.on_event("startup")
async def _probe_cities():
    import asyncio
    from backend.city_coverage import run_startup_probe
    # Run in background so /health responds fast
    asyncio.create_task(run_startup_probe())
```
- [ ] **Step 6:** Update `approved_cities.py` callers — anywhere code checks "is this city supported" should go through `get_city_for(lat, lng)` and check `.status == ACTIVE`.
- [ ] **Step 7:** Test `tests/test_city_coverage.py`:
```python
from backend.city_coverage import get_city_for, get_coverage

def test_atlanta_in_coverage():
    cov = get_coverage()
    assert "atlanta" in cov

def test_get_city_for_atlanta():
    c = get_city_for(33.749, -84.388)
    assert c is not None and c.slug == "atlanta"

def test_unknown_city():
    c = get_city_for(0.0, 0.0)
    assert c is None
```
- [ ] **Step 8:** Run pytest, commit: `feat(backend): probe-based city coverage gating; ATL+PGH only`

### Task 3.3: iOS reads coverage from backend

**Files:**
- Modify: any iOS file that hardcodes the supported-city list (search via `grep -rn "Atlanta\|approvedCities\|supportedCities" ios-native/BrightMaps/BrightMaps\ v2/` to find them).

- [ ] **Step 1:** Add `fetchCoverage() async throws -> [CityCoverage]` to `BrightMapsAPI.swift` (base file).
- [ ] **Step 2:** Add `@Published var supportedCities: [CityCoverage] = []` in `AppState` (or new `CoverageState`).
- [ ] **Step 3:** Call on app launch; UI lists driven by this published value.
- [ ] **Step 4:** Build, commit: `feat(ios): drive supported-cities list from backend coverage`

### Task 3.4: Phase 3 verification

- [ ] **Step 1:** `pytest tests/ -v`
- [ ] **Step 2:** Start backend, hit `GET /api/cities/coverage`, expect ATL+PGH in response (status may still be `unavailable` if Overpass probe hasn't completed yet — acceptable; will be `active` after ~30s).
- [ ] **Step 3:** Commit: `chore: phase 3 cleanup`

---

## Phase 4 — Tier D: Pedestrian Graph + Comfort Router v2 (CORE)

This is the heart of the sprint. Genuine OSM-graph routing with comfort weights.

### Task 4.1: Add dependencies

**Files:**
- Modify: `requirements.txt`

- [ ] **Step 1:** Add `pyrosm` and `networkx` (if not already present), plus `scipy` (for KDTree origin/dest snap). Verify versions:
```
networkx>=3.2
pyrosm>=0.6.1
scipy>=1.11
```
- [ ] **Step 2:** Install: `source .venv/bin/activate && pip install -r requirements.txt`
- [ ] **Step 3:** Commit: `chore: add pyrosm + networkx + scipy for pedestrian graph`

### Task 4.2: OSM extract download/cache

**Files:**
- Create: `backend/osm_extracts.py`
- Create: `data/osm_extracts/.gitkeep`

- [ ] **Step 1:** Create `data/osm_extracts/` directory.
- [ ] **Step 2:** Create `backend/osm_extracts.py`:
```python
"""Download + cache OSM .pbf extracts for supported cities.

Uses BBBike extract service for small bbox-specific extracts (or Geofabrik regional
extracts as fallback). Atlanta is in Georgia, Pittsburgh in Pennsylvania.
"""
from __future__ import annotations
import os
import logging
import httpx
from pathlib import Path

logger = logging.getLogger(__name__)

EXTRACTS_DIR = Path("data/osm_extracts")
EXTRACTS_DIR.mkdir(parents=True, exist_ok=True)

# Direct .osm.pbf URLs (Geofabrik regional extracts; we filter at graph build time)
EXTRACT_URLS = {
    "atlanta": "https://download.geofabrik.de/north-america/us/georgia-latest.osm.pbf",
    "pittsburgh": "https://download.geofabrik.de/north-america/us/pennsylvania-latest.osm.pbf",
}

def extract_path(city: str) -> Path:
    return EXTRACTS_DIR / f"{city}.osm.pbf"

async def ensure_extract(city: str) -> Path:
    """Download extract if missing. Idempotent. Returns path to local file."""
    path = extract_path(city)
    if path.exists() and path.stat().st_size > 1_000_000:
        return path
    url = EXTRACT_URLS.get(city)
    if not url:
        raise ValueError(f"No extract URL for {city}")
    logger.info("Downloading OSM extract for %s from %s", city, url)
    async with httpx.AsyncClient(timeout=600.0, follow_redirects=True) as client:
        async with client.stream("GET", url) as resp:
            resp.raise_for_status()
            with open(path, "wb") as f:
                async for chunk in resp.aiter_bytes(chunk_size=1024*1024):
                    f.write(chunk)
    logger.info("Downloaded %s (%d MB)", path, path.stat().st_size // (1024*1024))
    return path
```
- [ ] **Step 3:** Add `data/osm_extracts/` to `.gitignore` (the .pbf files are huge; only `.gitkeep` tracked).
- [ ] **Step 4:** Commit: `feat(backend): OSM extract download/cache for ATL+PGH`

### Task 4.3: Pedestrian graph build — failing test first

**Files:**
- Create: `tests/test_pedestrian_graph.py`

- [ ] **Step 1:** Write failing test:
```python
import pytest
import networkx as nx

def test_graph_has_nodes_and_edges():
    from backend.pedestrian_graph import build_synthetic_graph
    g = build_synthetic_graph()
    assert isinstance(g, nx.MultiDiGraph)
    assert g.number_of_nodes() >= 4
    assert g.number_of_edges() >= 4
    for u, v, data in g.edges(data=True):
        assert "length_m" in data and data["length_m"] > 0
        assert "elevation_gain_m" in data
        assert "surface_score" in data and 0.0 <= data["surface_score"] <= 1.0
        assert "lighting_score" in data
        assert "sidewalk_score" in data
        assert "crime_density_score" in data
        assert "traffic_adjacency_score" in data
        assert "shade_by_hour" in data and len(data["shade_by_hour"]) == 24

def test_graph_loads_city_from_pbf(tmp_path):
    # Skipped if no extract available — runs in CI/dev only
    from backend.pedestrian_graph import build_city_graph
    from pathlib import Path
    pbf = Path("data/osm_extracts/atlanta.osm.pbf")
    if not pbf.exists():
        pytest.skip("Atlanta extract not downloaded")
    g = build_city_graph("atlanta")
    assert g.number_of_nodes() > 1000
    assert g.number_of_edges() > 1000
```
- [ ] **Step 2:** Run: `pytest tests/test_pedestrian_graph.py -v`. Expected FAIL (module doesn't exist).

### Task 4.4: Pedestrian graph implementation

**Files:**
- Create: `backend/pedestrian_graph.py`

- [ ] **Step 1:** Create `backend/pedestrian_graph.py`:
```python
"""In-memory pedestrian graph per city with baked comfort weights.

Loads OSM ways from a .pbf extract (filtered to walkable highway types within the
city bbox), builds a NetworkX MultiDiGraph, and bakes static comfort weights into
each edge. Shade weights are dynamic (recomputed hourly per city).
"""
from __future__ import annotations
import logging
import math
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, Optional, Tuple
import networkx as nx
import numpy as np
from scipy.spatial import cKDTree

from backend.city_coverage import get_coverage, CityCoverage

logger = logging.getLogger(__name__)

WALKABLE_HIGHWAYS = {
    "footway", "path", "pedestrian", "residential", "service",
    "living_street", "unclassified", "tertiary", "secondary", "steps", "track",
}

# Surface scores: 1.0 = excellent paved, 0.3 = unpaved/cobblestone
SURFACE_SCORES = {
    "asphalt": 1.0, "concrete": 1.0, "paved": 1.0,
    "paving_stones": 0.85, "wood": 0.7,
    "compacted": 0.6, "fine_gravel": 0.55, "gravel": 0.4,
    "cobblestone": 0.35, "sett": 0.3,
    "dirt": 0.35, "earth": 0.35, "ground": 0.4, "grass": 0.35, "mud": 0.15, "sand": 0.2,
    "unpaved": 0.4,
}
DEFAULT_SURFACE_SCORE = 0.75

@dataclass
class CityGraph:
    slug: str
    graph: nx.MultiDiGraph
    node_kdtree: cKDTree
    node_index_to_id: list  # node_id at row i of kdtree

_graphs: Dict[str, CityGraph] = {}

def _haversine_m(lat1, lng1, lat2, lng2) -> float:
    R = 6371000.0
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp = math.radians(lat2 - lat1); dl = math.radians(lng2 - lng1)
    a = math.sin(dp/2)**2 + math.cos(p1)*math.cos(p2)*math.sin(dl/2)**2
    return 2*R*math.asin(math.sqrt(a))

def _score_from_tags(tags: dict) -> dict:
    surface = (tags.get("surface") or "").lower()
    surface_score = SURFACE_SCORES.get(surface, DEFAULT_SURFACE_SCORE)
    lit = (tags.get("lit") or "").lower()
    lighting_score = 1.0 if lit in {"yes", "24/7", "automatic"} else (0.5 if lit in {"limited", "interval"} else 0.4)
    sidewalk = (tags.get("sidewalk") or "").lower()
    has_sidewalk = sidewalk in {"yes", "both", "left", "right", "separate"}
    is_footway = tags.get("highway") in {"footway", "path", "pedestrian", "steps"}
    sidewalk_score = 1.0 if (has_sidewalk or is_footway) else (0.5 if sidewalk == "no" else 0.7)
    maxspeed = tags.get("maxspeed")
    try:
        speed_kph = float(str(maxspeed).split()[0])
    except (TypeError, ValueError, IndexError):
        speed_kph = None
    if is_footway:
        traffic_adjacency_score = 1.0
    elif speed_kph is None:
        traffic_adjacency_score = 0.7
    elif speed_kph <= 30:
        traffic_adjacency_score = 0.85
    elif speed_kph <= 50:
        traffic_adjacency_score = 0.55
    else:
        traffic_adjacency_score = 0.25
    has_steps = tags.get("highway") == "steps"
    return {
        "surface_score": surface_score,
        "lighting_score": lighting_score,
        "sidewalk_score": sidewalk_score,
        "traffic_adjacency_score": traffic_adjacency_score,
        "has_steps": has_steps,
    }

def build_synthetic_graph() -> nx.MultiDiGraph:
    """Tiny synthetic graph for unit testing without real OSM data."""
    g = nx.MultiDiGraph()
    nodes = [(0, 33.749, -84.388), (1, 33.750, -84.388), (2, 33.751, -84.388), (3, 33.751, -84.387)]
    for nid, lat, lng in nodes:
        g.add_node(nid, lat=lat, lng=lng)
    edges = [(0, 1), (1, 2), (2, 3), (1, 3)]
    for u, v in edges:
        u_lat, u_lng = g.nodes[u]["lat"], g.nodes[u]["lng"]
        v_lat, v_lng = g.nodes[v]["lat"], g.nodes[v]["lng"]
        length = _haversine_m(u_lat, u_lng, v_lat, v_lng)
        attrs = {
            "length_m": length,
            "elevation_gain_m": 0.0,
            "surface_score": 1.0,
            "lighting_score": 1.0,
            "sidewalk_score": 1.0,
            "crime_density_score": 1.0,
            "traffic_adjacency_score": 1.0,
            "has_steps": False,
            "shade_by_hour": [0.5] * 24,
            "geometry": [(u_lat, u_lng), (v_lat, v_lng)],
        }
        g.add_edge(u, v, **attrs)
        # Reverse edge too (most pedestrian ways are bidirectional)
        g.add_edge(v, u, **attrs)
    return g

def build_city_graph(slug: str) -> nx.MultiDiGraph:
    """Load OSM extract for `slug`, filter to its bbox + walkable highways, build graph."""
    from pyrosm import OSM
    cov = get_coverage()
    city = cov.get(slug)
    if city is None:
        raise ValueError(f"Unknown city slug {slug}")
    pbf = Path(f"data/osm_extracts/{slug}.osm.pbf")
    if not pbf.exists():
        raise FileNotFoundError(f"OSM extract not found: {pbf}. Run osm_extracts.ensure_extract first.")
    s, w, n, e = city.bbox
    osm = OSM(str(pbf), bounding_box=[w, s, e, n])
    nodes, edges = osm.get_network(network_type="walking", nodes=True)
    if nodes is None or edges is None:
        raise RuntimeError(f"pyrosm returned empty network for {slug}")
    g = nx.MultiDiGraph()
    for _, row in nodes.iterrows():
        g.add_node(int(row["id"]), lat=float(row["lat"]), lng=float(row["lon"]))
    for _, row in edges.iterrows():
        try:
            u = int(row["u"]); v = int(row["v"])
        except (KeyError, ValueError):
            continue
        if u not in g or v not in g:
            continue
        tags = {k: row.get(k) for k in ("highway", "surface", "lit", "sidewalk", "maxspeed")}
        if tags["highway"] not in WALKABLE_HIGHWAYS:
            continue
        length = float(row.get("length") or _haversine_m(g.nodes[u]["lat"], g.nodes[u]["lng"], g.nodes[v]["lat"], g.nodes[v]["lng"]))
        geom = row.get("geometry")
        coords: list[tuple[float, float]] = []
        if geom is not None and hasattr(geom, "coords"):
            coords = [(pt[1], pt[0]) for pt in geom.coords]
        else:
            coords = [(g.nodes[u]["lat"], g.nodes[u]["lng"]), (g.nodes[v]["lat"], g.nodes[v]["lng"])]
        scores = _score_from_tags(tags)
        attrs = {
            "length_m": length,
            "elevation_gain_m": 0.0,  # filled in by Task 4.5
            "crime_density_score": 1.0,  # filled in by Task 4.6
            "shade_by_hour": [0.5] * 24,  # filled in by background job
            "geometry": coords,
            **scores,
        }
        g.add_edge(u, v, **attrs)
        # Bidirectional for pedestrian
        g.add_edge(v, u, **attrs)
    logger.info("Built %s graph: %d nodes, %d edges", slug, g.number_of_nodes(), g.number_of_edges())
    return g

def _build_kdtree(g: nx.MultiDiGraph) -> Tuple[cKDTree, list]:
    ids = list(g.nodes())
    coords = np.array([[g.nodes[n]["lat"], g.nodes[n]["lng"]] for n in ids])
    return cKDTree(coords), ids

def nearest_node(slug: str, lat: float, lng: float) -> Optional[int]:
    cg = _graphs.get(slug)
    if cg is None:
        return None
    dist, idx = cg.node_kdtree.query([lat, lng])
    return cg.node_index_to_id[int(idx)]

def get_city_graph(slug: str) -> Optional[CityGraph]:
    return _graphs.get(slug)

async def load_city_graph_async(slug: str) -> None:
    """Load (or rebuild) a city's graph into the in-memory registry."""
    from backend.osm_extracts import ensure_extract
    await ensure_extract(slug)
    g = build_city_graph(slug)
    kdtree, ids = _build_kdtree(g)
    _graphs[slug] = CityGraph(slug=slug, graph=g, node_kdtree=kdtree, node_index_to_id=ids)
```
- [ ] **Step 2:** Run: `pytest tests/test_pedestrian_graph.py::test_graph_has_nodes_and_edges -v`. Expected PASS.
- [ ] **Step 3:** Commit: `feat(backend): pedestrian graph builder (synthetic + city OSM)`

### Task 4.5: Elevation enrichment for graph edges

**Files:**
- Modify: `backend/pedestrian_graph.py`

- [ ] **Step 1:** Add function to enrich edges with elevation. Use existing `backend/elevation.py` Open-Elevation client (batch nodes 100 at a time):
```python
async def enrich_elevation(slug: str) -> None:
    from backend.elevation import fetch_elevations_batch
    cg = _graphs.get(slug)
    if cg is None: return
    nodes = list(cg.graph.nodes(data=True))
    coords = [(d["lat"], d["lng"]) for _, d in nodes]
    # Batch in chunks of 100
    elevations: dict[int, float] = {}
    for i in range(0, len(coords), 100):
        chunk_coords = coords[i:i+100]
        chunk_node_ids = [nodes[i+j][0] for j in range(len(chunk_coords))]
        try:
            elevs = await fetch_elevations_batch(chunk_coords)
            for nid, elev in zip(chunk_node_ids, elevs):
                elevations[nid] = float(elev or 0.0)
        except Exception as e:
            logger.warning("Elevation batch failed for %s chunk %d: %s", slug, i, e)
    # Stamp elevation_gain_m on each edge
    for u, v, k, data in cg.graph.edges(keys=True, data=True):
        eu, ev = elevations.get(u, 0.0), elevations.get(v, 0.0)
        data["elevation_gain_m"] = max(0.0, ev - eu)
    logger.info("Elevation enriched for %s (%d nodes)", slug, len(elevations))
```
- [ ] **Step 2:** Update `load_city_graph_async` to call `enrich_elevation(slug)` after building.
- [ ] **Step 3:** If `backend/elevation.py` doesn't already have `fetch_elevations_batch(coords)`, add a thin wrapper using Open-Elevation `POST /api/v1/lookup` with `{"locations":[{"latitude":..,"longitude":..},...]}`.
- [ ] **Step 4:** Commit: `feat(backend): elevation enrichment for pedestrian graph edges`

### Task 4.6: Crime density enrichment for graph edges

**Files:**
- Modify: `backend/pedestrian_graph.py`

- [ ] **Step 1:** Add function `enrich_crime_density(slug)`:
  - Fetch all incidents for city (Atlanta COBRA full-pull or PGH WPRDC)
  - Build a KDTree of incident locations
  - For each edge midpoint, count incidents within 200m → `density = count / max_count` → `crime_density_score = 1.0 - density` clamped to [0.2, 1.0]
- [ ] **Step 2:** Wire into `load_city_graph_async` after elevation.
- [ ] **Step 3:** Commit: `feat(backend): crime density enrichment per edge`

### Task 4.7: Background shade tile recompute

**Files:**
- Create: `backend/shade_tiles.py`
- Modify: `backend/pedestrian_graph.py`
- Modify: `backend/main.py`

- [ ] **Step 1:** Create `backend/shade_tiles.py`:
```python
"""Hourly shade recompute per city: for each (edge, hour), compute fraction in shadow.

Uses backend.shadow.compute_shadow_geometry already implemented. For each edge
midpoint at hour h, sun position determines if the midpoint is in a building/tree shadow
polygon → fraction across edge length samples.
"""
from __future__ import annotations
import asyncio
import datetime
import logging
from typing import Optional
from backend.pedestrian_graph import get_city_graph
from backend.shadow import compute_shadow_union_geometry
from backend.buildings import fetch_buildings_corridor
from backend.trees import fetch_tree_canopy_corridor
from shapely.geometry import Point, LineString

logger = logging.getLogger(__name__)

async def recompute_shade_for_city(slug: str) -> None:
    cg = get_city_graph(slug)
    if cg is None:
        logger.warning("recompute_shade: %s not loaded", slug)
        return
    g = cg.graph
    # For each hour 0-23, compute union shadow for the full city bbox and sample each edge midpoint
    # NOTE: For perf, sample only the midpoint per edge (1 sample). Length-weighted accuracy good enough for v1.
    today = datetime.date.today()
    for hour in range(6, 21):  # daylight only; non-daylight hours = 0 shade
        ts = datetime.datetime.combine(today, datetime.time(hour=hour))
        try:
            # NOTE: this is the same path as the existing per-route shadow computation; we pass full city bbox
            from backend.city_coverage import get_coverage
            city = get_coverage()[slug]
            s, w, n, e = city.bbox
            buildings = await fetch_buildings_corridor(None, bbox=(s, w, n, e), city_slug=slug)
            trees = await fetch_tree_canopy_corridor(None, bbox=(s, w, n, e), city_slug=slug)
            shadow_geom = compute_shadow_union_geometry(buildings, trees, ts, (s+n)/2, (w+e)/2)
        except Exception as ex:
            logger.warning("Shadow geom failed for %s hour %d: %s", slug, hour, ex)
            continue
        for u, v, k, data in g.edges(keys=True, data=True):
            coords = data.get("geometry") or []
            if not coords:
                continue
            mid = coords[len(coords) // 2]
            pt = Point(mid[1], mid[0])  # x=lng, y=lat
            in_shadow = shadow_geom.contains(pt)
            data["shade_by_hour"][hour] = 1.0 if in_shadow else 0.0
    logger.info("Shade recomputed for %s", slug)

async def shade_recompute_loop():
    while True:
        for slug in ("atlanta", "pittsburgh"):
            try:
                await recompute_shade_for_city(slug)
            except Exception as e:
                logger.exception("Shade recompute loop failed for %s: %s", slug, e)
        await asyncio.sleep(3600)
```
- [ ] **Step 2:** In `backend/main.py` startup hook, after coverage probe + graph load, schedule:
```python
asyncio.create_task(shade_tiles.shade_recompute_loop())
```
- [ ] **Step 3:** NOTE: `fetch_buildings_corridor` / `fetch_tree_canopy_corridor` may require adapting to accept a bbox argument. If they only accept a route polyline today, add a `bbox=...` parameter that constructs the equivalent Overpass query.
- [ ] **Step 4:** Run a manual trigger: `python -c "import asyncio; from backend.pedestrian_graph import load_city_graph_async; from backend.shade_tiles import recompute_shade_for_city; asyncio.run(load_city_graph_async('atlanta')); asyncio.run(recompute_shade_for_city('atlanta'))"` to validate end-to-end.
- [ ] **Step 5:** Commit: `feat(backend): hourly shade tile recompute for city graphs`

### Task 4.8: Comfort Router v2 — failing test

**Files:**
- Create: `tests/test_comfort_router_v2.py`

- [ ] **Step 1:** Write failing test using the synthetic graph:
```python
import pytest
import networkx as nx
from backend.pedestrian_graph import build_synthetic_graph

def test_router_returns_path_on_synthetic():
    from backend.comfort_router_v2 import find_comfort_paths
    g = build_synthetic_graph()
    # Use the actual node IDs: 0..3
    paths = find_comfort_paths(g, start_node=0, end_node=3, k=2,
                                weights={"shade": 0.3, "safety": 0.3, "elevation": 0.1, "surface": 0.1, "lighting": 0.1, "sidewalk": 0.1},
                                hour=12)
    assert len(paths) >= 1
    for p in paths:
        assert p.nodes[0] == 0
        assert p.nodes[-1] == 3
        assert p.length_m > 0
        assert 0.0 <= p.comfort_score <= 1.0
        assert len(p.geometry) >= 2

def test_router_returns_diverse_paths():
    from backend.comfort_router_v2 import find_comfort_paths
    g = build_synthetic_graph()
    paths = find_comfort_paths(g, 0, 3, k=2, weights={"shade":0.5}, hour=12)
    if len(paths) >= 2:
        node_overlap = len(set(paths[0].nodes) & set(paths[1].nodes)) / max(len(paths[0].nodes), 1)
        assert node_overlap < 1.0  # not identical
```
- [ ] **Step 2:** Run, expect FAIL.

### Task 4.9: Comfort Router v2 implementation

**Files:**
- Create: `backend/comfort_router_v2.py`

- [ ] **Step 1:** Implement:
```python
"""Comfort Router v2 — weighted A* over a pedestrian graph.

Input: graph, start node, end node, comfort weights (dict), hour-of-day.
Output: list of ComfortPath (top-K diverse, ranked by composite comfort score).
"""
from __future__ import annotations
from dataclasses import dataclass
from typing import List, Dict, Tuple, Iterable
import math
import heapq
import networkx as nx

@dataclass
class ComfortPath:
    nodes: List[int]
    geometry: List[Tuple[float, float]]  # [(lat, lng), ...]
    length_m: float
    duration_s: float
    elevation_gain_m: float
    comfort_score: float
    shade_score: float
    safety_score: float
    surface_score: float
    lighting_score: float
    sidewalk_score: float
    label: str = ""

DEFAULT_WEIGHTS = {
    "shade": 0.25, "safety": 0.20, "elevation": 0.15,
    "surface": 0.10, "lighting": 0.10, "sidewalk": 0.10, "traffic": 0.10,
}
WALKING_SPEED_M_S = 1.35

def _edge_discomfort(data: dict, weights: dict, hour: int) -> float:
    """Returns 0.0 (perfectly comfortable) to ~1.0 (very uncomfortable)."""
    shade = data["shade_by_hour"][hour] if 0 <= hour < 24 else 0.5
    elev = min(1.0, data["elevation_gain_m"] / max(1.0, data["length_m"]) * 20)  # 5% grade -> 1.0
    penalty = (
        weights.get("shade", 0) * (1.0 - shade)
        + weights.get("safety", 0) * (1.0 - data["crime_density_score"])
        + weights.get("elevation", 0) * elev
        + weights.get("surface", 0) * (1.0 - data["surface_score"])
        + weights.get("lighting", 0) * (1.0 - data["lighting_score"])
        + weights.get("sidewalk", 0) * (1.0 - data["sidewalk_score"])
        + weights.get("traffic", 0) * (1.0 - data["traffic_adjacency_score"])
    )
    if data.get("has_steps"):
        penalty += 0.5
    return penalty

def _edge_cost(data: dict, weights: dict, hour: int, penalized_edges: dict | None = None, edge_id=None) -> float:
    base = data["length_m"]
    pen = _edge_discomfort(data, weights, hour)
    cost = base * (1.0 + pen)
    if penalized_edges and edge_id in penalized_edges:
        cost *= (1.0 + penalized_edges[edge_id])
    return cost

def _haversine_m(a: Tuple[float, float], b: Tuple[float, float]) -> float:
    R = 6371000.0
    lat1, lng1 = a; lat2, lng2 = b
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp = math.radians(lat2 - lat1); dl = math.radians(lng2 - lng1)
    h = math.sin(dp/2)**2 + math.cos(p1)*math.cos(p2)*math.sin(dl/2)**2
    return 2*R*math.asin(math.sqrt(h))

def _astar(g: nx.MultiDiGraph, start: int, end: int, weights: dict, hour: int, penalized_edges: dict | None) -> List[int] | None:
    end_lat, end_lng = g.nodes[end]["lat"], g.nodes[end]["lng"]
    def h(n: int) -> float:
        return _haversine_m((g.nodes[n]["lat"], g.nodes[n]["lng"]), (end_lat, end_lng))
    open_heap: list[tuple[float, int]] = [(h(start), start)]
    gscore = {start: 0.0}
    came_from: dict[int, tuple[int, int]] = {}  # node -> (prev_node, key)
    while open_heap:
        _, cur = heapq.heappop(open_heap)
        if cur == end:
            path = [cur]
            while cur in came_from:
                cur, _ = came_from[cur]
                path.append(cur)
            return path[::-1]
        for _, nxt, k, data in g.out_edges(cur, keys=True, data=True):
            edge_id = (cur, nxt, k)
            cost = _edge_cost(data, weights, hour, penalized_edges, edge_id)
            tentative = gscore[cur] + cost
            if tentative < gscore.get(nxt, math.inf):
                gscore[nxt] = tentative
                came_from[nxt] = (cur, k)
                heapq.heappush(open_heap, (tentative + h(nxt), nxt))
    return None

def _path_to_comfortpath(g: nx.MultiDiGraph, node_path: List[int], weights: dict, hour: int) -> ComfortPath:
    length_m = 0.0
    elev_gain = 0.0
    shade_acc = surf_acc = safe_acc = light_acc = side_acc = 0.0
    geometry: list[Tuple[float, float]] = []
    for u, v in zip(node_path[:-1], node_path[1:]):
        # Pick the cheapest parallel edge
        best_k, best_cost = None, math.inf
        for k, data in g[u][v].items():
            c = _edge_cost(data, weights, hour)
            if c < best_cost:
                best_cost, best_k = c, k
        data = g[u][v][best_k]
        length_m += data["length_m"]
        elev_gain += data["elevation_gain_m"]
        shade_acc += data["shade_by_hour"][hour] * data["length_m"]
        surf_acc += data["surface_score"] * data["length_m"]
        safe_acc += data["crime_density_score"] * data["length_m"]
        light_acc += data["lighting_score"] * data["length_m"]
        side_acc += data["sidewalk_score"] * data["length_m"]
        coords = data.get("geometry") or []
        if not geometry and coords:
            geometry.append(coords[0])
        geometry.extend(coords[1:])
    if length_m == 0:
        return ComfortPath(node_path, [], 0, 0, 0, 0, 0, 0, 0, 0, 0)
    shade_score = shade_acc / length_m
    surf_score = surf_acc / length_m
    safe_score = safe_acc / length_m
    light_score = light_acc / length_m
    side_score = side_acc / length_m
    composite = (
        weights.get("shade", 0.25) * shade_score
        + weights.get("safety", 0.20) * safe_score
        + weights.get("surface", 0.10) * surf_score
        + weights.get("lighting", 0.10) * light_score
        + weights.get("sidewalk", 0.10) * side_score
    )
    total_w = sum(weights.get(k, 0) for k in ("shade","safety","surface","lighting","sidewalk")) or 1.0
    comfort_score = max(0.0, min(1.0, composite / total_w))
    return ComfortPath(
        nodes=node_path, geometry=geometry, length_m=length_m,
        duration_s=length_m / WALKING_SPEED_M_S, elevation_gain_m=elev_gain,
        comfort_score=comfort_score, shade_score=shade_score, safety_score=safe_score,
        surface_score=surf_score, lighting_score=light_score, sidewalk_score=side_score,
    )

def find_comfort_paths(
    g: nx.MultiDiGraph, start_node: int, end_node: int, k: int = 3,
    weights: dict | None = None, hour: int = 12,
) -> List[ComfortPath]:
    weights = {**DEFAULT_WEIGHTS, **(weights or {})}
    paths: List[ComfortPath] = []
    penalized: dict = {}
    for _ in range(k):
        node_path = _astar(g, start_node, end_node, weights, hour, penalized)
        if not node_path or len(node_path) < 2:
            break
        cp = _path_to_comfortpath(g, node_path, weights, hour)
        if cp.length_m == 0:
            break
        paths.append(cp)
        # Penalize used edges to encourage diversity
        for u, v in zip(node_path[:-1], node_path[1:]):
            for kk in g[u][v].keys():
                penalized[(u, v, kk)] = penalized.get((u, v, kk), 0) + 0.4
    # Label routes by score profile
    if paths:
        fastest = min(paths, key=lambda p: p.duration_s); fastest.label = "fastest"
        shadiest = max(paths, key=lambda p: p.shade_score); 
        if shadiest is not fastest: shadiest.label = "shadiest"
        for p in paths:
            if not p.label:
                p.label = "comfort"
    return paths
```
- [ ] **Step 2:** Run: `pytest tests/test_comfort_router_v2.py -v`. Expected PASS.
- [ ] **Step 3:** Commit: `feat(backend): comfort router v2 — weighted A* with k-diverse paths`

### Task 4.10: Wire new router into /api/routes/shaded for ATL+PGH

**Files:**
- Modify: `backend/routers/routing.py`

- [ ] **Step 1:** At top of `routes_shaded` handler (after parsing request body), call:
```python
from backend.city_coverage import get_city_for, CityStatus
from backend.pedestrian_graph import get_city_graph, nearest_node
from backend.comfort_router_v2 import find_comfort_paths
import datetime

origin_city = get_city_for(req.origin.lat, req.origin.lng)
dest_city = get_city_for(req.destination.lat, req.destination.lng)
use_graph_router = (
    origin_city is not None and dest_city is not None
    and origin_city.slug == dest_city.slug
    and origin_city.status == CityStatus.ACTIVE
    and get_city_graph(origin_city.slug) is not None
)
if use_graph_router:
    cg = get_city_graph(origin_city.slug)
    start = nearest_node(origin_city.slug, req.origin.lat, req.origin.lng)
    end = nearest_node(origin_city.slug, req.destination.lat, req.destination.lng)
    dep = req.departure_time or datetime.datetime.utcnow()
    hour = dep.hour
    comfort_paths = find_comfort_paths(cg.graph, start, end, k=3, weights=req.weights_dict() if hasattr(req, 'weights_dict') else None, hour=hour)
    if comfort_paths:
        return _serialize_comfort_paths(comfort_paths, route_cache)
# else fall back to existing Google/OSRM path
```
- [ ] **Step 2:** Implement `_serialize_comfort_paths(comfort_paths, route_cache)` that:
  - Generates `route_id` per path
  - Encodes geometry as Google-style polyline string (use existing `polyline.encode` if present, or `polyline` package)
  - Builds the response shape iOS expects (matching existing Google fallback response shape — same fields: `polyline`, `duration_s`, `distance_m`, `shade_score`, `safety_score`, `route_id`, `label`)
  - Caches the full envelope in `route_cache`
- [ ] **Step 3:** Add integration test `tests/test_routes_atl.py`:
```python
import pytest
from fastapi.testclient import TestClient
from backend.main import app
from backend.pedestrian_graph import load_city_graph_async
import asyncio

@pytest.fixture(scope="module")
def loaded_atl():
    asyncio.run(load_city_graph_async("atlanta"))
    yield

def test_atl_route_uses_graph_router(loaded_atl, monkeypatch):
    monkeypatch.setenv("WALKMAPS_ENABLE_DEV_BYPASS", "1")
    client = TestClient(app)
    resp = client.post("/api/routes/shaded",
        json={"origin": {"lat": 33.7510, "lng": -84.3870}, "destination": {"lat": 33.7540, "lng": -84.3880}, "mode": "walking"},
        headers={"Authorization": "Bearer dev-bypass"})
    assert resp.status_code == 200
    body = resp.json()
    assert "routes" in body and len(body["routes"]) >= 1
    for r in body["routes"]:
        assert r.get("source") == "graph_router_v2" or r.get("engine") == "comfort_v2"  # mark in response
        assert r.get("distance_m", 0) > 50
```
- [ ] **Step 4:** Tag responses with `"engine": "comfort_v2"` so the test can verify the new router was used.
- [ ] **Step 5:** Run: `pytest tests/test_routes_atl.py -v`. Expected PASS (assuming Atlanta extract downloads — may take time first run).
- [ ] **Step 6:** Commit: `feat(backend): wire comfort router v2 into /api/routes/shaded for ATL+PGH`

### Task 4.11: iOS stops bypassing backend

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/RoutesAPI.swift` (post-split file from Task 2.4)

- [ ] **Step 1:** Locate the comment/code at the old `BrightMapsAPI.swift:125` (now in `RoutesAPI.swift`) that says backend lacks reliable street geometry and bypasses it.
- [ ] **Step 2:** Remove the bypass. `fetchRoutes` now calls `POST /api/routes/shaded` exclusively for ATL+PGH (check via `coverageState.contains(coord)`) and falls back to Google Directions only for out-of-coverage destinations.
- [ ] **Step 3:** Delete the now-orphaned Google Directions parsing path for in-coverage cities. Keep it as a fallback function for out-of-coverage.
- [ ] **Step 4:** Build, sim test: route from Midtown Atlanta to Piedmont Park; verify the response comes from backend graph router (check console logs for `engine: comfort_v2`).
- [ ] **Step 5:** Commit: `feat(ios): backend is now source of truth for ATL+PGH routes (no more bypass)`

### Task 4.12: Perf budget test

**Files:**
- Create: `tests/test_perf_budget.py`

- [ ] **Step 1:**
```python
import time, asyncio, pytest
from fastapi.testclient import TestClient
from backend.main import app
from backend.pedestrian_graph import load_city_graph_async

@pytest.fixture(scope="module")
def loaded_atl():
    asyncio.run(load_city_graph_async("atlanta"))

def test_routes_shaded_under_3s(loaded_atl, monkeypatch):
    monkeypatch.setenv("WALKMAPS_ENABLE_DEV_BYPASS", "1")
    client = TestClient(app)
    timings = []
    for _ in range(5):
        t = time.perf_counter()
        resp = client.post("/api/routes/shaded",
            json={"origin": {"lat": 33.7510, "lng": -84.3870}, "destination": {"lat": 33.7540, "lng": -84.3880}, "mode": "walking"},
            headers={"Authorization": "Bearer dev-bypass"})
        timings.append(time.perf_counter() - t)
        assert resp.status_code == 200
    p95 = sorted(timings)[int(0.95*len(timings))-1] if len(timings)>=2 else timings[0]
    assert p95 < 3.0, f"p95 {p95:.2f}s exceeds 3s budget; timings={timings}"
```
- [ ] **Step 2:** Run: `pytest tests/test_perf_budget.py -v`. PASS.
- [ ] **Step 3:** Commit: `test(backend): perf budget assertion on /api/routes/shaded`

### Task 4.13: Startup graph load orchestration

**Files:**
- Modify: `backend/main.py`

- [ ] **Step 1:** Replace the simple coverage probe startup with a sequenced background:
```python
@app.on_event("startup")
async def _on_startup():
    import asyncio
    from backend.city_coverage import run_startup_probe
    from backend.pedestrian_graph import load_city_graph_async
    from backend.shade_tiles import shade_recompute_loop
    async def _bootstrap():
        await run_startup_probe()
        for slug in ("atlanta", "pittsburgh"):
            try:
                await load_city_graph_async(slug)
            except Exception as e:
                import logging; logging.getLogger(__name__).exception("Graph load failed for %s: %s", slug, e)
    asyncio.create_task(_bootstrap())
    asyncio.create_task(shade_recompute_loop())
```
- [ ] **Step 2:** Commit: `feat(backend): sequenced startup — probe → graph load → shade loop`

### Task 4.14: Phase 4 verification

- [ ] **Step 1:** `pytest tests/ -v` — full suite green
- [ ] **Step 2:** Start backend with `uvicorn backend.main:app --reload`; wait ~60s for Atlanta graph load; hit `POST /api/routes/shaded` with ATL origin/dest; verify response has `engine: comfort_v2`.
- [ ] **Step 3:** Sim-test from iOS: Atlanta route, observe backend logs show graph router used.
- [ ] **Step 4:** Commit: `chore: phase 4 cleanup — comfort router v2 wired end-to-end`

---

## Phase 5 — Tier E: WeatherKit + Real Segment Intelligence

### Task 5.1: Real segment intelligence backend (Finding #12)

**Files:**
- Modify: `backend/routers/comfort.py:829`

- [ ] **Step 1:** Find the mock implementation. Replace with real:
  - Accept `route_id` + `segment_index` + `lat`, `lng`
  - Look up cached route from `route_cache`
  - Find the edge/segment at `segment_index` (or nearest to lat/lng on the polyline)
  - Return real per-segment scores: shade (from `shade_by_hour[hour]`), safety (`crime_density_score`), surface, lighting, sidewalk, traffic adjacency, elevation grade, has_steps
  - Include "why this score" rationale strings derived from the highest-penalty contributors
- [ ] **Step 2:** Add integration test verifying real values come through.
- [ ] **Step 3:** Commit: `feat(backend): real per-segment intelligence via graph edge lookup`

### Task 5.2: WeatherKit on iOS (Finding #10)

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/Views/WeatherConditionsLayer.swift:73`

- [ ] **Step 1:** Add `import WeatherKit` at top of file. Confirm deployment target ≥ iOS 16.
- [ ] **Step 2:** Replace `MockWeatherService` calls with `WeatherService.shared.weather(for:)`:
```swift
import WeatherKit
import CoreLocation

@available(iOS 16.0, *)
final class RealWeatherService: WeatherProvider {
    static let shared = RealWeatherService()
    private let service = WeatherService.shared
    func currentConditions(at location: CLLocation) async throws -> WeatherSnapshot {
        let weather = try await service.weather(for: location)
        return WeatherSnapshot(
            tempC: weather.currentWeather.temperature.converted(to: .celsius).value,
            uvIndex: Double(weather.currentWeather.uvIndex.value),
            cloudCover: weather.currentWeather.cloudCover,
            conditionLabel: weather.currentWeather.condition.description,
        )
    }
}
```
- [ ] **Step 3:** Wrap usage in `if #available(iOS 16.0, *)` and fall back to `MockWeatherService` (or existing OpenWeather path) when WeatherKit fails (e.g. missing entitlement throws).
- [ ] **Step 4:** **NOTE FOR USER:** WeatherKit requires enabling the WeatherKit capability in the Apple Developer portal for the app's bundle ID and adding the entitlement in Xcode. The code will compile and fall back to mock if entitlement isn't provisioned.
- [ ] **Step 5:** Build, sim-test (will fail WeatherKit call without entitlement, expected fallback). Commit: `feat(ios): wire WeatherKit with mock fallback when entitlement absent`

### Task 5.3: /api/health/perf endpoint

**Files:**
- Create: `backend/perf_metrics.py`
- Modify: `backend/routers/routing.py` (instrument)
- Modify: `backend/api.py` (mount perf router)

- [ ] **Step 1:** Create `backend/perf_metrics.py`:
```python
from collections import deque
from threading import Lock
from typing import Dict, Deque

_metrics: Dict[str, Deque[float]] = {}
_lock = Lock()

def record(phase: str, duration_s: float):
    with _lock:
        dq = _metrics.setdefault(phase, deque(maxlen=500))
        dq.append(duration_s)

def snapshot() -> Dict[str, Dict[str, float]]:
    out = {}
    with _lock:
        for phase, dq in _metrics.items():
            if not dq: continue
            arr = sorted(dq)
            n = len(arr)
            out[phase] = {
                "n": n,
                "p50": arr[n//2],
                "p95": arr[int(n*0.95)] if n>1 else arr[0],
                "p99": arr[int(n*0.99)] if n>=100 else arr[-1],
            }
    return out
```
- [ ] **Step 2:** Wrap key phases in `routers/routing.py`:
```python
import time
from backend.perf_metrics import record
t0 = time.perf_counter()
# ... graph router work ...
record("routes_shaded_graph", time.perf_counter() - t0)
```
- [ ] **Step 3:** Add endpoint:
```python
from fastapi import APIRouter
from backend.perf_metrics import snapshot
perf_router = APIRouter(prefix="/api/health", tags=["health"])
@perf_router.get("/perf")
def perf(): return snapshot()
```
- [ ] **Step 4:** Mount in api.py. Commit: `feat(backend): /api/health/perf endpoint with rolling p50/p95/p99`

### Task 5.4: Final sweep & sprint commit

- [ ] **Step 1:** `pytest tests/ -v` — all green.
- [ ] **Step 2:** Manual sim flow: launch app → search for an Atlanta destination → route → tap a segment → start navigation → submit feedback. All flows should work without fabricated data.
- [ ] **Step 3:** Update README and CLAUDE.md sections that referenced the old "rank Google's routes" behavior, the 6.5km skip, the Atlanta-only crime, etc. Document the new architecture.
- [ ] **Step 4:** Final commit: `chore: BrightMaps ATL+PGH sprint complete — honest routing, weighted graph, streaming enrichment`

---

## Self-Review Checklist

- **Spec coverage:** all 15 findings mapped to tasks (1.x, 2.x, 3.x, 4.x, 5.x). Verified above.
- **Placeholder scan:** no TBDs or "implement appropriately" — code blocks provided where code is needed.
- **Type consistency:** `ComfortPath` defined in Task 4.9 and used consistently in 4.10 and 5.1.
- **Method names:** `find_comfort_paths`, `load_city_graph_async`, `nearest_node`, `get_city_for`, `fetch_pittsburgh_incidents` — all consistently spelled across tasks.
- **Test deps:** `pytest-asyncio` and `httpx` already in requirements; verify before Phase 3.
- **Filesystem:** `data/osm_extracts/.gitkeep` directory created in Task 4.2 before graph build in 4.4.
- **Performance:** explicit p95 test in Task 4.12; instrumentation in Task 5.3.

## Known Acknowledged Trade-Offs

- Places search remains Google-backed; replacement with Nominatim+Overpass is a separate sprint (called out in spec).
- WeatherKit fallback path: app degrades gracefully if entitlement absent.
- Initial Atlanta+Pittsburgh OSM extract download is ~1-2 GB total per fresh deploy; cached on disk between deploys.
- Cold backend boot includes ~60s graph load; `/health` responds immediately but `/api/routes/shaded` falls back to Google during that window.
