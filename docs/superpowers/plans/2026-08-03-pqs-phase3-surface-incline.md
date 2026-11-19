# PQS Phase 3: Surface + Incline Modifiers, Pro Avoidance Preferences — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** PQS segment scoring stops being LTS-tier-only and starts reflecting real surface quality and incline, per spec §4.2. Pro users get two avoidance preferences ("avoid gravel", "avoid steep grades") that actually change graph-seam routing. Both routing seams stay in lockstep, per the established one-classifier-two-producers pattern from Phases 1-2.

**Architecture:** Two new pure classifier modules (`backend/pqs/surface.py`, `backend/pqs/incline.py`), mirroring `backend/pqs/lts.py`'s shape exactly (pure, mode-aware, tag/grade-in → multiplier-out, no I/O). `backend/pqs/scoring.py::aggregate_route_pqs` changes from tier-length-weighted-average to `segment_score = TIER_BASE_POINTS[tier] × surface_mod × incline_mod`, weighted by length — this is the one shared aggregation point both seams already funnel through, so extending its input shape extends both seams identically. Surface data is already ingested (`osm_ways.surface`/`.smoothness` columns + full tag jsonb — spec §2.5 item 2, no new ingestion). Incline data is already computed by both seams for other features and gets reused, not re-fetched: the Google seam already runs `get_route_elevation_profile()` per candidate before the PQS block executes (`routing.py:1435`, results land in the `elev` dict at `routing.py:1523-1529`); the graph seam already bakes `edge_elevation_gain_m`/`edge_length_m` per edge (`pedestrian_graph.py`, populated by `enrich_elevation()` at startup). Avoidance preferences are two new boolean fields on `ShadedRouteRequest`, following the exact existing precedent of `avoid_busy_intersections`/`max_grade_percent` (same request model, same iOS toggle location in `RoutePreviewView.swift`, same multi-overload threading through `BrightMapsAPI.swift`) — they boost the graph seam's real `find_comfort_paths(weights=...)` A* edge costs (`comfort_router_v2.py`'s `surface`/`elevation` weight keys, confirmed live and load-bearing) rather than touching the separate, already-mismatched CPCS `comfort_weights` pathway (that mismatch is tracked separately, not this plan's concern). The Google seam has no live candidate-ranking mechanism to plug avoidance into (confirmed dead in Phase 1, tracked as backlog item #86) — Phase 3 does not revive it; avoidance preferences only affect the graph seam's actual path choice, and this is documented explicitly rather than silently no-op'd.

**Tech Stack:** Python 3.11 / FastAPI backend (`backend/pqs/`, `backend/routers/routing.py`, `backend/pedestrian_graph.py`, `backend/comfort_router_v2.py`), Swift 5.9 / SwiftUI iOS (`FeatureGate.swift`, `AppState.swift`, `RoutePreviewView.swift`, `BrightMapsAPI.swift`).

---

## Codebase facts this plan relies on (verified 2026-08-03, before writing this plan)

1. **Current scoring has no surface/incline signal at all.** `backend/pqs/scoring.py::aggregate_route_pqs` takes `tier_lengths: Sequence[tuple[int, float]]` and computes `weighted = sum(TIER_BASE_POINTS[t] * length for t, length in tier_lengths)` — LTS tier is the only input. This task changes that tuple shape.
2. **`backend/pqs/lts.py` is the shape to mirror.** Pure functions, `Mode = Literal["walk", "bike"]`, frozen dataclass result, no I/O. `backend/pqs/surface.py` and `backend/pqs/incline.py` should look like siblings of this file.
3. **`osm_ways` already has `surface` and `smoothness` columns** (spec §2.5 item 2) — no ingestion work needed. `fetch_osm_ways_corridor_postgis` (used by the Google seam) already returns way dicts with a `tags` key holding the full jsonb, same as what `classify_lts` already reads.
4. **Google seam elevation is already fetched before the PQS block runs**, for a different purpose (the route's displayed elevation profile). In `backend/routers/routing.py::_complete_route_enrichment`, `elevation_tasks` are created at line ~1435, gathered at ~1461, and the per-route result lands in `elev` (a dict with an `elevations: list[float]` key — sampled along the polyline, evenly spaced, length matches `sample_count`, default 50) by line ~1529, **before** the existing PQS block (`pqs_ways, pqs_crossings = await asyncio.gather(...)` around line ~1616). Read the current PQS block in full before touching it — Phase 2 already extended it twice; line numbers above are approximate and will have drifted.
5. **Graph seam elevation is already baked per edge.** `pedestrian_graph.py`'s `GraphArrays` (or equivalent CSR container) has `edge_elevation_gain_m: np.ndarray` and `edge_length_m: np.ndarray`, populated by `enrich_elevation(slug)` (called from `main.py` at startup after graph load). `edge_elevation_gain_m[i]` is `max(0, elevation[to_node] - elevation[from_node])` — uphill-only, zero on downhill/flat, which is exactly what an incline *penalty* wants (spec §4.2 only penalizes climbing). Grade fraction for an edge is `edge_elevation_gain_m[i] / edge_length_m[i]`.
6. **The per-edge tag classification entry point already exists and is the right place to add surface classification.** Search `pedestrian_graph.py` for the function that returns a dict containing `"lts_tier": classify_lts(tags, mode="walk").tier` and `"lts_tier_bike": classify_lts(tags, mode="bike").tier` (added in Phase 1, comment reads "Additive metadata — same classifier the Google corridor seam uses"). Add `pqs_surface_mod_walk`/`pqs_surface_mod_bike` right next to those two lines, same function, same `tags` variable already in scope.
7. **The CSR array loader has an established stale-graph-degradation pattern**, used for `lts_tier`: old cached/serialized graphs built before a field existed get a sentinel (`-1` for `lts_tier`, read back as `None` by the consumer) rather than crashing or silently defaulting to a wrong value. New surface-mod fields must follow the same pattern (sentinel that a fresh scoring pass can recognize as "unknown, treat as neutral" — for a float multiplier field, `1.0` doubles as both "neutral surface" and "not yet computed," which is the same honest-degradation outcome the crossings/LTS code already accepts elsewhere in this codebase, so no separate sentinel value is needed here — just default fill old arrays with `1.0`).
8. **`_graph_route_path_quality` (in `routing.py`) already reads the per-edge dict this task extends.** It does `data = min(candidates, key=...)` to pick one edge dict, then reads `data.get("lts_tier_bike")`/`data.get("lts_tier")`. The same `data` dict will carry the new surface fields and already has `length_m`/`elevation_gain_m`-equivalent info (confirm the exact key — `edge_data`'s per-edge dict may name it differently than the raw CSR array; read `CityGraphFacade.get_edge_data` or equivalent before assuming the key name).
9. **`ShadedRouteRequest` (in `backend/deps.py`) already has near-identical precedent fields**: `max_grade_percent: Optional[float]` and `avoid_busy_intersections: bool`, both **not** Pro-gated at the request-model level (gating happens elsewhere, likely client-side via FeatureGate before the toggle is even shown, or server-side via `is_pro` threaded separately — check `RoutePreviewView.swift`'s existing `avoidBusyIntersections` toggle for whether it's wrapped in a `FeatureGate.isEnabled(...)` check; mirror whatever that file actually does, don't guess). Do **not** reuse `max_grade_percent` itself — it drives a pre-existing, separate CPCS-era elevation-gain penalty (`_max_grade_percent()` helper, `routing.py:370`) unrelated to PQS's new incline_mod. New fields are `avoid_gravel: bool = False` and `avoid_steep_grades: bool = False`.
10. **`comfort_router_v2.py`'s `_edge_discomfort` reads `weights["surface"]` and `weights["elevation"]`** (both real, both live, both already applied to A* edge cost — confirmed by reading `_edge_discomfort` in full). The `weights` dict `_try_graph_router` passes to `find_comfort_paths` comes from the `comfort_weights` parameter, sourced from `get_user_weights` (CPCS profile, **different key namespace** — it has `shade`/`safety`/`noise`/`aqi`/`green_space`/`infrastructure`/`crowd_density`, not `surface`/`elevation`). **Do not thread avoidance preferences through `comfort_weights`.** Instead, at the `_try_graph_router` call site, build a small local override merged on top of whatever `comfort_weights` already resolves to, e.g. `effective_weights = {**comfort_weights, "surface": BOOSTED if req.avoid_gravel else comfort_weights.get("surface", DEFAULT), "elevation": BOOSTED if req.avoid_steep_grades else comfort_weights.get("elevation", DEFAULT)}` — read the exact current call site before writing this; the sketch here is a behavior contract, not literal code to paste.
11. **iOS precedent for a route-option toggle is `avoidBusyIntersections`, not a Settings screen.** It lives in `AppState.swift` (a stored property), is rendered as a `Toggle` inside `RoutePreviewView.swift` (~line 1612, inside a route-options section), and is threaded through **several overloaded functions** in `BrightMapsAPI.swift` (search `avoidBusyIntersections` — it appears as a default parameter in at least 4 overloads before landing in the raw JSON request dict as `"avoid_busy_intersections": avoidBusyIntersections`). New toggles follow this exact shape, not the `UserPreferencesManager`/`comfortPreferences` CPCS-slider pattern (that system is explicitly a different, sibling system per spec framing — do not add PQS avoidance toggles to it).

---

### Task 1: Surface classifier (`backend/pqs/surface.py`)

**Files:**
- Create: `backend/pqs/surface.py`
- Test: `tests/test_pqs_surface.py`

- [ ] **Step 1: Write the failing tests.**

```python
"""Surface modifier classifier — spec §4.2. Pure, mode-aware, no I/O,
mirrors backend.pqs.lts's shape exactly."""
from backend.pqs.surface import surface_modifier

def test_paved_family_is_neutral_both_modes():
    assert surface_modifier({"surface": "asphalt"}, mode="walk") == 1.0
    assert surface_modifier({"surface": "concrete"}, mode="bike") == 1.0
    assert surface_modifier({"surface": "paved"}, mode="walk") == 1.0

def test_gravel_compacted_penalized_more_for_bike():
    walk = surface_modifier({"surface": "gravel"}, mode="walk")
    bike = surface_modifier({"surface": "gravel"}, mode="bike")
    assert walk == 0.9
    assert bike == 0.75
    assert surface_modifier({"surface": "compacted"}, mode="walk") == 0.9

def test_dirt_ground_sand_penalized_more_for_bike():
    assert surface_modifier({"surface": "dirt"}, mode="walk") == 0.8
    assert surface_modifier({"surface": "dirt"}, mode="bike") == 0.55
    assert surface_modifier({"surface": "ground"}, mode="walk") == 0.8
    assert surface_modifier({"surface": "sand"}, mode="bike") == 0.55

def test_unknown_surface_is_neutral():
    assert surface_modifier({}, mode="walk") == 1.0
    assert surface_modifier({"surface": "unknown"}, mode="bike") == 1.0
    assert surface_modifier({"highway": "residential"}, mode="walk") == 1.0

def test_result_is_case_insensitive():
    assert surface_modifier({"surface": "GRAVEL"}, mode="walk") == 0.9

def test_smoothness_can_only_worsen_a_paved_surface_not_improve_unpaved():
    # smoothness=bad on paved asphalt should read as slightly worse than
    # a perfect paved surface, but never override the categorical dirt/gravel
    # penalty upward — smoothness is a secondary signal, surface category
    # is primary.
    good = surface_modifier({"surface": "asphalt", "smoothness": "excellent"}, mode="bike")
    bad = surface_modifier({"surface": "asphalt", "smoothness": "very_bad"}, mode="bike")
    assert good == 1.0
    assert bad < good
    assert bad >= 0.85  # a bad-smoothness paved road is still much better than gravel (0.75 bike)
```

- [ ] **Step 2: Run to verify failure**

Run: `.venv/bin/python -m pytest tests/test_pqs_surface.py -v`
Expected: FAIL (`ModuleNotFoundError: No module named 'backend.pqs.surface'`)

- [ ] **Step 3: Implement**

```python
"""Surface-quality modifier — spec §4.2. Pure functions, mode-aware,
no I/O — mirrors backend.pqs.lts's shape so both routing seams can
share one classifier the same way they already share LTS."""
from __future__ import annotations
from typing import Literal

Mode = Literal["walk", "bike"]

_PAVED = {"paved", "asphalt", "concrete", "concrete:plates", "concrete:lanes",
          "paving_stones", "sett", "cobblestone", "metal", "wood"}
_GRAVEL_COMPACTED = {"gravel", "compacted", "fine_gravel"}
_DIRT_GROUND_SAND = {"dirt", "ground", "earth", "sand", "mud", "grass"}

_MOD_GRAVEL = {"walk": 0.9, "bike": 0.75}
_MOD_DIRT = {"walk": 0.8, "bike": 0.55}

_SMOOTHNESS_PENALTY = {
    "excellent": 0.0, "good": 0.0, "intermediate": 0.02,
    "bad": 0.06, "very_bad": 0.10, "horrible": 0.10, "very_horrible": 0.10, "impassable": 0.10,
}


def surface_modifier(tags: dict, *, mode: Mode) -> float:
    surface = str(tags.get("surface") or "").lower()
    if surface in _GRAVEL_COMPACTED:
        return _MOD_GRAVEL[mode]
    if surface in _DIRT_GROUND_SAND:
        return _MOD_DIRT[mode]
    # Paved or unknown: neutral base, optionally shaded down by smoothness.
    base = 1.0
    smoothness = str(tags.get("smoothness") or "").lower()
    penalty = _SMOOTHNESS_PENALTY.get(smoothness, 0.0)
    return round(max(0.85, base - penalty), 3)
```

- [ ] **Step 4: Run to verify pass**

Run: `.venv/bin/python -m pytest tests/test_pqs_surface.py -v`
Expected: all PASS

- [ ] **Step 5: Commit**

```bash
git add backend/pqs/surface.py tests/test_pqs_surface.py
git commit -m "Add PQS surface-quality modifier classifier

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 2: Incline modifier (`backend/pqs/incline.py`)

**Files:**
- Create: `backend/pqs/incline.py`
- Test: `tests/test_pqs_incline.py`

- [ ] **Step 1: Write the failing tests.**

```python
"""Incline modifier — spec §4.2. walk penalty starts at 8% grade, bike at
4%; linear down to x0.6 at walk>=15% / bike>=10%. Pure, mode-aware."""
from backend.pqs.incline import incline_modifier

def test_flat_and_downhill_are_neutral():
    assert incline_modifier(0.0, mode="walk") == 1.0
    assert incline_modifier(-5.0, mode="bike") == 1.0

def test_below_threshold_is_neutral():
    assert incline_modifier(5.0, mode="walk") == 1.0   # walk threshold is 8%
    assert incline_modifier(3.0, mode="bike") == 1.0    # bike threshold is 4%

def test_at_or_above_cap_grade_hits_floor():
    assert incline_modifier(15.0, mode="walk") == 0.6
    assert incline_modifier(20.0, mode="walk") == 0.6   # clamps, doesn't go below floor
    assert incline_modifier(10.0, mode="bike") == 0.6
    assert incline_modifier(25.0, mode="bike") == 0.6

def test_linear_interpolation_between_threshold_and_cap():
    # walk: 8% -> 1.0, 15% -> 0.6, midpoint 11.5% -> ~0.8
    mid = incline_modifier(11.5, mode="walk")
    assert 0.75 < mid < 0.85
    # bike: 4% -> 1.0, 10% -> 0.6, midpoint 7% -> ~0.8
    mid_bike = incline_modifier(7.0, mode="bike")
    assert 0.75 < mid_bike < 0.85

def test_never_below_floor_for_extreme_grade():
    assert incline_modifier(90.0, mode="walk") == 0.6
```

- [ ] **Step 2: Run to verify failure**

Run: `.venv/bin/python -m pytest tests/test_pqs_incline.py -v`
Expected: FAIL

- [ ] **Step 3: Implement**

```python
"""Incline modifier — spec §4.2. Grade-based penalty, mode-aware. Pure,
no I/O. Input is a signed grade percentage (negative = downhill); only
uphill grade is penalized, matching how both seams source their grade
data (Google: elevation-profile deltas; graph: baked uphill-only
edge_elevation_gain_m)."""
from __future__ import annotations
from typing import Literal

Mode = Literal["walk", "bike"]

_THRESHOLD_PCT = {"walk": 8.0, "bike": 4.0}
_CAP_PCT = {"walk": 15.0, "bike": 10.0}
_FLOOR_MOD = 0.6


def incline_modifier(grade_pct: float, *, mode: Mode) -> float:
    grade = max(0.0, grade_pct)  # downhill never penalized
    threshold, cap = _THRESHOLD_PCT[mode], _CAP_PCT[mode]
    if grade <= threshold:
        return 1.0
    if grade >= cap:
        return _FLOOR_MOD
    frac = (grade - threshold) / (cap - threshold)
    return round(1.0 - frac * (1.0 - _FLOOR_MOD), 3)
```

- [ ] **Step 4: Run to verify pass**

Run: `.venv/bin/python -m pytest tests/test_pqs_incline.py -v`
Expected: all PASS

- [ ] **Step 5: Commit**

```bash
git add backend/pqs/incline.py tests/test_pqs_incline.py
git commit -m "Add PQS incline modifier

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 3: Rework `aggregate_route_pqs` to a per-segment-modifier model

**Files:**
- Modify: `backend/pqs/scoring.py`
- Modify: `tests/test_pqs_scoring.py` (or wherever the current `aggregate_route_pqs` unit tests live — grep `aggregate_route_pqs` across `tests/` first; update every call site, do not leave a stale duplicate test file)
- Modify (signature-only, logic unchanged for now): every current caller of `aggregate_route_pqs` — grep `aggregate_route_pqs(` across `backend/` and `tests/` before starting. As of Phase 2 close-out this is: `backend/pqs/corridor.py::evaluate_polyline`, `backend/routers/routing.py::_graph_route_path_quality`, and their respective tests. Tasks 4-7 later in this plan will feed real surface/incline data into these call sites — this task only changes the shape and updates callers to pass neutral `1.0, 1.0` for the two new fields so nothing regresses yet.

This is a deliberate two-step split: Task 3 changes the aggregation math and proves it with unit tests in isolation; Tasks 4-7 wire real per-segment surface/incline data through each seam. Don't try to do both at once — if Task 3's tests pass with neutral modifiers, the route-level score for every existing golden-route test stays byte-identical (neutral multipliers are no-ops), which is exactly the regression check you want before touching seam integration.

- [ ] **Step 1: Read first.** Read the current `backend/pqs/scoring.py` in full, and every existing call site of `aggregate_route_pqs` (both production and test) before editing.

- [ ] **Step 2: Update `aggregate_route_pqs`'s tests for the new tuple shape.**

Find the existing test file (likely `tests/test_pqs_scoring.py`; if the tests live inline somewhere else, move them to this canonical location). Replace every `tier_lengths` argument built as `[(tier, length), ...]` with the new 4-tuple shape `[(tier, length, surface_mod, incline_mod), ...]`. Add these new cases:

```python
def test_neutral_modifiers_match_old_tier_only_behavior():
    # (tier, length, surface_mod=1.0, incline_mod=1.0) must reproduce
    # the exact score a pure tier-length-weighted average would give.
    segments = [(1, 500.0, 1.0, 1.0), (3, 500.0, 1.0, 1.0)]
    result = aggregate_route_pqs(segments, matched_m=1000.0, total_m=1000.0)
    # tier 1 -> 100, tier 3 -> 45, even split -> 72.5 -> rounds to 72 or 73
    assert result.score in (72, 73)

def test_surface_modifier_pulls_score_down():
    clean = aggregate_route_pqs([(1, 1000.0, 1.0, 1.0)], matched_m=1000.0, total_m=1000.0)
    gravel = aggregate_route_pqs([(1, 1000.0, 0.75, 1.0)], matched_m=1000.0, total_m=1000.0)
    assert gravel.score < clean.score

def test_incline_modifier_pulls_score_down():
    flat = aggregate_route_pqs([(1, 1000.0, 1.0, 1.0)], matched_m=1000.0, total_m=1000.0)
    steep = aggregate_route_pqs([(1, 1000.0, 1.0, 0.6)], matched_m=1000.0, total_m=1000.0)
    assert steep.score < flat.score

def test_modifiers_never_push_score_above_tier_ceiling():
    # Modifiers are <=1.0 by construction in both classifiers, but this
    # guards the aggregation math itself against a future classifier bug
    # that emits >1.0 — the aggregate must never invent comfort that
    # wasn't in the tier.
    result = aggregate_route_pqs([(1, 1000.0, 1.0, 1.0)], matched_m=1000.0, total_m=1000.0)
    assert result.score <= 100
```

- [ ] **Step 3: Run to verify failure**

Run: `.venv/bin/python -m pytest tests/test_pqs_scoring.py -v`
Expected: FAIL (old 2-tuple call sites and the new 4-tuple tests both break against the current implementation — that's fine, Step 4 fixes both)

- [ ] **Step 4: Implement the new aggregation.**

```python
"""Aggregate per-segment LTS tiers + surface/incline modifiers into a
route-level 0-100 PQS. Crossing caps are min'd in, never averaged
(spec §4.3). Coverage guard mirrors the shade honesty rule: thin
matching produces null, never a confident number."""
from __future__ import annotations
from dataclasses import dataclass
from typing import Optional, Sequence

TIER_BASE_POINTS = {1: 100.0, 2: 75.0, 3: 45.0, 4: 15.0}
MIN_COVERAGE_FRACTION = 0.60


@dataclass(frozen=True)
class RoutePQS:
    score: Optional[int]
    confidence: str          # "verified" | "partial" | "unavailable"
    coverage_fraction: float


def aggregate_route_pqs(
    segments: Sequence[tuple[int, float, float, float]],  # (tier, length_m, surface_mod, incline_mod)
    *,
    matched_m: float,
    total_m: float,
    crossing_caps: Sequence[float] = (),
) -> RoutePQS:
    coverage = (matched_m / total_m) if total_m > 0 else 0.0
    if coverage < MIN_COVERAGE_FRACTION or not segments:
        return RoutePQS(None, "unavailable", round(coverage, 3))
    weighted = sum(
        TIER_BASE_POINTS[tier] * surface_mod * incline_mod * length
        for tier, length, surface_mod, incline_mod in segments
    )
    length_sum = sum(length for _, length, _, _ in segments)
    score = weighted / length_sum if length_sum else 0.0
    score = min(score, 100.0)
    if crossing_caps:
        score = min(score, min(crossing_caps))
    confidence = "verified" if coverage >= 0.85 else "partial"
    return RoutePQS(int(round(score)), confidence, round(coverage, 3))
```

- [ ] **Step 5: Update production call sites to the new shape (neutral modifiers for now).**

In `backend/pqs/corridor.py::evaluate_polyline`, the `tier_lengths` list built from `tier_lengths_map` becomes a `segments` list of `(tier, length, 1.0, 1.0)` tuples instead of `(tier, length)` — this task does not yet compute real modifiers here (Task 4 does). Similarly in `backend/routers/routing.py::_graph_route_path_quality`, the `tier_lengths` passed to `aggregate_route_pqs` becomes 4-tuples with neutral `1.0, 1.0` placeholders (Task 7 makes these real). Keep `CorridorResult.tier_lengths` itself as the existing `(tier, length)` 2-tuple shape if `pqs_detail`/other consumers still expect that — check `backend/pqs/strings.py::pqs_detail`'s signature before deciding; if it destructures 2-tuples, either keep a separate 2-tuple `tier_lengths` field on `CorridorResult` alongside the new 4-tuple `segments` used only for scoring, or feed `pqs_detail` a stripped-down view. Don't break the detail-string call sites — run `tests/test_pqs_crossing_callout.py` and `tests/test_pqs_response_contract.py` after this step to confirm.

- [ ] **Step 6: Run full targeted test set**

Run: `.venv/bin/python -m pytest tests/test_pqs_scoring.py tests/test_pqs_corridor.py tests/test_pqs_graph_seam.py tests/test_pqs_seam_agreement.py tests/test_pqs_crossing_callout.py tests/test_pqs_response_contract.py -v`
Expected: all PASS. Scores must be byte-identical to pre-Task-3 values everywhere (neutral modifiers are no-ops) — if any existing golden-route assertion changes, something in Step 5 introduced a real (not neutral) modifier value; fix it, this task must be score-neutral.

- [ ] **Step 7: Commit**

```bash
git add backend/pqs/scoring.py backend/pqs/corridor.py backend/routers/routing.py tests/test_pqs_scoring.py
git commit -m "Rework PQS aggregation to a per-segment surface/incline modifier model

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 4: Google seam — real surface + incline modifiers in `evaluate_polyline`

**Files:**
- Modify: `backend/pqs/corridor.py`
- Modify: `tests/test_pqs_corridor.py`

- [ ] **Step 1: Read first.** Read the current `evaluate_polyline` (post-Task-3) in full, including `_nearest_way_tier` and the step-matching loop. Read `backend/pqs/surface.py` and `backend/pqs/incline.py` (Tasks 1-2) for their exact signatures.

- [ ] **Step 2: Write failing tests** in `tests/test_pqs_corridor.py` (append; reuse the file's existing `ROUTE`/way fixtures where possible, matching its established style):

```python
def test_gravel_way_scores_lower_than_paved_of_same_tier():
    # Build two single-way corridors, identical LTS tier (residential,
    # low speed -> tier 1), one paved one gravel. Gravel route's PQS
    # score must be strictly lower.
    paved_ways = [{"id": 1, "tags": {"highway": "residential", "surface": "asphalt"},
                   "geometry": [{"lat": ROUTE[0][0], "lon": ROUTE[0][1]},
                                {"lat": ROUTE[-1][0], "lon": ROUTE[-1][1]}]}]
    gravel_ways = [{"id": 1, "tags": {"highway": "residential", "surface": "gravel"},
                    "geometry": [{"lat": ROUTE[0][0], "lon": ROUTE[0][1]},
                                 {"lat": ROUTE[-1][0], "lon": ROUTE[-1][1]}]}]
    paved = evaluate_polyline(ROUTE, paved_ways, mode="walk")
    gravel = evaluate_polyline(ROUTE, gravel_ways, mode="walk")
    assert gravel.pqs.score < paved.pqs.score

def test_elevations_none_falls_back_to_neutral_incline():
    ways = [{"id": 1, "tags": {"highway": "residential"},
             "geometry": [{"lat": ROUTE[0][0], "lon": ROUTE[0][1]},
                          {"lat": ROUTE[-1][0], "lon": ROUTE[-1][1]}]}]
    with_none = evaluate_polyline(ROUTE, ways, mode="walk", elevations_m=None)
    without_arg = evaluate_polyline(ROUTE, ways, mode="walk")
    assert with_none.pqs.score == without_arg.pqs.score

def test_steep_elevation_profile_scores_lower_than_flat():
    ways = [{"id": 1, "tags": {"highway": "residential"},
             "geometry": [{"lat": ROUTE[0][0], "lon": ROUTE[0][1]},
                          {"lat": ROUTE[-1][0], "lon": ROUTE[-1][1]}]}]
    flat = evaluate_polyline(ROUTE, ways, mode="walk", elevations_m=[10.0] * len(ROUTE))
    climb = list(range(0, len(ROUTE) * 20, 20))[: len(ROUTE)]  # steep steady climb
    steep = evaluate_polyline(ROUTE, ways, mode="walk", elevations_m=[float(e) for e in climb])
    assert steep.pqs.score < flat.pqs.score
```

Check the existing `ROUTE` fixture's actual point spacing/length before trusting these numbers produce a >8% grade — adjust the synthetic elevation delta if needed so the "steep" case is unambiguously above the walk threshold from Task 2. This is a behavior contract, not literal code — get it passing honestly, don't fudge the assertion to match whatever the implementation happens to produce.

- [ ] **Step 3: Run to verify failure**

Run: `.venv/bin/python -m pytest tests/test_pqs_corridor.py -v -k "gravel or elevation or steep"`
Expected: FAIL (`TypeError: unexpected keyword argument 'elevations_m'`)

- [ ] **Step 4: Implement.** Extend `evaluate_polyline`'s signature with `elevations_m: Optional[Sequence[float]] = None` (keyword-only, default `None` so all Phase 1/2 call sites keep working unchanged — same backward-compatible-by-default pattern used for `is_pro`/`crossing_street_name` in Phase 2's `pqs_detail`). Inside the step-matching loop:

- For surface: alongside the existing `_nearest_way_tier` lookup, also look up the matched way's `tags` dict (you already have `tiers_by_id` keyed by way id from `classify_lts`; add a parallel `surface_mods_by_id = {w["id"]: surface_modifier(w.get("tags") or {}, mode=mode) for w in ways}` and thread the matched way id — not just its tier — out of `_nearest_way_tier`, or refactor it to return `(tier, way_id)` so both lookups share the same nearest-way computation instead of running the distance search twice).
- For incline: if `elevations_m` is provided and its length is reasonable relative to the polyline, compute a per-step grade by interpolating the elevation series across the polyline's cumulative distance (the elevation series is evenly spaced by *sample index*, not by matched distance — map each step's midpoint fractional position along the total route length to the corresponding fractional index in `elevations_m`, linearly interpolate between the two nearest elevation samples, then compute local grade as `(elev_ahead - elev_behind) / distance_between_them * 100`). If `elevations_m` is `None` or empty, `incline_mod` is `1.0` for every step (neutral — same honest-degradation posture as an unmatched way).
- Build the `segments: list[tuple[int, float, float, float]]` list (tier, length, surface_mod, incline_mod) instead of the old 2-tuple list, and pass it to `aggregate_route_pqs`.
- `CorridorResult.tier_lengths` (used by `pqs_detail`) stays whatever 2-tuple shape Task 3 decided to preserve for it — don't change its consumers in this task.

- [ ] **Step 5: Run to verify pass**

Run: `.venv/bin/python -m pytest tests/test_pqs_corridor.py -v`
Expected: all PASS, including pre-existing Phase 1/2 tests in this file (unaffected — `elevations_m` defaults to `None`).

- [ ] **Step 6: Commit**

```bash
git add backend/pqs/corridor.py tests/test_pqs_corridor.py
git commit -m "Compute real surface and incline modifiers in the Google-seam PQS evaluator

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 5: Wire elevation data into the Google-seam call site

**Files:**
- Modify: `backend/routers/routing.py`

- [ ] **Step 1: Read first.** Read `_complete_route_enrichment` in full — specifically the elevation fetch/normalize block (`elev = ...` through `elev = _ensure_elevation_profile(...)`) and the PQS block immediately after it (both already exist per-route, in the same per-route `for index, route in enumerate(routes):` loop — confirm the PQS block runs *after* `elev` is fully normalized in the current code; Phase 2 left them in that order but verify before relying on it).

- [ ] **Step 2:** At the `evaluate_polyline_with_crossings(pqs_coords, pqs_ways, pqs_crossings, mode=pqs_mode)` call site, add the elevation series: `elevations_m=(elev or {}).get("elevations")`. Since `evaluate_polyline_with_crossings` forwards to `evaluate_polyline` internally (it calls it as `base = evaluate_polyline(polyline, ways, mode=mode, leg_split_m=leg_split_m)`), extend `evaluate_polyline_with_crossings`'s own signature the same way (keyword-only `elevations_m: Optional[Sequence[float]] = None`) and pass it straight through to its internal `evaluate_polyline` call. This is a one-line addition to that function plus the call-site change in `routing.py` — do not duplicate the elevation-interpolation logic here, it lives entirely in Task 4's `evaluate_polyline`.

- [ ] **Step 3:** No new test file needed for this task alone — it's pure wiring. Extend `tests/test_pqs_corridor.py`'s crossing tests (or add one alongside Task 4's new tests) to confirm `evaluate_polyline_with_crossings(..., elevations_m=[...])` produces a lower score than the same call without `elevations_m` when the synthetic elevation profile is steep, proving the parameter actually reaches the inner call:

```python
def test_with_crossings_forwards_elevations_to_incline_modifier():
    ways = [{"id": 1, "tags": {"highway": "residential"},
             "geometry": [{"lat": ROUTE[0][0], "lon": ROUTE[0][1]},
                          {"lat": ROUTE[-1][0], "lon": ROUTE[-1][1]}]}]
    flat = evaluate_polyline_with_crossings(ROUTE, ways, [], mode="walk", elevations_m=[10.0] * len(ROUTE))
    climb = [float(e) for e in range(0, len(ROUTE) * 20, 20)][: len(ROUTE)]
    steep = evaluate_polyline_with_crossings(ROUTE, ways, [], mode="walk", elevations_m=climb)
    assert steep.pqs.score < flat.pqs.score
```

- [ ] **Step 4: Run**

Run: `.venv/bin/python -m pytest tests/test_pqs_corridor.py -v`
Expected: all PASS

- [ ] **Step 5: Full regression, twice**

Run: `.venv/bin/python -m pytest tests/ -q --ignore=tests/test_cache.py` twice, compare failing test IDs against the established 17-failure baseline (aqi, crime_pittsburgh, elevation, feedback, green_scorer, lighting_scorer, perf_budget, phase45_platform, surface_scorer, traffic_speed_scorer). No new failures.

- [ ] **Step 6: Commit**

```bash
git add backend/routers/routing.py backend/pqs/corridor.py tests/test_pqs_corridor.py
git commit -m "Feed the already-fetched elevation profile into Google-seam PQS scoring

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 6: Graph seam — bake surface modifiers per edge

**Files:**
- Modify: `backend/pedestrian_graph.py`
- Test: `tests/test_pedestrian_graph.py` (or wherever the existing `lts_tier` edge-baking tests live — grep `lts_tier` across `tests/` first and extend that same file)

- [ ] **Step 1: Read first.** Read the full tag-classification function that currently returns `{"lts_tier": ..., "lts_tier_bike": ...}` (search for that exact dict literal). Read the `GraphArrays` (or equivalent) dataclass definition to see the full list of `edge_*` array fields and their dtypes. Read both the NetworkX-graph-building path (`edge_lts_tier: List[int] = []` ... `.append(...)`) and the CSR-array-serialization/load path (search for where `edge_lts_tier=np.array(...)` is constructed in at least two places — a fresh-build path and a load-from-cache path, per the earlier investigation in this session; both need the new field). Read `CityGraphFacade.get_edge_data` (or equivalent) to see how the per-edge dict handed to `routing.py` is assembled from the arrays, and how the existing `lts_tier=-1` sentinel gets translated to `None` for callers.

- [ ] **Step 2: Write failing tests.** Add to the existing edge-baking test file (mirror its established style/fixtures exactly — read a couple of its current `lts_tier`-related tests first):

```python
def test_gravel_way_bakes_lower_pqs_surface_mod_than_paved():
    # Build (or reuse the file's existing helper for building) a tiny
    # synthetic graph with one gravel-tagged way and one paved-tagged way,
    # same highway class. Assert the gravel edge's baked
    # pqs_surface_mod_walk is lower than the paved edge's.
    ...

def test_missing_surface_tag_bakes_neutral_modifier():
    # A way with highway=residential and no surface tag at all bakes
    # pqs_surface_mod_walk == pqs_surface_mod_bike == 1.0.
    ...

def test_old_cached_graph_without_surface_field_defaults_neutral():
    # Load path (or its equivalent stale-graph simulation, matching
    # however the existing lts_tier=-1 sentinel test does this) must
    # default pqs_surface_mod_walk/bike to 1.0, not crash and not None.
    ...
```

Write these against the file's actual existing fixture-building helpers — do not invent a new graph-construction pattern if one already exists in this test file (it almost certainly does, given `lts_tier`'s tests already needed one).

- [ ] **Step 3: Run to verify failure**

Run against the specific new test names — expect `AttributeError`/`KeyError` depending on where the field is first read.

- [ ] **Step 4: Implement.**

- In the tag-classification function (Step 1's target): add
  ```python
  "pqs_surface_mod_walk": surface_modifier(tags, mode="walk"),
  "pqs_surface_mod_bike": surface_modifier(tags, mode="bike"),
  ```
  right next to the existing `lts_tier`/`lts_tier_bike` lines, importing `surface_modifier` from `backend.pqs.surface`.
- Add `edge_pqs_surface_mod_walk: np.ndarray` and `edge_pqs_surface_mod_bike: np.ndarray` (both `float32[E]`) to the arrays dataclass, next to `edge_lts_tier`/`edge_lts_tier_bike`.
- In both the fresh-build and load-from-cache array-construction code paths, append to the corresponding Python lists (default `1.0` when the source dict lacks the key — for the *load* path specifically, this is exactly the stale-graph-degradation case from Step 1's research; the field simply won't be in `data` for graphs cached before this task, and `data.get("pqs_surface_mod_walk", 1.0)` degrades to neutral automatically without needing a `-1`-style out-of-band sentinel, since `1.0` is already the correct "unknown/neutral" value for a multiplier).
- In `CityGraphFacade.get_edge_data` (or wherever the per-edge dict is assembled for `routing.py` to consume), add `"pqs_surface_mod_walk": float(arrays.edge_pqs_surface_mod_walk[edge_idx])` and the bike equivalent, next to the existing `"lts_tier": ...` line.

- [ ] **Step 5: Run to verify pass**

Run the new tests plus the full existing edge-baking test file. All PASS. Also run `tests/test_pqs_graph_seam.py` and `tests/test_pqs_seam_agreement.py` to confirm nothing in the existing graph-seam PQS path broke (it shouldn't — this task only adds fields, Task 7 is what consumes them).

- [ ] **Step 6: Commit**

```bash
git add backend/pedestrian_graph.py tests/test_pedestrian_graph.py
git commit -m "Bake PQS surface modifiers per graph edge

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 7: Graph seam — consume surface + incline modifiers in `_graph_route_path_quality`

**Files:**
- Modify: `backend/routers/routing.py`
- Modify: `tests/test_pqs_graph_seam.py`

- [ ] **Step 1: Read first.** Read the current `_graph_route_path_quality` in full (post-Task-3, which changed its `aggregate_route_pqs` call to expect 4-tuples with neutral placeholders). Confirm the per-edge `data` dict now carries `pqs_surface_mod_walk`/`pqs_surface_mod_bike` (Task 6) and whatever key names the edge's length and elevation-gain (grade source) actually use in this dict — do not assume `edge_elevation_gain_m`/`edge_length_m` verbatim; those are the *array* field names, the per-edge *dict* handed to this function may use shorter keys like `"length_m"`/`"elevation_gain_m"` (the existing code already reads `data.get("length_m")`, confirming the dict uses the short form — check whether an elevation-gain key already exists on this dict at all, since Step 1's earlier codebase-facts section only confirmed the *array* has it, not that `get_edge_data` currently surfaces it to callers; if it doesn't, add `"elevation_gain_m": float(arrays.edge_elevation_gain_m[edge_idx])` to `get_edge_data`'s per-edge dict as part of this task, following the exact same pattern as the surface fields added in Task 6).

- [ ] **Step 2:** In the per-edge loop where `segments_raw.append((tier, length_m))` currently happens (post-Task-3 shape), compute:
  ```python
  surface_mod = float(data.get("pqs_surface_mod_bike" if mode == "bike" else "pqs_surface_mod_walk") or 1.0)
  elevation_gain_m = float(data.get("elevation_gain_m") or 0.0)
  grade_pct = (elevation_gain_m / length_m * 100.0) if length_m > 0 else 0.0
  incline_mod = incline_modifier(grade_pct, mode=("bike" if mode == "bike" else "walk"))
  ```
  and append `(tier, length_m, surface_mod, incline_mod)` instead of the Task-3 neutral placeholder. Import `incline_modifier` from `backend.pqs.incline`.

- [ ] **Step 3: Write failing tests** in `tests/test_pqs_graph_seam.py`, mirroring its existing fixture-building pattern (the `nx.MultiDiGraph` → `arrays_from_nx_graph` → `CityGraphFacade` pattern established in Phase 2's `test_graph_seam_applies_crossing_severity_cap`):

```python
def test_graph_seam_gravel_edge_scores_lower_than_paved(...):
    # Two-edge synthetic graph, identical LTS tier and length, one edge
    # tagged surface=gravel, the other unset. Route through the gravel
    # edge must score lower than the equivalent paved route.
    ...

def test_graph_seam_steep_edge_scores_lower_than_flat(...):
    # Two-edge synthetic graph where one edge's elevation_gain_m/length_m
    # ratio exceeds the walk incline threshold (>8%) and the other is
    # flat (elevation_gain_m=0). Route through the steep edge scores lower.
    ...
```

Build these against the file's real existing helpers — read a full existing test in this file first and copy its graph-construction shape exactly.

- [ ] **Step 4: Run to verify failure, then implement, then verify pass**

Run: `.venv/bin/python -m pytest tests/test_pqs_graph_seam.py -v` (fails first, then passes after Step 2's implementation lands).

- [ ] **Step 5: Full regression, twice**

`.venv/bin/python -m pytest tests/ -q --ignore=tests/test_cache.py`, twice, compare against the known baseline.

- [ ] **Step 6: Commit**

```bash
git add backend/routers/routing.py tests/test_pqs_graph_seam.py
git commit -m "Consume surface and incline modifiers in the graph-seam PQS evaluation

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 8: Pro avoidance preferences (backend request fields + graph-seam weight boost + iOS toggles)

**Files:**
- Modify: `backend/deps.py` (`ShadedRouteRequest`)
- Modify: `backend/routers/routing.py` (`_try_graph_router` call site)
- Modify: `ios-native/BrightMaps/BrightMaps v2/FeatureGate.swift`
- Modify: `ios-native/BrightMaps/BrightMaps v2/AppState.swift`
- Modify: `ios-native/BrightMaps/BrightMaps v2/Views/RoutePreviewView.swift`
- Modify: `ios-native/BrightMaps/BrightMaps v2/BrightMapsAPI.swift`
- Test: `tests/test_pqs_avoidance_weights.py`

This task has real architectural judgment calls flagged inline — read the "Codebase facts" section items 9-11 above before starting, they document exactly what precedent to follow and what NOT to reuse.

- [ ] **Step 1: Read first.** Read `ShadedRouteRequest` in full (`backend/deps.py`). Read `_try_graph_router`'s current call to `find_comfort_paths`/wherever `comfort_weights` is passed as `weights=` (search `comfort_weights` in `routing.py`). Read `avoidBusyIntersections`'s full thread from `AppState.swift` → `RoutePreviewView.swift` (the `Toggle`) → every `BrightMapsAPI.swift` overload it passes through → the final JSON dict key. Read `FeatureGate.swift`'s header doc-comment and existing case list in full.

- [ ] **Step 2: Backend request fields.** Add to `ShadedRouteRequest`:
  ```python
  avoid_gravel: bool = False
  avoid_steep_grades: bool = False
  ```
  placed next to the existing `avoid_busy_intersections: bool = False` field, same style.

- [ ] **Step 3: Backend weight boost.** At the `_try_graph_router` call site (or inside `_try_graph_router` itself, wherever `comfort_weights` is merged/passed into the pathfinding weights dict), build an effective-weights override when either avoidance flag is set:
  ```python
  effective_weights = dict(comfort_weights or {})
  if req.avoid_gravel:
      effective_weights["surface"] = max(effective_weights.get("surface", 0.10), 0.35)
  if req.avoid_steep_grades:
      effective_weights["elevation"] = max(effective_weights.get("elevation", 0.15), 0.40)
  ```
  This is a behavior contract (boost the relevant A* edge-cost weight so the router meaningfully prefers avoiding that penalty), not literal code to paste verbatim — read the actual current merge logic first and adapt so this fits the real code shape, including whatever variable name currently holds the dict passed to `find_comfort_paths(weights=...)`. The exact boosted values (0.35/0.40) are a starting point; if the existing `DEFAULT_WEIGHTS` scale suggests different headroom (weights are meant to roughly sum to something normalized-ish per `comfort_router_v2.py`'s docstring), adjust so the boost is meaningfully larger than default without being so large it starves every other comfort factor to zero influence — use judgment, this is a tuning parameter, not a correctness contract, and can be revisited later without a schema change.
  Only apply this override for the graph seam — do not add a corresponding no-op "boost" anywhere in the Google-seam candidate-selection code, since there is no live ranking mechanism there to boost (confirmed dead, tracked as backlog #86). Add a one-line comment at the override site making this Google-seam limitation explicit, so a future reader doesn't assume the toggle does something it doesn't for Google-served routes.

- [ ] **Step 4: Write the weight-boost test.**

```python
"""Pro avoidance preferences boost the graph seam's real A* edge-cost
weights for surface/elevation — spec §8. Google seam has no live
candidate ranking to plug into (tracked separately); this only tests
the graph-seam weight-merge behavior contract."""
# Import whatever helper function Step 3 actually created/found —
# read the real call site before writing this test, adapt the import
# and function name accordingly. The behavior under test:
#   - avoid_gravel=False, avoid_steep_grades=False -> effective weights
#     equal the input comfort_weights unchanged.
#   - avoid_gravel=True -> effective "surface" weight is strictly higher
#     than the input comfort_weights' "surface" value (or higher than
#     the DEFAULT_WEIGHTS fallback if comfort_weights lacks the key).
#   - avoid_steep_grades=True -> same for "elevation".
#   - both True -> both boosted simultaneously, independent of each other.
```

Write real, passing assertions against the actual function signature discovered in Step 1/3 — this is intentionally left as a behavior contract rather than literal code because the exact call site shape wasn't pinned down during plan authoring (flagged here rather than guessed at, per this plan's own no-placeholders discipline: the *behavior* being tested is fully specified above, only the exact Python call shape is left to the implementer who has the real code open).

- [ ] **Step 5: Run**

Run: `.venv/bin/python -m pytest tests/test_pqs_avoidance_weights.py -v`
Expected: PASS

- [ ] **Step 6: iOS — FeatureGate case.** Add `case pathQualityAvoidancePreferences` to `FeatureGate.swift`'s `Feature` enum, in the PRO section near `pathQualityCrossingDetail` (Phase 2's addition). Update the header doc-comment enumeration to include it, matching the file's established convention (confirmed already followed correctly in Phase 2 — keep doing it).

- [ ] **Step 7: iOS — AppState + toggle.** In `AppState.swift`, add two stored properties next to `avoidBusyIntersections`:
  ```swift
  var avoidGravel: Bool = false
  var avoidSteepGrades: Bool = false
  ```
  In `RoutePreviewView.swift`, add two `Toggle` views next to the existing `Toggle("Avoid busy intersections", isOn: $appState.avoidBusyIntersections)` (~line 1612), each gated the same way that existing toggle is gated (check whether it's already wrapped in a `FeatureGate.isEnabled(...)` check or shown unconditionally with Pro-only behavior enforced server-side; if `avoidBusyIntersections` is unconditionally visible, do NOT copy that — these two new toggles must be wrapped in `if FeatureGate.isEnabled(.pathQualityAvoidancePreferences) { ... }` since spec §8 explicitly scopes avoidance preferences to Pro, unlike `avoid_busy_intersections` which may be free-tier):
  ```swift
  Toggle("Avoid gravel and unpaved paths", isOn: $appState.avoidGravel)
  Toggle("Avoid steep grades", isOn: $appState.avoidSteepGrades)
  ```

- [ ] **Step 8: iOS — thread through BrightMapsAPI.swift.** Find every overload that currently takes `avoidBusyIntersections: Bool = false` as a parameter (grep confirmed at least 4 in Phase-3-planning research) and add `avoidGravel: Bool = false, avoidSteepGrades: Bool = false` to each, forwarding down to the innermost overload the same way `avoidBusyIntersections` is forwarded, ending at the raw JSON dict: add `"avoid_gravel": avoidGravel, "avoid_steep_grades": avoidSteepGrades` next to the existing `"avoid_busy_intersections": avoidBusyIntersections` line. Update the call site(s) that currently pass `avoidBusyIntersections: appState.avoidBusyIntersections` to also pass the two new values from `appState`.

- [ ] **Step 9: Build.**

Run: `cd ios-native && xcodebuild -workspace "BrightMaps v2.xcworkspace" -scheme "BrightMaps" -destination "id=980E70AD-3DE8-4C12-AE12-9911ED144F22" -configuration Debug build 2>&1 | tail -5` (boot the simulator first if needed: `xcrun simctl boot 980E70AD-3DE8-4C12-AE12-9911ED144F22`, ignore error if already booted).
Expected: `** BUILD SUCCEEDED **`. If the sandbox can't run a simulator build, do the best static verification possible (grep every call site for consistent argument lists) and report `BUILD_NOT_ATTEMPTED` honestly rather than fabricating success.

- [ ] **Step 10: Commit**

```bash
git add backend/deps.py backend/routers/routing.py tests/test_pqs_avoidance_weights.py "ios-native/BrightMaps/BrightMaps v2/FeatureGate.swift" "ios-native/BrightMaps/BrightMaps v2/AppState.swift" "ios-native/BrightMaps/BrightMaps v2/Views/RoutePreviewView.swift" "ios-native/BrightMaps/BrightMaps v2/BrightMapsAPI.swift"
git commit -m "Add Pro-gated gravel/steep-grade avoidance preferences (graph seam)

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 9: Dominant-factor detail string

**Files:**
- Modify: `backend/pqs/strings.py`
- Test: `tests/test_pqs_strings.py` (or wherever `pqs_detail` unit tests currently live — grep first)

Spec §4.4: "Detail string composed from dominant factors" — currently (post-Phase-2) the detail string only mentions the calm/busy street-percentage split plus the Pro crossing callout. This task adds a mention of surface or incline when one of them is the single biggest drag on the score for a route that's otherwise decent — a genuinely gravelly or steep route should say so in plain language, not just show a lower number with no explanation (this is the same "raw numbers never reach the UI" spirit from CLAUDE.md §3.1, extended to *why* the number is what it is).

- [ ] **Step 1: Read first.** Read the current `pqs_detail` in full (post-Task-3/6/7, it should be unchanged by those tasks since they didn't touch strings.py). Read `build_path_quality_payload` in `contract.py` to see exactly what data is available to pass through — currently `result: CorridorResult` (with `tier_lengths`) plus `total_m`, `is_pro`, `crossing_street_name`. Determine whether `CorridorResult` (or an equivalent) needs a new field carrying aggregate surface/incline info (e.g., a length-weighted average `surface_mod`/`incline_mod` across the route, or simpler: the single lowest-scoring segment's dominant factor) — this is a judgment call; the simplest honest approach is to compute, in `evaluate_polyline`/`_graph_route_path_quality` (both already compute `segments`/`segments_raw` with surface_mod/incline_mod per step), the length-weighted average `surface_mod` and `incline_mod` across the whole route, and pass both numbers into `build_path_quality_payload` the same way `crossing_street_name` was added in Phase 2 Task 6 (new optional kwarg, default neutral, threaded through both seams' call sites).

- [ ] **Step 2: Write failing tests.**

```python
def test_gravel_dominant_route_mentions_surface():
    payload = build_path_quality_payload(
        _capped_result(), total_m=1000.0, avg_surface_mod=0.75, avg_incline_mod=1.0,
    )
    assert "unpaved" in payload["detail"].lower() or "gravel" in payload["detail"].lower()

def test_steep_dominant_route_mentions_incline():
    payload = build_path_quality_payload(
        _capped_result(), total_m=1000.0, avg_surface_mod=1.0, avg_incline_mod=0.65,
    )
    assert "steep" in payload["detail"].lower() or "incline" in payload["detail"].lower() or "hill" in payload["detail"].lower()

def test_neutral_route_mentions_neither():
    payload = build_path_quality_payload(
        _capped_result(), total_m=1000.0, avg_surface_mod=1.0, avg_incline_mod=1.0,
    )
    detail_lower = payload["detail"].lower()
    assert "unpaved" not in detail_lower and "gravel" not in detail_lower
    assert "steep" not in detail_lower and "incline" not in detail_lower

def test_default_kwargs_backward_compatible():
    # Existing call sites that don't pass avg_surface_mod/avg_incline_mod
    # at all must keep working exactly as before.
    payload = build_path_quality_payload(_capped_result(), total_m=1000.0)
    assert "score" in payload and "detail" in payload
```

Reuse `_capped_result()` or equivalent fixture already present in the test file this lives in (likely the same helper `tests/test_pqs_crossing_callout.py` defined — check whether to import it or redefine locally per that file's existing convention).

- [ ] **Step 3: Run to verify failure**

Expected: FAIL (`TypeError: unexpected keyword argument`)

- [ ] **Step 4: Implement.** Extend `pqs_detail` and `build_path_quality_payload` with keyword-only `avg_surface_mod: float = 1.0, avg_incline_mod: float = 1.0` (both default neutral — backward compatible with every existing call site). In `pqs_detail`, after the existing calm/busy sentence and before (or combined with) the crossing clause, add a clause when the worse of the two modifiers is meaningfully below neutral (pick a threshold — e.g. `< 0.85` — that's clearly triggered by "gravel" (0.75-0.9) and "steep" (down to 0.6) but not by trivial smoothness penalties (Task 1's smoothness floor was `0.85`, so this threshold intentionally excludes pure-smoothness noise and only fires for a real categorical surface change or a real incline penalty):

```python
if avg_surface_mod <= avg_incline_mod and avg_surface_mod < 0.85:
    base += " Includes some unpaved or gravel sections."
elif avg_incline_mod < 0.85:
    base += " Includes a steep incline."
```

Place this before the Pro crossing-callout clause (or after — pick one order and keep it consistent; crossing-then-terrain or terrain-then-crossing both read fine, just don't produce a run-on sentence — write out a couple of manual example strings while implementing to sanity-check the prose reads naturally, e.g. "68% of this route follows low-stress streets, with 32% along busier roads. Includes a steep incline. Crosses Peachtree St at an unmarked crossing.").

Thread `avg_surface_mod`/`avg_incline_mod` from both seams' `build_path_quality_payload` call sites (Google seam in `_complete_route_enrichment`, graph seam in `_graph_route_path_quality`), computing the length-weighted averages from the `segments`/`segments_raw` lists each seam already builds in Tasks 4/7.

- [ ] **Step 5: Run to verify pass**

Expected: all PASS, plus no regression in `tests/test_pqs_crossing_callout.py`, `tests/test_pqs_response_contract.py`.

- [ ] **Step 6: Full regression, twice.**

`.venv/bin/python -m pytest tests/ -q --ignore=tests/test_cache.py`, twice, compare against baseline.

- [ ] **Step 7: Commit**

```bash
git add backend/pqs/strings.py backend/pqs/contract.py backend/pqs/corridor.py backend/routers/routing.py tests/
git commit -m "Surface dominant surface/incline factors in the PQS detail string

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 10: Full regression + close-out

- [ ] **Step 1:** `.venv/bin/python -m pytest tests/ -q --ignore=tests/test_cache.py`, twice, compare failing test IDs against the established baseline (17 pre-existing failures — aqi, crime_pittsburgh x2, elevation, feedback, green_scorer x2, lighting_scorer x2, perf_budget, phase45_platform, surface_scorer x3, traffic_speed_scorer x3). No new failures.
- [ ] **Step 2:** iOS workspace build green (re-run if any task after Task 8 touched Swift files; otherwise Task 8's build result stands).
- [ ] **Step 3:** Grep guard: `grep -rn "overpass" backend/pqs/*.py -i | grep -vi "postgis only"` returns nothing (surface data comes from already-ingested `osm_ways`, no new ingestion, no new Overpass calls introduced by this phase).
- [ ] **Step 4:** Sanity-check score continuity: pick 2-3 golden routes already used in `tests/test_pqs_seam_agreement.py` or similar, confirm neither seam's score moved in a way that looks like a bug (e.g., every route suddenly scoring 15 points lower because a modifier defaulted wrong somewhere) — this phase should only measurably change scores for routes that actually traverse non-paved or steep segments; flat, fully-paved golden routes should score identically to their Phase 2 values.
- [ ] **Step 5: STOP.** This phase has no database migration, but it does change production scoring behavior for every already-verified city (previously-shown PQS scores for routes with gravel or steep segments will shift, generally downward). Report completion and wait for explicit user go-ahead before deploying to Railway — do not deploy autonomously even though Phase 1's deploy was pre-authorized and this phase has no schema migration; a scoring-behavior change to a live, user-facing number warrants the same fresh-authorization discipline as Phase 2's schema migration did, for a different reason (behavioral risk instead of migration risk).

---

## Self-review notes (completed during plan authoring)

- **Spec coverage:** §4.2 surface modifier (Task 1), §4.2 incline modifier (Task 2), §4.3 route-level aggregation with modifiers (Task 3), §5.1 Google seam integration (Tasks 4-5), §5.2 graph seam integration (Tasks 6-7), §8 Pro avoidance preferences (Task 8), §4.4 dominant-factor detail string (Task 9). Not covered here (intentionally, per spec §9 build order): bike-lane protection detail and amenities layer are Phase 4.
- **Placeholder scan:** Task 8 Steps 3-4 and Task 9 Step 1 are flagged inline as deliberately light on exact literal code (behavior contract instead of copy-paste code) for the same reason Phase 2's plan flagged two similar spots — the graph-seam weight-merge call site and the exact `CorridorResult`-vs-new-field shape can't be pinned down without reading code this plan's author didn't have fully open at every layer simultaneously. Both are scoped tightly with an explicit, testable behavior contract so the implementer isn't guessing at intent, only at which existing variable/function to hook into. This is the same one deliberate exception pattern Phase 2's plan used, not a new precedent.
- **Type consistency:** `aggregate_route_pqs`'s new 4-tuple segment shape is used consistently across Tasks 3-4-7 (Task 3 establishes it, Task 4 and Task 7 are the only two production call sites and both were checked against the new signature). `surface_modifier(tags, *, mode)` and `incline_modifier(grade_pct, *, mode)` signatures established in Tasks 1-2 are used identically in Tasks 4, 6, 7. `CorridorResult`'s existing `capping_crossing_street` field (Phase 2) and its `tier_lengths` field are explicitly preserved unchanged in shape (Task 3 Step 5) since `pqs_detail` (Phase 1) and the crossing-callout logic (Phase 2) both already depend on that shape — Task 9 adds new *keyword arguments* to `build_path_quality_payload`/`pqs_detail` rather than changing `CorridorResult`'s existing fields, avoiding a third change to an already-twice-extended type in this one plan.
- **Scope boundary explicitly documented, not silently dropped:** Pro avoidance preferences only affect the graph seam (Task 8) — the Google seam has no live candidate-ranking mechanism (confirmed dead code, tracked separately as backlog item #86) to plug avoidance into. Rather than fake a Google-seam effect or silently ship a toggle that does nothing for some fraction of requests, Task 8 requires an explicit code comment documenting this, and this plan's architecture section states it up front. This mirrors how Phase 1's spec handled the same discovery (§5.1's "Amendment" note) rather than repeating the mistake of assuming a live ranking mechanism exists.
