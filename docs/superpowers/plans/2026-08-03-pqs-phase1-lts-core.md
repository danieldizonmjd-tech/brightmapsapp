# PQS Phase 1 — LTS Core + Both Seams + iOS Stress Mode

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship the Path Quality Score foundation: a single LTS classifier feeding both routing seams, a `path_quality` response contract, and the iOS "Traffic stress" route-line mode with quiet/busy badge.

**Architecture:** One pure-Python classifier module (`backend/pqs/`) consumed by (a) the Google-candidates corridor evaluation in `routers/routing.py` and (b) the pedestrian-graph edge baker in `pedestrian_graph.py`. Ranking influence ships dark behind a zero-default weight. iOS adds a third `RouteLineDisplayMode` case and renders server-provided stress segments — no client-side classification.

**Tech Stack:** Python 3.11 / FastAPI / PostGIS (existing corridor queries), SwiftUI + Google Maps iOS SDK.

**Spec:** `docs/superpowers/specs/2026-08-03-path-quality-score-design.md` (§4, §5, §6 phase-1 scope; crossings/§4.3-caps are Phase 2 — the cap hook exists but receives an empty list).

**Verified anchors (2026-08-03):**
- `routers/routing.py:1462` SurfaceScorer/TrafficSpeedScorer candidate scoring block; shade payload normalization `~695–1043`.
- `pedestrian_graph.py:290` `_WALKABLE_TAG_KEYS`, `:293` `_score_from_tags(tags)`.
- `spatial_queries.py:292` `fetch_osm_ways_corridor_postgis(city, polylines, buffer_m)` → Overpass-shaped `{"id", "tags", "geometry":[{"lat","lon"}]}` dicts with full merged tags.
- iOS `AppState.swift:667` `enum RouteLineDisplayMode { case shade, elevation }` with `displayName/icon/legendEntries`; `HomeView.swift:488` renders toggle+legend generically from `allCases` — a new case needs no HomeView change.

---

### Task 1: `backend/pqs/lts.py` — maxspeed parsing + LTS classifier

**Files:**
- Create: `backend/pqs/__init__.py`
- Create: `backend/pqs/lts.py`
- Test: `tests/test_pqs_lts.py`

- [ ] **Step 1: Write failing tests** — `tests/test_pqs_lts.py`:

```python
"""LTS classifier truth table. Spec §4.1: highway class is the primary
driver; cycleway (bike) / sidewalk (walk) and maxspeed are modifiers.
Unknown tags must degrade confidence, never crash or skew the tier."""
from backend.pqs.lts import parse_maxspeed_kph, classify_lts, LTSResult

def test_parse_maxspeed_mph_and_kph():
    assert parse_maxspeed_kph("25 mph") == 40.2
    assert parse_maxspeed_kph("30") == 30.0          # bare = km/h per OSM
    assert parse_maxspeed_kph("50 km/h") == 50.0
    assert parse_maxspeed_kph("walk") is None
    assert parse_maxspeed_kph(None) is None

def test_footway_is_lts1_both_modes():
    for mode in ("walk", "bike"):
        r = classify_lts({"highway": "footway"}, mode=mode)
        assert r.tier == 1

def test_quiet_residential_lts1():
    r = classify_lts({"highway": "residential", "maxspeed": "25 mph"}, mode="walk")
    assert r.tier == 1
    assert r.speed_confidence == "verified"

def test_residential_no_speed_infers_partial_confidence():
    r = classify_lts({"highway": "residential"}, mode="walk")
    assert r.tier == 1
    assert r.speed_confidence == "partial"

def test_protected_track_tames_primary_for_bikes():
    r = classify_lts({"highway": "primary", "cycleway": "track", "maxspeed": "45 mph"}, mode="bike")
    assert r.tier == 1

def test_primary_no_infra_is_lts4():
    for mode in ("walk", "bike"):
        assert classify_lts({"highway": "primary"}, mode=mode).tier == 4

def test_tertiary_painted_lane_bike_lts2():
    r = classify_lts({"highway": "tertiary", "cycleway": "lane", "maxspeed": "30 mph"}, mode="bike")
    assert r.tier == 2

def test_tertiary_bare_is_lts3():
    assert classify_lts({"highway": "tertiary"}, mode="bike").tier == 3

def test_cycleway_right_tag_counts_via_jsonb_sidecar():
    r = classify_lts({"highway": "tertiary", "cycleway:right": "lane", "maxspeed": "30 mph"}, mode="bike")
    assert r.tier == 2

def test_walk_mode_sidewalk_no_worsens_tertiary():
    with_sw = classify_lts({"highway": "tertiary", "sidewalk": "both"}, mode="walk")
    without = classify_lts({"highway": "tertiary", "sidewalk": "no"}, mode="walk")
    assert without.tier > with_sw.tier

def test_speed_45mph_forces_lts4():
    r = classify_lts({"highway": "residential", "maxspeed": "45 mph"}, mode="walk")
    assert r.tier == 4

def test_traffic_calming_improves_one_tier():
    base = classify_lts({"highway": "tertiary"}, mode="bike")
    calmed = classify_lts({"highway": "tertiary", "traffic_calming": "table"}, mode="bike")
    assert calmed.tier == base.tier - 1
```

- [ ] **Step 2:** Run `python -m pytest tests/test_pqs_lts.py -v` — expect FAIL (module missing).
- [ ] **Step 3: Implement** `backend/pqs/lts.py`:

```python
"""Level of Traffic Stress classifier — the single source of truth for both
routing seams (Google-candidate corridor scoring AND pedestrian-graph edge
baking). Spec: docs/superpowers/specs/2026-08-03-path-quality-score-design.md §4.1.

Simplified Mekuria/Furth LTS mapped onto the OSM tags we actually ingest.
Pure functions, no I/O — keep it that way so both seams stay in lockstep.
"""
from __future__ import annotations
from dataclasses import dataclass
from typing import Literal, Optional

Mode = Literal["walk", "bike"]
MPH_TO_KPH = 1.609344

# Inferred speed by highway class when maxspeed is untagged (km/h, urban-typical).
CLASS_SPEED_DEFAULTS_KPH = {
    "living_street": 15.0, "service": 25.0, "residential": 40.0,
    "unclassified": 40.0, "tertiary": 48.0, "secondary": 56.0,
    "primary": 64.0, "trunk": 80.0,
}
CAR_FREE = {"footway", "path", "pedestrian", "cycleway", "track", "steps"}
_CYCLE_RANK = {"track": 3, "lane": 2, "shared_lane": 1}


@dataclass(frozen=True)
class LTSResult:
    tier: int                    # 1 (calm) … 4 (hostile)
    speed_confidence: str        # "verified" | "partial"
    speed_kph: Optional[float]
    effective_cycleway: Optional[str]


def parse_maxspeed_kph(raw: object) -> Optional[float]:
    if raw is None:
        return None
    text = str(raw).strip().lower()
    if not text or text in {"none", "walk", "signals", "variable"}:
        return None
    parts = text.split()
    try:
        value = float(parts[0])
    except ValueError:
        return None
    if "mph" in text:
        return round(value * MPH_TO_KPH, 1)
    return value


def effective_cycleway(tags: dict) -> Optional[str]:
    """Best cycling provision across cycleway / cycleway:left|right|both.
    'opposite_lane' → lane, 'share_busway'/'shared' → shared_lane."""
    best, best_rank = None, 0
    for key in ("cycleway", "cycleway:both", "cycleway:left", "cycleway:right"):
        value = str(tags.get(key) or "").lower()
        if value.startswith("opposite_"):
            value = value.removeprefix("opposite_")
        if value in {"share_busway", "shared", "shared_lane"}:
            value = "shared_lane"
        rank = _CYCLE_RANK.get(value, 0)
        if rank > best_rank:
            best, best_rank = value, rank
    return best


def classify_lts(tags: dict, *, mode: Mode) -> LTSResult:
    highway = str(tags.get("highway") or "").lower()
    cycle = effective_cycleway(tags)
    raw_speed = parse_maxspeed_kph(tags.get("maxspeed"))
    speed = raw_speed if raw_speed is not None else CLASS_SPEED_DEFAULTS_KPH.get(highway)
    speed_confidence = "verified" if raw_speed is not None else "partial"

    if highway in CAR_FREE or highway == "living_street":
        return LTSResult(1, speed_confidence, speed, cycle)

    if mode == "bike" and cycle == "track":
        return LTSResult(1, speed_confidence, speed, cycle)

    # Base tier from highway class.
    if highway in {"residential", "service"}:
        tier = 1 if (speed or 0) <= 42 else 2
    elif highway in {"tertiary", "unclassified"}:
        tier = 3
        if mode == "bike" and cycle == "lane" and (speed or 99) <= 50:
            tier = 2
        if mode == "walk":
            sidewalk = str(tags.get("sidewalk") or "").lower()
            if sidewalk in {"both", "left", "right", "yes", "separate"} and (speed or 99) <= 50:
                tier = 2
            elif sidewalk == "no":
                tier = 4
    elif highway == "secondary":
        tier = 4
        if (speed or 99) <= 58:
            if mode == "bike" and cycle in {"lane", "track"}:
                tier = 3
            elif mode == "walk" and str(tags.get("sidewalk") or "").lower() in {"both", "left", "right", "yes", "separate"}:
                tier = 3
    elif highway in {"primary", "trunk"}:
        tier = 4
    else:
        tier = 3  # unknown motorized class: cautious middle, never a crash

    # High measured/inferred speed dominates everything but car-free/track.
    if speed is not None and speed >= 70:
        tier = 4

    if tags.get("traffic_calming") and highway in {"residential", "service", "tertiary", "unclassified"}:
        tier = max(1, tier - 1)

    return LTSResult(tier, speed_confidence, speed, cycle)
```

`backend/pqs/__init__.py`:

```python
from backend.pqs.lts import classify_lts, parse_maxspeed_kph, LTSResult  # noqa: F401
```

- [ ] **Step 4:** `python -m pytest tests/test_pqs_lts.py -v` — expect all PASS. (Check `45 mph` = 72.4 kph ≥ 70 → LTS4 ✓; `25 mph` = 40.2 ≤ 42 → residential LTS1 ✓.)
- [ ] **Step 5: Commit** — `git add backend/pqs tests/test_pqs_lts.py && git commit -m "Add mode-aware LTS classifier as PQS single source of truth"`

---

### Task 2: `backend/pqs/scoring.py` + `strings.py` — route aggregation, coverage guard, labels

**Files:**
- Create: `backend/pqs/scoring.py`, `backend/pqs/strings.py`
- Test: `tests/test_pqs_scoring.py`

- [ ] **Step 1: Failing tests** — `tests/test_pqs_scoring.py`:

```python
"""Route-level PQS aggregation. Spec §4.2–4.4: length-weighted mean of
per-tier base points, crossing caps applied as min (hook only in Phase 1),
<60% matched coverage → honest null."""
from backend.pqs.scoring import aggregate_route_pqs, TIER_BASE_POINTS
from backend.pqs.strings import pqs_label

def test_tier_base_points():
    assert TIER_BASE_POINTS == {1: 100.0, 2: 75.0, 3: 45.0, 4: 15.0}

def test_all_lts1_scores_100():
    r = aggregate_route_pqs([(1, 500.0)], matched_m=500.0, total_m=500.0)
    assert r.score == 100

def test_length_weighting():
    # 900m LTS1 + 100m LTS4 → (900*100 + 100*15)/1000 = 91.5 → 92
    r = aggregate_route_pqs([(1, 900.0), (4, 100.0)], matched_m=1000.0, total_m=1000.0)
    assert r.score == 92

def test_coverage_guard_under_60pct_returns_none():
    r = aggregate_route_pqs([(1, 500.0)], matched_m=500.0, total_m=1000.0)
    assert r.score is None
    assert r.confidence == "unavailable"

def test_crossing_cap_is_min_not_average():
    r = aggregate_route_pqs([(1, 1000.0)], matched_m=1000.0, total_m=1000.0, crossing_caps=[35.0])
    assert r.score == 35

def test_labels():
    assert pqs_label(85) == "Quiet route"
    assert pqs_label(60) == "Mostly calm streets"
    assert pqs_label(40) == "Some busy stretches"
    assert pqs_label(20) == "Busy roads"
    assert pqs_label(None) == "Street data not verified here"
```

- [ ] **Step 2:** Run — expect FAIL.
- [ ] **Step 3: Implement.** `backend/pqs/scoring.py`:

```python
"""Aggregate per-segment LTS tiers into a route-level 0-100 PQS.
Crossing caps arrive in Phase 2; the parameter exists now so the call
sites don't churn. Coverage guard mirrors the shade honesty rule: thin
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
    tier_lengths: Sequence[tuple[int, float]],
    *,
    matched_m: float,
    total_m: float,
    crossing_caps: Sequence[float] = (),
) -> RoutePQS:
    coverage = (matched_m / total_m) if total_m > 0 else 0.0
    if coverage < MIN_COVERAGE_FRACTION or not tier_lengths:
        return RoutePQS(None, "unavailable", round(coverage, 3))
    weighted = sum(TIER_BASE_POINTS[t] * length for t, length in tier_lengths)
    length_sum = sum(length for _, length in tier_lengths)
    score = weighted / length_sum if length_sum else 0.0
    if crossing_caps:
        score = min(score, min(crossing_caps))
    confidence = "verified" if coverage >= 0.85 else "partial"
    return RoutePQS(int(round(score)), confidence, round(coverage, 3))
```

`backend/pqs/strings.py`:

```python
"""Human strings for PQS — composed server-side per CLAUDE.md §3.1;
iOS renders these verbatim and never sees raw tiers/tags."""
from typing import Optional


def pqs_label(score: Optional[int]) -> str:
    if score is None:
        return "Street data not verified here"
    if score >= 80:
        return "Quiet route"
    if score >= 55:
        return "Mostly calm streets"
    if score >= 35:
        return "Some busy stretches"
    return "Busy roads"


def pqs_detail(score: Optional[int], tier_lengths, total_m: float) -> str:
    if score is None or total_m <= 0:
        return "We don't have verified street-level data for this area yet."
    matched_m = sum(l for _, l in tier_lengths) or 1.0
    calm_pct = int(round(100.0 * sum(l for t, l in tier_lengths if t <= 2) / matched_m))
    busy_pct = int(round(100.0 * sum(l for t, l in tier_lengths if t == 4) / matched_m))
    if busy_pct > 0:
        return f"{calm_pct}% of this route follows low-stress streets, with {busy_pct}% along busier roads."
    return f"{calm_pct}% of this route follows low-stress streets."
```

- [ ] **Step 4:** Run — expect PASS.
- [ ] **Step 5: Commit** — `git commit -m "Add PQS route aggregation with coverage guard and human strings"`

---

### Task 3: `backend/pqs/corridor.py` — Google-seam evaluation

**Files:**
- Create: `backend/pqs/corridor.py`
- Test: `tests/test_pqs_corridor.py`

Matches each polyline leg to the nearest corridor way (midpoint point-to-segment distance, 25 m gate — same approach `surface_scorer` uses for its matching) and emits contiguous same-tier runs as `(start_pct, end_pct, tier)`.

- [ ] **Step 1: Failing tests** — `tests/test_pqs_corridor.py`:

```python
"""Corridor evaluation: polyline legs → nearest way → LTS tier → merged
stress segments + RoutePQS. Uses synthetic ways, no DB."""
from backend.pqs.corridor import evaluate_polyline

# Straight 1km east-west route along a residential street, crossing nothing.
ROUTE = [(33.7500, -84.3900), (33.7500, -84.3810)]  # ~830m at this latitude

def _way(way_id, tags, lat, lon_start, lon_end):
    return {"id": way_id, "tags": tags,
            "geometry": [{"lat": lat, "lon": lon_start}, {"lat": lat, "lon": lon_end}]}

def test_single_residential_way_full_match():
    ways = [_way(1, {"highway": "residential", "maxspeed": "25 mph"}, 33.7500, -84.3900, -84.3810)]
    result = evaluate_polyline(ROUTE, ways, mode="walk")
    assert result.pqs.score == 100
    assert result.stress_segments == [{"start_pct": 0.0, "end_pct": 1.0, "tier": 1}]

def test_tier_change_splits_segments():
    ways = [
        _way(1, {"highway": "residential", "maxspeed": "25 mph"}, 33.7500, -84.3900, -84.3855),
        _way(2, {"highway": "primary"}, 33.7500, -84.3855, -84.3810),
    ]
    result = evaluate_polyline(ROUTE, ways, mode="walk", leg_split_m=20.0)
    tiers = [s["tier"] for s in result.stress_segments]
    assert tiers == [1, 4]
    assert abs(result.stress_segments[0]["end_pct"] - 0.5) < 0.08

def test_far_ways_dont_match_and_guard_fires():
    ways = [_way(1, {"highway": "residential"}, 33.7600, -84.3900, -84.3810)]  # ~1.1km north
    result = evaluate_polyline(ROUTE, ways, mode="walk")
    assert result.pqs.score is None

def test_empty_ways_is_unavailable_not_crash():
    result = evaluate_polyline(ROUTE, [], mode="walk")
    assert result.pqs.score is None
```

- [ ] **Step 2:** Run — expect FAIL.
- [ ] **Step 3: Implement** `backend/pqs/corridor.py`:

```python
"""Google-seam PQS: score a candidate polyline against PostGIS corridor ways.

The caller fetches ways once per candidate via
spatial_queries.fetch_osm_ways_corridor_postgis (PostGIS only — Overpass
never enters this path, CLAUDE.md §3.6) and passes the way dicts here.
Pure geometry + classification; no I/O, so it's unit-testable and shared
logic stays identical to the graph seam via backend.pqs.lts."""
from __future__ import annotations
import math
from dataclasses import dataclass
from typing import Sequence

from backend.pqs.lts import classify_lts, Mode
from backend.pqs.scoring import RoutePQS, aggregate_route_pqs

MATCH_GATE_M = 25.0
DEFAULT_LEG_SPLIT_M = 40.0


@dataclass(frozen=True)
class CorridorResult:
    pqs: RoutePQS
    stress_segments: list  # [{"start_pct","end_pct","tier"}]
    tier_lengths: list     # [(tier, meters)] for detail strings


def _m_per_deg(lat: float) -> tuple[float, float]:
    return 111_320.0 * math.cos(math.radians(lat)), 110_540.0


def _point_seg_dist_m(px, py, ax, ay, bx, by, mx, my) -> float:
    apx, apy = (px - ax) * mx, (py - ay) * my
    abx, aby = (bx - ax) * mx, (by - ay) * my
    ab2 = abx * abx + aby * aby
    t = 0.0 if ab2 == 0 else max(0.0, min(1.0, (apx * abx + apy * aby) / ab2))
    dx, dy = apx - t * abx, apy - t * aby
    return math.hypot(dx, dy)


def _nearest_way_tier(mid_lat, mid_lon, ways, tiers_by_id) -> int | None:
    mx, my = _m_per_deg(mid_lat)
    best_d, best_tier = MATCH_GATE_M, None
    for way in ways:
        geom = way.get("geometry") or []
        tier = tiers_by_id.get(way["id"])
        if tier is None or len(geom) < 2:
            continue
        for a, b in zip(geom, geom[1:]):
            d = _point_seg_dist_m(mid_lon, mid_lat, a["lon"], a["lat"], b["lon"], b["lat"], mx, my)
            if d < best_d:
                best_d, best_tier = d, tier
    return best_tier


def evaluate_polyline(
    polyline: Sequence[tuple[float, float]],   # (lat, lon)
    ways: Sequence[dict],
    *,
    mode: Mode,
    leg_split_m: float = DEFAULT_LEG_SPLIT_M,
) -> CorridorResult:
    tiers_by_id = {w["id"]: classify_lts(w.get("tags") or {}, mode=mode).tier for w in ways}

    # Walk the polyline in ~leg_split_m steps; match each step's midpoint.
    steps: list[tuple[float, int | None]] = []   # (length_m, tier|None)
    total_m = 0.0
    for (lat1, lon1), (lat2, lon2) in zip(polyline, polyline[1:]):
        mx, my = _m_per_deg((lat1 + lat2) / 2)
        leg_m = math.hypot((lon2 - lon1) * mx, (lat2 - lat1) * my)
        if leg_m <= 0:
            continue
        n = max(1, int(leg_m // leg_split_m))
        for i in range(n):
            f0, f1 = i / n, (i + 1) / n
            mid_lat = lat1 + (lat2 - lat1) * (f0 + f1) / 2
            mid_lon = lon1 + (lon2 - lon1) * (f0 + f1) / 2
            steps.append((leg_m / n, _nearest_way_tier(mid_lat, mid_lon, ways, tiers_by_id)))
        total_m += leg_m

    matched_m = sum(l for l, t in steps if t is not None)
    tier_lengths_map: dict[int, float] = {}
    for length, tier in steps:
        if tier is not None:
            tier_lengths_map[tier] = tier_lengths_map.get(tier, 0.0) + length
    tier_lengths = sorted(tier_lengths_map.items())

    pqs = aggregate_route_pqs(tier_lengths, matched_m=matched_m, total_m=total_m)

    segments: list[dict] = []
    if pqs.score is not None and total_m > 0:
        cursor = 0.0
        for length, tier in steps:
            start_pct, end_pct = cursor / total_m, (cursor + length) / total_m
            cursor += length
            eff = tier if tier is not None else (segments[-1]["tier"] if segments else 1)
            if segments and segments[-1]["tier"] == eff:
                segments[-1]["end_pct"] = round(end_pct, 4)
            else:
                segments.append({"start_pct": round(start_pct, 4), "end_pct": round(end_pct, 4), "tier": eff})
    return CorridorResult(pqs=pqs, stress_segments=segments, tier_lengths=tier_lengths)
```

- [ ] **Step 4:** Run — expect PASS.
- [ ] **Step 5: Commit** — `git commit -m "Add corridor PQS evaluation for Google-candidate polylines"`

---

### Task 4: Wire the Google seam + `path_quality` response contract

**Files:**
- Modify: `backend/routers/routing.py` (candidate scoring block starting `~:1462`; response assembly where shade normalizes `~:1022–1043`)
- Modify: `backend/config/__init__.py` (or wherever env config constants live — grep `OVERPASS_URL =` to find the module) — add `PQS_RANK_WEIGHT = float(os.getenv("PQS_RANK_WEIGHT", "0"))`
- Test: `tests/test_pqs_response_contract.py`

- [ ] **Step 1: Read the block.** Read `routers/routing.py:1400–1650` fully before editing. Identify: (a) where each candidate's polyline coords exist, (b) the city slug for the request, (c) the dict each candidate contributes to the response.
- [ ] **Step 2: Failing test** — `tests/test_pqs_response_contract.py`:

```python
"""The path_quality payload shape is a contract with iOS — lock it."""
from backend.pqs.contract import build_path_quality_payload
from backend.pqs.corridor import CorridorResult
from backend.pqs.scoring import RoutePQS

def test_payload_shape_scored():
    cr = CorridorResult(
        pqs=RoutePQS(score=92, confidence="verified", coverage_fraction=0.95),
        stress_segments=[{"start_pct": 0.0, "end_pct": 1.0, "tier": 1}],
        tier_lengths=[(1, 900.0), (4, 100.0)],
    )
    payload = build_path_quality_payload(cr, total_m=1000.0)
    assert payload == {
        "score": 92,
        "label": "Quiet route",
        "detail": "90% of this route follows low-stress streets, with 10% along busier roads.",
        "stress_segments": [{"start_pct": 0.0, "end_pct": 1.0, "tier": 1}],
        "confidence": "verified",
    }

def test_payload_shape_unavailable():
    cr = CorridorResult(
        pqs=RoutePQS(score=None, confidence="unavailable", coverage_fraction=0.2),
        stress_segments=[], tier_lengths=[],
    )
    payload = build_path_quality_payload(cr, total_m=1000.0)
    assert payload["score"] is None
    assert payload["label"] == "Street data not verified here"
    assert payload["stress_segments"] == []
```

- [ ] **Step 3: Implement** `backend/pqs/contract.py`:

```python
"""Single builder for the path_quality response payload — both seams call
this so iOS sees one shape regardless of which router produced the route."""
from backend.pqs.corridor import CorridorResult
from backend.pqs.strings import pqs_label, pqs_detail


def build_path_quality_payload(result: CorridorResult, *, total_m: float) -> dict:
    score = result.pqs.score
    return {
        "score": score,
        "label": pqs_label(score),
        "detail": pqs_detail(score, result.tier_lengths, total_m),
        "stress_segments": result.stress_segments if score is not None else [],
        "confidence": result.pqs.confidence,
    }
```

Run the contract test — PASS (Task 2's `pqs_detail` already produces this exact wording; the contract test is the lock on it).

- [ ] **Step 4: Wire into candidate enrichment** in `routers/routing.py`, alongside the existing SurfaceScorer block (`~:1462`): for each candidate, when the request city is a verified PostGIS city (same gate the surface scorer already uses — `should_use_postgis_for_polylines`), call `fetch_osm_ways_corridor_postgis(city, [candidate_polyline])` **once** and pass the ways to `evaluate_polyline(coords, ways, mode="bike" if google_mode == "bicycling" else "walk")`; attach `entry["path_quality"] = build_path_quality_payload(result, total_m=route_distance_m)`. When the gate says no PostGIS: attach the unavailable payload (`build_path_quality_payload(CorridorResult(RoutePQS(None,"unavailable",0.0),[],[]), total_m=0)`). Never call Overpass here.
- [ ] **Step 5: Ranking term (dark).** Where candidates are ranked/sorted for default selection (same place shade preference applies), add `+ PQS_RANK_WEIGHT * (pqs_score or neutral 55)/100` to the ranking expression. With the env default `0`, behavior is unchanged in production until the weight is set.
- [ ] **Step 6:** `python -m pytest tests/ -x -q` — full suite green (regression guard: shade payloads untouched).
- [ ] **Step 7: Commit** — `git commit -m "Attach path_quality to Google-seam route candidates behind dark ranking weight"`

---

### Task 5: Graph seam — bake LTS onto edges, surface through comfort_router_v2 results

**Files:**
- Modify: `backend/pedestrian_graph.py` (`_WALKABLE_TAG_KEYS:290`, `_score_from_tags:293`)
- Modify: `backend/routers/routing.py` (`_try_graph_router` response assembly — grep `_graph_route_turn_by_turn_steps` to find the result-building region)
- Test: `tests/test_pqs_graph_seam.py`

- [ ] **Step 1: Failing test:**

```python
"""Graph edges must carry the same LTS tier the corridor seam would compute
for identical tags — one classifier, two consumers."""
from backend.pedestrian_graph import _score_from_tags
from backend.pqs.lts import classify_lts

def test_edge_scores_include_lts_tier_matching_classifier():
    tags = {"highway": "residential", "maxspeed": "25 mph"}
    scores = _score_from_tags(tags)
    assert scores["lts_tier"] == classify_lts(tags, mode="walk").tier == 1

def test_primary_edge_is_lts4():
    assert _score_from_tags({"highway": "primary"})["lts_tier"] == 4
```

- [ ] **Step 2:** Run — FAIL (`lts_tier` key missing).
- [ ] **Step 3: Implement.** In `pedestrian_graph.py`: extend `_WALKABLE_TAG_KEYS` to `(..., "cycleway", "cycleway:both", "cycleway:left", "cycleway:right", "lanes", "traffic_calming", "segregated")`; in `_score_from_tags`, add:

```python
from backend.pqs.lts import classify_lts
# inside _score_from_tags, before the return:
lts_tier = classify_lts(tags, mode="walk").tier
# add "lts_tier": lts_tier to the returned dict
```

(The graph is walk-only today; bike graph is out of scope. Do not change existing weight keys — `lts_tier` is additive metadata.)
- [ ] **Step 4: Surface through graph-route responses.** In the `_try_graph_router` result assembly in `routers/routing.py`: walk the chosen path's edges (same edge iteration `_graph_route_turn_by_turn_steps` uses), collect `(lts_tier, length_m)` per edge, build cumulative-length `stress_segments` in the same `{start_pct,end_pct,tier}` shape (merge contiguous same-tier runs), then `aggregate_route_pqs(...)` with `matched_m == total_m` (graph edges are always matched) and attach via `build_path_quality_payload` wrapped in a `CorridorResult`. Edges missing `lts_tier` (stale cached graphs) count as unmatched length so the coverage guard degrades honestly instead of inventing tiers.
- [ ] **Step 5:** Full suite `python -m pytest tests/ -x -q` — green.
- [ ] **Step 6: Commit** — `git commit -m "Bake LTS tiers into pedestrian graph edges and emit path_quality from graph routes"`

---

### Task 6: Two-seam agreement integration test

**Files:**
- Test: `tests/test_pqs_seam_agreement.py`

- [ ] **Step 1: Write test** (this is the regression net for the whole design):

```python
"""Both seams must classify identical OSM tags identically. If this breaks,
users would see a street change stress tier depending on which router served
the request — the exact failure mode the unified pqs module exists to prevent."""
from backend.pedestrian_graph import _score_from_tags
from backend.pqs.corridor import evaluate_polyline

CASES = [
    {"highway": "residential", "maxspeed": "25 mph"},
    {"highway": "tertiary"},
    {"highway": "tertiary", "sidewalk": "no"},
    {"highway": "secondary", "sidewalk": "both", "maxspeed": "35 mph"},
    {"highway": "primary"},
    {"highway": "footway"},
]

def test_seams_agree_walk_mode():
    route = [(33.75, -84.39), (33.75, -84.381)]
    for tags in CASES:
        way = {"id": 1, "tags": tags,
               "geometry": [{"lat": 33.75, "lon": -84.39}, {"lat": 33.75, "lon": -84.381}]}
        corridor_tier = evaluate_polyline(route, [way], mode="walk").stress_segments[0]["tier"]
        graph_tier = _score_from_tags(tags)["lts_tier"]
        assert corridor_tier == graph_tier, f"seam disagreement for {tags}"
```

- [ ] **Step 2:** Run — PASS (if any case fails, the fix goes in `pqs/lts.py`, never in a seam).
- [ ] **Step 3: Commit** — `git commit -m "Lock two-seam LTS agreement with integration test"`

---

### Task 7: iOS — stress line mode, model decoding, badge

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/AppState.swift:667` (`RouteLineDisplayMode`)
- Modify: `ios-native/BrightMaps/BrightMaps v2/Models/Route.swift` (decode `path_quality`)
- Modify: the map polyline builder — grep `RouteLineDisplayMode` usages outside AppState/HomeView (expected in `BrightMapsMapView.swift`); mirror the exact branch structure of the `.elevation` case
- Modify: route option/comparison card for the badge — `Views/RouteComparison/RouteComparisonCard.swift`
- Build: `xcodebuild -workspace "BrightMaps v2.xcworkspace" -scheme "BrightMaps" -destination "id=<booted-sim>" build`

- [ ] **Step 1: Model.** In `Models/Route.swift` add (following the existing `RouteShadeSegment` decoding style — snake_case keys come through the same JSON decoder):

```swift
struct RoutePathQuality: Codable, Equatable {
    var score: Int?
    var label: String
    var detail: String
    var stressSegments: [StressSegment]
    var confidence: String

    struct StressSegment: Codable, Equatable {
        var startPct: Double
        var endPct: Double
        var tier: Int
    }

    enum CodingKeys: String, CodingKey {
        case score, label, detail, confidence
        case stressSegments = "stress_segments"
    }
}
```

Add `var pathQuality: RoutePathQuality?` to `Route`, and thread it through wherever the route payload is decoded (grep `shade_segments` in the iOS networking layer to find the decode site; `path_quality` decodes beside it, optional so old backends don't break decoding).
- [ ] **Step 2: Mode enum.** In `AppState.swift` add `case stress` to `RouteLineDisplayMode` with `displayName: "Traffic"`, `icon: "car.fill"`, and legend:

```swift
case .stress:
    return [
        ("Calm", Color(hex: "#2D6A4F")),
        ("Moderate", Color(hex: "#A3B18A")),
        ("Busy", Color(hex: "#D9A441")),
        ("High traffic", Color(hex: "#E2483D"))
    ]
```

(HomeView's toggle/legend iterate `allCases` — no HomeView change needed. Verify visually.)
- [ ] **Step 3: Polyline coloring.** In the map polyline builder, mirror the `.elevation` branch: when `.stress` is active and `route.pathQuality?.stressSegments` is non-empty, split the route polyline by `startPct/endPct` (the elevation branch already has pct→coordinate interpolation to copy) and color per tier: 1 `#2D6A4F`, 2 `#A3B18A`, 3 `#D9A441`, 4 `#E2483D`. Empty/nil stress segments → single neutral `#9CA3AF` line (matches elevation's no-data behavior).
- [ ] **Step 4: Badge.** In `RouteComparisonCard.swift`, add a chip rendering `route.pathQuality?.label` when non-nil, styled identically to the existing shade percentage chip (same font tokens, `brightCaption`; no raw numbers — label string only). Free tier: no FeatureGate check (spec §8: badge+coloring are free).
- [ ] **Step 5: Build** the workspace — `** BUILD SUCCEEDED **` required.
- [ ] **Step 6: Visual verify** in simulator using the established step-pinning/screenshot method: request a route in Atlanta (graph city), toggle line mode to Traffic, screenshot; confirm legend + colored line + badge.
- [ ] **Step 7: Commit** — `git commit -m "Add Traffic stress route-line mode, path_quality decoding, and quiet/busy badge"`

---

### Task 8: Full regression + deploy gate

- [ ] **Step 1:** `python -m pytest tests/ -q` — full backend suite green.
- [ ] **Step 2:** iOS workspace build green.
- [ ] **Step 3:** Grep guard: `grep -rn "OVERPASS" backend/pqs/` must return nothing (hot path stays PostGIS-only).
- [ ] **Step 4:** **STOP.** Report to the user before any Railway deploy (session convention: deploys are user-authorized per instance).
