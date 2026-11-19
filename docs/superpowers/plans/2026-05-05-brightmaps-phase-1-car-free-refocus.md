# BrightMaps Phase 1: Car-Free Refocus + Tier 1 Solidification

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Pivot BrightMaps from a multi-modal nav app into a pedestrian-first intelligence platform. Strip every code path that supports private-car routing, restrict travel modes to walking/cycling/transit/scooter, refresh product copy and identity, and close the three meaningful gaps in the spec's Tier 1 feature set: Surface Quality scoring, Street Lighting scoring, and Adjacent Traffic Speed scoring.

**Architecture:** Existing FastAPI + SwiftUI/iOS architecture stays intact — no infra migration in this phase. Driving-mode is removed across the stack (backend routers, scorers, iOS state, Views, web frontend, tests). Three new pedestrian-only scorers are added under `backend/` following the existing scorer pattern (0.0–1.0, 1.0 = best, async fetch via Overpass corridor query, TTLCache, unit-tested). `comfort_router` is updated to consume the new scorers and drop car-specific blending. The `comfort.py` router's lingering imports from `car_scorers` are migrated to `noise_scorer` (pedestrian-tuned) or removed.

**Tech Stack:** Python 3.11 / FastAPI / pytest / pysolar / shapely / Overpass / cachetools — Swift / SwiftUI / Google Maps iOS SDK — vanilla TypeScript / esbuild.

**Out of scope (deferred to follow-on plans):**
- Tier 2 features (weather-adaptive, rest stops, pedestrian traffic, air quality routing, accessibility) → Plan 3
- Tier 3 features (microclimate, personal route learning, multi-modal pedestrian, time-of-day optimization, walk scoring) → Plan 4
- Pedestrian profile + personalization (mobility/pace/heat tolerance) → Plan 2
- Self-hosted infra migration (PostGIS + GraphHopper + OSM ingestion) → Plan 5
- 92-city expansion → Plan 6

---

## File Structure

### Files to DELETE

| Path | Reason |
|---|---|
| `backend/routers/car_routing.py` | Car routing endpoints |
| `backend/car_scorers.py` | Car comfort/stress scorers |
| `tests/test_car_scorers.py` | Tests for the deleted module |

### Files to CREATE

| Path | Responsibility |
|---|---|
| `backend/surface_scorer.py` | Score route by OSM `surface=*` tags. Scores paved/cobblestone/gravel/dirt + construction zones. |
| `backend/lighting_scorer.py` | Score route by OSM `lit=*` and `highway=street_lamp`. Time-of-day weighted (only dimensions evening/night). |
| `backend/traffic_speed_scorer.py` | Score route by adjacent road `maxspeed`. Penalizes pedestrian-adjacent high-speed arterials. |
| `tests/test_surface_scorer.py` | Unit tests for surface_scorer. |
| `tests/test_lighting_scorer.py` | Unit tests for lighting_scorer. |
| `tests/test_traffic_speed_scorer.py` | Unit tests for traffic_speed_scorer. |

### Files to MODIFY

| Path | Change |
|---|---|
| `backend/api.py` | Remove `car_routing_router` import and registration. |
| `backend/comfort_router.py` | Remove car branches in `mode_map`; remove drive/car blending. |
| `backend/routers/comfort.py` | Replace `from backend.car_scorers import NoiseScorer` with `from backend.noise_scorer import NoiseScorer`. Verify `build_segments_from_steps` is still needed; if so, move it to `noise_scorer.py` or remove. |
| `backend/routers/routing.py` | Remove the `if req.mode == "car":` branch. |
| `backend/deps.py` | Remove `mode == "car"` validation from `ShadedRouteRequest`. Restrict mode choices to `walk`/`bike`/`transit`. |
| `backend/turn_instructions.py` | Drop any car-specific phrasing. |
| `backend/main.py` | Update FastAPI app `title` and `description` to "BrightMaps — Pedestrian Intelligence Platform". |
| `ios-native/BrightMaps/BrightMaps v2/AppState.swift` | Remove `.driving` from `TravelMode` enum and every switch over it. Remove `carRoutingMode` and all logic gated on it. |
| `ios-native/BrightMaps/BrightMaps v2/Models/Route.swift` | Drop `.driving` from `googleMode` mapping. |
| `ios-native/BrightMaps/BrightMaps v2/NavigationSimulator.swift` | Remove `.driving` cases (3 occurrences). |
| `ios-native/BrightMaps/BrightMaps v2/BrightMapsMapView.swift` | Remove `.driving` cases (4 occurrences). |
| `ios-native/BrightMaps/BrightMaps v2/BrightMapsAPI.swift` | Remove driving-specific code paths. |
| `ios-native/BrightMaps/BrightMaps v2/Views/RoutePreviewView.swift` | Remove the drive mode pill from the mode picker. |
| `ios-native/BrightMaps/BrightMaps v2/Views/HomeView.swift` | Remove drive mode UI if present. |
| `frontend/js/flow/controls.js` | Remove drive toggle if present. |
| `README.md` | Update product description to "pedestrian intelligence platform". |
| `CLAUDE.md` | Update Project Overview and remove car-specific notes. |

---

## Phase A — Remove Car Routing (Backend)

### Task A1: Snapshot baseline test status

**Files:** none

- [ ] **Step 1: Capture baseline test output**

Run from repo root:

```bash
cd "/Users/ilyessmoudden/Downloads/Insite WalkMaps 1/Insite Maps"
source .venv/bin/activate 2>/dev/null || python3 -m venv .venv && source .venv/bin/activate && pip install -r requirements.txt
pytest tests/ -v --tb=short 2>&1 | tee /tmp/baseline_tests.log
```

Expected: a record of pass/fail counts so regressions are detectable later.

- [ ] **Step 2: Note baseline counts**

Read the bottom of `/tmp/baseline_tests.log`. Record passed/failed/error counts. Treat any later regression below this baseline as a failure.

---

### Task A2: Audit car_scorers callers

**Files:**
- Read: `backend/car_scorers.py`
- Read: `backend/routers/comfort.py:343`, `backend/routers/comfort.py:908`

- [ ] **Step 1: Find every caller of car_scorers**

```bash
grep -rn "from backend.car_scorers\|from backend import car_scorers\|car_scorers\." \
  backend/ tests/ 2>/dev/null
```

Document the symbols still in use. Expected callers: `backend/routers/comfort.py` (imports `NoiseScorer`, `build_segments_from_steps`), `backend/routers/car_routing.py` (will be deleted with the router).

- [ ] **Step 2: Open `backend/routers/comfort.py` near both car_scorers imports and read 30 lines of context**

Decide for each call site whether the call is car-specific:
  - If car-specific (predicting what a driver experiences), delete that block in Task A3.
  - If pedestrian-applicable, switch to `from backend.noise_scorer import NoiseScorer` (the existing pedestrian-tuned scorer). If the call site uses methods/fields not present on the pedestrian `NoiseScorer`, port the missing logic into `noise_scorer.py` rather than keeping `car_scorers.py`.

- [ ] **Step 3: Decide on `build_segments_from_steps`**

This helper turns Google Directions step polylines into uniform segments. It is not car-specific. **Move it from `car_scorers.py` into `backend/noise_scorer.py`** (or, if it's only used in one place, inline it where used). Defer the actual move to Task A4.

---

### Task A3: Remove car-specific blocks in `comfort.py` and `comfort_router.py`

**Files:**
- Modify: `backend/routers/comfort.py:343` (and surrounding block) and `backend/routers/comfort.py:908`
- Modify: `backend/comfort_router.py:758`

- [ ] **Step 1: Read the target lines**

Open `backend/routers/comfort.py` and read 50 lines around line 343 and 50 lines around line 908. Same for `backend/comfort_router.py:758`.

- [ ] **Step 2: Remove every code branch gated on `mode == "drive"`/`"car"`**

In `backend/comfort_router.py`, find:

```python
mode_map = {"walk": "pedestrian", "cycle": "cyclist", "drive": "car"}
```

Replace with:

```python
mode_map = {"walk": "pedestrian", "cycle": "cyclist"}
```

In `backend/routers/comfort.py`, delete every block that handles car/drive mode. Where the existing import `from backend.car_scorers import NoiseScorer` is replaced (Task A4), also drop the surrounding code that uses NoiseScorer specifically for cars (e.g., adjacent-noise scoring of a driver's interior environment). Keep only the pedestrian path.

- [ ] **Step 3: Run comfort tests**

```bash
pytest tests/test_comfort_api.py tests/test_comfort_router.py -v
```

Expected: all tests still pass (tests covering car mode were also removed in Task A6, so a transient drop in test count is acceptable here — confirm only the car-specific tests fail and nothing pedestrian regresses).

- [ ] **Step 4: Commit**

```bash
git add backend/comfort_router.py backend/routers/comfort.py
git commit -m "refactor(comfort): drop car/drive branches, pedestrian-only modes

Removes mode_map drive entry and car-specific blocks ahead of car_scorers
deletion. Mode set is now {walk, cycle}.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

### Task A4: Migrate shared symbols out of `car_scorers.py`

**Files:**
- Modify: `backend/noise_scorer.py` (append `build_segments_from_steps`)
- Modify: `backend/routers/comfort.py` (update import)

- [ ] **Step 1: Copy `build_segments_from_steps` from `car_scorers.py:596` into `backend/noise_scorer.py`**

Open `backend/car_scorers.py` and read the body of `build_segments_from_steps` (the function signature is on line 596). Append the **entire function definition** to `backend/noise_scorer.py`. Add an explicit `__all__` entry if `noise_scorer.py` already declares one, or just leave the function module-level. Do not modify the function body.

- [ ] **Step 2: Update the import in `backend/routers/comfort.py`**

Replace both occurrences of `from backend.car_scorers import NoiseScorer, build_segments_from_steps` (and any partial variants) with:

```python
from backend.noise_scorer import NoiseScorer, build_segments_from_steps
```

- [ ] **Step 3: Verify `noise_scorer.NoiseScorer` provides every method/attribute used by comfort.py**

```bash
grep -n "NoiseScorer\." backend/routers/comfort.py
```

For each method or attribute referenced, confirm it exists in `backend/noise_scorer.py`. If any are missing, port the minimal subset from `car_scorers.py:NoiseScorer` into `noise_scorer.py:NoiseScorer`. Do not port car-specific behavior (e.g., interior-cabin acoustic models).

- [ ] **Step 4: Run noise + comfort tests**

```bash
pytest tests/test_noise_scorer.py tests/test_comfort_api.py tests/test_comfort_router.py -v
```

Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add backend/noise_scorer.py backend/routers/comfort.py
git commit -m "refactor: move build_segments_from_steps to noise_scorer

Migrates shared helper out of car_scorers ahead of its deletion. comfort
router now imports NoiseScorer + build_segments_from_steps from
noise_scorer (pedestrian-tuned).

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

### Task A5: Delete `backend/routers/car_routing.py` and unregister it

**Files:**
- Delete: `backend/routers/car_routing.py`
- Modify: `backend/api.py:11`, `backend/api.py:27`

- [ ] **Step 1: Open `backend/api.py` and remove the import + registration**

Delete line 11 (`from backend.routers.car_routing import router as car_routing_router`) and line 27 (`router.include_router(car_routing_router)`).

- [ ] **Step 2: Delete the file**

```bash
git rm backend/routers/car_routing.py
```

- [ ] **Step 3: Search for any lingering references to `car_routing_router` or `/api/car`**

```bash
grep -rn "car_routing_router\|/api/car\b" backend/ tests/ frontend/ ios-native/ 2>/dev/null
```

Expected: no matches. If iOS or web has `/api/car` callers, remove them in their respective phases.

- [ ] **Step 4: Run app boot smoke**

```bash
python -c "from backend.main import app; print('routes:', len(app.routes))"
```

Expected: prints a route count without import errors.

- [ ] **Step 5: Commit**

```bash
git add backend/api.py
git commit -m "feat(api): remove car routing endpoints

Drops backend.routers.car_routing module and unregisters its router.
Pedestrian-first routing only.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

### Task A6: Delete `backend/car_scorers.py` and its tests

**Files:**
- Delete: `backend/car_scorers.py`
- Delete: `tests/test_car_scorers.py`

- [ ] **Step 1: Final pre-delete sweep**

```bash
grep -rn "from backend.car_scorers\|from backend import car_scorers\|backend\.car_scorers" \
  backend/ tests/ 2>/dev/null
```

Expected: no matches (Task A4 cleared them).

- [ ] **Step 2: Delete the files**

```bash
git rm backend/car_scorers.py tests/test_car_scorers.py
```

- [ ] **Step 3: Run full test suite**

```bash
pytest tests/ -v --tb=short 2>&1 | tail -30
```

Expected: same green tests as the baseline (excluding any car-specific tests that were intentionally removed). No new failures.

- [ ] **Step 4: Commit**

```bash
git add -u
git commit -m "feat: remove car_scorers module

Deletes the car-specific stress/scenery/noise scoring engine. Pedestrian
routing uses noise_scorer.py (already in tree). Tests for car_scorers are
deleted with the module.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

### Task A7: Restrict mode choices in `routers/routing.py` and `deps.py`

**Files:**
- Modify: `backend/routers/routing.py:361`
- Modify: `backend/deps.py` (locate `ShadedRouteRequest` model)

- [ ] **Step 1: Remove `if req.mode == "car":` branch**

Open `backend/routers/routing.py` at line 361. Read 30 lines of surrounding context. Delete the entire `if req.mode == "car":` block (and any `elif` branch that distinguished cars from pedestrians). Keep walk/bike/transit handling.

- [ ] **Step 2: Update `ShadedRouteRequest` to forbid car mode**

Open `backend/deps.py`. Find the `ShadedRouteRequest` Pydantic model. The `mode` field should validate to one of `{"walk", "bike", "transit"}` only. Use a Literal type:

```python
from typing import Literal

class ShadedRouteRequest(BaseModel):
    mode: Literal["walk", "bike", "transit"] = "walk"
    # ...rest of fields unchanged
```

If `Literal` is already imported, just update the field. If a `Field(..., regex=...)` was used, replace with `Literal`.

- [ ] **Step 3: Find any other request models that accept "car" / "drive"**

```bash
grep -n '"car"\|"drive"\|car_mode\|carRoutingMode' backend/deps.py
```

Update each to drop the car/drive variant.

- [ ] **Step 4: Run tests**

```bash
pytest tests/ -v --tb=short 2>&1 | tail -20
```

Expected: still green.

- [ ] **Step 5: Commit**

```bash
git add backend/routers/routing.py backend/deps.py
git commit -m "feat(routing): restrict modes to walk/bike/transit

ShadedRouteRequest.mode is now Literal['walk','bike','transit']. Drops the
car branch from the shaded-routes pipeline. Requests with mode='car' are
now rejected at validation time.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

## Phase B — Remove Driving Mode (iOS)

### Task B1: Remove `.driving` from the `TravelMode` enum

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/AppState.swift` (lines 39, 48, 57, 66, 75, 84 and every switch over `TravelMode`)

- [ ] **Step 1: Read AppState.swift's TravelMode declaration and the six switch statements**

```bash
grep -n "case driving\|case \.driving\|TravelMode" "ios-native/BrightMaps/BrightMaps v2/AppState.swift"
```

- [ ] **Step 2: Remove the enum case and every related branch**

In `AppState.swift`:
- Remove line `case driving = "driving"` from the `TravelMode` enum.
- In each `switch travelMode` over the enum, remove the `case .driving:` arm. Because `TravelMode` is `String`-backed and exhaustive, removing the arm will compile only after every switch is updated — confirm with the build in Step 4.
- Delete `googleMode` case for `.driving` if any.

- [ ] **Step 3: Remove `carRoutingMode` and all gates on `travelMode == .driving`**

Search for these symbols and delete:
```bash
grep -n "carRoutingMode\|travelMode == .driving\|travelMode != .driving\|allowAutoDriveDefault\|TravelMode.driving" "ios-native/BrightMaps/BrightMaps v2/AppState.swift"
```

For each match, delete the property/branch/closure body. Where a conditional is *only* there to switch behavior between driving and non-driving, delete the entire `if`. Where a conditional includes additional logic for non-driving paths, keep the non-driving branch and remove the driving condition.

- [ ] **Step 4: Build via xcodebuild**

```bash
cd "/Users/ilyessmoudden/Downloads/Insite WalkMaps 1/Insite Maps/ios-native/BrightMaps"
xcodebuild -workspace "BrightMaps v2.xcworkspace" -scheme "BrightMaps v2" \
  -destination "generic/platform=iOS Simulator" -configuration Debug \
  build 2>&1 | tail -50
```

Expected: build fails with errors at every other site that switches over `.driving`. Continue to next task to fix them.

---

### Task B2: Remove `.driving` from `Models/Route.swift`

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/Models/Route.swift:59`

- [ ] **Step 1: Read 30 lines around line 59**

Open `ios-native/BrightMaps/BrightMaps v2/Models/Route.swift` at line 59. Identify the switch (likely on `googleMode`).

- [ ] **Step 2: Remove the `.driving` case**

Delete the `case .driving:` arm from the switch. If the property is `String`-typed and the default branch is exhaustive, removing the case is enough.

- [ ] **Step 3: Re-build**

```bash
xcodebuild -workspace "BrightMaps v2.xcworkspace" -scheme "BrightMaps v2" \
  -destination "generic/platform=iOS Simulator" -configuration Debug \
  build 2>&1 | grep "error:" | head -20
```

Expect remaining errors only in NavigationSimulator and BrightMapsMapView.

---

### Task B3: Remove `.driving` from `NavigationSimulator.swift`

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/NavigationSimulator.swift:67-68, 144-156, 174`

- [ ] **Step 1: Read the file and find every `.driving` reference**

```bash
grep -n "\.driving\|travelMode == \.driving" "ios-native/BrightMaps/BrightMaps v2/NavigationSimulator.swift"
```

- [ ] **Step 2: Replace driving-specific constants with pedestrian defaults**

Lines 67–68 use ternaries:
```swift
let announceDistance: CLLocationDistance = (travelMode == .driving) ? 400 : 100
let nearApproachDistance: CLLocationDistance = (travelMode == .driving) ? 80 : 20
```
Since `.driving` no longer exists, simplify to:
```swift
let announceDistance: CLLocationDistance = 100
let nearApproachDistance: CLLocationDistance = 20
```

- [ ] **Step 3: Delete every `case .driving:` branch (lines 144, 155, 174)**

For each switch arm, remove the `case .driving:` clause and its body. If the switch becomes non-exhaustive after removal, the compiler will catch it — re-run xcodebuild.

- [ ] **Step 4: Re-build**

```bash
xcodebuild -workspace "BrightMaps v2.xcworkspace" -scheme "BrightMaps v2" \
  -destination "generic/platform=iOS Simulator" -configuration Debug \
  build 2>&1 | grep "error:" | head -10
```

Expect remaining errors only in `BrightMapsMapView.swift`.

---

### Task B4: Remove `.driving` from `BrightMapsMapView.swift`

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/BrightMapsMapView.swift:427, 785, 906, 980`

- [ ] **Step 1: Find every reference**

```bash
grep -n "\.driving\|travelMode == \.driving" "ios-native/BrightMaps/BrightMaps v2/BrightMapsMapView.swift"
```

- [ ] **Step 2: Delete each `case .driving:` arm**

For lines 427, 906, 980 — these are inside switches. Delete the `case .driving:` clauses.

- [ ] **Step 3: Replace the conditional stroke color at line 785**

Read 6 lines around 785. The pattern is:
```swift
pastLine.strokeColor = parent.travelMode == .driving
    ? UIColor.systemBlue.withAlphaComponent(0.6)
    : UIColor.systemGreen.withAlphaComponent(0.6)
```
Replace with the pedestrian branch only:
```swift
pastLine.strokeColor = UIColor.systemGreen.withAlphaComponent(0.6)
```

- [ ] **Step 4: Re-build to clean**

```bash
xcodebuild -workspace "BrightMaps v2.xcworkspace" -scheme "BrightMaps v2" \
  -destination "generic/platform=iOS Simulator" -configuration Debug \
  build 2>&1 | tail -20
```

Expected: ** BUILD SUCCEEDED ** with zero errors.

- [ ] **Step 5: Commit Phase B**

```bash
git add "ios-native/BrightMaps/BrightMaps v2/AppState.swift" \
        "ios-native/BrightMaps/BrightMaps v2/Models/Route.swift" \
        "ios-native/BrightMaps/BrightMaps v2/NavigationSimulator.swift" \
        "ios-native/BrightMaps/BrightMaps v2/BrightMapsMapView.swift"
git commit -m "feat(ios): remove driving travel mode

Drops TravelMode.driving and every code path gated on it (NavigationSimulator
distances, MapView stroke colors, AppState carRoutingMode). Travel modes are
now {walking, bicycling, transit}.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

### Task B5: Remove drive-mode UI controls from Views

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/Views/RoutePreviewView.swift`
- Modify: `ios-native/BrightMaps/BrightMaps v2/Views/HomeView.swift` (if it exposes mode pills)
- Modify: `ios-native/BrightMaps/BrightMaps v2/Views/ProfilePanelView.swift` (if it exposes car prefs)

- [ ] **Step 1: Find drive UI controls**

```bash
grep -n "driving\|\"Drive\"\|\.driving\|car.fill\|carRouting" \
  "ios-native/BrightMaps/BrightMaps v2/Views/"*.swift
```

- [ ] **Step 2: For each match, remove the UI element**

Typical patterns to remove:
- `.driving` entries in `ForEach(TravelMode.allCases)` mode pickers (no-op now that the enum case is gone — verify the picker compiles).
- "Drive" / "Car" labeled buttons.
- `Image(systemName: "car.fill")` icon usages tied to driving.
- Any `carRoutingMode` Picker or section.

- [ ] **Step 3: Re-build**

```bash
cd "/Users/ilyessmoudden/Downloads/Insite WalkMaps 1/Insite Maps/ios-native/BrightMaps"
xcodebuild -workspace "BrightMaps v2.xcworkspace" -scheme "BrightMaps v2" \
  -destination "generic/platform=iOS Simulator" -configuration Debug \
  build 2>&1 | tail -10
```

Expected: ** BUILD SUCCEEDED **.

- [ ] **Step 4: Commit**

```bash
git add "ios-native/BrightMaps/BrightMaps v2/Views/"
git commit -m "feat(ios): remove drive mode UI controls

Drops drive pills, drive icons, and car-routing settings sections from
RoutePreviewView, HomeView, and ProfilePanelView.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

### Task B6: Audit `BrightMapsAPI.swift` for driving paths

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/BrightMapsAPI.swift`

- [ ] **Step 1: Search for car/drive code paths**

```bash
grep -n "driving\|drive\|\"car\"\|\"DRIVE\"\|carRoutingMode" \
  "ios-native/BrightMaps/BrightMaps v2/BrightMapsAPI.swift"
```

- [ ] **Step 2: Remove every such code path**

Common patterns to remove:
- `case .driving:` arms returning Google Directions `mode=driving` strings.
- Functions named `fetchCarRoutes`, `fetchDriving*`, etc.
- Body fields in route requests that pass `carRoutingMode`.

- [ ] **Step 3: Re-build**

```bash
xcodebuild -workspace "BrightMaps v2.xcworkspace" -scheme "BrightMaps v2" \
  -destination "generic/platform=iOS Simulator" -configuration Debug \
  build 2>&1 | tail -10
```

Expected: ** BUILD SUCCEEDED **.

- [ ] **Step 4: Commit**

```bash
git add "ios-native/BrightMaps/BrightMaps v2/BrightMapsAPI.swift"
git commit -m "feat(ios): remove driving code paths from BrightMapsAPI

Drops driving-mode network requests and helpers from the API client.
Pedestrian-only after this commit.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

## Phase C — Remove Driving from Web Frontend

### Task C1: Audit web frontend for driving controls

**Files:**
- Read/Modify: `frontend/js/flow/controls.js`, `frontend/js/flow/routing.js`, `frontend/index.html` (or equivalent)

- [ ] **Step 1: Find drive controls in the web bundle**

```bash
grep -rn 'driving\|"Drive"\|"car"\|mode === "car"\|drive_mode\|carRouting' frontend/ 2>/dev/null
```

- [ ] **Step 2: Remove every drive-mode UI control and request body field**

For each match: remove the button, the toggle, and the related branch in the routing fetch.

- [ ] **Step 3: Rebuild the web bundle**

```bash
node build.mjs
```

Expected: build succeeds.

- [ ] **Step 4: Sync to iOS Capacitor layer (web is also embedded)**

```bash
npx cap sync ios
```

- [ ] **Step 5: Commit**

```bash
git add frontend/
git commit -m "feat(web): remove drive mode from web frontend

Drops drive toggle from controls bundle and car branches from the routing
flow. Web frontend is pedestrian-only.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

## Phase D — Identity Rebrand

### Task D1: Update product copy in README.md and CLAUDE.md

**Files:**
- Modify: `README.md`
- Modify: `CLAUDE.md` (Project Overview section, ~line 5–10)

- [ ] **Step 1: Update README.md description**

Open `README.md`. In the project description (top of file), replace any "navigation app" wording with this exact opening paragraph:

```markdown
# BrightMaps

**BrightMaps** is a **pedestrian intelligence platform** — not a navigation app. While Google Maps treats walking as slow driving, BrightMaps is built from the ground up around what people who move without a car actually experience: shade, terrain, surface quality, safety, weather, and environment. Routes are optimized for walking, cycling, transit, and shared scooters.
```

- [ ] **Step 2: Update CLAUDE.md Project Overview**

Open `CLAUDE.md`. The Project Overview block currently says:
> "**BrightMaps** is a car-free navigation iOS app (and web frontend) that routes pedestrians and cyclists around shade, crime, and environmental hazards."

Replace with:
> "**BrightMaps** is a **pedestrian intelligence platform** (iOS + web) that routes walkers, cyclists, transit riders, and scooter users around shade, terrain, surface hazards, lighting, traffic, crime, and environmental conditions. The platform is car-free by design — no driving mode."

- [ ] **Step 3: Drop any car-specific notes from CLAUDE.md**

```bash
grep -n "car\b\|driving\|drive\b" CLAUDE.md
```

For each match, decide: if the note is about car routing (now removed), delete it; if it's about something else (e.g., "carto" in a URL), leave it alone.

- [ ] **Step 4: Commit**

```bash
git add README.md CLAUDE.md
git commit -m "docs: rebrand as pedestrian intelligence platform

Updates README and CLAUDE.md product descriptions to reflect car-free
identity. Drops car-routing notes.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

### Task D2: Update FastAPI app metadata

**Files:**
- Modify: `backend/main.py`

- [ ] **Step 1: Read the FastAPI() instantiation in `backend/main.py`**

```bash
grep -n "FastAPI(" backend/main.py
```

- [ ] **Step 2: Update title and description**

Set:
```python
app = FastAPI(
    title="BrightMaps API",
    description="Pedestrian intelligence platform — routing, shade, terrain, surface, safety, environment.",
    version="1.0.0",
)
```
Preserve any other arguments that were already there (e.g., `lifespan=`, `docs_url=`).

- [ ] **Step 3: Hit `/health` and `/openapi.json` to confirm**

Start the dev server in another terminal (or skip — visual confirmation in Phase H is fine):

```bash
WALKMAPS_ENABLE_DEV_BYPASS=1 uvicorn backend.main:app --reload &
sleep 3
curl -s http://127.0.0.1:8000/openapi.json | python -c "import sys,json; d=json.load(sys.stdin); print(d['info'])"
kill %1
```

Expected: `{'title': 'BrightMaps API', 'description': 'Pedestrian intelligence...', 'version': '1.0.0'}`.

- [ ] **Step 4: Commit**

```bash
git add backend/main.py
git commit -m "docs(api): rebrand FastAPI metadata to BrightMaps platform

Updates app.title, description, and version to reflect pedestrian
intelligence platform identity.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

### Task D3: Update iOS info plist app description (if applicable)

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/BrightMaps-v2-Info.plist`

- [ ] **Step 1: Search the plist for any tagline-style strings**

```bash
grep -n "Insite\|Walk\b\|navigation\|car-free" "ios-native/BrightMaps/BrightMaps v2/BrightMaps-v2-Info.plist"
```

- [ ] **Step 2: Update CFBundleDisplayName / NSLocationWhenInUseUsageDescription**

If `NSLocationWhenInUseUsageDescription` reads anything generic ("BrightMaps needs your location for navigation"), update to:
> "BrightMaps uses your location to route you through shade, safer streets, and better walking conditions."

If `CFBundleDisplayName` is still anything other than `BrightMaps`, set it to `BrightMaps`.

- [ ] **Step 3: Re-build**

```bash
cd "/Users/ilyessmoudden/Downloads/Insite WalkMaps 1/Insite Maps/ios-native/BrightMaps"
xcodebuild -workspace "BrightMaps v2.xcworkspace" -scheme "BrightMaps v2" \
  -destination "generic/platform=iOS Simulator" -configuration Debug \
  build 2>&1 | tail -10
```

Expected: build succeeds.

- [ ] **Step 4: Commit**

```bash
git add "ios-native/BrightMaps/BrightMaps v2/BrightMaps-v2-Info.plist"
git commit -m "docs(ios): pedestrian-tuned location usage copy

Updates NSLocationWhenInUseUsageDescription to reflect pedestrian
intelligence framing.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

## Phase E — Tier 1: Surface Quality Scorer

### Task E1: Write failing tests for `surface_scorer`

**Files:**
- Create: `tests/test_surface_scorer.py`

- [ ] **Step 1: Create the test file with the full body below**

```python
"""Unit tests for backend.surface_scorer."""
from __future__ import annotations

import pytest
from unittest.mock import AsyncMock, patch

from backend.surface_scorer import (
    score_surface_tag,
    SurfaceScorer,
    SURFACE_SCORES,
)


class TestSurfaceTagScoring:
    """Test the deterministic tag → score mapping."""

    def test_paved_is_perfect(self):
        assert score_surface_tag("paved") == 1.0
        assert score_surface_tag("asphalt") == 1.0
        assert score_surface_tag("concrete") == 1.0

    def test_cobblestone_is_low(self):
        assert score_surface_tag("cobblestone") <= 0.4
        assert score_surface_tag("sett") <= 0.4

    def test_gravel_is_mid(self):
        assert 0.4 <= score_surface_tag("gravel") <= 0.7

    def test_dirt_is_low_mid(self):
        assert 0.3 <= score_surface_tag("dirt") <= 0.6
        assert 0.3 <= score_surface_tag("ground") <= 0.6

    def test_grass_is_low(self):
        assert score_surface_tag("grass") <= 0.5

    def test_unknown_tag_is_neutral(self):
        # Unknown surface — neutral, never punitive (lack of data ≠ bad).
        assert score_surface_tag("") == 0.7
        assert score_surface_tag(None) == 0.7
        assert score_surface_tag("some_weird_tag") == 0.7


class TestSurfaceScorer:
    """Test the route-level scorer."""

    @pytest.mark.asyncio
    async def test_score_route_all_paved_returns_one(self):
        scorer = SurfaceScorer()
        # Three short polyline points all on a paved highway.
        route_geometry = [
            (33.7490, -84.3880),
            (33.7491, -84.3881),
            (33.7492, -84.3882),
        ]
        fake_segments = {
            "elements": [
                {
                    "type": "way",
                    "id": 1,
                    "tags": {"highway": "footway", "surface": "asphalt"},
                    "geometry": [
                        {"lat": 33.7490, "lon": -84.3880},
                        {"lat": 33.7492, "lon": -84.3882},
                    ],
                }
            ]
        }
        with patch.object(scorer, "_fetch_surface_overpass", new=AsyncMock(return_value=fake_segments)):
            score = await scorer.score_route(route_geometry)
        assert score.score == pytest.approx(1.0, abs=0.05)
        assert score.dominant_surface == "asphalt"

    @pytest.mark.asyncio
    async def test_score_route_cobblestone_pulls_score_down(self):
        scorer = SurfaceScorer()
        route_geometry = [
            (33.7490, -84.3880),
            (33.7495, -84.3885),
        ]
        fake_segments = {
            "elements": [
                {
                    "type": "way",
                    "id": 2,
                    "tags": {"highway": "footway", "surface": "cobblestone"},
                    "geometry": [
                        {"lat": 33.7490, "lon": -84.3880},
                        {"lat": 33.7495, "lon": -84.3885},
                    ],
                }
            ]
        }
        with patch.object(scorer, "_fetch_surface_overpass", new=AsyncMock(return_value=fake_segments)):
            score = await scorer.score_route(route_geometry)
        assert score.score < 0.5
        assert score.dominant_surface == "cobblestone"

    @pytest.mark.asyncio
    async def test_score_route_no_overpass_data_returns_neutral(self):
        scorer = SurfaceScorer()
        route_geometry = [
            (33.7490, -84.3880),
            (33.7495, -84.3885),
        ]
        with patch.object(scorer, "_fetch_surface_overpass", new=AsyncMock(return_value={"elements": []})):
            score = await scorer.score_route(route_geometry)
        assert score.score == pytest.approx(0.7, abs=0.01)
        assert score.dominant_surface in ("", "unknown", None)


class TestSurfaceScoresTable:
    """Sanity-check the lookup table is comprehensive enough."""

    def test_paved_family_present(self):
        for k in ("paved", "asphalt", "concrete"):
            assert k in SURFACE_SCORES

    def test_unpaved_family_present(self):
        for k in ("cobblestone", "sett", "gravel", "dirt", "ground", "grass"):
            assert k in SURFACE_SCORES
```

- [ ] **Step 2: Run the test file**

```bash
pytest tests/test_surface_scorer.py -v
```

Expected: **all tests fail with `ModuleNotFoundError: No module named 'backend.surface_scorer'`** (or similar). This confirms TDD red.

- [ ] **Step 3: Commit failing tests**

```bash
git add tests/test_surface_scorer.py
git commit -m "test: add failing tests for surface_scorer

TDD red. Tests will pass once backend.surface_scorer is implemented.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

### Task E2: Implement `backend/surface_scorer.py` to pass the tests

**Files:**
- Create: `backend/surface_scorer.py`

- [ ] **Step 1: Write the module**

```python
"""Surface Quality scorer for pedestrian routes.

Scores how comfortable a walking/cycling surface is along a route by inspecting
OpenStreetMap `surface=*` tags on highway/footway/cycleway elements within the
route corridor.

Tier 1 feature per the BrightMaps spec: distinguishes paved/unpaved/cobblestone
surfaces and warns about construction zones (when present in OSM).

Score range: 0.0 (worst) to 1.0 (best). Unknown / no data is reported as 0.7
(neutral — lack of data is not punitive).
"""
from __future__ import annotations

import asyncio
import logging
import math
from collections import Counter
from dataclasses import dataclass
from typing import Iterable, Optional

import httpx
from cachetools import TTLCache

from backend.config import OVERPASS_URL
from backend.geoutil import route_corridor_poly_str

logger = logging.getLogger("walkmaps.surface_scorer")

# OSM surface tag → comfort score (0.0–1.0). Higher is smoother / better for
# walking, cycling, strollers, and wheelchair users.
SURFACE_SCORES: dict[str, float] = {
    # Best — fully paved
    "paved": 1.0,
    "asphalt": 1.0,
    "concrete": 1.0,
    "concrete:plates": 0.95,
    "paving_stones": 0.85,
    # Decent
    "compacted": 0.75,
    "fine_gravel": 0.65,
    "wood": 0.7,
    "metal": 0.7,
    # Mid
    "gravel": 0.55,
    "pebblestone": 0.5,
    "ground": 0.5,
    "dirt": 0.45,
    # Poor
    "grass": 0.4,
    "sand": 0.35,
    "mud": 0.2,
    # Brutal — cobblestone destroys strollers/wheelchairs
    "cobblestone": 0.3,
    "sett": 0.3,
    "unhewn_cobblestone": 0.2,
}

NEUTRAL_SCORE = 0.7  # Returned when surface is unknown / no OSM data.

_SURFACE_CACHE_TTL = 3600
_surface_cache: TTLCache = TTLCache(maxsize=80, ttl=_SURFACE_CACHE_TTL)

OVERPASS_SERVERS = [
    OVERPASS_URL,
    "https://overpass.kumi.systems/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]


@dataclass
class RouteSurfaceScore:
    """Result of scoring a route's surface quality."""
    score: float                  # 0.0 (worst) to 1.0 (best)
    dominant_surface: str         # most-common surface tag along the route
    surface_breakdown: dict[str, float]  # tag → fraction of route length


def score_surface_tag(tag: Optional[str]) -> float:
    """Map an OSM surface tag to a 0–1 comfort score.

    Unknown / missing tags return NEUTRAL_SCORE (0.7) — lack of data is not
    punitive.
    """
    if not tag:
        return NEUTRAL_SCORE
    return SURFACE_SCORES.get(tag.strip().lower(), NEUTRAL_SCORE)


def _haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371000.0
    p1 = math.radians(lat1)
    p2 = math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def _segment_length_m(geometry: list[dict]) -> float:
    total = 0.0
    for a, b in zip(geometry, geometry[1:]):
        total += _haversine_m(a["lat"], a["lon"], b["lat"], b["lon"])
    return total


class SurfaceScorer:
    """Async scorer that fetches OSM surface data and aggregates per route."""

    async def _fetch_surface_overpass(self, corridor_poly: str) -> dict:
        """Query Overpass for highway ways with surface tags inside the corridor."""
        cache_key = corridor_poly[:200]  # poly strings are long; key on prefix
        cached = _surface_cache.get(cache_key)
        if cached is not None:
            return cached

        query = f"""
        [out:json][timeout:25];
        (
          way["highway"~"footway|path|cycleway|pedestrian|residential|service|track|living_street|steps"]
            (poly:"{corridor_poly}");
        );
        out tags geom;
        """

        for url in OVERPASS_SERVERS:
            try:
                async with httpx.AsyncClient(timeout=30) as client:
                    r = await client.post(url, data={"data": query})
                    r.raise_for_status()
                    payload = r.json()
                _surface_cache[cache_key] = payload
                return payload
            except Exception as e:
                logger.warning("Overpass surface fetch failed at %s: %s", url, e)
                continue
        # All servers failed — return empty payload (caller will treat as neutral).
        return {"elements": []}

    async def score_route(self, route_geometry: list[tuple[float, float]]) -> RouteSurfaceScore:
        """Score a route polyline by surface quality.

        Args:
          route_geometry: ordered list of (lat, lon) along the route.

        Returns: RouteSurfaceScore with composite score, dominant surface, and
        per-tag breakdown.
        """
        if not route_geometry or len(route_geometry) < 2:
            return RouteSurfaceScore(score=NEUTRAL_SCORE, dominant_surface="", surface_breakdown={})

        corridor_poly = route_corridor_poly_str(route_geometry)
        payload = await self._fetch_surface_overpass(corridor_poly)
        elements = payload.get("elements", [])

        if not elements:
            return RouteSurfaceScore(score=NEUTRAL_SCORE, dominant_surface="", surface_breakdown={})

        # Aggregate length per surface tag.
        length_by_surface: Counter[str] = Counter()
        for el in elements:
            if el.get("type") != "way":
                continue
            tags = el.get("tags", {}) or {}
            surface = (tags.get("surface") or "").strip().lower()
            geom = el.get("geometry") or []
            if len(geom) < 2:
                continue
            seg_len = _segment_length_m(geom)
            if seg_len <= 0:
                continue
            length_by_surface[surface] += seg_len

        total_len = sum(length_by_surface.values())
        if total_len <= 0:
            return RouteSurfaceScore(score=NEUTRAL_SCORE, dominant_surface="", surface_breakdown={})

        # Length-weighted average comfort score.
        weighted_score = 0.0
        breakdown: dict[str, float] = {}
        for surface, length in length_by_surface.items():
            frac = length / total_len
            breakdown[surface or "unknown"] = round(frac, 4)
            weighted_score += score_surface_tag(surface) * frac

        dominant = max(length_by_surface.items(), key=lambda kv: kv[1])[0] or "unknown"

        return RouteSurfaceScore(
            score=round(weighted_score, 4),
            dominant_surface=dominant,
            surface_breakdown=breakdown,
        )


def get_surface_scorer() -> SurfaceScorer:
    """Module-level accessor (mirrors noise_scorer.get_noise_scorer)."""
    return SurfaceScorer()
```

- [ ] **Step 2: Install pytest-asyncio if not present**

```bash
source .venv/bin/activate
pip install pytest-asyncio
grep -q "asyncio_mode" pytest.ini setup.cfg pyproject.toml 2>/dev/null \
  || echo -e "[pytest]\nasyncio_mode = auto" >> pytest.ini
```

- [ ] **Step 3: Run the surface tests**

```bash
pytest tests/test_surface_scorer.py -v
```

Expected: **all tests pass** (TDD green).

- [ ] **Step 4: Run the full backend test suite**

```bash
pytest tests/ -v --tb=short 2>&1 | tail -20
```

Expected: same green count as the post–Phase-A baseline + the new surface tests.

- [ ] **Step 5: Commit**

```bash
git add backend/surface_scorer.py pytest.ini 2>/dev/null
git commit -m "feat(backend): add Surface Quality scorer

Tier 1 feature. Scores routes by OSM surface=* tags, length-weighted across
the route corridor. Cobblestone, gravel, dirt are penalized; paved is full
score. Unknown surfaces are neutral (0.7), never punitive.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

### Task E3: Wire Surface scoring into the shaded route pipeline

**Files:**
- Modify: `backend/routers/routing.py`

- [ ] **Step 1: Import the scorer**

At the top of `backend/routers/routing.py`, alongside the existing scorer imports, add:
```python
from backend.surface_scorer import SurfaceScorer
```

- [ ] **Step 2: Score each route candidate**

Find the loop that already iterates over candidate routes calling `score_route_shade(...)`, `score_path_safety_from_incidents(...)`, etc. After those calls, add:

```python
# Surface quality (Tier 1)
surface_scorer = SurfaceScorer()
surface_result = await surface_scorer.score_route(route_polyline_latlng)
route["surface_score"] = surface_result.score
route["surface_dominant"] = surface_result.dominant_surface
route["surface_breakdown"] = surface_result.surface_breakdown
```

`route_polyline_latlng` is the variable that already holds the `[(lat, lon), ...]` polyline for the candidate route in this loop. If the local name differs, use whatever the existing scorers consume (e.g., the variable passed to `score_route_shade`).

- [ ] **Step 3: Run shade engine + comfort tests**

```bash
pytest tests/test_shade_engine.py tests/test_comfort_api.py tests/test_surface_scorer.py -v
```

Expected: green.

- [ ] **Step 4: Smoke test the endpoint locally**

```bash
WALKMAPS_ENABLE_DEV_BYPASS=1 uvicorn backend.main:app --reload &
sleep 3
curl -s -X POST http://127.0.0.1:8000/api/routes/shaded \
  -H "Authorization: Bearer dev-bypass" -H "Content-Type: application/json" \
  -d '{"start_lat":33.7490,"start_lng":-84.3880,"end_lat":33.7700,"end_lng":-84.3700,"mode":"walk","departure_time":null}' \
  | python -c "import sys,json; r=json.load(sys.stdin); print('routes:', len(r.get('routes',[]))); print('surface_keys present:', all('surface_score' in rt for rt in r.get('routes',[])))"
kill %1
```

Expected: `surface_keys present: True`.

- [ ] **Step 5: Commit**

```bash
git add backend/routers/routing.py
git commit -m "feat(routing): include surface quality in shaded route response

Each candidate route now carries surface_score, surface_dominant, and
surface_breakdown alongside shade and safety scores.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

## Phase F — Tier 1: Street Lighting Scorer

### Task F1: Write failing tests for `lighting_scorer`

**Files:**
- Create: `tests/test_lighting_scorer.py`

- [ ] **Step 1: Create the test file**

```python
"""Unit tests for backend.lighting_scorer."""
from __future__ import annotations

from datetime import datetime, timezone

import pytest
from unittest.mock import AsyncMock, patch

from backend.lighting_scorer import (
    LightingScorer,
    score_lit_tag,
    is_dark_hour,
    DAYTIME_NEUTRAL,
)


class TestLitTag:
    def test_yes_is_full(self):
        assert score_lit_tag("yes") == 1.0
        assert score_lit_tag("24/7") == 1.0
        assert score_lit_tag("automatic") == 0.9

    def test_no_is_zero(self):
        assert score_lit_tag("no") == 0.0

    def test_limited_is_partial(self):
        assert 0.3 <= score_lit_tag("limited") <= 0.6
        assert 0.3 <= score_lit_tag("disused") <= 0.6

    def test_unknown_is_neutral(self):
        assert score_lit_tag("") == 0.5
        assert score_lit_tag(None) == 0.5


class TestDarkHour:
    def test_evening_is_dark(self):
        d = datetime(2026, 5, 5, 21, 0, tzinfo=timezone.utc)
        assert is_dark_hour(d, lat=33.749) is True

    def test_morning_is_dark_at_high_latitude_winter(self):
        # 7am in December at Stockholm (~59°N) — pre-dawn.
        d = datetime(2026, 12, 15, 7, 0, tzinfo=timezone.utc)
        assert is_dark_hour(d, lat=59.33) is True

    def test_noon_is_not_dark(self):
        d = datetime(2026, 5, 5, 12, 0, tzinfo=timezone.utc)
        assert is_dark_hour(d, lat=33.749) is False


class TestLightingScorer:
    @pytest.mark.asyncio
    async def test_daytime_returns_neutral_regardless_of_lit(self):
        scorer = LightingScorer()
        route_geometry = [(33.749, -84.388), (33.7495, -84.3885)]
        noon = datetime(2026, 5, 5, 12, 0, tzinfo=timezone.utc)
        # Should not even hit Overpass during daytime.
        with patch.object(scorer, "_fetch_lighting_overpass", new=AsyncMock(return_value={"elements": []})) as mock_fetch:
            result = await scorer.score_route(route_geometry, when=noon)
        assert result.score == DAYTIME_NEUTRAL
        assert mock_fetch.await_count == 0
        assert result.is_dark is False

    @pytest.mark.asyncio
    async def test_night_lit_route_scores_high(self):
        scorer = LightingScorer()
        route_geometry = [(33.749, -84.388), (33.7495, -84.3885)]
        night = datetime(2026, 5, 5, 22, 0, tzinfo=timezone.utc)
        fake = {
            "elements": [
                {
                    "type": "way",
                    "id": 1,
                    "tags": {"highway": "footway", "lit": "yes"},
                    "geometry": [
                        {"lat": 33.749, "lon": -84.388},
                        {"lat": 33.7495, "lon": -84.3885},
                    ],
                }
            ]
        }
        with patch.object(scorer, "_fetch_lighting_overpass", new=AsyncMock(return_value=fake)):
            result = await scorer.score_route(route_geometry, when=night)
        assert result.score >= 0.9
        assert result.is_dark is True

    @pytest.mark.asyncio
    async def test_night_unlit_route_scores_low(self):
        scorer = LightingScorer()
        route_geometry = [(33.749, -84.388), (33.7495, -84.3885)]
        night = datetime(2026, 5, 5, 22, 0, tzinfo=timezone.utc)
        fake = {
            "elements": [
                {
                    "type": "way",
                    "id": 1,
                    "tags": {"highway": "footway", "lit": "no"},
                    "geometry": [
                        {"lat": 33.749, "lon": -84.388},
                        {"lat": 33.7495, "lon": -84.3885},
                    ],
                }
            ]
        }
        with patch.object(scorer, "_fetch_lighting_overpass", new=AsyncMock(return_value=fake)):
            result = await scorer.score_route(route_geometry, when=night)
        assert result.score <= 0.2

    @pytest.mark.asyncio
    async def test_night_no_data_is_neutral(self):
        scorer = LightingScorer()
        route_geometry = [(33.749, -84.388), (33.7495, -84.3885)]
        night = datetime(2026, 5, 5, 22, 0, tzinfo=timezone.utc)
        with patch.object(scorer, "_fetch_lighting_overpass", new=AsyncMock(return_value={"elements": []})):
            result = await scorer.score_route(route_geometry, when=night)
        assert 0.4 <= result.score <= 0.6
```

- [ ] **Step 2: Run — should fail with ModuleNotFoundError**

```bash
pytest tests/test_lighting_scorer.py -v
```

Expected: ModuleNotFoundError or collection error.

- [ ] **Step 3: Commit failing tests**

```bash
git add tests/test_lighting_scorer.py
git commit -m "test: add failing tests for lighting_scorer

TDD red. Will pass once backend.lighting_scorer is implemented.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

### Task F2: Implement `backend/lighting_scorer.py`

**Files:**
- Create: `backend/lighting_scorer.py`

- [ ] **Step 1: Write the module**

```python
"""Street Lighting scorer for pedestrian routes.

Scores how well-lit a route is at night by combining:
  - OSM `lit=*` tags on highway/footway/cycleway ways
  - Optional `highway=street_lamp` point density (future)

The scorer is time-of-day aware: daytime routes return a neutral score
without hitting Overpass — lighting only matters when the sun is below the
horizon. Tier 1 feature per the BrightMaps spec.

Score range: 0.0 (worst) to 1.0 (best). Daytime returns DAYTIME_NEUTRAL
(0.85 — daylight is its own light source).
"""
from __future__ import annotations

import logging
import math
from collections import Counter
from dataclasses import dataclass
from datetime import datetime
from typing import Optional

import httpx
from cachetools import TTLCache

from backend.config import OVERPASS_URL
from backend.geoutil import route_corridor_poly_str
from backend.solar import get_sun_position

logger = logging.getLogger("walkmaps.lighting_scorer")

# OSM lit=* tag → score
LIT_SCORES: dict[str, float] = {
    "yes": 1.0,
    "24/7": 1.0,
    "automatic": 0.9,
    "sunset-sunrise": 0.85,
    "limited": 0.5,
    "disused": 0.4,
    "no": 0.0,
}

NIGHT_NEUTRAL = 0.5      # Night with no OSM lit data — neutral.
DAYTIME_NEUTRAL = 0.85   # Daytime — daylight provides natural lighting.

_LIGHTING_CACHE_TTL = 3600
_lighting_cache: TTLCache = TTLCache(maxsize=80, ttl=_LIGHTING_CACHE_TTL)

OVERPASS_SERVERS = [
    OVERPASS_URL,
    "https://overpass.kumi.systems/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]


@dataclass
class RouteLightingScore:
    score: float
    is_dark: bool
    lit_breakdown: dict[str, float]


def score_lit_tag(tag: Optional[str]) -> float:
    if not tag:
        return NIGHT_NEUTRAL
    return LIT_SCORES.get(tag.strip().lower(), NIGHT_NEUTRAL)


def is_dark_hour(when: datetime, lat: float, lng: float = 0.0) -> bool:
    """Return True if the sun is below ~6° (civil twilight) at this time/place."""
    altitude = get_sun_position(lat, lng, when).get("altitude_deg", 0.0)
    return altitude < 6.0


def _haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371000.0
    p1 = math.radians(lat1)
    p2 = math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def _segment_length_m(geometry: list[dict]) -> float:
    total = 0.0
    for a, b in zip(geometry, geometry[1:]):
        total += _haversine_m(a["lat"], a["lon"], b["lat"], b["lon"])
    return total


class LightingScorer:
    async def _fetch_lighting_overpass(self, corridor_poly: str) -> dict:
        cache_key = corridor_poly[:200]
        cached = _lighting_cache.get(cache_key)
        if cached is not None:
            return cached

        query = f"""
        [out:json][timeout:25];
        (
          way["highway"]["lit"](poly:"{corridor_poly}");
        );
        out tags geom;
        """

        for url in OVERPASS_SERVERS:
            try:
                async with httpx.AsyncClient(timeout=30) as client:
                    r = await client.post(url, data={"data": query})
                    r.raise_for_status()
                    payload = r.json()
                _lighting_cache[cache_key] = payload
                return payload
            except Exception as e:
                logger.warning("Overpass lit fetch failed at %s: %s", url, e)
                continue
        return {"elements": []}

    async def score_route(
        self,
        route_geometry: list[tuple[float, float]],
        when: Optional[datetime] = None,
    ) -> RouteLightingScore:
        if not route_geometry or len(route_geometry) < 2:
            return RouteLightingScore(score=NIGHT_NEUTRAL, is_dark=False, lit_breakdown={})

        when = when or datetime.utcnow()
        # Use the route midpoint to decide darkness.
        mid_lat, mid_lng = route_geometry[len(route_geometry) // 2]
        dark = is_dark_hour(when, mid_lat, mid_lng)

        if not dark:
            return RouteLightingScore(score=DAYTIME_NEUTRAL, is_dark=False, lit_breakdown={})

        corridor_poly = route_corridor_poly_str(route_geometry)
        payload = await self._fetch_lighting_overpass(corridor_poly)
        elements = payload.get("elements", [])

        if not elements:
            return RouteLightingScore(score=NIGHT_NEUTRAL, is_dark=True, lit_breakdown={})

        length_by_lit: Counter[str] = Counter()
        for el in elements:
            if el.get("type") != "way":
                continue
            tags = el.get("tags") or {}
            lit = (tags.get("lit") or "").strip().lower()
            geom = el.get("geometry") or []
            if len(geom) < 2:
                continue
            seg_len = _segment_length_m(geom)
            if seg_len <= 0:
                continue
            length_by_lit[lit] += seg_len

        total_len = sum(length_by_lit.values())
        if total_len <= 0:
            return RouteLightingScore(score=NIGHT_NEUTRAL, is_dark=True, lit_breakdown={})

        weighted_score = 0.0
        breakdown: dict[str, float] = {}
        for lit_value, length in length_by_lit.items():
            frac = length / total_len
            breakdown[lit_value or "unknown"] = round(frac, 4)
            weighted_score += score_lit_tag(lit_value) * frac

        return RouteLightingScore(
            score=round(weighted_score, 4),
            is_dark=True,
            lit_breakdown=breakdown,
        )


def get_lighting_scorer() -> LightingScorer:
    return LightingScorer()
```

- [ ] **Step 2: Verify `backend.solar.get_sun_position` returns `altitude_deg`**

```bash
grep -n "altitude_deg\|altitude" backend/solar.py
```

If the existing function returns altitude under a different key (e.g., `altitude` without `_deg`), update `is_dark_hour` to read that key instead. If `get_sun_position` doesn't exist, port the call to whatever the codebase uses (`solar.sun_altitude(...)` etc.). The test will catch a wrong key.

- [ ] **Step 3: Run lighting tests**

```bash
pytest tests/test_lighting_scorer.py -v
```

Expected: green.

- [ ] **Step 4: Run full backend tests**

```bash
pytest tests/ -v --tb=short 2>&1 | tail -20
```

Expected: green.

- [ ] **Step 5: Commit**

```bash
git add backend/lighting_scorer.py
git commit -m "feat(backend): add Street Lighting scorer

Tier 1 feature. Scores route lighting from OSM lit=* tags, length-weighted.
Time-of-day aware: daytime returns neutral 0.85 without hitting Overpass.
Night with no data is neutral 0.5.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

### Task F3: Wire Lighting scoring into the shaded route pipeline

**Files:**
- Modify: `backend/routers/routing.py`

- [ ] **Step 1: Import**

At the top of `backend/routers/routing.py`, add:
```python
from backend.lighting_scorer import LightingScorer
```

- [ ] **Step 2: Score each route candidate**

In the same loop that scored surface in Task E3, append:
```python
# Lighting (Tier 1)
lighting_scorer = LightingScorer()
lighting_result = await lighting_scorer.score_route(route_polyline_latlng, when=departure_time)
route["lighting_score"] = lighting_result.score
route["is_dark"] = lighting_result.is_dark
route["lighting_breakdown"] = lighting_result.lit_breakdown
```

`departure_time` is the existing variable that already drives shade calculation (a `datetime`). If the local name differs (`when`, `route_dt`), use whatever the file already has.

- [ ] **Step 3: Tests**

```bash
pytest tests/test_lighting_scorer.py tests/test_shade_engine.py tests/test_comfort_api.py -v
```

Expected: green.

- [ ] **Step 4: Commit**

```bash
git add backend/routers/routing.py
git commit -m "feat(routing): include lighting score in shaded route response

Each candidate route now carries lighting_score, is_dark, and
lighting_breakdown alongside shade, safety, and surface scores.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

## Phase G — Tier 1: Adjacent Traffic Speed Scorer

### Task G1: Write failing tests for `traffic_speed_scorer`

**Files:**
- Create: `tests/test_traffic_speed_scorer.py`

- [ ] **Step 1: Create the test file**

```python
"""Unit tests for backend.traffic_speed_scorer."""
from __future__ import annotations

import pytest
from unittest.mock import AsyncMock, patch

from backend.traffic_speed_scorer import (
    TrafficSpeedScorer,
    score_maxspeed_kmh,
    parse_maxspeed,
)


class TestParseMaxspeed:
    def test_plain_number_is_kmh(self):
        assert parse_maxspeed("50") == 50.0
        assert parse_maxspeed("30") == 30.0

    def test_mph_converts_to_kmh(self):
        assert parse_maxspeed("30 mph") == pytest.approx(48.28, abs=0.5)
        assert parse_maxspeed("25mph") == pytest.approx(40.23, abs=0.5)

    def test_walk_or_none_is_none(self):
        assert parse_maxspeed("walk") is None
        assert parse_maxspeed("none") is None
        assert parse_maxspeed("") is None
        assert parse_maxspeed(None) is None


class TestScoreMaxspeed:
    def test_pedestrian_zone_is_perfect(self):
        assert score_maxspeed_kmh(None) == 1.0
        assert score_maxspeed_kmh(10) == 1.0

    def test_residential_30_kmh_is_high(self):
        assert score_maxspeed_kmh(30) >= 0.85

    def test_arterial_50_kmh_is_mid(self):
        s = score_maxspeed_kmh(50)
        assert 0.5 <= s <= 0.75

    def test_highway_80_kmh_is_low(self):
        assert score_maxspeed_kmh(80) <= 0.3

    def test_freeway_100_kmh_is_zero(self):
        assert score_maxspeed_kmh(100) <= 0.1
        assert score_maxspeed_kmh(120) <= 0.05


class TestTrafficSpeedScorer:
    @pytest.mark.asyncio
    async def test_quiet_residential_route_scores_high(self):
        scorer = TrafficSpeedScorer()
        route_geometry = [(33.749, -84.388), (33.7495, -84.3885)]
        fake = {
            "elements": [
                {
                    "type": "way",
                    "tags": {"highway": "residential", "maxspeed": "30"},
                    "geometry": [{"lat": 33.749, "lon": -84.388},
                                 {"lat": 33.7495, "lon": -84.3885}],
                }
            ]
        }
        with patch.object(scorer, "_fetch_speeds_overpass", new=AsyncMock(return_value=fake)):
            result = await scorer.score_route(route_geometry)
        assert result.score >= 0.85
        assert result.dominant_class == "residential"

    @pytest.mark.asyncio
    async def test_arterial_route_scores_lower(self):
        scorer = TrafficSpeedScorer()
        route_geometry = [(33.749, -84.388), (33.7495, -84.3885)]
        fake = {
            "elements": [
                {
                    "type": "way",
                    "tags": {"highway": "primary", "maxspeed": "80"},
                    "geometry": [{"lat": 33.749, "lon": -84.388},
                                 {"lat": 33.7495, "lon": -84.3885}],
                }
            ]
        }
        with patch.object(scorer, "_fetch_speeds_overpass", new=AsyncMock(return_value=fake)):
            result = await scorer.score_route(route_geometry)
        assert result.score < 0.4

    @pytest.mark.asyncio
    async def test_no_data_is_neutral(self):
        scorer = TrafficSpeedScorer()
        route_geometry = [(33.749, -84.388), (33.7495, -84.3885)]
        with patch.object(scorer, "_fetch_speeds_overpass", new=AsyncMock(return_value={"elements": []})):
            result = await scorer.score_route(route_geometry)
        assert 0.6 <= result.score <= 0.8
```

- [ ] **Step 2: Run — should fail with ModuleNotFoundError**

```bash
pytest tests/test_traffic_speed_scorer.py -v
```

Expected: ModuleNotFoundError.

- [ ] **Step 3: Commit failing tests**

```bash
git add tests/test_traffic_speed_scorer.py
git commit -m "test: add failing tests for traffic_speed_scorer

TDD red.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

### Task G2: Implement `backend/traffic_speed_scorer.py`

**Files:**
- Create: `backend/traffic_speed_scorer.py`

- [ ] **Step 1: Write the module**

```python
"""Adjacent Traffic Speed scorer for pedestrian routes.

Penalizes pedestrian routes that hug high-speed arterials. Tier 1 safety
feature per the BrightMaps spec — pedestrian fatality risk rises sharply
above ~50 km/h adjacent traffic.

Score range: 0.0 (worst) to 1.0 (best). Pedestrian zones / no posted speed
score 1.0; freeways adjacent score 0.0.
"""
from __future__ import annotations

import logging
import math
from collections import Counter
from dataclasses import dataclass
from typing import Optional

import httpx
from cachetools import TTLCache

from backend.config import OVERPASS_URL
from backend.geoutil import route_corridor_poly_str

logger = logging.getLogger("walkmaps.traffic_speed_scorer")

NEUTRAL_SCORE = 0.7  # No OSM speed data nearby — neutral.

_TRAFFIC_CACHE_TTL = 3600
_traffic_cache: TTLCache = TTLCache(maxsize=80, ttl=_TRAFFIC_CACHE_TTL)

OVERPASS_SERVERS = [
    OVERPASS_URL,
    "https://overpass.kumi.systems/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]

# OSM highway= classes, ranked roughly by typical pedestrian-adjacent risk.
HIGHWAY_RANK = {
    "motorway": 0.05, "motorway_link": 0.1,
    "trunk": 0.15, "trunk_link": 0.2,
    "primary": 0.35, "primary_link": 0.4,
    "secondary": 0.55, "secondary_link": 0.6,
    "tertiary": 0.7, "tertiary_link": 0.75,
    "unclassified": 0.8,
    "residential": 0.9,
    "living_street": 0.95,
    "service": 0.9,
    "pedestrian": 1.0, "footway": 1.0, "path": 1.0, "cycleway": 1.0, "track": 0.95,
}


@dataclass
class RouteTrafficSpeedScore:
    score: float
    dominant_class: str
    speed_breakdown: dict[str, float]


def parse_maxspeed(value: Optional[str]) -> Optional[float]:
    """Parse OSM maxspeed string into km/h. Returns None for walk/none/empty."""
    if value is None:
        return None
    s = str(value).strip().lower()
    if not s or s in ("walk", "none", "signals", "variable"):
        return None
    if "mph" in s:
        try:
            n = float(s.replace("mph", "").strip())
            return n * 1.609344
        except ValueError:
            return None
    try:
        return float(s)
    except ValueError:
        return None


def score_maxspeed_kmh(speed_kmh: Optional[float]) -> float:
    """Convert a posted speed in km/h to a 0–1 pedestrian-adjacency comfort score.

    Curve roughly mirrors WHO/EU pedestrian-fatality vs speed data:
      0–20 km/h : 1.0 (pedestrian zone, near-zero fatality risk on impact)
      30 km/h   : ~0.9
      50 km/h   : ~0.6 (transition)
      70 km/h   : ~0.25
      ≥ 100 km/h: ~0.05
    """
    if speed_kmh is None:
        return 1.0  # Pedestrian / unposted — full credit.
    s = float(speed_kmh)
    if s <= 20:
        return 1.0
    if s >= 110:
        return 0.05
    # Smooth decay between 20 and 110.
    # Simple piecewise linear:
    if s <= 30:
        return 1.0 - (s - 20) * 0.01            # 1.0 → 0.9 over 20–30
    if s <= 50:
        return 0.9 - (s - 30) * 0.015           # 0.9 → 0.6 over 30–50
    if s <= 70:
        return 0.6 - (s - 50) * 0.0175          # 0.6 → 0.25 over 50–70
    if s <= 90:
        return 0.25 - (s - 70) * 0.0075         # 0.25 → 0.10 over 70–90
    return 0.10 - (s - 90) * 0.0025             # 0.10 → 0.05 over 90–110


def _haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371000.0
    p1 = math.radians(lat1)
    p2 = math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def _segment_length_m(geometry: list[dict]) -> float:
    total = 0.0
    for a, b in zip(geometry, geometry[1:]):
        total += _haversine_m(a["lat"], a["lon"], b["lat"], b["lon"])
    return total


class TrafficSpeedScorer:
    async def _fetch_speeds_overpass(self, corridor_poly: str) -> dict:
        cache_key = corridor_poly[:200]
        cached = _traffic_cache.get(cache_key)
        if cached is not None:
            return cached

        # Pull every highway in the corridor — both speed-tagged and class-tagged.
        query = f"""
        [out:json][timeout:25];
        (
          way["highway"](poly:"{corridor_poly}");
        );
        out tags geom;
        """

        for url in OVERPASS_SERVERS:
            try:
                async with httpx.AsyncClient(timeout=30) as client:
                    r = await client.post(url, data={"data": query})
                    r.raise_for_status()
                    payload = r.json()
                _traffic_cache[cache_key] = payload
                return payload
            except Exception as e:
                logger.warning("Overpass speed fetch failed at %s: %s", url, e)
                continue
        return {"elements": []}

    async def score_route(self, route_geometry: list[tuple[float, float]]) -> RouteTrafficSpeedScore:
        if not route_geometry or len(route_geometry) < 2:
            return RouteTrafficSpeedScore(score=NEUTRAL_SCORE, dominant_class="", speed_breakdown={})

        corridor_poly = route_corridor_poly_str(route_geometry)
        payload = await self._fetch_speeds_overpass(corridor_poly)
        elements = payload.get("elements", [])

        if not elements:
            return RouteTrafficSpeedScore(score=NEUTRAL_SCORE, dominant_class="", speed_breakdown={})

        length_by_class: Counter[str] = Counter()
        weighted_score = 0.0
        total_len = 0.0

        for el in elements:
            if el.get("type") != "way":
                continue
            tags = el.get("tags") or {}
            highway = (tags.get("highway") or "").strip().lower()
            geom = el.get("geometry") or []
            if len(geom) < 2:
                continue
            seg_len = _segment_length_m(geom)
            if seg_len <= 0:
                continue

            speed = parse_maxspeed(tags.get("maxspeed"))
            if speed is not None:
                seg_score = score_maxspeed_kmh(speed)
            else:
                # Fall back to highway class rank.
                seg_score = HIGHWAY_RANK.get(highway, NEUTRAL_SCORE)

            length_by_class[highway or "unknown"] += seg_len
            weighted_score += seg_score * seg_len
            total_len += seg_len

        if total_len <= 0:
            return RouteTrafficSpeedScore(score=NEUTRAL_SCORE, dominant_class="", speed_breakdown={})

        breakdown = {k: round(v / total_len, 4) for k, v in length_by_class.items()}
        dominant = max(length_by_class.items(), key=lambda kv: kv[1])[0]

        return RouteTrafficSpeedScore(
            score=round(weighted_score / total_len, 4),
            dominant_class=dominant,
            speed_breakdown=breakdown,
        )


def get_traffic_speed_scorer() -> TrafficSpeedScorer:
    return TrafficSpeedScorer()
```

- [ ] **Step 2: Run traffic-speed tests**

```bash
pytest tests/test_traffic_speed_scorer.py -v
```

Expected: green.

- [ ] **Step 3: Run full suite**

```bash
pytest tests/ -v --tb=short 2>&1 | tail -20
```

Expected: green.

- [ ] **Step 4: Commit**

```bash
git add backend/traffic_speed_scorer.py
git commit -m "feat(backend): add Adjacent Traffic Speed scorer

Tier 1 safety feature. Scores routes by adjacent road maxspeed (with
highway-class fallback when speeds aren't tagged). Curve mirrors
pedestrian-fatality risk: ≤20 km/h → 1.0; ≥100 km/h → 0.05.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

### Task G3: Wire Traffic Speed scoring into the shaded route pipeline

**Files:**
- Modify: `backend/routers/routing.py`

- [ ] **Step 1: Import**

```python
from backend.traffic_speed_scorer import TrafficSpeedScorer
```

- [ ] **Step 2: Score each candidate route**

In the same loop, append:

```python
# Adjacent traffic speed (Tier 1 safety)
traffic_scorer = TrafficSpeedScorer()
traffic_result = await traffic_scorer.score_route(route_polyline_latlng)
route["traffic_speed_score"] = traffic_result.score
route["traffic_dominant_class"] = traffic_result.dominant_class
route["traffic_speed_breakdown"] = traffic_result.speed_breakdown
```

- [ ] **Step 3: Tests**

```bash
pytest tests/test_traffic_speed_scorer.py tests/test_shade_engine.py tests/test_comfort_api.py -v
```

Expected: green.

- [ ] **Step 4: Commit**

```bash
git add backend/routers/routing.py
git commit -m "feat(routing): include traffic speed score in shaded route response

Each candidate route now carries traffic_speed_score, traffic_dominant_class,
and traffic_speed_breakdown alongside shade, safety, surface, and lighting.

Co-Authored-By: Claude Opus 4.7 <noreply@anthropic.com>"
```

---

## Phase H — Validation & Acceptance

### Task H1: Run the full backend test suite end-to-end

**Files:** none

- [ ] **Step 1: Run all tests with coverage of timing**

```bash
pytest tests/ -v --tb=short --durations=10 2>&1 | tee /tmp/post_phase_tests.log
```

- [ ] **Step 2: Compare to baseline**

```bash
echo "BEFORE:"
tail -3 /tmp/baseline_tests.log
echo "AFTER:"
tail -3 /tmp/post_phase_tests.log
```

Acceptance:
- New `test_surface_scorer.py`, `test_lighting_scorer.py`, `test_traffic_speed_scorer.py` are present and green.
- `test_car_scorers.py` has been removed (expected: total test count = baseline − car tests + new tests).
- No previously-green test has regressed.

If any pedestrian test regressed, **stop and debug** before proceeding (use the systematic-debugging skill).

---

### Task H2: iOS clean build smoke test

**Files:** none

- [ ] **Step 1: Clean and rebuild**

```bash
cd "/Users/ilyessmoudden/Downloads/Insite WalkMaps 1/Insite Maps/ios-native/BrightMaps"
xcodebuild -workspace "BrightMaps v2.xcworkspace" -scheme "BrightMaps v2" \
  -destination "generic/platform=iOS Simulator" -configuration Debug \
  clean build 2>&1 | tail -25
```

Expected: ** BUILD SUCCEEDED **, zero errors, zero new warnings about driving.

- [ ] **Step 2: Confirm no `.driving` lingers**

```bash
grep -rn "\.driving\|case driving\|TravelMode.driving\|carRoutingMode" \
  "ios-native/BrightMaps/BrightMaps v2/" 2>/dev/null
```

Expected: no matches.

---

### Task H3: End-to-end smoke test against the live dev server

**Files:** none

- [ ] **Step 1: Boot the backend with dev bypass**

```bash
cd "/Users/ilyessmoudden/Downloads/Insite WalkMaps 1/Insite Maps"
source .venv/bin/activate
WALKMAPS_ENABLE_DEV_BYPASS=1 uvicorn backend.main:app --host 127.0.0.1 --port 8000 \
  > /tmp/brightmaps_dev.log 2>&1 &
DEV_PID=$!
sleep 3
```

- [ ] **Step 2: Verify health and metadata**

```bash
curl -s http://127.0.0.1:8000/health
curl -s http://127.0.0.1:8000/openapi.json | python -c "import sys,json; d=json.load(sys.stdin); print(d['info']['title']); print(d['info']['description'])"
```

Expected:
- `/health` returns `{"status": "ok", ...}`.
- OpenAPI title/description reflect "BrightMaps API" and pedestrian platform copy.

- [ ] **Step 3: Verify /api/car* endpoints return 404**

```bash
curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:8000/api/car/routes
curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:8000/api/cars
```

Expected: both return `404`.

- [ ] **Step 4: Hit /api/routes/shaded with `mode=walk` and verify new score keys**

```bash
curl -s -X POST http://127.0.0.1:8000/api/routes/shaded \
  -H "Authorization: Bearer dev-bypass" -H "Content-Type: application/json" \
  -d '{"start_lat":33.7490,"start_lng":-84.3880,"end_lat":33.7700,"end_lng":-84.3700,"mode":"walk","departure_time":null}' \
  | python -c "
import sys, json
r = json.load(sys.stdin)
routes = r.get('routes', [])
print('routes:', len(routes))
required = {'surface_score','lighting_score','traffic_speed_score'}
for i, rt in enumerate(routes):
    missing = required - set(rt.keys())
    print(f'  route {i}: shade={rt.get(\"shade_score\")}, surface={rt.get(\"surface_score\")}, light={rt.get(\"lighting_score\")}, traffic={rt.get(\"traffic_speed_score\")}; missing={missing}')
"
```

Expected: every route has all three new score keys; `missing=set()`.

- [ ] **Step 5: Confirm `mode=car` is rejected with 422**

```bash
curl -s -o /dev/null -w "%{http_code}\n" -X POST http://127.0.0.1:8000/api/routes/shaded \
  -H "Authorization: Bearer dev-bypass" -H "Content-Type: application/json" \
  -d '{"start_lat":33.7,"start_lng":-84.4,"end_lat":33.77,"end_lng":-84.37,"mode":"car","departure_time":null}'
```

Expected: `422` (validation error from the `Literal["walk","bike","transit"]` type).

- [ ] **Step 6: Stop the dev server**

```bash
kill $DEV_PID 2>/dev/null
```

- [ ] **Step 7: Commit any straggler edits and tag the milestone**

```bash
git status
# If any edits remain (e.g., pytest.ini), git add and commit them.
git tag v1.0.0-pedestrian-platform
echo "Phase 1 complete."
```

---

## Self-Review Checklist (run before declaring done)

- [ ] **Spec coverage:** every Tier 1 feature in the spec is either pre-existing in the codebase (Shade Routing, Terrain Intelligence in `elevation.py`, Crime/Sidewalk in `safety.py`+`sidewalk_infra.py`) or implemented in this plan (Surface Quality → Phase E, Lighting → Phase F, Adjacent Traffic Speed → Phase G).
- [ ] **Car removal:** no `from backend.car_scorers`, no `case .driving`, no `/api/car`, no `mode == "car"`, no `carRoutingMode` anywhere in the tree.
- [ ] **Tests:** every new scorer has a unit test file. Full pytest suite is green. iOS xcodebuild succeeds.
- [ ] **Identity:** `README.md`, `CLAUDE.md`, FastAPI title/description, and iOS plist all say "pedestrian intelligence platform". No lingering "navigation app" copy.
- [ ] **No placeholders:** every step in this plan references concrete files and provides full code where code is required.

---

## Roadmap (Future Plans)

This plan is Plan 1 of 6. Subsequent plans, to be written and executed after Phase 1 lands:

| # | Plan | Spec Coverage | Indicative Length |
|---|---|---|---|
| 2 | **Pedestrian Profile + Personalization** | Spec §2.2 fatigue modeling; §2.11 Personal Route Learning (foundational data model + basic profile-aware weights — full ML learning is Plan 4) | ~1 week |
| 3 | **Tier 2 Differentiation** | Spec §2.5 Weather-Adaptive · §2.6 Rest Stops · §2.7 Pedestrian Traffic · §2.8 Air Quality Routing (already partly built) · §2.9 Accessibility | ~3 weeks |
| 4 | **Tier 3 Moat** | Spec §2.10 Microclimate · §2.11 Personal Route Learning (full) · §2.12 Multi-Modal · §2.13 Time-of-Day · §2.14 Walk Score | ~6 weeks |
| 5 | **Self-Hosted Infrastructure Migration** | Spec §4.3 — PostGIS, GraphHopper/OSRM, OSM ingestion pipeline, kill the Google APIs bill | ~4 weeks |
| 6 | **City Expansion** | Spec §6 — 92-city rollout with per-city data ingestion + QA | ongoing |

Each downstream plan is a separate `docs/superpowers/plans/YYYY-MM-DD-...md` file written when the prior plan ships.
