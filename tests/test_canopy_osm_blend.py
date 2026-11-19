"""compute_segment_canopy_shade() must never let sparse OSM tree data pull the
canopy estimate below what NLCD alone already supports — a handful of OSM
tree tags that don't overlap the segment line means "OSM's individual tree
layer is incomplete here" (the normal case almost everywhere), not "there is
confirmed no canopy." Regression test for a real user report: a route
labeled as using both canopy + building data showed dramatically LOWER shade
than the same corridor's canopy-only reading."""
from datetime import datetime, timezone

from shapely.geometry import LineString

from backend.shade.canopy import compute_segment_canopy_shade
from backend.shade.solar import SolarPosition

_NEUTRAL_SOLAR = SolarPosition(elevation_deg=45.0, azimuth_deg=180.0, is_daylight=True)


def test_sparse_nonoverlapping_osm_trees_do_not_reduce_below_nlcd_baseline():
    segment = LineString([(-73.97, 40.75), (-73.969, 40.751)])
    dt = datetime(2026, 7, 8, 18, 0, tzinfo=timezone.utc)  # July, near-peak foliage

    nlcd_rows = [{"lon": -73.9695, "lat": 40.7505, "tcc_percent": 60}]

    # Two OSM trees far enough from the segment line that they contribute
    # ~zero shade fraction, but still count toward "completeness" and would
    # discount the NLCD baseline under the old formula.
    far_trees = [
        {"lon": -73.960, "lat": 40.740, "crown_radius_m": 3.0, "height_m": 6.0, "leaf_type": "broadleaf", "is_deciduous": True},
        {"lon": -73.958, "lat": 40.742, "crown_radius_m": 3.0, "height_m": 6.0, "leaf_type": "broadleaf", "is_deciduous": True},
    ]

    with_osm = compute_segment_canopy_shade(segment, 40.7505, -73.9695, dt, nlcd_rows, far_trees, _NEUTRAL_SOLAR)
    without_osm = compute_segment_canopy_shade(segment, 40.7505, -73.9695, dt, nlcd_rows, [], _NEUTRAL_SOLAR)

    assert with_osm["canopy_shade_fraction"] >= without_osm["canopy_shade_fraction"], (
        f"Sparse non-overlapping OSM trees reduced the estimate: "
        f"{with_osm['canopy_shade_fraction']} < {without_osm['canopy_shade_fraction']}"
    )


def test_osm_trees_overlapping_segment_can_raise_estimate_above_nlcd():
    segment = LineString([(-73.97, 40.75), (-73.969, 40.751)])
    dt = datetime(2026, 7, 8, 18, 0, tzinfo=timezone.utc)

    nlcd_rows = [{"lon": -73.9695, "lat": 40.7505, "tcc_percent": 5}]
    dense_trees = [
        {"lon": -73.9698, "lat": 40.7503, "crown_radius_m": 6.0, "height_m": 15.0, "leaf_type": "broadleaf", "is_deciduous": True},
        {"lon": -73.9695, "lat": 40.7505, "crown_radius_m": 6.0, "height_m": 15.0, "leaf_type": "broadleaf", "is_deciduous": True},
        {"lon": -73.9692, "lat": 40.7507, "crown_radius_m": 6.0, "height_m": 15.0, "leaf_type": "broadleaf", "is_deciduous": True},
    ]

    result = compute_segment_canopy_shade(segment, 40.7505, -73.9695, dt, nlcd_rows, dense_trees, _NEUTRAL_SOLAR)
    nlcd_only = (5.0 / 100.0)

    assert result["canopy_shade_fraction"] > nlcd_only
