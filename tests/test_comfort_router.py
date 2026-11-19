"""
Unit tests for backend.comfort_router.

Tests cover:
- Weight normalization
- Weather-conditional weight adjustment
- Composite scoring with mocked scorers
- Route summary generation
- Recommendation classification
- Integration with existing routing
"""

from __future__ import annotations

import asyncio
from datetime import datetime
from typing import List
from unittest.mock import AsyncMock, MagicMock, patch

import pytest
import pytest_asyncio

from backend.comfort_router import (
    DEFAULT_WEIGHTS,
    ComfortRoute,
    ComfortRouter,
    CompositeScorer,
    RouteSummary,
    SegmentCompositeScore,
    generate_route_summary,
    get_weather_adjusted_weights,
    score_existing_route,
    score_multiple_routes,
    _composite_label,
    _classify_recommendation_reason,
)

# Configure pytest-asyncio mode
pytestmark = pytest.mark.asyncio(loop_scope="function")


# ---------------------------------------------------------------------------
# Fixtures
# ---------------------------------------------------------------------------

@pytest.fixture
def sample_polyline():
    """Sample route polyline in [[lng, lat], ...] format."""
    return [
        [-84.388, 33.749],
        [-84.387, 33.750],
        [-84.386, 33.751],
        [-84.385, 33.752],
        [-84.384, 33.753],
    ]


@pytest.fixture
def sample_route(sample_polyline):
    """Sample route dict as returned by get_routes()."""
    return {
        "index": 0,
        "name": "Test Route",
        "polyline": sample_polyline,
        "distance_m": 500,
        "duration_s": 360,
        "duration_min": 6.0,
        "directions_steps": [
            {"instruction": "Head north", "distance_m": 250},
            {"instruction": "Turn right", "distance_m": 250},
        ],
        "source": "google_walking",
    }


@pytest.fixture
def sample_segment_scores():
    """Sample SegmentCompositeScore list for testing summaries."""
    return [
        SegmentCompositeScore(
            segment_id="seg1",
            shade_score=0.8,
            safety_score=0.9,
            noise_score=0.7,
            aqi_score=0.6,
            green_score=0.5,
            composite_score=0.72,
            composite_label="Good",
            lat=33.749,
            lng=-84.388,
        ),
        SegmentCompositeScore(
            segment_id="seg2",
            shade_score=0.6,
            safety_score=0.85,
            noise_score=0.65,
            aqi_score=0.7,
            green_score=0.6,
            composite_score=0.68,
            composite_label="Good",
            lat=33.750,
            lng=-84.387,
        ),
        SegmentCompositeScore(
            segment_id="seg3",
            shade_score=0.3,
            safety_score=0.4,  # Low safety
            noise_score=0.2,   # Loud
            aqi_score=0.5,
            green_score=0.4,
            composite_score=0.36,
            composite_label="Poor",
            lat=33.751,
            lng=-84.386,
        ),
    ]


# ---------------------------------------------------------------------------
# Weight Normalization Tests
# ---------------------------------------------------------------------------

class TestWeightNormalization:
    def test_default_weights_sum_to_one(self):
        total = sum(DEFAULT_WEIGHTS.values())
        assert abs(total - 1.0) < 1e-6

    def test_normalize_weights_sums_to_one(self):
        scorer = CompositeScorer({"shade": 0.5, "safety": 0.5, "noise": 0.5})
        total = sum(scorer.weights.values())
        assert abs(total - 1.0) < 1e-6

    def test_normalize_handles_zero_weights(self):
        scorer = CompositeScorer({"shade": 0, "safety": 0, "noise": 1, "aqi": 0, "green": 0})
        assert scorer.weights["noise"] == 1.0
        total = sum(scorer.weights.values())
        assert abs(total - 1.0) < 1e-6

    def test_normalize_preserves_ratios(self):
        scorer = CompositeScorer({"shade": 2, "safety": 1, "noise": 1, "aqi": 1, "green": 1})
        # Shade should be 2x the weight of others
        assert scorer.weights["shade"] > scorer.weights["safety"]
        assert abs(scorer.weights["shade"] / scorer.weights["safety"] - 2.0) < 0.1

    def test_update_weights_normalizes(self):
        scorer = CompositeScorer()
        scorer.update_weights({"shade": 10, "safety": 10, "noise": 10, "aqi": 10, "green": 10})
        total = sum(scorer.weights.values())
        assert abs(total - 1.0) < 1e-6

    def test_partial_weights_use_defaults_for_missing(self):
        scorer = CompositeScorer({"shade": 0.9})
        # Should still have all keys
        assert "safety" in scorer.weights
        assert "noise" in scorer.weights
        assert "aqi" in scorer.weights
        assert "green" in scorer.weights


# ---------------------------------------------------------------------------
# Weather Adjustment Tests
# ---------------------------------------------------------------------------

class TestWeatherAdjustment:
    def test_default_weather_returns_normalized(self):
        weights = get_weather_adjusted_weights({})
        total = sum(weights.values())
        assert abs(total - 1.0) < 1e-6

    def test_hot_sunny_boosts_shade(self):
        hot_sunny = {"temp_f": 95, "cloud_cover": 0.1}
        weights = get_weather_adjusted_weights(hot_sunny)
        assert weights["shade"] > DEFAULT_WEIGHTS["shade"]

    def test_night_boosts_safety_reduces_shade(self):
        night = {"is_night": True}
        weights = get_weather_adjusted_weights(night)
        assert weights["safety"] > DEFAULT_WEIGHTS["safety"]
        assert weights["shade"] < DEFAULT_WEIGHTS["shade"]

    def test_high_aqi_boosts_aqi_weight(self):
        bad_air = {"aqi": 120}
        weights = get_weather_adjusted_weights(bad_air)
        assert weights["aqi"] > DEFAULT_WEIGHTS["aqi"]

    def test_very_high_aqi_boosts_green(self):
        very_bad_air = {"aqi": 160}
        weights = get_weather_adjusted_weights(very_bad_air)
        assert weights["aqi"] > DEFAULT_WEIGHTS["aqi"]
        assert weights["green"] > DEFAULT_WEIGHTS["green"]

    def test_cloudy_reduces_shade_importance(self):
        cloudy = {"cloud_cover": 0.9}
        weights = get_weather_adjusted_weights(cloudy)
        assert weights["shade"] < DEFAULT_WEIGHTS["shade"]

    def test_rainy_boosts_safety(self):
        rainy = {"is_raining": True}
        weights = get_weather_adjusted_weights(rainy)
        assert weights["safety"] > DEFAULT_WEIGHTS["safety"]

    def test_hot_humid_boosts_shade_and_green(self):
        hot_humid = {"temp_f": 85, "humidity": 0.9}
        weights = get_weather_adjusted_weights(hot_humid)
        assert weights["shade"] >= DEFAULT_WEIGHTS["shade"]
        assert weights["green"] >= DEFAULT_WEIGHTS["green"]

    def test_all_weights_positive(self):
        extreme = {"temp_f": 100, "is_night": True, "aqi": 200}
        weights = get_weather_adjusted_weights(extreme)
        for key, val in weights.items():
            assert val >= 0, f"{key} weight is negative"

    def test_weights_always_sum_to_one(self):
        scenarios = [
            {"temp_f": 100, "cloud_cover": 0.0},
            {"is_night": True, "aqi": 200},
            {"is_raining": True, "humidity": 0.95},
            {"temp_f": 40, "cloud_cover": 1.0},
        ]
        for scenario in scenarios:
            weights = get_weather_adjusted_weights(scenario)
            total = sum(weights.values())
            assert abs(total - 1.0) < 1e-6, f"Scenario {scenario} weights don't sum to 1"


# ---------------------------------------------------------------------------
# Composite Label Tests
# ---------------------------------------------------------------------------

class TestCompositeLabel:
    def test_excellent_threshold(self):
        assert _composite_label(0.85) == "Excellent"
        assert _composite_label(0.80) == "Excellent"

    def test_good_threshold(self):
        assert _composite_label(0.79) == "Good"
        assert _composite_label(0.60) == "Good"

    def test_fair_threshold(self):
        assert _composite_label(0.59) == "Fair"
        assert _composite_label(0.40) == "Fair"

    def test_poor_threshold(self):
        assert _composite_label(0.39) == "Poor"
        assert _composite_label(0.0) == "Poor"


# ---------------------------------------------------------------------------
# Route Summary Tests
# ---------------------------------------------------------------------------

class TestRouteSummary:
    def test_empty_segments_returns_neutral(self):
        summary = generate_route_summary([], 0, 0)
        assert summary.avg_comfort_score == 0.5
        assert "No segment data" in summary.highlights[0]

    def test_averages_calculated_correctly(self, sample_segment_scores):
        summary = generate_route_summary(sample_segment_scores, 500, 360)
        
        # Check averages
        expected_shade = (0.8 + 0.6 + 0.3) / 3
        expected_safety = (0.9 + 0.85 + 0.4) / 3
        
        assert abs(summary.avg_shade_score - expected_shade) < 0.01
        assert abs(summary.avg_safety_score - expected_safety) < 0.01

    def test_shaded_percentage_calculated(self, sample_segment_scores):
        summary = generate_route_summary(sample_segment_scores, 500, 360)
        # 2 of 3 segments have shade_score > 0.5
        expected_pct = (2 / 3) * 100
        assert abs(summary.shaded_percentage - expected_pct) < 1

    def test_highlights_for_high_safety(self):
        segments = [
            SegmentCompositeScore(
                segment_id="s1", shade_score=0.5, safety_score=0.9,
                noise_score=0.5, aqi_score=0.5, green_score=0.5,
                composite_score=0.7, composite_label="Good",
            ),
        ]
        summary = generate_route_summary(segments, 100, 60)
        assert any("safe" in h.lower() for h in summary.highlights)

    def test_highlights_for_high_shade(self):
        segments = [
            SegmentCompositeScore(
                segment_id="s1", shade_score=0.9, safety_score=0.5,
                noise_score=0.5, aqi_score=0.5, green_score=0.5,
                composite_score=0.6, composite_label="Good",
            ),
        ] * 10  # 100% shaded
        summary = generate_route_summary(segments, 500, 360)
        assert any("shaded" in h.lower() for h in summary.highlights)

    def test_warnings_for_low_safety(self):
        segments = [
            SegmentCompositeScore(
                segment_id="s1", shade_score=0.5, safety_score=0.3,
                noise_score=0.5, aqi_score=0.5, green_score=0.5,
                composite_score=0.4, composite_label="Fair",
            ),
            SegmentCompositeScore(
                segment_id="s2", shade_score=0.5, safety_score=0.4,
                noise_score=0.5, aqi_score=0.5, green_score=0.5,
                composite_score=0.4, composite_label="Fair",
            ),
        ]
        summary = generate_route_summary(segments, 200, 120)
        assert any("safety" in w.lower() for w in summary.warnings)

    def test_warnings_for_full_sun(self):
        segments = [
            SegmentCompositeScore(
                segment_id=f"s{i}", shade_score=0.1, safety_score=0.8,
                noise_score=0.6, aqi_score=0.6, green_score=0.5,
                composite_score=0.5, composite_label="Fair",
            )
            for i in range(4)
        ]
        summary = generate_route_summary(segments, 400, 240)
        assert any("sun" in w.lower() for w in summary.warnings)


# ---------------------------------------------------------------------------
# Recommendation Classification Tests
# ---------------------------------------------------------------------------

class TestRecommendationClassification:
    def _make_route(
        self,
        route_id: str,
        comfort: float,
        shade: float = 0.5,
        safety: float = 0.5,
        duration: float = 300,
    ) -> ComfortRoute:
        summary = RouteSummary(
            avg_comfort_score=comfort,
            avg_shade_score=shade,
            avg_safety_score=safety,
            avg_noise_score=0.5,
            avg_aqi_score=0.5,
            avg_green_score=0.5,
            shaded_percentage=shade * 100,
        )
        return ComfortRoute(
            route_id=route_id,
            geometry=[],
            distance_m=500,
            duration_s=duration,
            duration_min=duration / 60,
            segments=[],
            summary=summary,
            is_recommended=False,
            recommendation_reason="",
        )

    def test_single_route_is_best_overall(self):
        route = self._make_route("r1", 0.7)
        is_rec, reason = _classify_recommendation_reason(route, [route])
        assert is_rec is True
        assert reason == "Best Overall"

    def test_best_comfort_is_recommended(self):
        routes = [
            self._make_route("r1", 0.8),  # Best comfort
            self._make_route("r2", 0.6),
            self._make_route("r3", 0.5),
        ]
        is_rec, reason = _classify_recommendation_reason(routes[0], routes)
        assert is_rec is True
        assert reason == "Best Overall"

    def test_shadiest_route_identified(self):
        routes = [
            self._make_route("r1", 0.7, shade=0.5),
            self._make_route("r2", 0.65, shade=0.9),  # Much shadier
        ]
        is_rec, reason = _classify_recommendation_reason(routes[1], routes)
        assert reason == "Shadiest"

    def test_safest_route_identified(self):
        routes = [
            self._make_route("r1", 0.7, safety=0.5),
            self._make_route("r2", 0.65, safety=0.9),  # Much safer
        ]
        is_rec, reason = _classify_recommendation_reason(routes[1], routes)
        assert reason == "Safest"

    def test_fastest_route_identified(self):
        routes = [
            self._make_route("r1", 0.7, duration=600),
            self._make_route("r2", 0.6, duration=300),  # Much faster
        ]
        is_rec, reason = _classify_recommendation_reason(routes[1], routes)
        assert reason == "Fastest"


# ---------------------------------------------------------------------------
# CompositeScorer Tests
# ---------------------------------------------------------------------------

class TestCompositeScorer:
    @pytest.mark.asyncio
    async def test_score_segment_returns_valid_scores(self):
        with patch("backend.comfort_router.score_path_safety", new_callable=AsyncMock) as mock_safety:
            mock_safety.return_value = 0.85
            
            scorer = CompositeScorer()
            segment_coords = [(-84.388, 33.749), (-84.387, 33.750)]
            
            result = await scorer.score_segment(segment_coords, datetime.now())
            
            assert isinstance(result, SegmentCompositeScore)
            assert 0.0 <= result.shade_score <= 1.0
            assert 0.0 <= result.safety_score <= 1.0
            assert 0.0 <= result.noise_score <= 1.0
            assert 0.0 <= result.aqi_score <= 1.0
            assert 0.0 <= result.green_score <= 1.0
            assert 0.0 <= result.composite_score <= 1.0
            assert result.composite_label in ("Excellent", "Good", "Fair", "Poor")

    @pytest.mark.asyncio
    async def test_score_segment_includes_coordinates(self):
        with patch("backend.comfort_router.score_path_safety", new_callable=AsyncMock) as mock_safety:
            mock_safety.return_value = 0.85
            
            scorer = CompositeScorer()
            segment_coords = [(-84.388, 33.749), (-84.387, 33.750)]
            
            result = await scorer.score_segment(segment_coords, datetime.now())
            
            assert result.lat is not None
            assert result.lng is not None
            # Should be roughly the center
            assert abs(result.lat - 33.7495) < 0.01
            assert abs(result.lng - (-84.3875)) < 0.01

    @pytest.mark.asyncio
    async def test_score_route_returns_multiple_segments(self, sample_polyline):
        with patch("backend.comfort_router.score_path_safety", new_callable=AsyncMock) as mock_safety:
            mock_safety.return_value = 0.85
            
            scorer = CompositeScorer()
            
            results = await scorer.score_route(sample_polyline, datetime.now(), segment_length_m=50)
            
            assert isinstance(results, list)
            # Should have at least one segment
            assert len(results) >= 1
            for seg in results:
                assert isinstance(seg, SegmentCompositeScore)

    @pytest.mark.asyncio
    async def test_empty_polyline_returns_empty(self):
        scorer = CompositeScorer()
        
        results = await scorer.score_route([], datetime.now())
        
        assert results == []

    @pytest.mark.asyncio
    async def test_single_point_returns_empty(self):
        scorer = CompositeScorer()
        
        results = await scorer.score_route([[-84.388, 33.749]], datetime.now())
        
        assert results == []

    def test_split_into_segments_handles_short_route(self):
        scorer = CompositeScorer()
        coords = [[-84.388, 33.749], [-84.387, 33.750]]
        
        segments = scorer._split_into_segments(coords, target_length_m=10000)
        
        # Short route should be one segment
        assert len(segments) == 1

    def test_split_into_segments_creates_multiple(self):
        scorer = CompositeScorer()
        # Create longer route
        coords = [[-84.388 + i * 0.001, 33.749 + i * 0.001] for i in range(10)]
        
        segments = scorer._split_into_segments(coords, target_length_m=50)
        
        # Should create multiple segments
        assert len(segments) >= 2


# ---------------------------------------------------------------------------
# ComfortRouter Tests
# ---------------------------------------------------------------------------

class TestComfortRouter:
    @pytest.mark.asyncio
    async def test_get_comfort_routes_with_mocked_routing(self, sample_route):
        with patch("backend.comfort_router.get_routes", new_callable=AsyncMock) as mock_routes:
            mock_routes.return_value = [sample_route]
            
            router = ComfortRouter()
            routes = await router.get_comfort_routes(
                origin=(33.749, -84.388),
                destination=(33.753, -84.384),
                mode="walk",
            )
            
            assert len(routes) == 1
            assert isinstance(routes[0], ComfortRoute)
            assert routes[0].distance_m == 500
            assert routes[0].duration_s == 360

    @pytest.mark.asyncio
    async def test_get_comfort_routes_empty_response(self):
        with patch("backend.comfort_router.get_routes", new_callable=AsyncMock) as mock_routes:
            mock_routes.return_value = []
            
            router = ComfortRouter()
            routes = await router.get_comfort_routes(
                origin=(33.749, -84.388),
                destination=(33.753, -84.384),
            )
            
            assert routes == []

    @pytest.mark.asyncio
    async def test_router_applies_weather_adjustment(self):
        hot_weather = {"temp_f": 100, "cloud_cover": 0.1}
        router = ComfortRouter(weather=hot_weather)
        
        # Shade weight should be elevated
        assert router.scorer.weights["shade"] > DEFAULT_WEIGHTS["shade"]

    @pytest.mark.asyncio
    async def test_router_limits_alternatives(self, sample_route):
        routes = [dict(sample_route, index=i, name=f"Route {i}") for i in range(5)]
        
        with patch("backend.comfort_router.get_routes", new_callable=AsyncMock) as mock_routes:
            mock_routes.return_value = routes
            
            router = ComfortRouter()
            result = await router.get_comfort_routes(
                origin=(33.749, -84.388),
                destination=(33.753, -84.384),
                max_alternatives=2,
            )
            
            assert len(result) <= 2

    @pytest.mark.asyncio
    async def test_routes_are_ranked_by_comfort(self, sample_route):
        route1 = dict(sample_route, index=0, name="Route 1")
        route2 = dict(sample_route, index=1, name="Route 2")
        route3 = dict(sample_route, index=2, name="Route 3")
        
        with patch("backend.comfort_router.get_routes", new_callable=AsyncMock) as mock_routes:
            mock_routes.return_value = [route1, route2, route3]
            
            router = ComfortRouter()
            result = await router.get_comfort_routes(
                origin=(33.749, -84.388),
                destination=(33.753, -84.384),
            )
            
            # Routes should be sorted by comfort (highest first)
            for i in range(len(result) - 1):
                assert result[i].summary.avg_comfort_score >= result[i + 1].summary.avg_comfort_score


# ---------------------------------------------------------------------------
# Integration Helper Tests
# ---------------------------------------------------------------------------

class TestScoreExistingRoute:
    @pytest.mark.asyncio
    async def test_score_existing_route_returns_comfort_route(self, sample_route):
        result = await score_existing_route(sample_route, datetime.now())
        
        assert isinstance(result, ComfortRoute)
        assert result.distance_m == sample_route["distance_m"]
        assert result.duration_s == sample_route["duration_s"]
        assert result.name == sample_route["name"]
        assert result.source == sample_route["source"]

    @pytest.mark.asyncio
    async def test_score_existing_route_with_weather(self, sample_route):
        result = await score_existing_route(
            sample_route,
            datetime.now(),
            weather={"temp_f": 95, "cloud_cover": 0.0},
        )
        
        assert isinstance(result, ComfortRoute)
        assert result.summary is not None

    @pytest.mark.asyncio
    async def test_score_existing_route_with_preferences(self, sample_route):
        result = await score_existing_route(
            sample_route,
            datetime.now(),
            preferences={"shade": 0.9, "safety": 0.1},
        )
        
        assert isinstance(result, ComfortRoute)


class TestScoreMultipleRoutes:
    @pytest.mark.asyncio
    async def test_score_multiple_routes(self, sample_route):
        routes = [
            dict(sample_route, index=0, name="Route 1"),
            dict(sample_route, index=1, name="Route 2"),
        ]
        
        result = await score_multiple_routes(routes, datetime.now())
        
        assert len(result) == 2
        for r in result:
            assert isinstance(r, ComfortRoute)
            assert r.recommendation_reason != ""

    @pytest.mark.asyncio
    async def test_score_multiple_routes_ranks_correctly(self, sample_route):
        routes = [
            dict(sample_route, index=i, name=f"Route {i}")
            for i in range(3)
        ]
        
        result = await score_multiple_routes(routes)
        
        # Should be sorted by comfort score
        for i in range(len(result) - 1):
            assert result[i].summary.avg_comfort_score >= result[i + 1].summary.avg_comfort_score

    @pytest.mark.asyncio
    async def test_empty_routes_returns_empty(self):
        result = await score_multiple_routes([])
        assert result == []


# ---------------------------------------------------------------------------
# Haversine Distance Tests
# ---------------------------------------------------------------------------

class TestHaversine:
    def test_same_point_zero_distance(self):
        scorer = CompositeScorer()
        dist = scorer._haversine(33.749, -84.388, 33.749, -84.388)
        assert dist == 0.0

    def test_known_distance(self):
        scorer = CompositeScorer()
        # Atlanta to Miami is approximately 1000 km
        dist = scorer._haversine(33.749, -84.388, 25.762, -80.191)
        # Should be roughly 960-980 km
        assert 900_000 < dist < 1_050_000

    def test_short_distance_meters(self):
        scorer = CompositeScorer()
        # About 0.001 degrees ≈ 111 meters
        dist = scorer._haversine(33.749, -84.388, 33.750, -84.388)
        assert 100 < dist < 120
