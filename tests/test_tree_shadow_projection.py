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
