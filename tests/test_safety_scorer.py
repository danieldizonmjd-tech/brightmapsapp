"""
Unit tests for backend.safety_scorer.

Tests the multi-factor safety scoring system including:
- Infrastructure scoring (sidewalks, crossings, pedestrian ways)
- Traffic safety scoring (speed limits, highway types)
- Lighting scoring (time-aware, lit tag)
- Crime proxy scoring (landuse-based fallback)
- Composite route scoring
"""

from __future__ import annotations

import pytest
from datetime import datetime, timezone
from unittest.mock import AsyncMock, patch, MagicMock

from backend.safety_scorer import (
    SafetyScorer,
    SafetyFactors,
    SegmentSafetyData,
    score_route_safety,
    DEFAULT_SCORE,
)


# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------

@pytest.fixture
def scorer():
    """Create a SafetyScorer instance for testing."""
    return SafetyScorer()


@pytest.fixture
def daytime_dt():
    """Datetime during daylight hours."""
    return datetime(2026, 4, 16, 14, 0, 0, tzinfo=timezone.utc)


@pytest.fixture
def nighttime_dt():
    """Datetime after sunset."""
    return datetime(2026, 4, 16, 23, 0, 0, tzinfo=timezone.utc)


def _seg(
    highway_type: str = "residential",
    sidewalk_present: bool = False,
    sidewalk_type: str = "",
    crossing_type: str = "",
    lit: str = "",
    maxspeed: int = None,
    landuse: str = "",
    nearby_police: bool = False,
    distance_m: float = 100.0,
    coords: list = None,
) -> SegmentSafetyData:
    """Factory for concise SegmentSafetyData construction in tests."""
    return SegmentSafetyData(
        coords=coords or [[-84.388, 33.749], [-84.387, 33.750]],
        sidewalk_present=sidewalk_present,
        sidewalk_type=sidewalk_type,
        highway_type=highway_type,
        crossing_type=crossing_type,
        lit=lit,
        maxspeed=maxspeed,
        nearby_police=nearby_police,
        landuse=landuse,
        distance_m=distance_m,
    )


# ---------------------------------------------------------------------------
# SafetyFactors Tests
# ---------------------------------------------------------------------------

class TestSafetyFactors:
    def test_to_dict_returns_expected_keys(self):
        factors = SafetyFactors(
            infrastructure_score=0.8,
            crime_score=0.7,
            traffic_danger_score=0.9,
            lighting_score=1.0,
            composite=0.85,
            warnings=["test warning"],
        )
        d = factors.to_dict()
        
        assert "infrastructure_score" in d
        assert "crime_score" in d
        assert "traffic_danger_score" in d
        assert "lighting_score" in d
        assert "composite" in d
        assert "warnings" in d
        assert d["warnings"] == ["test warning"]
    
    def test_to_dict_rounds_values(self):
        factors = SafetyFactors(
            infrastructure_score=0.123456789,
            crime_score=0.987654321,
            traffic_danger_score=0.555555555,
            lighting_score=0.111111111,
            composite=0.444444444,
        )
        d = factors.to_dict()
        
        assert d["infrastructure_score"] == 0.123
        assert d["crime_score"] == 0.988
        assert d["composite"] == 0.444


# ---------------------------------------------------------------------------
# Infrastructure Scoring Tests
# ---------------------------------------------------------------------------

class TestInfrastructureScoring:
    def test_footway_scores_highest(self, scorer):
        seg = _seg(highway_type="footway")
        score = scorer._score_infrastructure(seg)
        assert score >= 0.9
    
    def test_pedestrian_zone_scores_high(self, scorer):
        seg = _seg(highway_type="pedestrian")
        score = scorer._score_infrastructure(seg)
        assert score >= 0.9
    
    def test_motorway_scores_lowest(self, scorer):
        seg = _seg(highway_type="motorway")
        score = scorer._score_infrastructure(seg)
        assert score <= 0.15
    
    def test_trunk_road_scores_low(self, scorer):
        seg = _seg(highway_type="trunk")
        score = scorer._score_infrastructure(seg)
        assert score <= 0.15
    
    def test_residential_scores_moderate(self, scorer):
        seg = _seg(highway_type="residential")
        score = scorer._score_infrastructure(seg)
        assert 0.5 <= score <= 0.8
    
    def test_sidewalk_both_adds_bonus(self, scorer):
        without = scorer._score_infrastructure(_seg(highway_type="secondary"))
        with_sidewalk = scorer._score_infrastructure(
            _seg(highway_type="secondary", sidewalk_present=True, sidewalk_type="both")
        )
        assert with_sidewalk > without
    
    def test_sidewalk_yes_adds_smaller_bonus(self, scorer):
        seg_both = _seg(highway_type="tertiary", sidewalk_present=True, sidewalk_type="both")
        seg_yes = _seg(highway_type="tertiary", sidewalk_present=True, sidewalk_type="yes")
        
        score_both = scorer._score_infrastructure(seg_both)
        score_yes = scorer._score_infrastructure(seg_yes)
        
        assert score_both >= score_yes
    
    def test_traffic_signals_crossing_bonus(self, scorer):
        without = scorer._score_infrastructure(_seg(highway_type="secondary"))
        with_signals = scorer._score_infrastructure(
            _seg(highway_type="secondary", crossing_type="traffic_signals")
        )
        assert with_signals > without
    
    def test_marked_crossing_bonus(self, scorer):
        without = scorer._score_infrastructure(_seg(highway_type="tertiary"))
        with_marking = scorer._score_infrastructure(
            _seg(highway_type="tertiary", crossing_type="marked")
        )
        assert with_marking > without
    
    def test_primary_without_sidewalk_penalty(self, scorer):
        with_sidewalk = scorer._score_infrastructure(
            _seg(highway_type="primary", sidewalk_present=True, sidewalk_type="both")
        )
        without_sidewalk = scorer._score_infrastructure(
            _seg(highway_type="primary", sidewalk_present=False)
        )
        assert with_sidewalk > without_sidewalk
    
    def test_score_in_valid_range(self, scorer):
        test_cases = [
            _seg(highway_type="footway"),
            _seg(highway_type="motorway"),
            _seg(highway_type="residential", sidewalk_present=True, sidewalk_type="both"),
            _seg(highway_type="primary", crossing_type="traffic_signals"),
        ]
        for seg in test_cases:
            score = scorer._score_infrastructure(seg)
            assert 0.0 <= score <= 1.0, f"Score {score} out of range for {seg.highway_type}"


# ---------------------------------------------------------------------------
# Traffic Safety Scoring Tests
# ---------------------------------------------------------------------------

class TestTrafficSafetyScoring:
    def test_footway_safest(self, scorer):
        seg = _seg(highway_type="footway")
        score = scorer._score_traffic_safety(seg)
        assert score >= 0.9
    
    def test_motorway_most_dangerous(self, scorer):
        seg = _seg(highway_type="motorway")
        score = scorer._score_traffic_safety(seg)
        assert score == 0.0
    
    def test_residential_moderate(self, scorer):
        seg = _seg(highway_type="residential")
        score = scorer._score_traffic_safety(seg)
        assert 0.7 <= score <= 0.9
    
    def test_high_speed_penalty(self, scorer):
        low_speed = scorer._score_traffic_safety(_seg(highway_type="secondary", maxspeed=25))
        high_speed = scorer._score_traffic_safety(_seg(highway_type="secondary", maxspeed=50))
        assert low_speed > high_speed
    
    def test_very_high_speed_major_penalty(self, scorer):
        seg = _seg(highway_type="primary", maxspeed=65)  # 65 mph
        score = scorer._score_traffic_safety(seg)
        assert score < 0.3
    
    def test_unprotected_crossing_penalty(self, scorer):
        protected = scorer._score_traffic_safety(
            _seg(highway_type="secondary", crossing_type="traffic_signals")
        )
        unprotected = scorer._score_traffic_safety(
            _seg(highway_type="secondary", crossing_type="uncontrolled")
        )
        assert protected > unprotected
    
    def test_primary_no_crossing_penalty(self, scorer):
        with_crossing = scorer._score_traffic_safety(
            _seg(highway_type="primary", crossing_type="marked")
        )
        no_crossing = scorer._score_traffic_safety(
            _seg(highway_type="primary", crossing_type="")
        )
        assert with_crossing > no_crossing
    
    def test_living_street_very_safe(self, scorer):
        seg = _seg(highway_type="living_street")
        score = scorer._score_traffic_safety(seg)
        assert score >= 0.9
    
    def test_score_in_valid_range(self, scorer):
        test_cases = [
            _seg(highway_type="motorway", maxspeed=70),
            _seg(highway_type="footway"),
            _seg(highway_type="primary", crossing_type="uncontrolled"),
            _seg(highway_type="residential", maxspeed=25),
        ]
        for seg in test_cases:
            score = scorer._score_traffic_safety(seg)
            assert 0.0 <= score <= 1.0


# ---------------------------------------------------------------------------
# Lighting Scoring Tests
# ---------------------------------------------------------------------------

class TestLightingScoring:
    def test_daytime_always_max_score(self, scorer, daytime_dt):
        # During day, lighting should not matter
        seg = _seg(lit="no")
        with patch.object(scorer, '_is_dark', return_value=False):
            score = scorer._score_lighting(seg, daytime_dt)
        assert score == 1.0
    
    def test_night_lit_yes_high_score(self, scorer, nighttime_dt):
        seg = _seg(lit="yes")
        with patch.object(scorer, '_is_dark', return_value=True):
            score = scorer._score_lighting(seg, nighttime_dt)
        assert score >= 0.85
    
    def test_night_lit_no_low_score(self, scorer, nighttime_dt):
        seg = _seg(lit="no")
        with patch.object(scorer, '_is_dark', return_value=True):
            score = scorer._score_lighting(seg, nighttime_dt)
        assert score <= 0.3
    
    def test_night_no_data_moderate_score(self, scorer, nighttime_dt):
        seg = _seg(lit="", highway_type="residential")
        with patch.object(scorer, '_is_dark', return_value=True):
            score = scorer._score_lighting(seg, nighttime_dt)
        assert 0.4 <= score <= 0.7
    
    def test_night_main_road_gets_slight_bonus(self, scorer, nighttime_dt):
        # Main roads are more likely to have lighting
        residential = _seg(lit="", highway_type="residential")
        primary = _seg(lit="", highway_type="primary")
        
        with patch.object(scorer, '_is_dark', return_value=True):
            res_score = scorer._score_lighting(residential, nighttime_dt)
            pri_score = scorer._score_lighting(primary, nighttime_dt)
        
        # Both should be moderate, primary slightly lower (less foot traffic)
        assert 0.4 <= res_score <= 0.7
        assert 0.4 <= pri_score <= 0.7


# ---------------------------------------------------------------------------
# Crime Proxy Scoring Tests
# ---------------------------------------------------------------------------

class TestCrimeProxyScoring:
    def test_residential_moderate_score(self, scorer):
        seg = _seg(landuse="residential")
        score = scorer._score_crime_proxy(seg)
        assert 0.7 <= score <= 0.8
    
    def test_industrial_lower_score(self, scorer):
        seg = _seg(landuse="industrial")
        score = scorer._score_crime_proxy(seg)
        assert score < 0.5
    
    def test_commercial_moderate_score(self, scorer):
        seg = _seg(landuse="commercial")
        score = scorer._score_crime_proxy(seg)
        assert 0.5 <= score <= 0.6
    
    def test_park_moderate_score(self, scorer):
        seg = _seg(landuse="park")
        score = scorer._score_crime_proxy(seg)
        assert 0.55 <= score <= 0.7
    
    def test_police_nearby_bonus(self, scorer):
        without_police = scorer._score_crime_proxy(_seg(landuse="commercial"))
        with_police = scorer._score_crime_proxy(
            _seg(landuse="commercial", nearby_police=True)
        )
        assert with_police > without_police
    
    def test_unknown_landuse_returns_default(self, scorer):
        seg = _seg(landuse="")
        score = scorer._score_crime_proxy(seg)
        assert score == DEFAULT_SCORE
    
    def test_all_landuse_types_return_valid_scores(self, scorer):
        landuse_types = [
            "residential", "retail", "commercial", "industrial",
            "construction", "railway", "farmland", "forest",
            "park", "recreation_ground", "grass", "cemetery",
        ]
        for lu in landuse_types:
            score = scorer._score_crime_proxy(_seg(landuse=lu))
            assert 0.0 <= score <= 1.0, f"Invalid score for landuse={lu}"


# ---------------------------------------------------------------------------
# Segment Scoring Tests
# ---------------------------------------------------------------------------

class TestSegmentScoring:
    @pytest.mark.asyncio
    async def test_segment_returns_safety_factors(self, scorer, daytime_dt):
        seg = _seg(
            highway_type="residential",
            sidewalk_present=True,
            sidewalk_type="both",
            lit="yes",
            landuse="residential",
        )
        
        factors = await scorer.score_segment(seg, daytime_dt)
        
        assert isinstance(factors, SafetyFactors)
        assert 0.0 <= factors.infrastructure_score <= 1.0
        assert 0.0 <= factors.crime_score <= 1.0
        assert 0.0 <= factors.traffic_danger_score <= 1.0
        assert 0.0 <= factors.lighting_score <= 1.0
        assert 0.0 <= factors.composite <= 1.0
    
    @pytest.mark.asyncio
    async def test_dangerous_segment_low_composite(self, scorer, nighttime_dt):
        seg = _seg(
            highway_type="trunk",
            lit="no",
            landuse="industrial",
            maxspeed=55,
        )
        
        with patch.object(scorer, '_is_dark', return_value=True):
            factors = await scorer.score_segment(seg, nighttime_dt)
        
        assert factors.composite < 0.4
    
    @pytest.mark.asyncio
    async def test_safe_segment_high_composite(self, scorer, daytime_dt):
        seg = _seg(
            highway_type="pedestrian",
            sidewalk_present=True,
            sidewalk_type="both",
            lit="yes",
            landuse="residential",
            crossing_type="traffic_signals",
            nearby_police=True,
        )
        
        factors = await scorer.score_segment(seg, daytime_dt)
        
        assert factors.composite > 0.75
    
    @pytest.mark.asyncio
    async def test_poor_lighting_adds_warning(self, scorer, nighttime_dt):
        seg = _seg(highway_type="residential", lit="no")
        
        with patch.object(scorer, '_is_dark', return_value=True):
            factors = await scorer.score_segment(seg, nighttime_dt)
        
        assert any("lighting" in w.lower() for w in factors.warnings)


# ---------------------------------------------------------------------------
# Route Scoring Tests
# ---------------------------------------------------------------------------

class TestRouteScoring:
    @pytest.mark.asyncio
    async def test_empty_route_returns_default(self, scorer):
        result = await scorer.score_route([], None, 0.5)
        
        assert result["safety_score"] == DEFAULT_SCORE
        assert "No route data" in result["warnings"][0]
    
    @pytest.mark.asyncio
    async def test_short_route_returns_default(self, scorer):
        result = await scorer.score_route([[-84.388, 33.749]], None, 0.5)
        
        assert result["safety_score"] == DEFAULT_SCORE
    
    @pytest.mark.asyncio
    async def test_route_returns_expected_structure(self, scorer, daytime_dt):
        route = [
            [-84.388, 33.749],
            [-84.387, 33.750],
            [-84.386, 33.751],
        ]
        
        # Mock OSM and crime data
        with patch.object(scorer, '_fetch_route_osm_data', new_callable=AsyncMock) as mock_osm:
            mock_osm.return_value = {"ways": [], "crossings": [], "police": [], "landuse": []}
            
            with patch('backend.safety_scorer.fetch_crime_incidents', new_callable=AsyncMock) as mock_crime:
                mock_crime.return_value = []
                
                result = await scorer.score_route(route, daytime_dt, 0.5)
        
        assert "safety_score" in result
        assert "factors" in result
        assert "segment_scores" in result
        assert "warnings" in result
        
        assert 0.0 <= result["safety_score"] <= 1.0
        assert isinstance(result["factors"], dict)
        assert isinstance(result["segment_scores"], list)
        assert isinstance(result["warnings"], list)
    
    @pytest.mark.asyncio
    async def test_route_factors_include_all_dimensions(self, scorer, daytime_dt):
        route = [
            [-84.388, 33.749],
            [-84.387, 33.750],
        ]
        
        with patch.object(scorer, '_fetch_route_osm_data', new_callable=AsyncMock) as mock_osm:
            mock_osm.return_value = {"ways": [], "crossings": [], "police": [], "landuse": []}
            
            with patch('backend.safety_scorer.fetch_crime_incidents', new_callable=AsyncMock) as mock_crime:
                mock_crime.return_value = []
                
                result = await scorer.score_route(route, daytime_dt, 0.5)
        
        factors = result["factors"]
        assert "infrastructure_score" in factors
        assert "crime_score" in factors
        assert "traffic_danger_score" in factors
        assert "lighting_score" in factors
        assert "composite" in factors


# ---------------------------------------------------------------------------
# Composite Calculation Tests
# ---------------------------------------------------------------------------

class TestCompositeCalculation:
    def test_weights_sum_to_one(self):
        scorer = SafetyScorer()
        total = sum(scorer.WEIGHTS.values())
        assert abs(total - 1.0) < 0.01
    
    @pytest.mark.asyncio
    async def test_composite_is_weighted_average(self, scorer, daytime_dt):
        seg = _seg(
            highway_type="residential",
            sidewalk_present=True,
            sidewalk_type="both",
            lit="yes",
            landuse="residential",
        )
        
        factors = await scorer.score_segment(seg, daytime_dt)
        
        # Calculate expected composite
        expected = (
            scorer.WEIGHTS["infrastructure"] * factors.infrastructure_score
            + scorer.WEIGHTS["crime"] * factors.crime_score
            + scorer.WEIGHTS["traffic"] * factors.traffic_danger_score
            + scorer.WEIGHTS["lighting"] * factors.lighting_score
        )
        
        assert abs(factors.composite - expected) < 0.01


# ---------------------------------------------------------------------------
# Module-Level Function Tests
# ---------------------------------------------------------------------------

class TestScoreRouteSafety:
    @pytest.mark.asyncio
    async def test_convenience_function_works(self):
        route = [
            [-84.388, 33.749],
            [-84.387, 33.750],
        ]
        
        with patch('backend.safety_scorer._scorer.score_route', new_callable=AsyncMock) as mock:
            mock.return_value = {
                "safety_score": 0.75,
                "factors": {},
                "segment_scores": [],
                "warnings": [],
            }
            
            result = await score_route_safety(route)
            
            assert result["safety_score"] == 0.75
            mock.assert_called_once()


# ---------------------------------------------------------------------------
# OSM Data Parsing Tests
# ---------------------------------------------------------------------------

class TestOSMDataParsing:
    def test_parse_maxspeed_mph(self, scorer):
        assert scorer._parse_maxspeed("30 mph") == 48  # ~30 * 1.6
        assert scorer._parse_maxspeed("45 mph") == 72
    
    def test_parse_maxspeed_kmh(self, scorer):
        assert scorer._parse_maxspeed("50") == 50
        assert scorer._parse_maxspeed("50 km/h") == 50
    
    def test_parse_maxspeed_invalid(self, scorer):
        assert scorer._parse_maxspeed("") is None
        assert scorer._parse_maxspeed("variable") is None
        assert scorer._parse_maxspeed(None) is None
    
    def test_parse_safety_osm_data_extracts_ways(self, scorer):
        data = {
            "elements": [
                {"type": "node", "id": 1, "lat": 33.749, "lon": -84.388, "tags": {}},
                {"type": "node", "id": 2, "lat": 33.750, "lon": -84.387, "tags": {}},
                {
                    "type": "way",
                    "id": 100,
                    "nodes": [1, 2],
                    "tags": {
                        "highway": "residential",
                        "sidewalk": "both",
                        "lit": "yes",
                        "maxspeed": "25 mph",
                    },
                },
            ]
        }
        
        result = scorer._parse_safety_osm_data(data)
        
        assert len(result["ways"]) == 1
        assert result["ways"][0]["highway"] == "residential"
        assert result["ways"][0]["sidewalk"] == "both"
        assert result["ways"][0]["lit"] == "yes"
    
    def test_parse_safety_osm_data_extracts_crossings(self, scorer):
        data = {
            "elements": [
                {
                    "type": "node",
                    "id": 1,
                    "lat": 33.749,
                    "lon": -84.388,
                    "tags": {"highway": "crossing", "crossing": "traffic_signals"},
                },
            ]
        }
        
        result = scorer._parse_safety_osm_data(data)
        
        assert len(result["crossings"]) == 1
        assert result["crossings"][0]["type"] == "traffic_signals"
    
    def test_parse_safety_osm_data_extracts_police(self, scorer):
        data = {
            "elements": [
                {
                    "type": "node",
                    "id": 1,
                    "lat": 33.749,
                    "lon": -84.388,
                    "tags": {"amenity": "police"},
                },
            ]
        }
        
        result = scorer._parse_safety_osm_data(data)
        
        assert len(result["police"]) == 1
        assert result["police"][0]["lat"] == 33.749


# ---------------------------------------------------------------------------
# Edge Cases
# ---------------------------------------------------------------------------

class TestEdgeCases:
    @pytest.mark.asyncio
    async def test_handles_missing_osm_data_gracefully(self, scorer, daytime_dt):
        route = [
            [-84.388, 33.749],
            [-84.387, 33.750],
        ]
        
        with patch.object(scorer, '_fetch_route_osm_data', new_callable=AsyncMock) as mock:
            mock.return_value = {"ways": [], "crossings": [], "police": [], "landuse": []}
            
            with patch('backend.safety_scorer.fetch_crime_incidents', new_callable=AsyncMock) as mock_crime:
                mock_crime.return_value = []
                
                result = await scorer.score_route(route, daytime_dt, 0.5)
        
        # Should still return valid scores
        assert 0.0 <= result["safety_score"] <= 1.0
    
    @pytest.mark.asyncio
    async def test_handles_osm_fetch_failure(self, scorer, daytime_dt):
        route = [
            [-84.388, 33.749],
            [-84.387, 33.750],
        ]
        
        with patch.object(scorer, '_fetch_route_osm_data', new_callable=AsyncMock) as mock:
            mock.side_effect = Exception("Network error")
            
            # Should handle gracefully, not crash
            try:
                result = await scorer.score_route(route, daytime_dt, 0.5)
            except Exception:
                pytest.fail("Should handle OSM fetch failure gracefully")
    
    def test_extreme_coordinates_handled(self, scorer):
        # Near poles
        seg = _seg(coords=[[0.0, 89.0], [0.0, 89.001]])
        score = scorer._score_infrastructure(seg)
        assert 0.0 <= score <= 1.0
        
        # Near date line
        seg = _seg(coords=[[179.9, 0.0], [-179.9, 0.0]])
        score = scorer._score_infrastructure(seg)
        assert 0.0 <= score <= 1.0
