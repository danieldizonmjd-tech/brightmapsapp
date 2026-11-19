"""Tests for backend/shade/pipeline.py's per-segment shade computation."""
from datetime import datetime, timezone

from shapely.strtree import STRtree
from shapely.geometry import Point

from backend.shade.pipeline import Coordinate, _CorridorIndex, compute_segment_shade


def _corridor_with_canopy_and_trees() -> _CorridorIndex:
    """A corridor with real canopy/tree data but no buildings, so the only
    question is whether canopy contributes shade or not."""
    canopy_rows = [{"lon": -118.2600, "lat": 34.0600, "tcc_percent": 60}]
    tree_rows = [
        {
            "lon": -118.2600,
            "lat": 34.0600,
            "crown_radius_m": 6.0,
            "height_m": 12.0,
            "leaf_type": "broadleaf",
            "is_deciduous": False,
        }
    ]
    return _CorridorIndex(
        building_records=[],
        building_tree=None,
        canopy_rows=canopy_rows,
        canopy_tree=STRtree([Point(r["lon"], r["lat"]) for r in canopy_rows]),
        tree_rows=tree_rows,
        tree_tree=STRtree([Point(r["lon"], r["lat"]) for r in tree_rows]),
    )


def test_canopy_shade_present_during_daylight():
    corridor = _corridor_with_canopy_and_trees()
    start = Coordinate(lat=34.0598, lon=-118.2605)
    end = Coordinate(lat=34.0602, lon=-118.2595)
    # Noon UTC in July at this longitude is solidly midday local time.
    dt = datetime(2026, 7, 15, 20, 0, tzinfo=timezone.utc)

    segment = compute_segment_shade(0, start, end, dt, corridor)

    assert segment.canopy_shade_pct > 0, "expected real canopy coverage to produce nonzero shade in daylight"


def test_canopy_shade_zeroed_at_night():
    """Shade means protection from direct sun — with no sun above the horizon
    there's nothing to be shaded from, so canopy shouldn't report nonzero
    coverage at night even though the physical tree/canopy data is unchanged."""
    corridor = _corridor_with_canopy_and_trees()
    start = Coordinate(lat=34.0598, lon=-118.2605)
    end = Coordinate(lat=34.0602, lon=-118.2595)
    # Deep night local time at this longitude.
    dt = datetime(2026, 7, 15, 9, 0, tzinfo=timezone.utc)

    segment = compute_segment_shade(0, start, end, dt, corridor)

    assert segment.canopy_shade_pct == 0.0
    assert segment.building_shade_pct == 0.0
    assert segment.shade_percent == 0.0
