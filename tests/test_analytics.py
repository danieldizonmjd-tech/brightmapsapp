"""
Unit tests for backend.analytics module.

Tests cover:
- RouteAnalyzer.analyze() with various segment scores
- generate_highlights() output conditions
- generate_warnings() output conditions
- compute_grade() letter grade thresholds
- compute_shade_timeline() minute-by-minute output
- compare_routes() recommendation logic
- compute_best_departure_time() hourly shade predictions
- quick_route_stats() formatted output
"""

from __future__ import annotations

import pytest
from datetime import datetime, timezone

from backend.analytics import (
    RouteAnalytics,
    RouteAnalyzer,
    RouteComparison,
    compute_shade_timeline,
    generate_highlights,
    generate_warnings,
    compute_grade,
    compare_routes,
    compute_best_departure_time,
    quick_route_stats,
)


# ---------------------------------------------------------------------------
# Fixtures and Helpers
# ---------------------------------------------------------------------------


def _make_segment(
    shade_level: float = 0.5,
    safety_score: float = 0.85,
    noise_score: float = 0.7,
    aqi_score: float = 0.8,
    green_score: float = 0.5,
    distance_m: float = 50.0,
    is_crossing: bool = False,
    crossing_type: str | None = None,
) -> dict:
    """Factory for segment score dicts."""
    seg = {
        "shade_level": shade_level,
        "safety_score": safety_score,
        "noise_score": noise_score,
        "aqi_score": aqi_score,
        "green_score": green_score,
        "distance_m": distance_m,
    }
    if is_crossing:
        seg["is_crossing"] = True
        seg["crossing_type"] = crossing_type or "unprotected"
    return seg


def _make_route_coords(num_points: int = 10, start_lat: float = 33.749, start_lng: float = -84.388) -> list:
    """Generate simple route coordinates."""
    coords = []
    for i in range(num_points):
        coords.append([start_lng + i * 0.001, start_lat + i * 0.001])
    return coords


def _make_analytics(
    shade_pct: float = 50.0,
    safety: float = 0.8,
    noise: float = 0.7,
    aqi: float = 0.8,
    green: float = 0.5,
    comfort: float = 0.7,
    longest_unshaded: float = 100.0,
    unprotected_crossings: int = 0,
    high_risk_segments: int = 0,
    time_vs_fastest: float = 0.0,
) -> RouteAnalytics:
    """Factory for RouteAnalytics with defaults."""
    return RouteAnalytics(
        total_distance_m=1000.0,
        estimated_duration_minutes=12.0,
        avg_comfort_score=comfort,
        avg_shade_score=shade_pct / 100,
        avg_safety_score=safety,
        avg_noise_score=noise,
        avg_aqi_score=aqi,
        avg_green_score=green,
        shaded_percentage=shade_pct,
        shaded_distance_m=shade_pct * 10,
        longest_unshaded_stretch_m=longest_unshaded,
        shade_timeline=[],
        high_risk_segments=high_risk_segments,
        protected_crossings=0,
        unprotected_crossings=unprotected_crossings,
        time_vs_fastest_pct=time_vs_fastest,
        comfort_vs_fastest_delta=0.0,
        highlights=[],
        warnings=[],
        grade="C",
    )


# ---------------------------------------------------------------------------
# RouteAnalyzer Tests
# ---------------------------------------------------------------------------


class TestRouteAnalyzer:
    """Tests for RouteAnalyzer.analyze()."""

    @pytest.fixture
    def analyzer(self):
        return RouteAnalyzer()

    @pytest.mark.asyncio
    async def test_returns_route_analytics(self, analyzer):
        coords = _make_route_coords(5)
        segments = [_make_segment() for _ in range(5)]

        result = await analyzer.analyze(coords, segments)

        assert isinstance(result, RouteAnalytics)

    @pytest.mark.asyncio
    async def test_calculates_distance(self, analyzer):
        coords = _make_route_coords(10)
        segments = [_make_segment() for _ in range(10)]

        result = await analyzer.analyze(coords, segments)

        assert result.total_distance_m > 0

    @pytest.mark.asyncio
    async def test_calculates_duration(self, analyzer):
        coords = _make_route_coords(10)
        segments = [_make_segment() for _ in range(10)]

        result = await analyzer.analyze(coords, segments)

        assert result.estimated_duration_minutes > 0

    @pytest.mark.asyncio
    async def test_averages_shade_scores(self, analyzer):
        coords = _make_route_coords(4)
        segments = [
            _make_segment(shade_level=0.8),
            _make_segment(shade_level=0.6),
            _make_segment(shade_level=0.4),
            _make_segment(shade_level=0.2),
        ]

        result = await analyzer.analyze(coords, segments)

        assert abs(result.avg_shade_score - 0.5) < 0.01

    @pytest.mark.asyncio
    async def test_computes_shaded_percentage(self, analyzer):
        coords = _make_route_coords(2)
        segments = [
            _make_segment(shade_level=0.9),
            _make_segment(shade_level=0.9),
        ]

        result = await analyzer.analyze(coords, segments)

        assert result.shaded_percentage == 90.0

    @pytest.mark.asyncio
    async def test_finds_unshaded_stretch(self, analyzer):
        coords = _make_route_coords(5)
        # All unshaded segments
        segments = [_make_segment(shade_level=0.1, distance_m=100) for _ in range(5)]

        result = await analyzer.analyze(coords, segments)

        assert result.longest_unshaded_stretch_m >= 400  # 5 * 100 with some tolerance

    @pytest.mark.asyncio
    async def test_counts_unprotected_crossings(self, analyzer):
        coords = _make_route_coords(4)
        segments = [
            _make_segment(),
            _make_segment(is_crossing=True, crossing_type="unprotected"),
            _make_segment(is_crossing=True, crossing_type="unprotected"),
            _make_segment(),
        ]

        result = await analyzer.analyze(coords, segments)

        assert result.unprotected_crossings == 2

    @pytest.mark.asyncio
    async def test_counts_high_risk_segments(self, analyzer):
        coords = _make_route_coords(4)
        segments = [
            _make_segment(safety_score=0.2),  # high risk
            _make_segment(safety_score=0.9),  # safe
            _make_segment(safety_score=0.3),  # high risk
            _make_segment(safety_score=0.8),  # safe
        ]

        result = await analyzer.analyze(coords, segments)

        assert result.high_risk_segments == 2

    @pytest.mark.asyncio
    async def test_computes_time_vs_fastest(self, analyzer):
        coords = _make_route_coords(5)
        segments = [_make_segment() for _ in range(5)]

        result = await analyzer.analyze(coords, segments, fastest_route_duration=10.0)

        # Route should be slower than 10 min fastest
        assert result.time_vs_fastest_pct != 0.0

    @pytest.mark.asyncio
    async def test_generates_grade(self, analyzer):
        coords = _make_route_coords(2)
        segments = [_make_segment(shade_level=0.9, safety_score=0.95) for _ in range(2)]

        result = await analyzer.analyze(coords, segments)

        assert result.grade in ["A", "B", "C", "D", "F"]

    @pytest.mark.asyncio
    async def test_empty_segments_returns_defaults(self, analyzer):
        coords = _make_route_coords(2)
        segments = []

        result = await analyzer.analyze(coords, segments)

        assert result.avg_shade_score == 0.5  # default
        assert result.grade in ["A", "B", "C", "D", "F"]


# ---------------------------------------------------------------------------
# Highlight Generation Tests
# ---------------------------------------------------------------------------


class TestGenerateHighlights:
    """Tests for generate_highlights()."""

    def test_high_shade_generates_highlight(self):
        analytics = _make_analytics(shade_pct=75.0)
        highlights = generate_highlights(analytics)

        assert any("75%" in h and "shaded" in h for h in highlights)

    def test_excellent_shade_generates_enhanced_highlight(self):
        analytics = _make_analytics(shade_pct=85.0)
        highlights = generate_highlights(analytics)

        assert any("excellent" in h.lower() for h in highlights)

    def test_very_safe_route_highlight(self):
        analytics = _make_analytics(safety=0.92)
        highlights = generate_highlights(analytics)

        assert any("safe" in h.lower() for h in highlights)

    def test_tree_lined_path_highlight(self):
        analytics = _make_analytics(green=0.75)
        highlights = generate_highlights(analytics)

        assert any("tree" in h.lower() or "park" in h.lower() for h in highlights)

    def test_quiet_streets_highlight(self):
        analytics = _make_analytics(noise=0.86)
        highlights = generate_highlights(analytics)

        assert any("quiet" in h.lower() for h in highlights)

    def test_good_air_quality_highlight(self):
        analytics = _make_analytics(aqi=0.85)
        highlights = generate_highlights(analytics)

        assert any("air quality" in h.lower() for h in highlights)

    def test_premium_comfort_highlight(self):
        analytics = _make_analytics(comfort=0.88)
        analytics.grade = "A"
        highlights = generate_highlights(analytics)

        assert any("premium" in h.lower() or "⭐" in h for h in highlights)

    def test_no_highlights_for_average_route(self):
        analytics = _make_analytics(
            shade_pct=40.0,
            safety=0.65,
            noise=0.5,
            aqi=0.6,
            green=0.4,
        )
        highlights = generate_highlights(analytics)

        # Should have few or no highlights
        assert len(highlights) <= 1


# ---------------------------------------------------------------------------
# Warning Generation Tests
# ---------------------------------------------------------------------------


class TestGenerateWarnings:
    """Tests for generate_warnings()."""

    def test_long_unshaded_stretch_warning(self):
        analytics = _make_analytics(longest_unshaded=250.0)
        warnings = generate_warnings(analytics)

        assert any("250" in w or "sun" in w.lower() for w in warnings)

    def test_very_long_unshaded_stretch_warning(self):
        analytics = _make_analytics(longest_unshaded=350.0)
        warnings = generate_warnings(analytics)

        assert any("350" in w or "full sun" in w.lower() for w in warnings)

    def test_unprotected_crossings_warning(self):
        analytics = _make_analytics(unprotected_crossings=2)
        warnings = generate_warnings(analytics)

        assert any("unprotected" in w.lower() and "2" in w for w in warnings)

    def test_high_risk_segments_warning(self):
        analytics = _make_analytics(high_risk_segments=3)
        warnings = generate_warnings(analytics)

        assert any("risk" in w.lower() for w in warnings)

    def test_low_safety_warning(self):
        analytics = _make_analytics(safety=0.45)
        warnings = generate_warnings(analytics)

        assert any("safety" in w.lower() for w in warnings)

    def test_poor_air_quality_warning(self):
        analytics = _make_analytics(aqi=0.35)
        warnings = generate_warnings(analytics)

        assert any("air" in w.lower() or "pollution" in w.lower() for w in warnings)

    def test_noisy_route_warning(self):
        analytics = _make_analytics(noise=0.35)
        warnings = generate_warnings(analytics)

        assert any("noise" in w.lower() or "noisy" in w.lower() for w in warnings)

    def test_slow_route_warning(self):
        analytics = _make_analytics(time_vs_fastest=30.0)
        warnings = generate_warnings(analytics)

        assert any("slower" in w.lower() for w in warnings)

    def test_no_warnings_for_great_route(self):
        analytics = _make_analytics(
            shade_pct=80.0,
            safety=0.9,
            noise=0.8,
            aqi=0.9,
            longest_unshaded=50.0,
            time_vs_fastest=5.0,
        )
        warnings = generate_warnings(analytics)

        assert len(warnings) == 0


# ---------------------------------------------------------------------------
# Grade Calculation Tests
# ---------------------------------------------------------------------------


class TestComputeGrade:
    """Tests for compute_grade()."""

    def test_grade_A_threshold(self):
        assert compute_grade(0.85) == "A"
        assert compute_grade(0.90) == "A"
        assert compute_grade(1.0) == "A"

    def test_grade_B_threshold(self):
        assert compute_grade(0.70) == "B"
        assert compute_grade(0.84) == "B"

    def test_grade_C_threshold(self):
        assert compute_grade(0.55) == "C"
        assert compute_grade(0.69) == "C"

    def test_grade_D_threshold(self):
        assert compute_grade(0.40) == "D"
        assert compute_grade(0.54) == "D"

    def test_grade_F_threshold(self):
        assert compute_grade(0.39) == "F"
        assert compute_grade(0.0) == "F"

    def test_grade_boundary_values(self):
        # Test exact boundary values
        assert compute_grade(0.8499) == "B"
        assert compute_grade(0.8500) == "A"
        assert compute_grade(0.6999) == "C"
        assert compute_grade(0.7000) == "B"


# ---------------------------------------------------------------------------
# Shade Timeline Tests
# ---------------------------------------------------------------------------


class TestComputeShadeTimeline:
    """Tests for compute_shade_timeline()."""

    def test_returns_list_of_dicts(self):
        coords = _make_route_coords(5)
        segments = [_make_segment(shade_level=0.8) for _ in range(5)]

        timeline = compute_shade_timeline(coords, segments, 10.0)

        assert isinstance(timeline, list)
        assert all(isinstance(entry, dict) for entry in timeline)

    def test_entries_have_minute_and_shade(self):
        coords = _make_route_coords(5)
        segments = [_make_segment(shade_level=0.7) for _ in range(5)]

        timeline = compute_shade_timeline(coords, segments, 5.0)

        for entry in timeline:
            assert "minute" in entry
            assert "shade" in entry

    def test_minute_values_are_sequential(self):
        coords = _make_route_coords(5)
        segments = [_make_segment() for _ in range(5)]

        timeline = compute_shade_timeline(coords, segments, 10.0)

        for i, entry in enumerate(timeline):
            assert entry["minute"] == i

    def test_shade_values_in_range(self):
        coords = _make_route_coords(5)
        segments = [_make_segment(shade_level=0.6) for _ in range(5)]

        timeline = compute_shade_timeline(coords, segments, 8.0)

        for entry in timeline:
            assert 0.0 <= entry["shade"] <= 1.0

    def test_empty_segments_returns_empty(self):
        coords = _make_route_coords(5)
        segments = []

        timeline = compute_shade_timeline(coords, segments, 10.0)

        assert timeline == []

    def test_zero_duration_returns_empty(self):
        coords = _make_route_coords(5)
        segments = [_make_segment() for _ in range(5)]

        timeline = compute_shade_timeline(coords, segments, 0.0)

        assert timeline == []


# ---------------------------------------------------------------------------
# Route Comparison Tests
# ---------------------------------------------------------------------------


class TestCompareRoutes:
    """Tests for compare_routes()."""

    def test_returns_route_comparison(self):
        routes = [
            _make_analytics(shade_pct=60, comfort=0.7),
            _make_analytics(shade_pct=80, comfort=0.85),
        ]

        result = compare_routes(routes)

        assert isinstance(result, RouteComparison)

    def test_recommends_higher_comfort(self):
        routes = [
            _make_analytics(shade_pct=40, comfort=0.5),
            _make_analytics(shade_pct=80, comfort=0.85),
        ]

        result = compare_routes(routes)

        assert result.recommended_index == 1

    def test_single_route_recommended(self):
        routes = [_make_analytics()]

        result = compare_routes(routes)

        assert result.recommended_index == 0
        assert "only" in result.recommendation_reason.lower()

    def test_empty_routes_raises(self):
        with pytest.raises(ValueError):
            compare_routes([])

    def test_has_comparison_summary(self):
        routes = [
            _make_analytics(shade_pct=40, comfort=0.5),
            _make_analytics(shade_pct=80, comfort=0.85),
        ]

        result = compare_routes(routes)

        assert len(result.comparison_summary) > 0

    def test_recommendation_reason_not_empty(self):
        routes = [
            _make_analytics(shade_pct=60, comfort=0.7),
            _make_analytics(shade_pct=75, comfort=0.75),
        ]

        result = compare_routes(routes)

        assert len(result.recommendation_reason) > 0


# ---------------------------------------------------------------------------
# Best Departure Time Tests
# ---------------------------------------------------------------------------


class TestComputeBestDepartureTime:
    """Tests for compute_best_departure_time()."""

    @pytest.mark.asyncio
    async def test_returns_best_time(self):
        coords = _make_route_coords(5)

        result = await compute_best_departure_time(coords, "2026-04-16")

        assert "best_time" in result
        assert ":" in result["best_time"]  # HH:MM format

    @pytest.mark.asyncio
    async def test_returns_best_shade_pct(self):
        coords = _make_route_coords(5)

        result = await compute_best_departure_time(coords, "2026-04-16")

        assert "best_shade_pct" in result
        assert 0 <= result["best_shade_pct"] <= 100

    @pytest.mark.asyncio
    async def test_returns_hourly_data(self):
        coords = _make_route_coords(5)

        result = await compute_best_departure_time(coords, "2026-04-16")

        assert "hourly" in result
        assert isinstance(result["hourly"], list)
        assert len(result["hourly"]) > 0

    @pytest.mark.asyncio
    async def test_hourly_entries_have_required_fields(self):
        coords = _make_route_coords(5)

        result = await compute_best_departure_time(coords, "2026-04-16")

        for entry in result["hourly"]:
            assert "hour" in entry
            assert "shade_pct" in entry

    @pytest.mark.asyncio
    async def test_uses_provided_lat_lng(self):
        coords = _make_route_coords(5)

        result = await compute_best_departure_time(
            coords, "2026-04-16", lat=40.7128, lng=-74.0060
        )

        assert result["location"]["lat"] == 40.7128
        assert result["location"]["lng"] == -74.006

    @pytest.mark.asyncio
    async def test_handles_invalid_date(self):
        coords = _make_route_coords(5)

        # Should not raise, uses current date as fallback
        result = await compute_best_departure_time(coords, "invalid-date")

        assert "best_time" in result


# ---------------------------------------------------------------------------
# Quick Route Stats Tests
# ---------------------------------------------------------------------------


class TestQuickRouteStats:
    """Tests for quick_route_stats()."""

    def test_returns_formatted_distance_meters(self):
        result = quick_route_stats(500.0, 6.0, 60.0, 0.8)

        assert "500" in result["distance"]
        assert "m" in result["distance"]

    def test_returns_formatted_distance_kilometers(self):
        result = quick_route_stats(2500.0, 30.0, 60.0, 0.8)

        assert "km" in result["distance"]

    def test_returns_formatted_duration_minutes(self):
        result = quick_route_stats(1000.0, 45.0, 60.0, 0.8)

        assert "min" in result["duration"]

    def test_returns_formatted_duration_hours(self):
        result = quick_route_stats(5000.0, 90.0, 60.0, 0.8)

        assert "h" in result["duration"]

    def test_returns_shade_with_emoji(self):
        result = quick_route_stats(1000.0, 12.0, 75.0, 0.8)

        assert "🌳" in result["shade"] or "🌥️" in result["shade"]

    def test_returns_safety_with_emoji(self):
        result = quick_route_stats(1000.0, 12.0, 60.0, 0.85)

        assert "🛡️" in result["safety"]

    def test_returns_grade(self):
        result = quick_route_stats(1000.0, 12.0, 80.0, 0.9)

        assert result["grade"] in ["A", "B", "C", "D", "F"]

    def test_returns_grade_color(self):
        result = quick_route_stats(1000.0, 12.0, 80.0, 0.9)

        assert result["grade_color"].startswith("#")
        assert len(result["grade_color"]) == 7  # #XXXXXX format
