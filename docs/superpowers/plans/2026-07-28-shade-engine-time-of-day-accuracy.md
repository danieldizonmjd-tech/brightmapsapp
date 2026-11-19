# Shade Engine Time-of-Day Accuracy Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make shade % reflect real time-of-day sun exposure — a hard 100% at night everywhere it's used, and real (not synthetic) morning/evening growth from fixed building-height estimation and directional tree shadow projection.

**Architecture:** Three independent fixes sharing the existing (already-correct) sun-angle trig and canopy/building union fusion formula: (1) a single shared `night_shade_result()` helper used by every tier's nighttime branch, replacing three currently-inconsistent implementations; (2) an OSM-building-type-based height estimator plus a one-time SQL backfill for the ~14.7M buildings currently defaulted to a flat, usually-wrong 4.0m; (3) directional shadow projection for discrete OSM trees (reusing a generalized version of the existing building shadow-projection helper) and a bounded elevation-based scaling factor for the NLCD satellite canopy layer, which currently has zero hour-of-day sensitivity.

**Tech Stack:** Python 3.10, FastAPI, SQLAlchemy async + asyncpg, Shapely, PostgreSQL/PostGIS (Supabase), pytest. One Swift enum + color addition (`ShadeType.night`) for route-line rendering.

**Spec:** `docs/superpowers/specs/2026-07-28-shade-engine-time-of-day-accuracy-design.md`

**Test runner:** `cd "/Users/ilyessmoudden/Downloads/Insite WalkMaps 1/Insite Maps" && source .venv/bin/activate && python -m pytest <path> -v`

---

### Task 1: Shared night-shade helper

**Files:**
- Modify: `backend/shade/route_shade.py` (add function, near top after imports)
- Test: `tests/test_shade_night_override.py` (create)

- [ ] **Step 1: Write the failing test**

```python
"""Regression coverage for night = 100% shade, applied everywhere (CPCS,
route-line coloring, badges) via a single shared helper instead of three
previously-inconsistent per-tier implementations.
"""
from __future__ import annotations

from backend.shade.route_shade import NIGHT_SHADE_PERCENT, night_shade_result


def test_night_shade_result_avg_is_100():
    coords = [(-84.388, 33.749), (-84.386, 33.751), (-84.384, 33.753)]
    result = night_shade_result(coords, tier="tier1_night")
    assert result["avg_shade_percent"] == NIGHT_SHADE_PERCENT == 100.0


def test_night_shade_result_builds_real_segments_not_empty():
    coords = [(-84.388, 33.749), (-84.386, 33.751), (-84.384, 33.753)]
    result = night_shade_result(coords, tier="tier1_night")
    assert len(result["shade_segments"]) == 2
    for seg in result["shade_segments"]:
        assert seg["shade_percent"] == 100.0
        assert seg["shade_source"] == "night"
        assert seg["length_m"] > 0


def test_night_shade_result_breakdown_is_not_contradictory():
    """Previously-fixed class of bug (see the live-nav Shade Ahead widget
    fix): a headline % must never be paired with a breakdown that implies
    the opposite. 100% shade with 100% exposed would be exactly that."""
    coords = [(-84.388, 33.749), (-84.386, 33.751)]
    result = night_shade_result(coords, tier="nlcd_national")
    assert result["exposed_pct"] == 0.0
    assert result["combined_shade_pct"] == 100.0
    assert result["shade_available"] is True
    assert result["canopy_available"] is True


def test_night_shade_result_tier_is_preserved():
    coords = [(-84.388, 33.749), (-84.386, 33.751)]
    result = night_shade_result(coords, tier="tier1_night")
    assert result["shade_tier"] == "tier1_night"
```

- [ ] **Step 2: Run test to verify it fails**

Run: `python -m pytest tests/test_shade_night_override.py -v`
Expected: FAIL with `ImportError: cannot import name 'NIGHT_SHADE_PERCENT'`

- [ ] **Step 3: Add `night_shade_result` to `route_shade.py`**

Add this right after the existing imports (after the `from backend.shade.pipeline import (...)` block), before `_MAX_NATIONAL_POINTS` or wherever the first module-level constant currently is:

```python
NIGHT_SHADE_PERCENT = 100.0


def night_shade_result(coords: list[tuple[float, float]], tier: str) -> dict:
    """Canonical nighttime shade result. No sun above the horizon means no
    shade-relevant sun exposure risk at all, so shade is a guaranteed 100%
    everywhere it's consumed: CPCS scoring, the shade widget, badges, and
    route-line coloring. Builds real per-segment payloads (not an empty
    list) so the client has data to color the whole route line, not just a
    route-level average with nothing to render underneath it. Used by every
    tier's nighttime branch so behavior can't drift between call sites the
    way it previously did (Tier 1 showed a static canopy fallback, Tier 2
    showed an honest 0%, and routing.py's parallel Tier 2 implementation
    also showed 0% — three different numbers for the same condition).
    `coords` is `[(lon, lat), ...]`, matching this module's existing
    convention (see `_flatten_coords`, `_route_geohash`).
    """
    segments = []
    for index, (start, end) in enumerate(zip(coords, coords[1:])):
        segments.append({
            "index": index,
            "coordinates": [[start[0], start[1]], [end[0], end[1]]],
            "length_m": round(
                segment_length_meters(
                    Coordinate(lat=start[1], lon=start[0]),
                    Coordinate(lat=end[1], lon=end[0]),
                ),
                1,
            ),
            "shade_percent": NIGHT_SHADE_PERCENT,
            "shade_source": "night",
            "confidence": 1.0,
            "building_shade_pct": 0.0,
            "canopy_shade_pct": 0.0,
        })
    return {
        "avg_shade_percent": NIGHT_SHADE_PERCENT,
        "shade_segments": segments,
        "shade_available": True,
        "canopy_available": True,
        "shade_tier": tier,
        "shade_source": "night",
        "tree_shade_pct": 0.0,
        "building_shade_pct": 0.0,
        "combined_shade_pct": 100.0,
        "exposed_pct": 0.0,
    }
```

- [ ] **Step 4: Run test to verify it passes**

Run: `python -m pytest tests/test_shade_night_override.py -v`
Expected: PASS (4 tests)

- [ ] **Step 5: Commit**

```bash
git add backend/shade/route_shade.py tests/test_shade_night_override.py
git commit -m "Add shared night_shade_result() helper for consistent 100% night shade"
```

---

### Task 2: Wire the night helper into Tier 1 and Tier 2 (route_shade.py)

**Files:**
- Modify: `backend/shade/route_shade.py:244-246` (Tier 1 branch), `:389-394` (Tier 2 branch)
- Test: `tests/test_shade_night_override.py` (extend)

- [ ] **Step 1: Write the failing test**

Append to `tests/test_shade_night_override.py`:

```python
import asyncio
from datetime import datetime, timezone
from unittest.mock import patch

from backend.config.cities import CityConfig
from backend.shade.route_shade import _compute_tier1_fusion, _compute_tier2_nlcd_national


def test_tier1_fusion_returns_100_percent_at_night():
    coords = [(-84.388, 33.749), (-84.386, 33.751), (-84.384, 33.753)]
    night_dt = datetime(2026, 1, 1, 6, 0, tzinfo=timezone.utc)  # ~1am Atlanta local
    city = CityConfig(slug="atlanta", name="Atlanta", bbox=(-84.6, 33.6, -84.2, 33.9), timezone="America/New_York", has_buildings=True)

    result = asyncio.run(_compute_tier1_fusion(coords, night_dt, city, {"avg_shade_percent": 20.0, "shade_segments": []}))

    assert result["avg_shade_percent"] == 100.0
    assert result["shade_tier"] != "canopy_fallback"  # not the old static-canopy behavior


def test_tier2_nlcd_national_returns_100_percent_at_night():
    coords = [(-98.0, 39.0), (-97.998, 39.002)]  # rural CONUS point, outside the 25 cities
    night_dt = datetime(2026, 1, 1, 8, 0, tzinfo=timezone.utc)  # night across CONUS

    result = asyncio.run(_compute_tier2_nlcd_national(coords, night_dt, {"avg_shade_percent": 0.0, "shade_segments": []}))

    assert result["avg_shade_percent"] == 100.0
    assert result["shade_available"] is True
```

- [ ] **Step 2: Run test to verify it fails**

Run: `python -m pytest tests/test_shade_night_override.py -v -k "night_percent"`
Expected: FAIL — `_compute_tier1_fusion` returns whatever `fallback_canopy_shade`'s 20.0 was (not 100.0); Tier 2 returns 0.0, not 100.0

- [ ] **Step 3: Update the Tier 1 branch**

In `_compute_tier1_fusion`, find:

```python
    if not solar.is_daylight or solar.elevation_deg <= 0:
        # Nighttime — no building shadows possible; canopy fallback only.
        return _with_fallback_tier(fallback_canopy_shade)
```

Replace with:

```python
    if not solar.is_daylight or solar.elevation_deg <= 0:
        # Nighttime — no sun means no shade-relevant exposure risk at all,
        # regardless of tree/building coverage.
        return night_shade_result(coords, tier="tier1_night")
```

- [ ] **Step 4: Update the Tier 2 branch**

In `_compute_tier2_nlcd_national`, find:

```python
        result = _with_fallback_tier(
            {"avg_shade_percent": 0.0, "shade_segments": []},
            tier="nlcd_national",
        )
        result["canopy_available"] = True
        return result
```

Replace with:

```python
        return night_shade_result(coords, tier="nlcd_national")
```

- [ ] **Step 5: Run test to verify it passes**

Run: `python -m pytest tests/test_shade_night_override.py -v`
Expected: PASS (6 tests total)

- [ ] **Step 6: Run the existing shade test suite to check for regressions**

Run: `python -m pytest tests/test_route_shade_tier_fallback.py tests/test_national_nlcd_daylight_gating.py tests/test_shade_engine.py tests/test_shade_pipeline.py -v`
Expected: PASS — if any test asserted the *old* nighttime behavior (canopy fallback or 0%), update that assertion to expect 100.0 instead; do not weaken the new behavior to match old tests.

- [ ] **Step 7: Commit**

```bash
git add backend/shade/route_shade.py tests/test_shade_night_override.py
git commit -m "Use night_shade_result() for Tier 1 and Tier 2 nighttime branches"
```

---

### Task 3: Fix the parallel night implementation in routing.py

**Files:**
- Modify: `backend/routers/routing.py:21` (import), `:1011-1018` (night branch)
- Test: `tests/test_shade_route_endpoint.py` or a new focused test

- [ ] **Step 1: Write the failing test**

Create `tests/test_national_nlcd_route_shade_night.py`:

```python
"""_national_nlcd_route_shade (routing.py) is a second, parallel
implementation of the Tier 2 NLCD-national nighttime check that already
existed alongside route_shade.py's — it must show the same 100% night
result via the same shared helper, not its own independent 0% value.
"""
from __future__ import annotations

import asyncio
from datetime import datetime, timezone

from backend.routers.routing import _national_nlcd_route_shade


def test_national_nlcd_route_shade_returns_100_at_night():
    polyline = [[-98.0, 39.0], [-97.998, 39.002], [-97.996, 39.004]]
    night_dt = datetime(2026, 1, 1, 8, 0, tzinfo=timezone.utc)

    result = asyncio.run(_national_nlcd_route_shade(polyline, night_dt))

    assert result["avg_shade_percent"] == 100.0
    assert result["shade_available"] is True
```

- [ ] **Step 2: Run test to verify it fails**

Run: `python -m pytest tests/test_national_nlcd_route_shade_night.py -v`
Expected: FAIL — current code returns `avg_shade_percent: 0.0, shade_available: False`

- [ ] **Step 3: Update the import**

In `backend/routers/routing.py`, find:

```python
from backend.shade.route_shade import compute_fused_route_shade
```

Replace with:

```python
from backend.shade.route_shade import compute_fused_route_shade, night_shade_result
```

- [ ] **Step 4: Update the night branch**

In `_national_nlcd_route_shade`, find:

```python
    if not _route_is_daylight(polyline, dt or datetime.now(timezone.utc)):
        return {
            "avg_shade_percent": 0.0,
            "shade_segments": [],
            "shade_available": False,
            "canopy_available": True,
            "shade_tier": "nlcd_national",
        }
```

Replace with:

```python
    if not _route_is_daylight(polyline, dt or datetime.now(timezone.utc)):
        coords = [(pt[0], pt[1]) for pt in polyline]
        return night_shade_result(coords, tier="nlcd_national")
```

- [ ] **Step 5: Run test to verify it passes**

Run: `python -m pytest tests/test_national_nlcd_route_shade_night.py -v`
Expected: PASS

- [ ] **Step 6: Commit**

```bash
git add backend/routers/routing.py tests/test_national_nlcd_route_shade_night.py
git commit -m "Fix routing.py's parallel nighttime shade implementation to match route_shade.py"
```

---

### Task 4: iOS — add `.night` ShadeType case

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/Models/Route.swift:146-199`
- Modify: `ios-native/BrightMaps/BrightMaps v2/Extensions/Color+BrightMaps.swift` (near line 106, the other `shade*` colors)

- [ ] **Step 1: Add the color**

In `Color+BrightMaps.swift`, right after the existing `shadeUnknown` line:

```swift
    static let shadeUnknown  = Color(hex: "#A8B5A0")   // no canopy data
    static let shadeNight    = Color(hex: "#4A5578")   // no sun exposure risk — distinct from tree/building/combined
```

- [ ] **Step 2: Add the `.night` case to `ShadeType`**

In `Route.swift`, update the enum and its three computed properties plus the `from(_:)` parser:

```swift
enum ShadeType: String, Codable, Equatable, CaseIterable {
    case tree
    case building
    case combined
    case mixed
    case exposed
    case national   // NLCD national raster — tree canopy outside the 25 cities
    case night      // no sun above the horizon — shade is a non-factor
    case unknown    // no per-segment source data

    var color: Color {
        switch self {
        case .tree: return .shadeTree
        case .building: return .shadeBuilding
        case .combined, .mixed: return .shadeCombined
        case .exposed: return .shadeExposed
        case .national: return .shadeTree   // it IS tree canopy — same visual
        case .night: return .shadeNight
        case .unknown: return .shadeUnknown
        }
    }

    var label: String {
        switch self {
        case .tree: return "Tree shade"
        case .building: return "Building shade"
        case .combined, .mixed: return "Tree + building"
        case .exposed: return "Full sun"
        case .national: return "Tree canopy"
        case .night: return "Nighttime"
        case .unknown: return "No data"
        }
    }

    var icon: String {
        switch self {
        case .tree, .national: return "tree"
        case .building: return "building.2"
        case .combined, .mixed: return "tree"   // tree icon, color differentiates
        case .exposed: return "sun.max"
        case .night: return "moon.stars.fill"
        case .unknown: return "questionmark.circle"
        }
    }

    /// Maps a server `shade_source` / `shade_type` string to a ShadeType.
    /// Never guesses — missing or unrecognised sources render as `.unknown`.
    static func from(_ source: String?) -> ShadeType {
        switch (source ?? "").lowercased() {
        case "tree", "canopy": return .tree
        case "building": return .building
        case "combined", "mixed": return .combined
        case "exposed", "sun", "none": return .exposed
        case "nlcd_national": return .national
        case "nlcd_canopy_precomputed": return .tree
        case "night": return .night
        default: return .unknown
        }
    }
}
```

- [ ] **Step 3: Build to verify it compiles**

Run: `cd "/Users/ilyessmoudden/Downloads/Insite WalkMaps 1/Insite Maps/ios-native" && xcodebuild -workspace "BrightMaps v2.xcworkspace" -scheme "BrightMaps" -destination "id=980E70AD-3DE8-4C12-AE12-9911ED144F22" build CODE_SIGNING_ALLOWED=NO 2>&1 | tail -20`
Expected: `** BUILD SUCCEEDED **` — a `switch` over `ShadeType` anywhere else in the codebase without a `.night` case (and no `default:`) will fail to compile here, which is the point: it surfaces every place that needs to handle the new case.

- [ ] **Step 4: If the build fails on a non-exhaustive switch**

Read the file/line Xcode reports, add a `case .night:` arm there matching the pattern of the nearest existing case (usually `.exposed` or `.unknown` is the safest visual default to copy if the file doesn't have an obvious "night" concept of its own).

- [ ] **Step 5: Commit**

```bash
git add "ios-native/BrightMaps/BrightMaps v2/Models/Route.swift" "ios-native/BrightMaps/BrightMaps v2/Extensions/Color+BrightMaps.swift"
git commit -m "Add ShadeType.night case for nighttime route-line coloring"
```

---

### Task 5: Building height estimation from OSM tags

**Files:**
- Modify: `backend/data/ingest/ingest_spatial.py:324-341` (`extract_height_m`)
- Test: `tests/test_building_height_estimation.py` (create)

- [ ] **Step 1: Write the failing test**

```python
"""65.9% of the 22.3M ingested buildings default to a flat 4.0m height
because they have no real `height` or `building:levels` OSM tag. That
default was blind to building type, so a 5-story downtown building and a
1-story house were modeled identically — flattening the sun-angle shadow
math regardless of the underlying trig being correct. This estimates from
the OSM `building=*` type tag instead of one flat number for everything.
"""
from backend.data.ingest.ingest_spatial import (
    DEFAULT_BUILDING_HEIGHT_M,
    estimate_building_height_m,
    extract_height_m,
)


def test_house_estimates_two_story_height():
    assert estimate_building_height_m("house") == 6.0


def test_apartments_estimates_mid_rise_height():
    assert estimate_building_height_m("apartments") == 12.0


def test_commercial_and_retail_estimate_low_rise_height():
    assert estimate_building_height_m("commercial") == 9.0
    assert estimate_building_height_m("retail") == 9.0


def test_industrial_estimates_warehouse_height():
    assert estimate_building_height_m("industrial") == 8.0


def test_garage_estimates_small_structure_height():
    assert estimate_building_height_m("garage") == 3.0


def test_skyscraper_estimates_tall_height():
    assert estimate_building_height_m("skyscraper") == 100.0


def test_generic_yes_tag_and_missing_tag_use_default():
    assert estimate_building_height_m("yes") == DEFAULT_BUILDING_HEIGHT_M
    assert estimate_building_height_m(None) == DEFAULT_BUILDING_HEIGHT_M
    assert estimate_building_height_m("") == DEFAULT_BUILDING_HEIGHT_M


def test_case_insensitive():
    assert estimate_building_height_m("House") == 6.0
    assert estimate_building_height_m("APARTMENTS") == 12.0


def test_extract_height_m_prefers_real_height_tag_over_estimate():
    assert extract_height_m({"height": "22.5", "building": "house"}) == 22.5


def test_extract_height_m_prefers_levels_over_type_estimate():
    assert extract_height_m({"building:levels": "4", "building": "house"}) == 14.0


def test_extract_height_m_falls_back_to_type_estimate():
    assert extract_height_m({"building": "apartments"}) == 12.0
    assert extract_height_m({}) == DEFAULT_BUILDING_HEIGHT_M
```

- [ ] **Step 2: Run test to verify it fails**

Run: `python -m pytest tests/test_building_height_estimation.py -v`
Expected: FAIL with `ImportError: cannot import name 'estimate_building_height_m'`

- [ ] **Step 3: Implement the estimator**

In `backend/data/ingest/ingest_spatial.py`, find:

```python
def extract_height_m(tags: dict[str, Any]) -> float:
    height_str = str(tags.get("height") or "").strip().lower()
    if height_str:
        try:
            height_val = float(height_str.replace("m", "").replace(" ", "").split(";")[0])
            return min(height_val, 500.0)
        except (ValueError, IndexError):
            pass

    levels_str = str(tags.get("building:levels") or "").strip()
    if levels_str:
        try:
            levels = float(levels_str.split(";")[0])
            return min(levels * 3.5, 500.0)
        except (ValueError, IndexError):
            pass

    return 4.0
```

Replace with:

```python
BUILDING_TYPE_HEIGHT_ESTIMATES_M: dict[str, float] = {
    "house": 6.0,
    "detached": 6.0,
    "residential": 6.0,
    "semidetached_house": 6.0,
    "apartments": 12.0,
    "commercial": 9.0,
    "retail": 9.0,
    "office": 9.0,
    "industrial": 8.0,
    "warehouse": 8.0,
    "garage": 3.0,
    "garages": 3.0,
    "shed": 3.0,
    "carport": 3.0,
    "roof": 3.0,
    "skyscraper": 100.0,
    "tower": 100.0,
    "church": 12.0,
    "cathedral": 12.0,
}
DEFAULT_BUILDING_HEIGHT_M = 6.0


def estimate_building_height_m(building_tag: str | None) -> float:
    """Estimate a building's height from its OSM `building=*` type tag when
    no explicit height or level count is available. These are well-
    established community height heuristics (a house is roughly 2 stories,
    apartments run mid-rise, commercial/retail tends to be low-rise with a
    tall ground floor, etc.) rather than a single flat default applied to
    every building regardless of type — see the design doc for the measured
    22.3M-building dataset this replaces (65.9% previously defaulted to a
    flat 4.0m regardless of whether they were a house or a mid-rise
    apartment building)."""
    tag = (building_tag or "").strip().lower()
    return BUILDING_TYPE_HEIGHT_ESTIMATES_M.get(tag, DEFAULT_BUILDING_HEIGHT_M)


def extract_height_m(tags: dict[str, Any]) -> float:
    height_str = str(tags.get("height") or "").strip().lower()
    if height_str:
        try:
            height_val = float(height_str.replace("m", "").replace(" ", "").split(";")[0])
            return min(height_val, 500.0)
        except (ValueError, IndexError):
            pass

    levels_str = str(tags.get("building:levels") or "").strip()
    if levels_str:
        try:
            levels = float(levels_str.split(";")[0])
            return min(levels * 3.5, 500.0)
        except (ValueError, IndexError):
            pass

    return estimate_building_height_m(tags.get("building"))
```

- [ ] **Step 4: Run test to verify it passes**

Run: `python -m pytest tests/test_building_height_estimation.py -v`
Expected: PASS (13 tests)

- [ ] **Step 5: Commit**

```bash
git add backend/data/ingest/ingest_spatial.py tests/test_building_height_estimation.py
git commit -m "Estimate building height from OSM building type instead of a flat 4.0m default"
```

---

### Task 6: Backfill existing buildings with the improved height estimate

**Files:**
- Create: `backend/scripts/backfill_building_heights.py`
- Test: `tests/test_backfill_building_heights.py` (create)

- [ ] **Step 1: Write the failing test**

```python
"""The 4.0m flat default was already baked into ~14.7M of the 22.3M
ingested building rows at ingest time — the improved estimator in Task 5
only affects buildings ingested from now on. This backfill recomputes
height_m for exactly those already-defaulted rows using their own stored
`building` tag column, without touching rows that have a real (non-default)
height. Uses a fake in-memory session, not the real database, so it's
cheap to run in CI and doesn't depend on Supabase connectivity.
"""
from __future__ import annotations

import asyncio
from unittest.mock import AsyncMock, MagicMock, patch

from backend.scripts.backfill_building_heights import backfill_building_heights


def test_backfill_issues_update_matching_old_default_only():
    session = MagicMock()
    result = MagicMock()
    result.rowcount = 42
    session.execute = AsyncMock(return_value=result)
    session.commit = AsyncMock()

    from contextlib import asynccontextmanager

    @asynccontextmanager
    async def session_cm():
        yield session

    with patch("backend.scripts.backfill_building_heights.AsyncSessionLocal", side_effect=session_cm):
        updated = asyncio.run(backfill_building_heights())

    assert updated == 42
    session.execute.assert_awaited_once()
    sql_text = str(session.execute.call_args.args[0])
    assert "WHERE height_m = 4.0" in sql_text
    assert "WHEN building = 'house' THEN 6.0" in sql_text
    assert "WHEN building = 'apartments' THEN 12.0" in sql_text
    session.commit.assert_awaited_once()
```

- [ ] **Step 2: Run test to verify it fails**

Run: `python -m pytest tests/test_backfill_building_heights.py -v`
Expected: FAIL — `backend.scripts.backfill_building_heights` doesn't exist yet

- [ ] **Step 3: Write the backfill script**

Create `backend/scripts/backfill_building_heights.py`:

```python
"""One-time backfill: recompute height_m for buildings that were ingested
with the old flat 4.0m fallback, using their already-stored `building` OSM
tag and the improved per-type height estimator. This is a data-only UPDATE
— it does not re-fetch anything from OSM, since the `building` tag value is
already stored per row (see ingest_spatial.py).

Only rows at exactly the old default value (4.0) are touched. A real OSM
height tag being precisely 4.0m is vanishingly rare in practice, and this
matches the exact 14.7M-row population measured before this fix.

Run: python -m backend.scripts.backfill_building_heights
See: docs/superpowers/specs/2026-07-28-shade-engine-time-of-day-accuracy-design.md
"""
from __future__ import annotations

import asyncio

from sqlalchemy import text

from backend.data.ingest.ingest_spatial import (
    BUILDING_TYPE_HEIGHT_ESTIMATES_M,
    DEFAULT_BUILDING_HEIGHT_M,
)
from backend.db import AsyncSessionLocal

OLD_FLAT_DEFAULT_HEIGHT_M = 4.0


def _build_update_sql() -> str:
    when_clauses = "\n".join(
        f"        WHEN building = '{tag}' THEN {height}"
        for tag, height in BUILDING_TYPE_HEIGHT_ESTIMATES_M.items()
    )
    return f"""
    UPDATE buildings
    SET height_m = CASE
{when_clauses}
        ELSE {DEFAULT_BUILDING_HEIGHT_M}
    END
    WHERE height_m = {OLD_FLAT_DEFAULT_HEIGHT_M}
    """


async def backfill_building_heights() -> int:
    sql = _build_update_sql()
    async with AsyncSessionLocal() as session:
        result = await session.execute(text(sql))
        await session.commit()
        return result.rowcount


async def main() -> None:
    updated = await backfill_building_heights()
    print(f"Backfilled height_m for {updated} buildings.")


if __name__ == "__main__":
    asyncio.run(main())
```

- [ ] **Step 4: Run test to verify it passes**

Run: `python -m pytest tests/test_backfill_building_heights.py -v`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add backend/scripts/backfill_building_heights.py tests/test_backfill_building_heights.py
git commit -m "Add one-time backfill script for the improved building height estimate"
```

- [ ] **Step 6: Run the real backfill against the live database (after this plan's Task 9 full-suite check, and with explicit user go-ahead — this mutates 14.7M production rows)**

Run: `cd "/Users/ilyessmoudden/Downloads/Insite WalkMaps 1/Insite Maps" && source .venv/bin/activate && python -m backend.scripts.backfill_building_heights`
Expected output: `Backfilled height_m for <N> buildings.` where N is close to the previously-measured 14,722,221 (some may have shifted if ingestion has run again since).

---

### Task 7: Generalize building shadow projection for reuse by trees

**Files:**
- Modify: `backend/shade/building_shadow.py:31-50`
- Test: `tests/test_shade_engine.py` or a new focused test — create `tests/test_shadow_projection.py`

- [ ] **Step 1: Write the failing test**

```python
"""project_shadow's actual geometry math (translate a footprint by the
sun-angle-derived shadow vector, then take the convex hull of original +
translated) is identical for a building polygon and a tree's circular
crown — only the footprint shape differs. This generalizes it so
canopy.py's tree shadows (Task 8) can reuse the exact same, already-correct
trig instead of duplicating it.
"""
from shapely.geometry import Point

from backend.shade.building_shadow import BuildingRecord, project_shadow, project_shadow_for_footprint
from backend.shade.solar import SolarPosition


def test_project_shadow_for_footprint_matches_project_shadow_for_a_building():
    footprint = Point(-84.388, 33.749).buffer(0.0001)  # tiny square-ish footprint
    solar = SolarPosition(elevation_deg=20.0, azimuth_deg=100.0, is_daylight=True)
    building = BuildingRecord(footprint=footprint, height_m=15.0, centroid_lat=33.749)

    via_building_api = project_shadow(building, solar)
    via_generic_api = project_shadow_for_footprint(footprint, 15.0, 33.749, solar)

    assert via_building_api is not None
    assert via_generic_api is not None
    assert via_building_api.equals(via_generic_api)


def test_project_shadow_for_footprint_grows_at_lower_elevation():
    footprint = Point(-84.388, 33.749).buffer(0.0001)
    high_sun = SolarPosition(elevation_deg=60.0, azimuth_deg=100.0, is_daylight=True)
    low_sun = SolarPosition(elevation_deg=10.0, azimuth_deg=100.0, is_daylight=True)

    shadow_high = project_shadow_for_footprint(footprint, 15.0, 33.749, high_sun)
    shadow_low = project_shadow_for_footprint(footprint, 15.0, 33.749, low_sun)

    assert shadow_high is not None and shadow_low is not None
    assert shadow_low.area > shadow_high.area


def test_project_shadow_for_footprint_returns_none_at_night():
    footprint = Point(-84.388, 33.749).buffer(0.0001)
    night = SolarPosition(elevation_deg=-5.0, azimuth_deg=100.0, is_daylight=False)

    assert project_shadow_for_footprint(footprint, 15.0, 33.749, night) is None
```

- [ ] **Step 2: Run test to verify it fails**

Run: `python -m pytest tests/test_shadow_projection.py -v`
Expected: FAIL with `ImportError: cannot import name 'project_shadow_for_footprint'`

- [ ] **Step 3: Generalize `project_shadow`**

In `backend/shade/building_shadow.py`, find:

```python
def project_shadow(building: BuildingRecord, solar: SolarPosition) -> Polygon | MultiPolygon | None:
    """Project a building footprint into a shadow polygon for a solar position."""
    mult = shadow_length_multiplier(solar.elevation_deg)
    if mult is None or building.height_m <= 0:
        return None

    shadow_length_m = min(building.height_m * mult, 500.0)
    shadow_dir_rad = math.radians(shadow_direction_deg(solar.azimuth_deg))
    dx_m = shadow_length_m * math.sin(shadow_dir_rad)
    dy_m = shadow_length_m * math.cos(shadow_dir_rad)
    dlon, dlat = _meters_to_degrees(dx_m, dy_m, building.centroid_lat)

    translated = translate(building.footprint, xoff=dlon, yoff=dlat)

    # A pure union of original and translated footprints leaves gaps for long
    # shadows. Convex hull gives the swept area expected by the routing overlay.
    swept = unary_union([building.footprint, translated]).convex_hull
    if swept.is_empty:
        return None
    return swept
```

Replace with:

```python
def project_shadow_for_footprint(
    footprint: FootprintGeometry,
    height_m: float,
    centroid_lat: float,
    solar: SolarPosition,
) -> Polygon | MultiPolygon | None:
    """Project any footprint (a building polygon, a tree's circular crown,
    etc.) into a shadow polygon for a solar position. This is the shared
    geometry math behind `project_shadow` (buildings) and canopy.py's tree
    shadow projection — only the footprint shape differs between them."""
    mult = shadow_length_multiplier(solar.elevation_deg)
    if mult is None or height_m <= 0:
        return None

    shadow_length_m = min(height_m * mult, 500.0)
    shadow_dir_rad = math.radians(shadow_direction_deg(solar.azimuth_deg))
    dx_m = shadow_length_m * math.sin(shadow_dir_rad)
    dy_m = shadow_length_m * math.cos(shadow_dir_rad)
    dlon, dlat = _meters_to_degrees(dx_m, dy_m, centroid_lat)

    translated = translate(footprint, xoff=dlon, yoff=dlat)

    # A pure union of original and translated footprints leaves gaps for long
    # shadows. Convex hull gives the swept area expected by the routing overlay.
    swept = unary_union([footprint, translated]).convex_hull
    if swept.is_empty:
        return None
    return swept


def project_shadow(building: BuildingRecord, solar: SolarPosition) -> Polygon | MultiPolygon | None:
    """Project a building footprint into a shadow polygon for a solar position."""
    return project_shadow_for_footprint(building.footprint, building.height_m, building.centroid_lat, solar)
```

- [ ] **Step 4: Run test to verify it passes**

Run: `python -m pytest tests/test_shadow_projection.py -v`
Expected: PASS (3 tests)

- [ ] **Step 5: Run existing building shadow tests to confirm no regression**

Run: `python -m pytest tests/test_shade_engine.py tests/test_shade_pipeline.py -v -k "shadow or building"`
Expected: PASS

- [ ] **Step 6: Commit**

```bash
git add backend/shade/building_shadow.py tests/test_shadow_projection.py
git commit -m "Generalize project_shadow so tree shadows can reuse the same trig"
```

---

### Task 8: Directional tree shadows + elevation-scaled NLCD canopy

**Files:**
- Modify: `backend/shade/canopy.py` (function signature + tree loop + new NLCD scaling)
- Modify: `backend/shade/pipeline.py:181-184` (pass `solar` into the call)
- Test: `tests/test_tree_shadow_projection.py` (create), `tests/test_nlcd_elevation_scaling.py` (create)

- [ ] **Step 1: Write the failing tests**

Create `tests/test_nlcd_elevation_scaling.py`:

```python
"""NLCD satellite canopy % has no discrete tree position/height, so true
geometric shadow projection isn't possible for it (unlike discrete OSM
trees or buildings). This applies a bounded scaling factor instead,
grounded in the same shadow_length_multiplier trig used everywhere else:
1.0x at a ~45 degree "baseline" sun angle, growing as the sun drops,
capped at 2.0x so it can't run away — reflecting that the same real
canopy % casts a wider ground shadow at low sun angles.
"""
from backend.shade.canopy import _nlcd_elevation_scale


def test_scale_is_baseline_at_45_degrees():
    assert _nlcd_elevation_scale(45.0) == 1.0


def test_scale_is_baseline_above_45_degrees():
    assert _nlcd_elevation_scale(60.0) == 1.0
    assert _nlcd_elevation_scale(90.0) == 1.0


def test_scale_grows_below_45_degrees():
    # 26.57 degrees is where 1/tan(elevation) hits the 2.0x cap (see below),
    # so these two points are chosen to sit clearly above that boundary —
    # both still on the rising part of the curve, not already saturated.
    assert _nlcd_elevation_scale(40.0) > 1.0
    assert _nlcd_elevation_scale(30.0) > _nlcd_elevation_scale(40.0)


def test_scale_is_capped_at_2x():
    # Below ~26.57 degrees elevation, 1/tan(elevation) alone would exceed
    # 2.0x — these are all in that saturated zone and must clamp equal,
    # not keep climbing.
    assert _nlcd_elevation_scale(20.0) == 2.0
    assert _nlcd_elevation_scale(10.0) == 2.0
    assert _nlcd_elevation_scale(1.0) == 2.0
```

Create `tests/test_tree_shadow_projection.py`:

```python
"""Discrete OSM trees were modeled as a static circle around the trunk —
accurate only for a near-overhead midday sun. This projects the crown
circle directionally (same trig as buildings) so a segment near a tree
shows more shade at a low sun angle than at a high one, using a real tree
height where tagged, else a fixed 10.0m mature street-tree default (98.7%
of ingested trees have no real height tag)."""
from datetime import datetime, timezone

from backend.shade.canopy import DEFAULT_TREE_HEIGHT_M, compute_segment_canopy_shade
from backend.shade.solar import SolarPosition
from shapely.geometry import LineString


def _segment_north_of_tree(tree_lon: float, tree_lat: float) -> LineString:
    """~16.7m to ~33.4m due north of the tree. `project_shadow_for_footprint`
    unions the tree's original crown position with its shadow-shifted
    position and takes the convex hull, so the shaded area is a continuous
    "sausage" from the tree out to the shadow tip, not just a circle at the
    far end — any segment inside that reach picks up coverage. Azimuth=180
    (sun due south) puts the shadow direction at due north (0 degrees: see
    `shadow_direction_deg`), so a segment placed north of the tree sits
    inside the shadow's reach once it's long enough, and outside it when
    it's short. With a 10m assumed tree height: elevation=60 degrees gives
    a ~5.8m shadow (tip at ~10.3m including the 4.5m crown radius — short of
    this segment); elevation=10 degrees gives a ~56.7m shadow (tip at
    ~61.2m — well past it)."""
    return LineString([(tree_lon, tree_lat + 0.00015), (tree_lon, tree_lat + 0.0003)])


def test_low_sun_angle_produces_more_tree_shade_than_high_sun_angle():
    tree = {
        "lat": 33.749, "lon": -84.388, "crown_radius_m": 4.5,
        "height_m": None, "is_deciduous": False,
    }
    segment = _segment_north_of_tree(-84.388, 33.749)
    dt = datetime(2026, 6, 21, 16, 0, tzinfo=timezone.utc)  # summer, for a stable seasonal factor

    high_sun = SolarPosition(elevation_deg=60.0, azimuth_deg=180.0, is_daylight=True)
    low_sun = SolarPosition(elevation_deg=10.0, azimuth_deg=180.0, is_daylight=True)

    result_high = compute_segment_canopy_shade(segment, 33.749, -84.388, dt, [], [tree], high_sun)
    result_low = compute_segment_canopy_shade(segment, 33.749, -84.388, dt, [], [tree], low_sun)

    assert result_low["canopy_shade_fraction"] > result_high["canopy_shade_fraction"] == 0.0


def test_default_tree_height_used_when_untagged():
    assert DEFAULT_TREE_HEIGHT_M == 10.0
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `python -m pytest tests/test_nlcd_elevation_scaling.py tests/test_tree_shadow_projection.py -v`
Expected: FAIL — `_nlcd_elevation_scale`, `DEFAULT_TREE_HEIGHT_M` don't exist yet; `compute_segment_canopy_shade` doesn't accept a `solar` argument yet

- [ ] **Step 3: Update `canopy.py`**

Add these imports at the top of `backend/shade/canopy.py` (alongside the existing `from .season import seasonal_canopy_factor`):

```python
from .building_shadow import project_shadow_for_footprint
from .solar import SolarPosition, shadow_length_multiplier
```

Add these constants near `CANOPY_QUERY_BUFFER_M`:

```python
DEFAULT_TREE_HEIGHT_M = 10.0
NLCD_ELEVATION_BASELINE_DEG = 45.0
NLCD_ELEVATION_SCALE_CAP = 2.0


def _nlcd_elevation_scale(elevation_deg: float) -> float:
    """Scale factor for NLCD canopy %, reflecting that the same real canopy
    casts a wider ground shadow at low sun angles — bounded so it can't run
    away, since NLCD gives no discrete tree position/height to project
    geometrically the way discrete OSM trees or buildings can be. 1.0x at
    the ~45 degree baseline (where shadow_length_multiplier is exactly
    1.0), growing below that, capped at 2.0x."""
    current_mult = shadow_length_multiplier(elevation_deg)
    if current_mult is None:
        return 1.0
    baseline_mult = shadow_length_multiplier(NLCD_ELEVATION_BASELINE_DEG) or 1.0
    return min(NLCD_ELEVATION_SCALE_CAP, max(1.0, current_mult / baseline_mult))
```

Update `compute_segment_canopy_shade`'s signature and body — find:

```python
def compute_segment_canopy_shade(
    segment_line: LineString,
    segment_centroid_lat: float,
    segment_centroid_lon: float,
    dt: datetime,
    nlcd_rows: list[dict],
    osm_trees: list[dict],
) -> dict[str, float | int]:
```

Replace with:

```python
def compute_segment_canopy_shade(
    segment_line: LineString,
    segment_centroid_lat: float,
    segment_centroid_lon: float,
    dt: datetime,
    nlcd_rows: list[dict],
    osm_trees: list[dict],
    solar: SolarPosition,
) -> dict[str, float | int]:
```

Inside the function, find the tree loop:

```python
            for tree in osm_trees:
                tree_lat = float(tree["lat"])
                tree_point = Point(float(tree["lon"]), tree_lat)
                crown_radius = float(tree["crown_radius_m"] or 4.5)
                crown_deg = _meters_to_lon_degrees(crown_radius, tree_lat)
                crown_circle = tree_point.buffer(crown_deg)

                sf = seasonal_canopy_factor(
                    lat=tree_lat,
                    day_of_year=day_of_year,
                    is_deciduous=tree["is_deciduous"],
                )
                density_bucket = height_to_density_bucket(tree["height_m"])
                density = TREE_HEIGHT_SHADE_DENSITY.get(density_bucket, 0.70)
                effective_fraction = sf * density
                if effective_fraction <= 0.2:
                    continue

                intersection = segment_line.intersection(crown_circle)
                if not intersection.is_empty:
                    total_weighted_length += intersection.length * effective_fraction
```

Replace with:

```python
            for tree in osm_trees:
                tree_lat = float(tree["lat"])
                tree_lon = float(tree["lon"])
                tree_point = Point(tree_lon, tree_lat)
                crown_radius = float(tree["crown_radius_m"] or 4.5)
                crown_deg = _meters_to_lon_degrees(crown_radius, tree_lat)
                crown_circle = tree_point.buffer(crown_deg)

                sf = seasonal_canopy_factor(
                    lat=tree_lat,
                    day_of_year=day_of_year,
                    is_deciduous=tree["is_deciduous"],
                )
                density_bucket = height_to_density_bucket(tree["height_m"])
                density = TREE_HEIGHT_SHADE_DENSITY.get(density_bucket, 0.70)
                effective_fraction = sf * density
                if effective_fraction <= 0.2:
                    continue

                tree_height_m = float(tree["height_m"]) if tree["height_m"] else DEFAULT_TREE_HEIGHT_M
                projected_shadow = project_shadow_for_footprint(crown_circle, tree_height_m, tree_lat, solar)
                shadow_shape = projected_shadow if projected_shadow is not None else crown_circle

                intersection = segment_line.intersection(shadow_shape)
                if not intersection.is_empty:
                    total_weighted_length += intersection.length * effective_fraction
```

Find the NLCD fraction line:

```python
    nlcd_seasonal = seasonal_canopy_factor(
        lat=segment_centroid_lat,
        day_of_year=day_of_year,
        is_deciduous=None,
    )
    nlcd_shade_fraction = (nlcd_tcc_avg / 100.0) * nlcd_seasonal
```

Replace with:

```python
    nlcd_seasonal = seasonal_canopy_factor(
        lat=segment_centroid_lat,
        day_of_year=day_of_year,
        is_deciduous=None,
    )
    nlcd_shade_fraction = min(
        1.0,
        (nlcd_tcc_avg / 100.0) * nlcd_seasonal * _nlcd_elevation_scale(solar.elevation_deg),
    )
```

- [ ] **Step 4: Update the call site in `pipeline.py`**

Find:

```python
    if solar.is_daylight:
        canopy_result = compute_segment_canopy_shade(
            segment_line, centroid_lat, centroid_lon, dt, nlcd_rows, osm_trees
        )
```

Replace with:

```python
    if solar.is_daylight:
        canopy_result = compute_segment_canopy_shade(
            segment_line, centroid_lat, centroid_lon, dt, nlcd_rows, osm_trees, solar
        )
```

- [ ] **Step 5: Run tests to verify they pass**

Run: `python -m pytest tests/test_nlcd_elevation_scaling.py tests/test_tree_shadow_projection.py -v`
Expected: PASS (6 tests)

- [ ] **Step 6: Fix the one existing test file that calls `compute_segment_canopy_shade` directly**

`tests/test_canopy_osm_blend.py` has three calls to `compute_segment_canopy_shade(...)` without the new required `solar` argument. Add the import and a fixed 45-degree-elevation `SolarPosition` (the `_nlcd_elevation_scale` baseline angle, i.e. a 1.0x scale — these tests are about the OSM/NLCD blend logic, not time-of-day, so a neutral elevation keeps their original assertions valid unchanged).

In `tests/test_canopy_osm_blend.py`, find:

```python
from shapely.geometry import LineString

from backend.shade.canopy import compute_segment_canopy_shade
```

Replace with:

```python
from shapely.geometry import LineString

from backend.shade.canopy import compute_segment_canopy_shade
from backend.shade.solar import SolarPosition

_NEUTRAL_SOLAR = SolarPosition(elevation_deg=45.0, azimuth_deg=180.0, is_daylight=True)
```

Then find both call sites in `test_sparse_nonoverlapping_osm_trees_do_not_reduce_below_nlcd_baseline`:

```python
    with_osm = compute_segment_canopy_shade(segment, 40.7505, -73.9695, dt, nlcd_rows, far_trees)
    without_osm = compute_segment_canopy_shade(segment, 40.7505, -73.9695, dt, nlcd_rows, [])
```

Replace with:

```python
    with_osm = compute_segment_canopy_shade(segment, 40.7505, -73.9695, dt, nlcd_rows, far_trees, _NEUTRAL_SOLAR)
    without_osm = compute_segment_canopy_shade(segment, 40.7505, -73.9695, dt, nlcd_rows, [], _NEUTRAL_SOLAR)
```

And in `test_osm_trees_overlapping_segment_can_raise_estimate_above_nlcd`, find:

```python
    result = compute_segment_canopy_shade(segment, 40.7505, -73.9695, dt, nlcd_rows, dense_trees)
```

Replace with:

```python
    result = compute_segment_canopy_shade(segment, 40.7505, -73.9695, dt, nlcd_rows, dense_trees, _NEUTRAL_SOLAR)
```

- [ ] **Step 7: Run the full existing shade suite for regressions**

Run: `python -m pytest tests/test_canopy_osm_blend.py tests/test_shade_engine.py tests/test_shade_pipeline.py tests/test_shade_narrative.py tests/test_shade_route_endpoint.py tests/test_shade_segment_position.py tests/test_route_shade_tier_fallback.py tests/test_national_nlcd_daylight_gating.py -v`
Expected: PASS across all of them.

- [ ] **Step 8: Commit**

```bash
git add backend/shade/canopy.py backend/shade/pipeline.py tests/test_nlcd_elevation_scaling.py tests/test_tree_shadow_projection.py tests/test_canopy_osm_blend.py
git commit -m "Add directional tree shadow projection and elevation-scaled NLCD canopy"
```

---

### Task 9: Full regression pass and deploy

**Files:** none (verification only)

- [ ] **Step 1: Run the complete backend test suite**

Run: `cd "/Users/ilyessmoudden/Downloads/Insite WalkMaps 1/Insite Maps" && source .venv/bin/activate && python -m pytest tests/ -q --ignore=tests/test_cache.py 2>&1 | tail -40`
Expected: same 18 pre-existing, unrelated failures as always (network/external-API dependent — test_comfort_api, test_crime_pittsburgh, test_elevation, test_feedback, test_green_scorer, test_lighting_scorer, test_perf_budget, test_phase45_platform, test_surface_scorer, test_traffic_speed_scorer), zero new failures, all new shade-engine tests passing.

- [ ] **Step 2: Build the iOS app to confirm the ShadeType.night addition compiles clean end-to-end**

Run: `cd "/Users/ilyessmoudden/Downloads/Insite WalkMaps 1/Insite Maps/ios-native" && xcodebuild -workspace "BrightMaps v2.xcworkspace" -scheme "BrightMaps" -destination "id=980E70AD-3DE8-4C12-AE12-9911ED144F22" build CODE_SIGNING_ALLOWED=NO 2>&1 | tail -20`
Expected: `** BUILD SUCCEEDED **`

- [ ] **Step 3: Check with the user before running the production backfill (Task 6, Step 6) and before deploying**

The backfill mutates ~14.7M rows in the live Supabase database and the deploy pushes all of this to production — both are exactly the kind of action that needs an explicit go-ahead, not an assumed one.

- [ ] **Step 4: Deploy to Railway (only after user confirms)**

Run: `export PATH="/Users/ilyessmoudden/.npm-global/bin:$PATH" && cd "/Users/ilyessmoudden/Downloads/Insite WalkMaps 1/Insite Maps" && railway up --detach`
Then poll `railway status` until the service shows `● Online` with no `Building`/`Deploying` suffix.

- [ ] **Step 5: Run the backfill against production (only after user confirms, and after the deploy in Step 4 is confirmed Online)**

Run: `python -m backend.scripts.backfill_building_heights`
