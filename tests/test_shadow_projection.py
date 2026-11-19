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
