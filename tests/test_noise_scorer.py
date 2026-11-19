"""
Unit tests for backend.noise_scorer.

Tests noise estimation for different road types, time-of-day adjustments,
proximity calculations, and infrastructure modifiers.
"""

from __future__ import annotations

from datetime import datetime, timezone
from unittest.mock import AsyncMock, patch

import pytest

from backend.noise_scorer import (
    NoiseEstimate,
    NoiseScorer,
    db_to_score,
    db_to_label,
    _is_rush_hour,
    _is_late_night,
    _is_school_hours,
    _is_weekend_daytime,
    _get_time_modifier,
    _haversine_distance,
    HIGHWAY_BASELINE_DB,
)


# ── Helper Functions ──────────────────────────────────────────────────────────

def _make_segment(
    highway: str = "residential",
    coords: tuple = (-84.388, 33.749),
    nearby_highways: list | None = None,
    nearby_railways: list | None = None,
    nearby_landuse: list | None = None,
    nearby_amenities: list | None = None,
    nearby_leisure: list | None = None,
) -> dict:
    """Factory for segment data."""
    return {
        "coords": coords,
        "highway": highway,
        "nearby_highways": nearby_highways or [],
        "nearby_railways": nearby_railways or [],
        "nearby_landuse": nearby_landuse or [],
        "nearby_amenities": nearby_amenities or [],
        "nearby_leisure": nearby_leisure or [],
    }


def _dt(hour: int, weekday: int = 0) -> datetime:
    """Create a datetime with specific hour and weekday (0=Monday)."""
    # Monday = 0, Tuesday = 1, ... Sunday = 6
    # We'll create dates that match the weekday
    # 2025-01-06 is Monday
    day = 6 + weekday  # 6th is Monday, 7th is Tuesday, etc.
    return datetime(2025, 1, day, hour, 0, 0, tzinfo=timezone.utc)


# ── db_to_score Tests ─────────────────────────────────────────────────────────

class TestDbToScore:
    def test_quiet_library_is_score_one(self):
        """40 dB (quiet library) should give score ≈ 1.0"""
        score = db_to_score(40.0)
        assert score == 1.0
    
    def test_busy_street_is_score_half(self):
        """70 dB (busy street) should give score ≈ 0.5"""
        score = db_to_score(70.0)
        assert score == 0.5
    
    def test_jackhammer_is_score_zero(self):
        """100 dB (jackhammer) should give score = 0.0"""
        score = db_to_score(100.0)
        assert score == 0.0
    
    def test_clamps_at_minimum(self):
        """Score should not go below 0."""
        score = db_to_score(120.0)
        assert score == 0.0
    
    def test_clamps_at_maximum(self):
        """Score should not exceed 1."""
        score = db_to_score(20.0)
        assert score == 1.0
    
    def test_linear_interpolation(self):
        """Score should be linear between 40 and 100 dB."""
        score_55 = db_to_score(55.0)
        assert abs(score_55 - 0.75) < 0.01
        
        score_85 = db_to_score(85.0)
        assert abs(score_85 - 0.25) < 0.01


# ── db_to_label Tests ─────────────────────────────────────────────────────────

class TestDbToLabel:
    def test_quiet_label(self):
        assert db_to_label(45.0) == "Quiet"
        assert db_to_label(40.0) == "Quiet"
    
    def test_moderate_label(self):
        assert db_to_label(55.0) == "Moderate"
        assert db_to_label(60.0) == "Moderate"
    
    def test_noisy_label(self):
        assert db_to_label(70.0) == "Noisy"
        assert db_to_label(75.0) == "Noisy"
    
    def test_very_loud_label(self):
        assert db_to_label(85.0) == "Very Loud"
        assert db_to_label(100.0) == "Very Loud"


# ── Time Helper Tests ─────────────────────────────────────────────────────────

class TestTimeHelpers:
    def test_rush_hour_morning_weekday(self):
        """7-9am weekday should be rush hour."""
        assert _is_rush_hour(_dt(7, 0)) is True
        assert _is_rush_hour(_dt(8, 2)) is True
    
    def test_rush_hour_evening_weekday(self):
        """5-7pm weekday should be rush hour."""
        assert _is_rush_hour(_dt(17, 0)) is True
        assert _is_rush_hour(_dt(18, 3)) is True
    
    def test_not_rush_hour_midday(self):
        """Midday should not be rush hour."""
        assert _is_rush_hour(_dt(12, 0)) is False
        assert _is_rush_hour(_dt(14, 2)) is False
    
    def test_not_rush_hour_weekend(self):
        """Weekend should not have rush hour."""
        assert _is_rush_hour(_dt(8, 5)) is False  # Saturday
        assert _is_rush_hour(_dt(17, 6)) is False  # Sunday
    
    def test_late_night(self):
        """11pm-6am should be late night."""
        assert _is_late_night(_dt(23, 0)) is True
        assert _is_late_night(_dt(2, 0)) is True
        assert _is_late_night(_dt(5, 0)) is True
    
    def test_not_late_night(self):
        """Daytime should not be late night."""
        assert _is_late_night(_dt(10, 0)) is False
        assert _is_late_night(_dt(18, 0)) is False
    
    def test_school_hours(self):
        """8am-3pm weekday should be school hours."""
        assert _is_school_hours(_dt(9, 0)) is True
        assert _is_school_hours(_dt(14, 2)) is True
    
    def test_not_school_hours_evening(self):
        """Evening should not be school hours."""
        assert _is_school_hours(_dt(16, 0)) is False
    
    def test_not_school_hours_weekend(self):
        """Weekend should not have school hours."""
        assert _is_school_hours(_dt(10, 5)) is False  # Saturday
    
    def test_weekend_daytime(self):
        """8am-8pm weekend should be weekend daytime."""
        assert _is_weekend_daytime(_dt(12, 5)) is True  # Saturday
        assert _is_weekend_daytime(_dt(15, 6)) is True  # Sunday
    
    def test_not_weekend_daytime_weekday(self):
        """Weekday should not be weekend daytime."""
        assert _is_weekend_daytime(_dt(12, 0)) is False


# ── Time Modifier Tests ───────────────────────────────────────────────────────

class TestTimeModifier:
    def test_rush_hour_adds_db(self):
        """Rush hour should add +5 dB to roads."""
        modifier = _get_time_modifier(_dt(8, 0), "secondary")
        assert modifier == 5.0
    
    def test_late_night_subtracts_db(self):
        """Late night should subtract -10 dB from roads."""
        modifier = _get_time_modifier(_dt(2, 0), "primary")
        assert modifier == -10.0
    
    def test_weekend_daytime_subtracts_db(self):
        """Weekend daytime should subtract -5 dB from commercial roads."""
        modifier = _get_time_modifier(_dt(14, 5), "secondary")
        assert modifier == -5.0
    
    def test_pedestrian_paths_no_modifier(self):
        """Pedestrian paths should have no time modifier."""
        assert _get_time_modifier(_dt(8, 0), "footway") == 0.0
        assert _get_time_modifier(_dt(17, 0), "pedestrian") == 0.0
    
    def test_normal_time_no_modifier(self):
        """Normal midday weekday should have no modifier."""
        modifier = _get_time_modifier(_dt(14, 2), "primary")
        assert modifier == 0.0


# ── Haversine Distance Tests ──────────────────────────────────────────────────

class TestHaversineDistance:
    def test_same_point_is_zero(self):
        """Same point should have zero distance."""
        dist = _haversine_distance(33.749, -84.388, 33.749, -84.388)
        assert dist == 0.0
    
    def test_small_distance(self):
        """Small distance should be calculated correctly."""
        # Roughly 100m north
        dist = _haversine_distance(33.749, -84.388, 33.7499, -84.388)
        assert 90 < dist < 110
    
    def test_larger_distance(self):
        """Larger distance across Atlanta."""
        # From downtown to midtown (~3km)
        dist = _haversine_distance(33.749, -84.388, 33.779, -84.388)
        assert 3000 < dist < 3500


# ── NoiseScorer Tests ─────────────────────────────────────────────────────────

class TestNoiseScorer:
    scorer = NoiseScorer()
    
    @pytest.mark.asyncio
    async def test_returns_noise_estimate(self):
        """score_segment should return a NoiseEstimate."""
        seg = _make_segment("residential")
        estimate = await self.scorer.score_segment(seg)
        assert isinstance(estimate, NoiseEstimate)
    
    @pytest.mark.asyncio
    async def test_estimate_fields_valid(self):
        """All NoiseEstimate fields should be valid."""
        seg = _make_segment("residential")
        estimate = await self.scorer.score_segment(seg)
        
        assert 35 <= estimate.estimated_db <= 100
        assert 0.0 <= estimate.noise_score <= 1.0
        assert estimate.noise_label in ["Quiet", "Moderate", "Noisy", "Very Loud"]
        assert isinstance(estimate.noise_sources, list)
        assert 0.0 <= estimate.confidence <= 1.0
    
    @pytest.mark.asyncio
    async def test_motorway_louder_than_residential(self):
        """Motorway should be louder than residential."""
        motorway = await self.scorer.score_segment(_make_segment("motorway"))
        residential = await self.scorer.score_segment(_make_segment("residential"))
        
        assert motorway.estimated_db > residential.estimated_db
        assert motorway.noise_score < residential.noise_score
    
    @pytest.mark.asyncio
    async def test_footway_quieter_than_primary(self):
        """Footway should be quieter than primary road."""
        footway = await self.scorer.score_segment(_make_segment("footway"))
        primary = await self.scorer.score_segment(_make_segment("primary"))
        
        assert footway.estimated_db < primary.estimated_db
    
    @pytest.mark.asyncio
    async def test_living_street_is_quiet(self):
        """Living street should be quiet."""
        living = await self.scorer.score_segment(_make_segment("living_street"))
        
        assert living.estimated_db <= 45
        assert living.noise_label in ["Quiet", "Moderate"]
    
    @pytest.mark.asyncio
    async def test_motorway_is_very_loud(self):
        """Motorway should be noisy or very loud."""
        motorway = await self.scorer.score_segment(_make_segment("motorway"))
        
        assert motorway.estimated_db >= 75
        assert motorway.noise_label in ["Noisy", "Very Loud"]


# ── Proximity Tests ───────────────────────────────────────────────────────────

class TestProximityBonus:
    scorer = NoiseScorer()
    
    @pytest.mark.asyncio
    async def test_adjacent_motorway_increases_noise(self):
        """Being adjacent to a motorway should increase noise."""
        # Segment on quiet street, but adjacent to motorway (40m away)
        seg = _make_segment(
            "residential",
            nearby_highways=[{
                "lat": 33.7493,  # ~30m away
                "lng": -84.388,
                "highway": "motorway",
            }],
        )
        
        estimate = await self.scorer.score_segment(seg)
        
        # Should have proximity bonus applied
        assert estimate.estimated_db > HIGHWAY_BASELINE_DB["residential"]
        assert "motorway traffic" in " ".join(estimate.noise_sources).lower()
    
    @pytest.mark.asyncio
    async def test_distant_motorway_less_impact(self):
        """Motorway 150m away should have less impact."""
        seg_near = _make_segment(
            "residential",
            nearby_highways=[{
                "lat": 33.7493,  # ~30m
                "lng": -84.388,
                "highway": "motorway",
            }],
        )
        
        seg_far = _make_segment(
            "residential",
            nearby_highways=[{
                "lat": 33.7505,  # ~150m away
                "lng": -84.388,
                "highway": "motorway",
            }],
        )
        
        near_estimate = await self.scorer.score_segment(seg_near)
        far_estimate = await self.scorer.score_segment(seg_far)
        
        assert near_estimate.estimated_db > far_estimate.estimated_db


# ── Infrastructure Modifier Tests ─────────────────────────────────────────────

class TestInfraModifiers:
    scorer = NoiseScorer()
    
    @pytest.mark.asyncio
    async def test_railway_increases_noise(self):
        """Nearby railway should increase noise."""
        seg_no_rail = _make_segment("residential")
        seg_with_rail = _make_segment(
            "residential",
            nearby_railways=[{
                "lat": 33.7492,
                "lng": -84.388,
            }],
        )
        
        no_rail = await self.scorer.score_segment(seg_no_rail)
        with_rail = await self.scorer.score_segment(seg_with_rail)
        
        assert with_rail.estimated_db > no_rail.estimated_db
        assert any("railway" in s.lower() for s in with_rail.noise_sources)
    
    @pytest.mark.asyncio
    async def test_industrial_landuse_increases_noise(self):
        """Industrial landuse should increase noise."""
        # Use midday to avoid time-of-day adjustments
        midday = _dt(12, 2)  # Wednesday noon
        
        seg_no_industrial = _make_segment("residential")
        seg_with_industrial = _make_segment(
            "residential",
            nearby_landuse=[{
                "lat": 33.749,
                "lng": -84.388,
                "landuse": "industrial",
            }],
        )
        
        estimate_base = await self.scorer.score_segment(seg_no_industrial, dt=midday)
        estimate_industrial = await self.scorer.score_segment(seg_with_industrial, dt=midday)
        
        # Industrial adds +10 dB modifier
        assert estimate_industrial.estimated_db > estimate_base.estimated_db
        assert any("industrial" in s.lower() for s in estimate_industrial.noise_sources)
    
    @pytest.mark.asyncio
    async def test_park_reduces_noise(self):
        """Nearby park should reduce noise."""
        seg_no_park = _make_segment("residential")
        seg_with_park = _make_segment(
            "residential",
            nearby_leisure=[{
                "lat": 33.749,
                "lng": -84.388,
                "leisure": "park",
            }],
        )
        
        no_park = await self.scorer.score_segment(seg_no_park)
        with_park = await self.scorer.score_segment(seg_with_park)
        
        assert with_park.estimated_db < no_park.estimated_db
    
    @pytest.mark.asyncio
    async def test_school_during_school_hours(self):
        """School should add noise during school hours."""
        seg = _make_segment(
            "residential",
            nearby_amenities=[{
                "lat": 33.749,
                "lng": -84.388,
                "amenity": "school",
            }],
        )
        
        # 10am Wednesday
        school_hours = _dt(10, 2)
        estimate = await self.scorer.score_segment(seg, dt=school_hours)
        
        assert "school" in " ".join(estimate.noise_sources).lower()
    
    @pytest.mark.asyncio
    async def test_school_outside_school_hours(self):
        """School should not add noise outside school hours."""
        seg = _make_segment(
            "residential",
            nearby_amenities=[{
                "lat": 33.749,
                "lng": -84.388,
                "amenity": "school",
            }],
        )
        
        # 7pm Wednesday
        evening = _dt(19, 2)
        estimate = await self.scorer.score_segment(seg, dt=evening)
        
        assert not any("school" in s.lower() for s in estimate.noise_sources)


# ── Time-of-Day Adjustment Tests ──────────────────────────────────────────────

class TestTimeOfDayAdjustments:
    scorer = NoiseScorer()
    
    @pytest.mark.asyncio
    async def test_rush_hour_increases_noise(self):
        """Rush hour should increase noise on roads."""
        seg = _make_segment("secondary")
        
        rush = await self.scorer.score_segment(seg, dt=_dt(8, 0))
        normal = await self.scorer.score_segment(seg, dt=_dt(14, 0))
        
        assert rush.estimated_db > normal.estimated_db
    
    @pytest.mark.asyncio
    async def test_late_night_reduces_noise(self):
        """Late night should reduce noise on roads."""
        seg = _make_segment("primary")
        
        night = await self.scorer.score_segment(seg, dt=_dt(2, 0))
        daytime = await self.scorer.score_segment(seg, dt=_dt(14, 0))
        
        assert night.estimated_db < daytime.estimated_db


# ── Route Scoring Tests ───────────────────────────────────────────────────────

class TestRouteScoring:
    scorer = NoiseScorer()
    
    @pytest.mark.asyncio
    async def test_empty_route_returns_default(self):
        """Empty or minimal route should return default values."""
        result = await self.scorer.score_route([])
        
        assert result["avg_noise_db"] == 45.0
        assert result["noise_score"] == db_to_score(45.0)
    
    @pytest.mark.asyncio
    async def test_short_route_returns_default(self):
        """Single-point route should return default values."""
        result = await self.scorer.score_route([[-84.388, 33.749]])
        
        assert result["avg_noise_db"] == 45.0
    
    @pytest.mark.asyncio
    @patch("backend.noise_scorer._fetch_noise_infrastructure")
    async def test_route_scoring_returns_segments(self, mock_fetch):
        """Route scoring should return per-segment breakdown."""
        mock_fetch.return_value = {
            "highways": [],
            "railways": [],
            "landuse": [],
            "amenities": [],
            "leisure": [],
        }
        
        route = [
            [-84.388, 33.749],
            [-84.387, 33.749],
            [-84.386, 33.749],
        ]
        
        result = await self.scorer.score_route(route)
        
        assert "avg_noise_db" in result
        assert "noise_score" in result
        assert "noise_label" in result
        assert "segments" in result
        assert len(result["segments"]) > 0
    
    @pytest.mark.asyncio
    @patch("backend.noise_scorer._fetch_noise_infrastructure")
    async def test_route_scoring_aggregates_sources(self, mock_fetch):
        """Route scoring should aggregate noise sources."""
        mock_fetch.return_value = {
            "highways": [{"lat": 33.749, "lng": -84.388, "highway": "primary"}],
            "railways": [],
            "landuse": [],
            "amenities": [],
            "leisure": [],
        }
        
        route = [
            [-84.388, 33.749],
            [-84.387, 33.749],
        ]
        
        result = await self.scorer.score_route(route)
        
        assert "noise_sources" in result
        assert isinstance(result["noise_sources"], list)


# ── Highway Baseline Tests ────────────────────────────────────────────────────

class TestHighwayBaselines:
    def test_motorway_is_loudest(self):
        """Motorway should have highest baseline."""
        assert HIGHWAY_BASELINE_DB["motorway"] == 85.0
        for hw, db in HIGHWAY_BASELINE_DB.items():
            if hw != "motorway":
                assert db <= HIGHWAY_BASELINE_DB["motorway"]
    
    def test_living_street_is_quietest(self):
        """Living street should have lowest baseline."""
        assert HIGHWAY_BASELINE_DB["living_street"] == 40.0
        for hw, db in HIGHWAY_BASELINE_DB.items():
            if hw != "living_street":
                assert db >= HIGHWAY_BASELINE_DB["living_street"]
    
    def test_pedestrian_paths_are_quiet(self):
        """Pedestrian paths should be quiet."""
        assert HIGHWAY_BASELINE_DB["footway"] <= 50
        assert HIGHWAY_BASELINE_DB["pedestrian"] <= 50
        assert HIGHWAY_BASELINE_DB["path"] <= 50
    
    def test_hierarchy_makes_sense(self):
        """Road hierarchy should correlate with noise."""
        assert HIGHWAY_BASELINE_DB["motorway"] > HIGHWAY_BASELINE_DB["trunk"]
        assert HIGHWAY_BASELINE_DB["trunk"] >= HIGHWAY_BASELINE_DB["primary"]
        assert HIGHWAY_BASELINE_DB["primary"] > HIGHWAY_BASELINE_DB["secondary"]
        assert HIGHWAY_BASELINE_DB["secondary"] > HIGHWAY_BASELINE_DB["residential"]


# ── Confidence Tests ──────────────────────────────────────────────────────────

class TestConfidence:
    scorer = NoiseScorer()
    
    @pytest.mark.asyncio
    async def test_minimal_data_lower_confidence(self):
        """Minimal data should result in lower confidence."""
        seg = _make_segment("residential")
        estimate = await self.scorer.score_segment(seg)
        
        # With just highway type, confidence should be moderate
        assert estimate.confidence >= 0.5
    
    @pytest.mark.asyncio
    async def test_more_data_higher_confidence(self):
        """More infrastructure data should increase confidence."""
        seg = _make_segment(
            "residential",
            nearby_highways=[{"lat": 33.749, "lng": -84.388, "highway": "secondary"}],
            nearby_landuse=[{"lat": 33.749, "lng": -84.388, "landuse": "commercial"}],
        )
        estimate = await self.scorer.score_segment(seg)
        
        # With more data, confidence should be higher
        assert estimate.confidence > 0.5
