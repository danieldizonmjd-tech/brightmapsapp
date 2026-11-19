"""
Unit tests for backend.aqi_scorer.

Tests cover:
- AQI calculation from pollutant concentrations
- EPA category label generation
- Pedestrian risk label generation (shifted thresholds)
- Score conversion (0-1 scale)
- Fallback behavior when no stations available
- Route scoring aggregation
"""

from __future__ import annotations

import pytest
from unittest.mock import AsyncMock, patch, MagicMock
from datetime import datetime, timezone

from backend.aqi_scorer import (
    AQIScorer,
    AQIEstimate,
    _calculate_aqi_component,
    _aqi_to_score,
    _get_aqi_label,
    pedestrian_aqi_label,
    _interpolate_aqi,
    _apply_micro_environment_adjustment,
    PM25_BREAKPOINTS,
    PM10_BREAKPOINTS,
    O3_BREAKPOINTS,
)


# ---------------------------------------------------------------------------
# AQI Calculation Tests
# ---------------------------------------------------------------------------

class TestAQICalculation:
    """Test EPA AQI breakpoint calculations."""

    def test_pm25_good_range(self):
        """PM2.5 0-12 μg/m³ should produce AQI 0-50."""
        assert _calculate_aqi_component(0.0, PM25_BREAKPOINTS) == 0
        assert _calculate_aqi_component(6.0, PM25_BREAKPOINTS) == 25
        assert _calculate_aqi_component(12.0, PM25_BREAKPOINTS) == 50

    def test_pm25_moderate_range(self):
        """PM2.5 12.1-35.4 μg/m³ should produce AQI 51-100."""
        assert _calculate_aqi_component(12.1, PM25_BREAKPOINTS) == 51
        assert 70 <= _calculate_aqi_component(23.75, PM25_BREAKPOINTS) <= 80  # Mid-range
        assert _calculate_aqi_component(35.4, PM25_BREAKPOINTS) == 100

    def test_pm25_unhealthy_sensitive_range(self):
        """PM2.5 35.5-55.4 μg/m³ should produce AQI 101-150."""
        assert _calculate_aqi_component(35.5, PM25_BREAKPOINTS) == 101
        assert _calculate_aqi_component(55.4, PM25_BREAKPOINTS) == 150

    def test_pm25_unhealthy_range(self):
        """PM2.5 55.5-150.4 μg/m³ should produce AQI 151-200."""
        assert _calculate_aqi_component(55.5, PM25_BREAKPOINTS) == 151
        assert _calculate_aqi_component(150.4, PM25_BREAKPOINTS) == 200

    def test_pm25_very_unhealthy_range(self):
        """PM2.5 150.5-250.4 μg/m³ should produce AQI 201-300."""
        assert _calculate_aqi_component(150.5, PM25_BREAKPOINTS) == 201
        assert _calculate_aqi_component(250.4, PM25_BREAKPOINTS) == 300

    def test_pm25_hazardous_range(self):
        """PM2.5 250.5-500.4 μg/m³ should produce AQI 301-500."""
        assert _calculate_aqi_component(250.5, PM25_BREAKPOINTS) == 301
        assert _calculate_aqi_component(500.4, PM25_BREAKPOINTS) == 500

    def test_pm25_above_max_returns_500(self):
        """PM2.5 above 500.4 should return AQI 500."""
        assert _calculate_aqi_component(600.0, PM25_BREAKPOINTS) == 500

    def test_pm10_ranges(self):
        """PM10 breakpoints should produce correct AQI."""
        assert _calculate_aqi_component(0, PM10_BREAKPOINTS) == 0
        assert _calculate_aqi_component(54, PM10_BREAKPOINTS) == 50
        assert _calculate_aqi_component(154, PM10_BREAKPOINTS) == 100

    def test_o3_ranges(self):
        """O3 breakpoints should produce correct AQI."""
        assert _calculate_aqi_component(0, O3_BREAKPOINTS) == 0
        assert _calculate_aqi_component(54, O3_BREAKPOINTS) == 50
        assert _calculate_aqi_component(70, O3_BREAKPOINTS) == 100


# ---------------------------------------------------------------------------
# AQI Score Conversion Tests
# ---------------------------------------------------------------------------

class TestAQIScoreConversion:
    """Test AQI to 0-1 score conversion."""

    def test_good_aqi_returns_1(self):
        """AQI 0-50 should return score 1.0."""
        assert _aqi_to_score(0) == 1.0
        assert _aqi_to_score(25) == 1.0
        assert _aqi_to_score(50) == 1.0

    def test_moderate_aqi_returns_0_8(self):
        """AQI 51-100 should return score 0.8."""
        assert _aqi_to_score(51) == 0.8
        assert _aqi_to_score(75) == 0.8
        assert _aqi_to_score(100) == 0.8

    def test_unhealthy_sensitive_returns_0_6(self):
        """AQI 101-150 should return score 0.6."""
        assert _aqi_to_score(101) == 0.6
        assert _aqi_to_score(150) == 0.6

    def test_unhealthy_returns_0_4(self):
        """AQI 151-200 should return score 0.4."""
        assert _aqi_to_score(151) == 0.4
        assert _aqi_to_score(200) == 0.4

    def test_very_unhealthy_returns_0_2(self):
        """AQI 201-300 should return score 0.2."""
        assert _aqi_to_score(201) == 0.2
        assert _aqi_to_score(300) == 0.2

    def test_hazardous_returns_0(self):
        """AQI 301-500 should return score 0.0."""
        assert _aqi_to_score(301) == 0.0
        assert _aqi_to_score(500) == 0.0


# ---------------------------------------------------------------------------
# EPA Label Tests
# ---------------------------------------------------------------------------

class TestAQILabels:
    """Test EPA category label generation."""

    def test_good_label(self):
        assert _get_aqi_label(0) == "Good"
        assert _get_aqi_label(25) == "Good"
        assert _get_aqi_label(50) == "Good"

    def test_moderate_label(self):
        assert _get_aqi_label(51) == "Moderate"
        assert _get_aqi_label(100) == "Moderate"

    def test_unhealthy_sensitive_label(self):
        assert _get_aqi_label(101) == "Unhealthy for Sensitive Groups"
        assert _get_aqi_label(150) == "Unhealthy for Sensitive Groups"

    def test_unhealthy_label(self):
        assert _get_aqi_label(151) == "Unhealthy"
        assert _get_aqi_label(200) == "Unhealthy"

    def test_very_unhealthy_label(self):
        assert _get_aqi_label(201) == "Very Unhealthy"
        assert _get_aqi_label(300) == "Very Unhealthy"

    def test_hazardous_label(self):
        assert _get_aqi_label(301) == "Hazardous"
        assert _get_aqi_label(500) == "Hazardous"


# ---------------------------------------------------------------------------
# Pedestrian Label Tests (Shifted Thresholds)
# ---------------------------------------------------------------------------

class TestPedestrianLabels:
    """Test pedestrian-specific AQI labels with shifted thresholds."""

    def test_good_for_walking(self):
        """AQI ≤50 is good for walking."""
        assert pedestrian_aqi_label(0) == "Good for walking"
        assert pedestrian_aqi_label(25) == "Good for walking"
        assert pedestrian_aqi_label(50) == "Good for walking"

    def test_acceptable_for_walking(self):
        """AQI 51-80 is acceptable (shifted down from 100)."""
        assert pedestrian_aqi_label(51) == "Acceptable for walking"
        assert pedestrian_aqi_label(65) == "Acceptable for walking"
        assert pedestrian_aqi_label(80) == "Acceptable for walking"

    def test_consider_limiting_duration(self):
        """AQI 81-120 suggests limiting walk duration."""
        assert pedestrian_aqi_label(81) == "Consider limiting walk duration"
        assert pedestrian_aqi_label(100) == "Consider limiting walk duration"
        assert pedestrian_aqi_label(120) == "Consider limiting walk duration"

    def test_sensitive_groups_avoid(self):
        """AQI 121-150 warns sensitive groups."""
        assert pedestrian_aqi_label(121) == "Sensitive groups should avoid extended walks"
        assert pedestrian_aqi_label(150) == "Sensitive groups should avoid extended walks"

    def test_unhealthy_for_walking(self):
        """AQI >150 is unhealthy for walking."""
        assert pedestrian_aqi_label(151) == "Unhealthy for walking - consider alternatives"
        assert pedestrian_aqi_label(200) == "Unhealthy for walking - consider alternatives"
        assert pedestrian_aqi_label(500) == "Unhealthy for walking - consider alternatives"


# ---------------------------------------------------------------------------
# Micro-Environment Adjustment Tests
# ---------------------------------------------------------------------------

class TestMicroEnvironmentAdjustment:
    """Test OSM context-based AQI adjustments."""

    def test_motorway_adds_10(self):
        """Near motorway should add +10 to AQI."""
        context = {"near_motorway": True, "near_industrial": False, "in_park_or_forest": False}
        assert _apply_micro_environment_adjustment(50, context) == 60

    def test_industrial_adds_15(self):
        """Near industrial area should add +15 to AQI."""
        context = {"near_motorway": False, "near_industrial": True, "in_park_or_forest": False}
        assert _apply_micro_environment_adjustment(50, context) == 65

    def test_park_subtracts_5(self):
        """In park/forest should subtract -5 from AQI."""
        context = {"near_motorway": False, "near_industrial": False, "in_park_or_forest": True}
        assert _apply_micro_environment_adjustment(50, context) == 45

    def test_combined_adjustments(self):
        """Multiple contexts should stack."""
        # Near motorway (+10) and in park (-5) = net +5
        context = {"near_motorway": True, "near_industrial": False, "in_park_or_forest": True}
        assert _apply_micro_environment_adjustment(50, context) == 55

    def test_clamp_to_zero(self):
        """AQI should not go below 0."""
        context = {"near_motorway": False, "near_industrial": False, "in_park_or_forest": True}
        assert _apply_micro_environment_adjustment(2, context) == 0

    def test_clamp_to_500(self):
        """AQI should not exceed 500."""
        context = {"near_motorway": True, "near_industrial": True, "in_park_or_forest": False}
        assert _apply_micro_environment_adjustment(490, context) == 500

    def test_no_context_no_change(self):
        """Empty context should not change AQI."""
        context = {"near_motorway": False, "near_industrial": False, "in_park_or_forest": False}
        assert _apply_micro_environment_adjustment(75, context) == 75


# ---------------------------------------------------------------------------
# Interpolation Tests
# ---------------------------------------------------------------------------

class TestInterpolation:
    """Test AQI interpolation from multiple stations."""

    def test_single_station(self):
        """Single station should use its values directly."""
        stations = [{
            "coordinates": {"latitude": 33.75, "longitude": -84.39},
            "sensors": [{
                "parameter": {"name": "pm25"},
                "latest": {"value": 25.0, "datetime": {"utc": "2024-01-15T12:00:00Z"}},
            }],
        }]
        aqi, pm25, pm10, o3, conf, age, nearest = _interpolate_aqi(33.75, -84.39, stations)
        assert pm25 == 25.0
        assert pm10 is None
        assert o3 is None
        assert conf > 0.5  # Should have reasonable confidence

    def test_multiple_stations_average(self):
        """Multiple stations should be inverse-distance weighted."""
        stations = [
            {
                "coordinates": {"latitude": 33.75, "longitude": -84.39},
                "sensors": [{
                    "parameter": {"name": "pm25"},
                    "latest": {"value": 20.0, "datetime": {"utc": "2024-01-15T12:00:00Z"}},
                }],
            },
            {
                "coordinates": {"latitude": 33.76, "longitude": -84.40},
                "sensors": [{
                    "parameter": {"name": "pm25"},
                    "latest": {"value": 30.0, "datetime": {"utc": "2024-01-15T12:00:00Z"}},
                }],
            },
        ]
        aqi, pm25, pm10, o3, conf, age, nearest = _interpolate_aqi(33.75, -84.39, stations)
        # First station is closer, so PM2.5 should be closer to 20 than 30
        assert pm25 < 25.0

    def test_no_valid_stations(self):
        """No valid measurements should return zeros."""
        stations = [{
            "coordinates": {"latitude": 33.75, "longitude": -84.39},
            "sensors": [],  # No sensors
        }]
        aqi, pm25, pm10, o3, conf, age, nearest = _interpolate_aqi(33.75, -84.39, stations)
        assert aqi == 0
        assert pm25 == 0.0
        assert conf == 0.0

    def test_empty_stations_list(self):
        """Empty station list should return zeros."""
        aqi, pm25, pm10, o3, conf, age, nearest = _interpolate_aqi(33.75, -84.39, [])
        assert aqi == 0
        assert conf == 0.0


# ---------------------------------------------------------------------------
# AQIScorer Class Tests
# ---------------------------------------------------------------------------

class TestAQIScorer:
    """Test the main AQIScorer class."""

    @pytest.fixture
    def scorer(self):
        return AQIScorer()

    def test_fallback_estimate_values(self, scorer):
        """Fallback estimate should have reasonable default values."""
        fallback = scorer._fallback_estimate()
        assert fallback.aqi == 55
        assert fallback.pm25 == 15.0
        assert fallback.aqi_score == 0.7
        assert fallback.confidence == 0.3
        assert "estimated" in fallback.aqi_label.lower()

    @pytest.mark.asyncio
    async def test_score_location_no_stations(self, scorer):
        """Location scoring with no stations should return fallback."""
        with patch("backend.aqi_scorer._fetch_openaq_stations", new_callable=AsyncMock) as mock_fetch:
            mock_fetch.return_value = []
            
            estimate = await scorer.score_location(33.749, -84.388)
            
            assert estimate.confidence == 0.3
            assert "estimated" in estimate.aqi_label.lower()

    @pytest.mark.asyncio
    async def test_score_location_with_station(self, scorer):
        """Location scoring with station data should return real values."""
        mock_station = {
            "coordinates": {"latitude": 33.75, "longitude": -84.39},
            "sensors": [{
                "parameter": {"name": "pm25"},
                "latest": {"value": 8.0, "datetime": {"utc": "2024-01-15T12:00:00Z"}},
            }],
        }
        
        with patch("backend.aqi_scorer._fetch_openaq_stations", new_callable=AsyncMock) as mock_fetch:
            mock_fetch.return_value = [mock_station]
            with patch("backend.aqi_scorer._fetch_osm_context", new_callable=AsyncMock) as mock_osm:
                mock_osm.return_value = {"near_motorway": False, "near_industrial": False, "in_park_or_forest": False}
                
                estimate = await scorer.score_location(33.749, -84.388)
                
                assert estimate.pm25 == 8.0
                assert estimate.aqi <= 50  # Good category
                assert estimate.aqi_score == 1.0
                assert estimate.aqi_label == "Good"

    @pytest.mark.asyncio
    async def test_score_route_empty_coords(self, scorer):
        """Route scoring with empty coords should return fallback."""
        result = await scorer.score_route([])
        
        assert "warnings" in result
        assert len(result["warnings"]) > 0

    @pytest.mark.asyncio
    async def test_score_route_with_coords(self, scorer):
        """Route scoring should aggregate segment AQI values."""
        mock_station = {
            "coordinates": {"latitude": 33.75, "longitude": -84.39},
            "sensors": [{
                "parameter": {"name": "pm25"},
                "latest": {"value": 15.0, "datetime": {"utc": "2024-01-15T12:00:00Z"}},
            }],
        }
        
        route_coords = [
            [-84.39, 33.75],
            [-84.38, 33.76],
            [-84.37, 33.77],
        ]
        
        with patch("backend.aqi_scorer._fetch_openaq_stations", new_callable=AsyncMock) as mock_fetch:
            mock_fetch.return_value = [mock_station]
            with patch("backend.aqi_scorer._fetch_osm_context", new_callable=AsyncMock) as mock_osm:
                mock_osm.return_value = {"near_motorway": False, "near_industrial": False, "in_park_or_forest": False}
                
                result = await scorer.score_route(route_coords)
                
                assert "avg_aqi" in result
                assert "avg_aqi_score" in result
                assert "segments" in result
                assert result["avg_aqi"] > 0

    @pytest.mark.asyncio
    async def test_score_route_high_pollution_warning(self, scorer):
        """Route with high pollution should generate warnings."""
        mock_station = {
            "coordinates": {"latitude": 33.75, "longitude": -84.39},
            "sensors": [{
                "parameter": {"name": "pm25"},
                "latest": {"value": 80.0, "datetime": {"utc": "2024-01-15T12:00:00Z"}},
            }],
        }
        
        route_coords = [
            [-84.39, 33.75],
            [-84.38, 33.76],
        ]
        
        with patch("backend.aqi_scorer._fetch_openaq_stations", new_callable=AsyncMock) as mock_fetch:
            mock_fetch.return_value = [mock_station]
            with patch("backend.aqi_scorer._fetch_osm_context", new_callable=AsyncMock) as mock_osm:
                mock_osm.return_value = {"near_motorway": False, "near_industrial": False, "in_park_or_forest": False}
                
                result = await scorer.score_route(route_coords)
                
                assert result["max_aqi"] > 150
                assert len(result["warnings"]) > 0


# ---------------------------------------------------------------------------
# AQIEstimate Dataclass Tests
# ---------------------------------------------------------------------------

class TestAQIEstimateDataclass:
    """Test the AQIEstimate dataclass."""

    def test_create_estimate(self):
        """Should be able to create a valid AQIEstimate."""
        estimate = AQIEstimate(
            aqi=65,
            pm25=18.5,
            pm10=30.0,
            o3=45.0,
            aqi_score=0.8,
            aqi_label="Moderate",
            pedestrian_risk_label="Acceptable for walking",
            confidence=0.85,
            data_age_minutes=15,
            stations_used=3,
            nearest_station_km=2.5,
        )
        
        assert estimate.aqi == 65
        assert estimate.pm25 == 18.5
        assert estimate.pm10 == 30.0
        assert estimate.o3 == 45.0
        assert estimate.aqi_score == 0.8
        assert estimate.confidence == 0.85

    def test_optional_fields_default(self):
        """Optional fields should have defaults."""
        estimate = AQIEstimate(
            aqi=50,
            pm25=10.0,
            pm10=None,
            o3=None,
            aqi_score=1.0,
            aqi_label="Good",
            pedestrian_risk_label="Good for walking",
            confidence=0.9,
            data_age_minutes=10,
        )
        
        assert estimate.pm10 is None
        assert estimate.o3 is None
        assert estimate.stations_used == 0
        assert estimate.nearest_station_km == 0.0
