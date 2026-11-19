"""Tests for the Phase 7 shade computation pipeline."""

from __future__ import annotations

from datetime import datetime, timezone

from shapely.geometry import LineString, Polygon

from backend.shade.building_shadow import (
    BuildingRecord,
    compute_segment_building_shade,
    project_shadow,
)
from backend.shade.fusion import fuse_shade
from backend.shade.season import seasonal_canopy_factor
from backend.shade.solar import (
    SolarPosition,
    compute_solar_position,
    shadow_direction_deg,
    shadow_length_multiplier,
)


class TestSolarPosition:
    def test_solar_noon_elevation_atlanta(self):
        dt = datetime(2025, 6, 21, 17, 0, 0, tzinfo=timezone.utc)
        pos = compute_solar_position(33.75, -84.39, dt)
        assert pos.is_daylight
        assert 70 < pos.elevation_deg < 82

    def test_solar_elevation_sunrise(self):
        dt = datetime(2025, 6, 21, 10, 30, 0, tzinfo=timezone.utc)
        pos = compute_solar_position(33.75, -84.39, dt)
        assert pos.elevation_deg < 15

    def test_no_daylight_at_night(self):
        dt = datetime(2025, 6, 21, 5, 0, 0, tzinfo=timezone.utc)
        pos = compute_solar_position(33.75, -84.39, dt)
        assert not pos.is_daylight

    def test_shadow_length_at_45_degrees(self):
        mult = shadow_length_multiplier(45.0)
        assert mult is not None
        assert abs(mult - 1.0) < 0.01

    def test_shadow_length_at_30_degrees(self):
        mult = shadow_length_multiplier(30.0)
        assert mult is not None
        assert abs(mult - 1.732) < 0.05

    def test_shadow_direction_opposite_sun(self):
        assert shadow_direction_deg(90.0) == 270.0
        assert shadow_direction_deg(180.0) == 0.0
        assert shadow_direction_deg(270.0) == 90.0


class TestBuildingShadow:
    def _make_building(self, lon_center=0.0, lat_center=0.0, size_deg=0.0001, height=10.0):
        half = size_deg / 2
        footprint = Polygon(
            [
                (lon_center - half, lat_center - half),
                (lon_center + half, lat_center - half),
                (lon_center + half, lat_center + half),
                (lon_center - half, lat_center + half),
            ]
        )
        return BuildingRecord(footprint=footprint, height_m=height, centroid_lat=lat_center)

    def test_shadow_projects_in_correct_direction(self):
        solar = SolarPosition(elevation_deg=45.0, azimuth_deg=180.0, is_daylight=True)
        building = self._make_building(lon_center=0.0, lat_center=0.0)
        shadow = project_shadow(building, solar)
        assert shadow is not None
        assert not shadow.is_empty
        assert shadow.centroid.y > building.footprint.centroid.y - 0.0001

    def test_no_shadow_at_night(self):
        solar = SolarPosition(elevation_deg=-10.0, azimuth_deg=0.0, is_daylight=False)
        building = self._make_building()
        assert project_shadow(building, solar) is None

    def test_segment_fully_shaded(self):
        solar = SolarPosition(elevation_deg=30.0, azimuth_deg=180.0, is_daylight=True)
        building = BuildingRecord(
            footprint=Polygon([(-0.01, -0.01), (0.01, -0.01), (0.01, 0.01), (-0.01, 0.01)]),
            height_m=50.0,
            centroid_lat=0.0,
        )
        segment = LineString([(0.0, 0.0), (0.0001, 0.0)])
        fraction = compute_segment_building_shade(segment, [building], solar, 11.0)
        assert fraction > 0.8


class TestSeasonalCanopy:
    def test_summer_full_canopy(self):
        factor = seasonal_canopy_factor(lat=33.75, day_of_year=172, is_deciduous=True)
        assert factor > 0.9

    def test_winter_bare_deciduous(self):
        factor = seasonal_canopy_factor(lat=41.88, day_of_year=355, is_deciduous=True)
        assert factor < 0.25

    def test_evergreen_always_full(self):
        factor = seasonal_canopy_factor(lat=33.75, day_of_year=355, is_deciduous=False)
        assert factor == 1.0

    def test_subtropical_minimal_seasonality(self):
        summer = seasonal_canopy_factor(lat=25.77, day_of_year=172, is_deciduous=True)
        winter = seasonal_canopy_factor(lat=25.77, day_of_year=355, is_deciduous=True)
        assert summer - winter < 0.20


class TestFusion:
    def test_additive_independence(self):
        result = fuse_shade(0.5, 0.5, 0.9, 0.8)
        expected = 0.5 + (0.5 * 0.85) - (0.5 * 0.5 * 0.85)
        assert abs(result.total_shade_percent - expected * 100) < 2.0

    def test_full_building_shade_caps_at_100(self):
        result = fuse_shade(1.0, 1.0, 1.0, 1.0)
        assert result.total_shade_percent <= 100.0

    def test_shade_source_labeling(self):
        assert fuse_shade(0.8, 0.1, 1.0, 1.0).shade_source == "building"
        assert fuse_shade(0.1, 0.8, 1.0, 1.0).shade_source == "canopy"
        assert fuse_shade(0.7, 0.7, 1.0, 1.0).shade_source == "mixed"
        assert fuse_shade(0.05, 0.05, 1.0, 1.0).shade_source == "none"

