"""Tests for the shade/shadow engine.

Tests cover:
- Solar position calculations at known dates/times/locations
- Shadow length and direction calculations
- ShadowGeometryEngine shade scoring
- ShadeScorer route scoring
- Daily shade forecasts
"""
import math
import pytest
from datetime import datetime, timezone, timedelta
from unittest.mock import patch, MagicMock

# ── Solar Position Tests ───────────────────────────────────────────────────────


class TestSolarPositionCalculator:
    """Test the SolarPositionCalculator class."""
    
    def test_init_valid_coordinates(self):
        """Test initialization with valid coordinates."""
        from backend.solar import SolarPositionCalculator
        
        calc = SolarPositionCalculator(33.749, -84.388)
        assert calc.lat == 33.749
        assert calc.lng == -84.388
    
    def test_init_invalid_latitude(self):
        """Test initialization with invalid latitude."""
        from backend.solar import SolarPositionCalculator
        
        with pytest.raises(ValueError, match="Invalid latitude"):
            SolarPositionCalculator(95.0, -84.388)
    
    def test_init_invalid_longitude(self):
        """Test initialization with invalid longitude."""
        from backend.solar import SolarPositionCalculator
        
        with pytest.raises(ValueError, match="Invalid longitude"):
            SolarPositionCalculator(33.749, -185.0)
    
    def test_get_position_at_noon_summer(self):
        """Test sun position at solar noon in summer (high elevation expected)."""
        from backend.solar import SolarPositionCalculator
        
        # June 21, 2024 at noon UTC — summer solstice
        calc = SolarPositionCalculator(33.749, -84.388)
        dt = datetime(2024, 6, 21, 17, 0, 0, tzinfo=timezone.utc)  # ~noon local time
        
        pos = calc.get_position(dt)
        
        # Sun should be high in the sky in Atlanta in summer
        assert pos.elevation > 60, f"Expected high sun elevation, got {pos.elevation}"
        assert pos.is_daylight == True
        assert pos.intensity > 0.8, f"Expected high intensity, got {pos.intensity}"
    
    def test_get_position_at_midnight(self):
        """Test sun position at midnight (below horizon)."""
        from backend.solar import SolarPositionCalculator
        
        calc = SolarPositionCalculator(33.749, -84.388)
        dt = datetime(2024, 6, 21, 4, 0, 0, tzinfo=timezone.utc)  # ~midnight local
        
        pos = calc.get_position(dt)
        
        # Sun should be below horizon
        assert pos.elevation < 0, f"Expected negative elevation, got {pos.elevation}"
        assert pos.intensity == 0.0
    
    def test_get_position_returns_sunposition(self):
        """Test that get_position returns a SunPosition dataclass."""
        from backend.solar import SolarPositionCalculator, SunPosition
        
        calc = SolarPositionCalculator(33.749, -84.388)
        dt = datetime(2024, 6, 21, 17, 0, 0, tzinfo=timezone.utc)
        
        pos = calc.get_position(dt)
        
        assert isinstance(pos, SunPosition)
        assert hasattr(pos, 'azimuth')
        assert hasattr(pos, 'elevation')
        assert hasattr(pos, 'intensity')
        assert hasattr(pos, 'is_daylight')
        assert hasattr(pos, 'time')
    
    def test_intensity_zero_at_night(self):
        """Test that intensity is 0 when sun is below horizon."""
        from backend.solar import SolarPositionCalculator
        
        calc = SolarPositionCalculator(33.749, -84.388)
        
        # Check intensity at midnight
        midnight = datetime(2024, 6, 21, 4, 0, 0, tzinfo=timezone.utc)
        pos = calc.get_position(midnight)
        
        assert pos.intensity == 0.0
    
    def test_intensity_increases_with_elevation(self):
        """Test that intensity increases as sun rises."""
        from backend.solar import SolarPositionCalculator
        
        calc = SolarPositionCalculator(33.749, -84.388)
        
        # Morning (low sun) vs noon (high sun)
        morning = datetime(2024, 6, 21, 12, 0, 0, tzinfo=timezone.utc)  # ~8am local
        noon = datetime(2024, 6, 21, 17, 0, 0, tzinfo=timezone.utc)  # ~1pm local
        
        pos_morning = calc.get_position(morning)
        pos_noon = calc.get_position(noon)
        
        # Both should have some intensity since it's daytime
        assert pos_morning.intensity > 0
        assert pos_noon.intensity > 0
        
        # Noon should have higher intensity (if sun is higher)
        if pos_noon.elevation > pos_morning.elevation:
            assert pos_noon.intensity >= pos_morning.intensity
    
    def test_caching_returns_same_result(self):
        """Test that repeated calls return cached results."""
        from backend.solar import SolarPositionCalculator
        
        calc = SolarPositionCalculator(33.749, -84.388)
        dt = datetime(2024, 6, 21, 17, 0, 0, tzinfo=timezone.utc)
        
        pos1 = calc.get_position(dt)
        pos2 = calc.get_position(dt)
        
        # Should be the same object from cache
        assert pos1.azimuth == pos2.azimuth
        assert pos1.elevation == pos2.elevation
    
    def test_sunrise_sunset_normal_day(self):
        """Test sunrise/sunset calculation for a normal day."""
        from backend.solar import SolarPositionCalculator
        
        calc = SolarPositionCalculator(33.749, -84.388)
        date = datetime(2024, 6, 21, 12, 0, 0, tzinfo=timezone.utc)
        
        sunrise, sunset = calc.get_sunrise_sunset(date)
        
        assert sunrise is not None
        assert sunset is not None
        
        # In Atlanta, sunrise should be around 10:00-12:00 UTC (6-8am local)
        assert 9 <= sunrise.hour <= 14
        # Sunset wraps around to next day in UTC for Atlanta summer
        # Just verify we got valid times
        assert isinstance(sunrise, datetime)
        assert isinstance(sunset, datetime)
    
    def test_is_daylight_civil_twilight(self):
        """Test that is_daylight considers civil twilight (-6°)."""
        from backend.solar import SolarPositionCalculator
        
        calc = SolarPositionCalculator(33.749, -84.388)
        
        # Civil twilight (sun just below horizon) should still be "daylight"
        # Find a time just after sunset
        dt = datetime(2024, 6, 21, 0, 30, 0, tzinfo=timezone.utc)  # ~8:30pm local
        pos = calc.get_position(dt)
        
        # Should be true if elevation > -6°
        if pos.elevation > -6.0:
            assert pos.is_daylight == True


class TestShadowLengthCalculation:
    """Test shadow length calculations."""
    
    def test_shadow_length_at_45_degrees(self):
        """Test shadow length when sun is at 45° elevation."""
        from backend.solar import get_shadow_length
        
        # At 45°, tan(45°) = 1, so shadow = building height
        building_height = 10.0
        result = get_shadow_length(building_height, 45.0)
        
        assert abs(result - 10.0) < 0.01, f"Expected ~10m shadow, got {result}"
    
    def test_shadow_length_at_low_angle(self):
        """Test shadow length at low sun angle (long shadows)."""
        from backend.solar import get_shadow_length
        
        building_height = 10.0
        result = get_shadow_length(building_height, 10.0)
        
        # At 10°, shadow should be much longer than building
        expected = building_height / math.tan(math.radians(10.0))
        assert abs(result - expected) < 0.01
        assert result > building_height * 5  # Much longer than building
    
    def test_shadow_length_at_high_angle(self):
        """Test shadow length at high sun angle (short shadows)."""
        from backend.solar import get_shadow_length
        
        building_height = 10.0
        result = get_shadow_length(building_height, 80.0)
        
        # At 80°, shadow should be short
        expected = building_height / math.tan(math.radians(80.0))
        assert abs(result - expected) < 0.01
        assert result < building_height  # Shorter than building
    
    def test_shadow_length_below_horizon(self):
        """Test shadow length when sun is below horizon."""
        from backend.solar import get_shadow_length
        
        result = get_shadow_length(10.0, -5.0)
        assert result == 0.0
    
    def test_shadow_length_at_zenith(self):
        """Test shadow length when sun is directly overhead."""
        from backend.solar import get_shadow_length
        
        result = get_shadow_length(10.0, 90.0)
        assert result == 0.0
    
    def test_shadow_direction(self):
        """Test shadow direction is opposite to sun azimuth."""
        from backend.solar import get_shadow_direction
        
        # Sun in the east (90°) -> shadow to the west (270°)
        assert get_shadow_direction(90.0) == 270.0
        
        # Sun in the south (180°) -> shadow to the north (0°)
        assert get_shadow_direction(180.0) == 0.0
        
        # Sun in the west (270°) -> shadow to the east (90°)
        assert get_shadow_direction(270.0) == 90.0


# ── Shadow Geometry Engine Tests ───────────────────────────────────────────────


class TestShadowGeometryEngine:
    """Test the ShadowGeometryEngine class."""
    
    @pytest.fixture
    def mock_buildings(self):
        """Create mock building data."""
        return [
            {
                "footprint": [
                    [-84.388, 33.749],
                    [-84.387, 33.749],
                    [-84.387, 33.750],
                    [-84.388, 33.750],
                ],
                "height": 30.0,
            },
            {
                "footprint": [
                    [-84.386, 33.749],
                    [-84.385, 33.749],
                    [-84.385, 33.750],
                    [-84.386, 33.750],
                ],
                "height": 20.0,
            },
        ]
    
    @pytest.fixture
    def mock_trees(self):
        """Create mock tree data."""
        return [
            {
                "type": "tree",
                "lat": 33.7495,
                "lng": -84.3875,
                "radius": 5.0,
            },
        ]
    
    def test_engine_initialization(self, mock_buildings, mock_trees):
        """Test engine initialization with buildings and trees."""
        from backend.shadow import ShadowGeometryEngine
        
        engine = ShadowGeometryEngine(
            buildings=mock_buildings,
            trees=mock_trees,
            center_lat=33.749,
            center_lng=-84.388,
        )
        
        assert engine.buildings == mock_buildings
        assert engine.trees == mock_trees
        assert engine.center_lat == 33.749
    
    def test_compute_segment_shades_daytime(self, mock_buildings):
        """Test segment shade computation during daytime."""
        from backend.shadow import ShadowGeometryEngine
        
        engine = ShadowGeometryEngine(
            buildings=mock_buildings,
            trees=None,
            center_lat=33.749,
            center_lng=-84.388,
        )
        
        # Use a daytime hour
        dt = datetime(2024, 6, 21, 17, 0, 0, tzinfo=timezone.utc)  # noon local
        
        # Test point that might be in shadow
        coords = [(-84.388, 33.749)]
        results = engine.compute_segment_shades(coords, dt)
        
        assert len(results) == 1
        result = results[0]
        
        assert result.lat == 33.749
        assert result.lng == -84.388
        assert 0.0 <= result.shade_score <= 1.0
        assert result.sun_intensity > 0  # Daytime
    
    def test_compute_segment_shades_nighttime(self, mock_buildings):
        """Test segment shade computation at night."""
        from backend.shadow import ShadowGeometryEngine
        
        engine = ShadowGeometryEngine(
            buildings=mock_buildings,
            trees=None,
            center_lat=33.749,
            center_lng=-84.388,
        )
        
        # Use a nighttime hour
        dt = datetime(2024, 6, 21, 4, 0, 0, tzinfo=timezone.utc)  # midnight local
        
        coords = [(-84.388, 33.749)]
        results = engine.compute_segment_shades(coords, dt)
        
        assert len(results) == 1
        result = results[0]
        
        # At night, intensity should be 0
        assert result.sun_intensity == 0.0
    
    def test_shade_source_identification(self, mock_buildings, mock_trees):
        """Test that shade source is correctly identified."""
        from backend.shadow import ShadowGeometryEngine, ShadeSource
        
        engine = ShadowGeometryEngine(
            buildings=mock_buildings,
            trees=mock_trees,
            center_lat=33.749,
            center_lng=-84.388,
        )
        
        dt = datetime(2024, 6, 21, 17, 0, 0, tzinfo=timezone.utc)
        
        # Test multiple points
        coords = [
            (-84.390, 33.749),  # Far from buildings/trees
            (-84.3875, 33.7495),  # Near tree
        ]
        results = engine.compute_segment_shades(coords, dt)
        
        for result in results:
            assert result.shade_source in [
                ShadeSource.NONE,
                ShadeSource.BUILDING,
                ShadeSource.TREE,
                ShadeSource.BOTH,
            ]
    
    def test_compute_route_shade(self, mock_buildings):
        """Test route shade computation."""
        from backend.shadow import ShadowGeometryEngine
        
        engine = ShadowGeometryEngine(
            buildings=mock_buildings,
            trees=None,
            center_lat=33.749,
            center_lng=-84.388,
        )
        
        dt = datetime(2024, 6, 21, 17, 0, 0, tzinfo=timezone.utc)
        
        route = [
            (-84.390, 33.749),
            (-84.388, 33.749),
            (-84.386, 33.749),
        ]
        
        result = engine.compute_route_shade(route, dt)
        
        assert 0.0 <= result.avg_shade <= 1.0
        assert result.total_distance_m >= 0
        assert len(result.segments) > 0
        assert "building" in result.shade_by_source or "none" in result.shade_by_source


class TestShadeScorer:
    """Test the ShadeScorer class."""
    
    @pytest.fixture
    def mock_buildings(self):
        return [
            {
                "footprint": [
                    [-84.388, 33.749],
                    [-84.387, 33.749],
                    [-84.387, 33.750],
                    [-84.388, 33.750],
                ],
                "height": 30.0,
            },
        ]
    
    @pytest.mark.asyncio
    async def test_score_segment(self, mock_buildings):
        """Test scoring a single segment."""
        from backend.shade_scorer import ShadeScorer
        
        scorer = ShadeScorer(
            buildings=mock_buildings,
            trees=None,
            lat=33.749,
            lng=-84.388,
        )
        
        segment_data = {
            "lng": -84.388,
            "lat": 33.749,
            "dt": datetime(2024, 6, 21, 17, 0, 0, tzinfo=timezone.utc),
        }
        
        score = await scorer.score_segment(segment_data)
        
        assert 0.0 <= score <= 1.0
    
    @pytest.mark.asyncio
    async def test_score_segment_at_night(self, mock_buildings):
        """Test that night returns score of 1.0 (best for pedestrian)."""
        from backend.shade_scorer import ShadeScorer
        
        scorer = ShadeScorer(
            buildings=mock_buildings,
            trees=None,
            lat=33.749,
            lng=-84.388,
        )
        
        segment_data = {
            "lng": -84.388,
            "lat": 33.749,
            "dt": datetime(2024, 6, 21, 4, 0, 0, tzinfo=timezone.utc),  # midnight
        }
        
        score = await scorer.score_segment(segment_data)
        
        # At night, shade is irrelevant — should be best score
        assert score == 1.0
    
    @pytest.mark.asyncio
    async def test_score_route(self, mock_buildings):
        """Test scoring an entire route."""
        from backend.shade_scorer import ShadeScorer
        
        scorer = ShadeScorer(
            buildings=mock_buildings,
            trees=None,
            lat=33.749,
            lng=-84.388,
        )
        
        route_coords = [
            [-84.390, 33.749],
            [-84.388, 33.749],
            [-84.386, 33.749],
        ]
        
        dt = datetime(2024, 6, 21, 17, 0, 0, tzinfo=timezone.utc)
        
        result = await scorer.score_route(route_coords, dt)
        
        assert "avg_shade" in result
        assert "shade_timeline" in result
        assert "shaded_segments" in result
        assert "sun_intensity" in result
        assert 0.0 <= result["avg_shade"] <= 1.0
    
    @pytest.mark.asyncio
    async def test_score_route_at_night(self, mock_buildings):
        """Test that route at night returns full shade."""
        from backend.shade_scorer import ShadeScorer
        
        scorer = ShadeScorer(
            buildings=mock_buildings,
            trees=None,
            lat=33.749,
            lng=-84.388,
        )
        
        route_coords = [
            [-84.390, 33.749],
            [-84.388, 33.749],
        ]
        
        dt = datetime(2024, 6, 21, 4, 0, 0, tzinfo=timezone.utc)  # midnight
        
        result = await scorer.score_route(route_coords, dt)
        
        assert result["avg_shade"] == 1.0
        assert result["is_night"] is True


# ── Daily Forecast Tests ───────────────────────────────────────────────────────


class TestDailyForecast:
    """Test daily shade forecast functionality."""
    
    def test_compute_daily_shade_forecast(self):
        """Test computing a daily shade forecast."""
        from backend.shadow import compute_daily_shade_forecast
        
        coords = [(-84.388, 33.749), (-84.386, 33.749)]
        date = datetime(2024, 6, 21, 12, 0, 0, tzinfo=timezone.utc)
        
        # Use empty buildings to speed up test
        forecast = compute_daily_shade_forecast(
            coords, date, 33.749, -84.388,
            buildings=[], trees=None,
            interval_minutes=60,  # Hourly for speed
        )
        
        # Should have multiple time points
        assert len(forecast) > 0
        
        # All values should be shade fractions
        for iso_time, shade in forecast.items():
            assert 0.0 <= shade <= 1.0
    
    def test_get_hourly_shade_forecast(self):
        """Test getting hourly aggregated forecast."""
        from backend.shadow import get_hourly_shade_forecast
        
        coords = [(-84.388, 33.749), (-84.386, 33.749)]
        date = datetime(2024, 6, 21, 12, 0, 0, tzinfo=timezone.utc)
        
        hourly = get_hourly_shade_forecast(
            coords, date, 33.749, -84.388,
            buildings=[], trees=None,
        )
        
        # Should have hourly data
        assert len(hourly) > 0
        
        for entry in hourly:
            assert "hour" in entry
            assert "shade_pct" in entry
            assert "intensity" in entry
            assert 0 <= entry["hour"] <= 23
            assert 0 <= entry["shade_pct"] <= 100


# ── Integration Tests ──────────────────────────────────────────────────────────


class TestIntegration:
    """Integration tests for the shade engine."""
    
    @pytest.mark.asyncio
    async def test_full_pipeline(self):
        """Test the full shade scoring pipeline."""
        from backend.shade_scorer import ShadeScorer
        from backend.shadow import ShadowGeometryEngine
        
        # Create a simple route in Atlanta
        route = [
            [-84.3902, 33.7490],
            [-84.3880, 33.7490],
            [-84.3860, 33.7490],
        ]
        
        # Mock building near the route
        buildings = [
            {
                "footprint": [
                    [-84.3885, 33.7488],
                    [-84.3875, 33.7488],
                    [-84.3875, 33.7492],
                    [-84.3885, 33.7492],
                ],
                "height": 25.0,
            },
        ]
        
        # Score the route
        scorer = ShadeScorer(
            buildings=buildings,
            trees=None,
            lat=33.749,
            lng=-84.388,
        )
        
        dt = datetime(2024, 6, 21, 17, 0, 0, tzinfo=timezone.utc)
        result = await scorer.score_route(route, dt)
        
        # Validate result structure
        assert "avg_shade" in result
        assert "shade_by_source" in result
        assert isinstance(result["shade_timeline"], list)
    
    def test_segment_shade_result_to_dict(self):
        """Test SegmentShadeResult serialization."""
        from backend.shadow import SegmentShadeResult, ShadeSource
        
        result = SegmentShadeResult(
            lat=33.749,
            lng=-84.388,
            shade_score=0.75,
            shade_source=ShadeSource.BUILDING,
            sun_intensity=0.9,
        )
        
        d = result.to_dict()
        
        assert d["lat"] == 33.749
        assert d["lng"] == -84.388
        assert d["shade_score"] == 0.75
        assert d["shade_source"] == "building"
        assert d["sun_intensity"] == 0.9
    
    def test_route_shade_result_to_dict(self):
        """Test RouteShadeResult serialization."""
        from backend.shadow import RouteShadeResult, SegmentShadeResult, ShadeSource
        
        segments = [
            SegmentShadeResult(33.749, -84.388, 0.8, ShadeSource.BUILDING, 0.9),
            SegmentShadeResult(33.750, -84.387, 0.2, ShadeSource.NONE, 0.9),
        ]
        
        result = RouteShadeResult(
            avg_shade=0.5,
            avg_sun_intensity=0.9,
            total_distance_m=100.0,
            shaded_distance_m=50.0,
            segments=segments,
            shade_by_source={"building": 0.5, "none": 0.5},
        )
        
        d = result.to_dict()
        
        assert d["avg_shade"] == 0.5
        assert d["total_distance_m"] == 100.0
        assert len(d["segments"]) == 2
        assert d["shade_by_source"]["building"] == 0.5


if __name__ == "__main__":
    pytest.main([__file__, "-v"])
