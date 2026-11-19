"""
Tests for backend.routers.comfort — the comfort-scored routing API.

Tests cover:
- Request validation
- Response structure
- Error handling
- Graceful degradation when scorers are unavailable
"""

from __future__ import annotations

import asyncio
import pytest
from unittest.mock import AsyncMock, patch, MagicMock
from datetime import datetime, timezone

from fastapi.testclient import TestClient

# Configure pytest-asyncio
pytest_plugins = ["pytest_asyncio"]


# ── Fixtures ───────────────────────────────────────────────────────


@pytest.fixture
def client():
    """Create a test client for the comfort API."""
    from backend.main import app

    # Disable rate limiting for tests
    app.state.limiter = MagicMock()

    return TestClient(app)


@pytest.fixture
def sample_route_request():
    """Sample valid route request."""
    return {
        "origin_lat": 33.749,
        "origin_lng": -84.388,
        "dest_lat": 33.755,
        "dest_lng": -84.380,
        "mode": "walk",
        "shade_weight": 0.30,
        "safety_weight": 0.25,
        "noise_weight": 0.15,
        "aqi_weight": 0.15,
        "green_weight": 0.15,
    }


@pytest.fixture
def sample_polyline():
    """Sample route polyline [[lng, lat], ...]"""
    return [
        [-84.388, 33.749],
        [-84.386, 33.750],
        [-84.384, 33.752],
        [-84.382, 33.754],
        [-84.380, 33.755],
    ]


@pytest.fixture
def mock_routes(sample_polyline):
    """Mock route response from get_routes."""
    return [
        {
            "polyline": sample_polyline,
            "distance_m": 850,
            "duration_min": 11,
        },
        {
            "polyline": sample_polyline[:-1],  # Slightly different route
            "distance_m": 920,
            "duration_min": 12,
        },
    ]


# ── Model Validation Tests ─────────────────────────────────────────


class TestComfortRouteRequest:
    """Test request model validation."""

    def test_valid_request_defaults(self):
        from backend.routers.comfort import ComfortRouteRequest

        req = ComfortRouteRequest(
            origin_lat=33.749,
            origin_lng=-84.388,
            dest_lat=33.755,
            dest_lng=-84.380,
        )
        assert req.mode == "walk"
        assert req.shade_weight == 0.30
        assert req.safety_weight == 0.25
        assert req.max_detour_pct == 0.25

    def test_weight_bounds(self):
        from backend.routers.comfort import ComfortRouteRequest
        from pydantic import ValidationError

        # Valid bounds
        req = ComfortRouteRequest(
            origin_lat=33.749,
            origin_lng=-84.388,
            dest_lat=33.755,
            dest_lng=-84.380,
            shade_weight=0.0,
            safety_weight=1.0,
        )
        assert req.shade_weight == 0.0
        assert req.safety_weight == 1.0

        # Invalid: above 1.0
        with pytest.raises(ValidationError):
            ComfortRouteRequest(
                origin_lat=33.749,
                origin_lng=-84.388,
                dest_lat=33.755,
                dest_lng=-84.380,
                shade_weight=1.5,
            )

        # Invalid: negative
        with pytest.raises(ValidationError):
            ComfortRouteRequest(
                origin_lat=33.749,
                origin_lng=-84.388,
                dest_lat=33.755,
                dest_lng=-84.380,
                safety_weight=-0.1,
            )

    def test_mode_validation(self):
        from backend.routers.comfort import ComfortRouteRequest
        from pydantic import ValidationError

        # Valid modes
        for mode in ["walk", "cycle", "drive"]:
            req = ComfortRouteRequest(
                origin_lat=33.749,
                origin_lng=-84.388,
                dest_lat=33.755,
                dest_lng=-84.380,
                mode=mode,
            )
            assert req.mode == mode

        # Invalid mode
        with pytest.raises(ValidationError):
            ComfortRouteRequest(
                origin_lat=33.749,
                origin_lng=-84.388,
                dest_lat=33.755,
                dest_lng=-84.380,
                mode="skateboard",
            )


class TestRouteScoreRequest:
    """Test score request validation."""

    def test_valid_coordinates(self):
        from backend.routers.comfort import RouteScoreRequest

        req = RouteScoreRequest(
            coordinates=[
                [-84.388, 33.749],
                [-84.386, 33.750],
            ]
        )
        assert len(req.coordinates) == 2

    def test_empty_coordinates_allowed(self):
        from backend.routers.comfort import RouteScoreRequest

        # Empty is technically valid (will return default score)
        req = RouteScoreRequest(coordinates=[])
        assert req.coordinates == []


# ── Response Model Tests ───────────────────────────────────────────


class TestResponseModels:
    """Test response model construction."""

    def test_segment_score_bounds(self):
        from backend.routers.comfort import SegmentScoreResponse

        seg = SegmentScoreResponse(
            segment_index=0,
            shade=0.75,
            safety=0.82,
            noise=0.60,
            aqi=0.70,
            green=0.45,
            composite=0.66,
        )
        assert 0.0 <= seg.composite <= 1.0

    def test_analytics_response(self):
        from backend.routers.comfort import RouteAnalyticsResponse

        analytics = RouteAnalyticsResponse(
            distance_m=1200,
            duration_minutes=15,
            shaded_percentage=65.5,
            avg_comfort_score=0.72,
            grade="B",
            highlights=["🌳 Mostly shaded route"],
            warnings=[],
        )
        assert analytics.grade == "B"
        assert len(analytics.highlights) == 1

    def test_comfort_route_response(self):
        from backend.routers.comfort import (
            ComfortRouteResponse,
            SegmentScoreResponse,
            RouteAnalyticsResponse,
        )

        route = ComfortRouteResponse(
            route_id="route-abc123",
            geometry={"type": "LineString", "coordinates": []},
            segments=[
                SegmentScoreResponse(
                    segment_index=0,
                    shade=0.7,
                    safety=0.8,
                    noise=0.6,
                    aqi=0.7,
                    green=0.5,
                    composite=0.66,
                )
            ],
            analytics=RouteAnalyticsResponse(
                distance_m=1000,
                duration_minutes=12,
                shaded_percentage=70,
                avg_comfort_score=0.66,
                grade="C",
            ),
            is_recommended=True,
            recommendation_reason="Best overall comfort",
        )
        assert route.is_recommended
        assert route.route_id == "route-abc123"


# ── Helper Function Tests ──────────────────────────────────────────


class TestHelperFunctions:
    """Test utility functions."""

    def test_grade_from_score(self):
        from backend.routers.comfort import _grade_from_score

        assert _grade_from_score(0.95) == "A+"
        assert _grade_from_score(0.85) == "A"
        assert _grade_from_score(0.75) == "B"
        assert _grade_from_score(0.65) == "C"
        assert _grade_from_score(0.55) == "D"
        assert _grade_from_score(0.40) == "F"

    def test_generate_highlights(self):
        from backend.routers.comfort import _generate_highlights

        # Mostly shaded
        h = _generate_highlights(75, 0.5, 0.5, 0.5, 0.5)
        assert any("shaded" in hl.lower() for hl in h)

        # Very safe
        h = _generate_highlights(30, 0.85, 0.5, 0.5, 0.5)
        assert any("safe" in hl.lower() for hl in h)

        # Quiet
        h = _generate_highlights(30, 0.5, 0.85, 0.5, 0.5)
        assert any("quiet" in hl.lower() for hl in h)

        # Good air
        h = _generate_highlights(30, 0.5, 0.5, 0.85, 0.5)
        assert any("air" in hl.lower() for hl in h)

        # Green
        h = _generate_highlights(30, 0.5, 0.5, 0.5, 0.75)
        assert any("green" in hl.lower() for hl in h)

    def test_generate_warnings(self):
        from backend.routers.comfort import _generate_warnings

        # Low shade
        w = _generate_warnings(10, 0.8, 0.8, 0.8)
        assert any("shade" in warn.lower() for warn in w)

        # Low safety
        w = _generate_warnings(50, 0.4, 0.8, 0.8)
        assert any("crime" in warn.lower() or "safe" in warn.lower() for warn in w)

        # High noise
        w = _generate_warnings(50, 0.8, 0.3, 0.8)
        assert any("noisy" in warn.lower() for warn in w)

        # Poor AQI
        w = _generate_warnings(50, 0.8, 0.8, 0.4)
        assert any("air" in warn.lower() for warn in w)

    def test_polyline_to_geojson(self):
        from backend.routers.comfort import _polyline_to_geojson

        polyline = [[-84.388, 33.749], [-84.386, 33.750]]
        geojson = _polyline_to_geojson(polyline)

        assert geojson["type"] == "LineString"
        assert geojson["coordinates"] == polyline


# ── Scorer Integration Tests ───────────────────────────────────────


class TestScorerIntegration:
    """Test scorer functions with mocked dependencies."""

    @pytest.mark.asyncio
    async def test_shade_scorer_handles_import_error(self):
        from backend.routers.comfort import _get_shade_score

        with patch.dict("sys.modules", {"backend.shade_scorer": None}):
            # Should return default score with warning, not raise
            score, details, warnings = await _get_shade_score(
                [[-84.388, 33.749]], None
            )
            # Even if import fails gracefully, we get a score
            assert 0.0 <= score <= 1.0

    @pytest.mark.asyncio
    async def test_safety_scorer_returns_valid_score(self):
        from backend.routers.comfort import _get_safety_score

        with patch(
            "backend.safety.score_path_safety", new_callable=AsyncMock
        ) as mock_safety:
            mock_safety.return_value = 0.85

            score, details, warnings = await _get_safety_score(
                [[-84.388, 33.749], [-84.386, 33.750]]
            )

            assert score == 0.85
            assert not warnings

    @pytest.mark.asyncio
    async def test_noise_scorer_inverts_penalty(self):
        from backend.routers.comfort import _get_noise_score

        # Mock noise_scorer (segment-based path moved here from car_scorers)
        with patch("backend.noise_scorer.NoiseScorer") as MockScorer:
            mock_instance = MagicMock()
            mock_instance.score_route.return_value = MagicMock(
                composite_score=0.3, tags=["quiet"]
            )
            MockScorer.return_value = mock_instance

            with patch("backend.noise_scorer.build_segments_from_steps", return_value=[]):
                score, details, warnings = await _get_noise_score(
                    [[-84.388, 33.749], [-84.386, 33.750]]
                )

            # Score is inverted (1 - penalty)
            # With empty segments, we get default behavior
            assert 0.0 <= score <= 1.0

    @pytest.mark.asyncio
    async def test_aqi_returns_default_with_warning(self):
        from backend.routers.comfort import _get_aqi_score

        score, details, warnings = await _get_aqi_score(33.749, -84.388)

        # Currently returns stub
        assert score == 0.7
        assert "default" in warnings[0].lower() or "not available" in warnings[0].lower()

    @pytest.mark.asyncio
    async def test_green_scorer_handles_empty_result(self):
        from backend.routers.comfort import _get_green_score

        with patch(
            "backend.trees.fetch_tree_canopy_corridor", new_callable=AsyncMock
        ) as mock_trees:
            mock_trees.return_value = []

            score, details, warnings = await _get_green_score(
                [[-84.388, 33.749], [-84.386, 33.750]]
            )

            # With no trees, score should be low but valid
            assert 0.0 <= score <= 1.0


class TestScoreRoute:
    """Test composite scoring."""

    @pytest.mark.asyncio
    async def test_score_route_returns_all_dimensions(self):
        from backend.routers.comfort import _score_route

        polyline = [[-84.388, 33.749], [-84.386, 33.750]]
        weights = {
            "shade": 0.3,
            "safety": 0.25,
            "noise": 0.15,
            "aqi": 0.15,
            "green": 0.15,
        }

        # Patch all scorers to return known values
        with patch(
            "backend.routers.comfort._get_shade_score", new_callable=AsyncMock
        ) as mock_shade, patch(
            "backend.routers.comfort._get_safety_score", new_callable=AsyncMock
        ) as mock_safety, patch(
            "backend.routers.comfort._get_noise_score", new_callable=AsyncMock
        ) as mock_noise, patch(
            "backend.routers.comfort._get_aqi_score", new_callable=AsyncMock
        ) as mock_aqi, patch(
            "backend.routers.comfort._get_green_score", new_callable=AsyncMock
        ) as mock_green:
            mock_shade.return_value = (0.8, {}, [])
            mock_safety.return_value = (0.9, {}, [])
            mock_noise.return_value = (0.7, {}, [])
            mock_aqi.return_value = (0.6, {}, [])
            mock_green.return_value = (0.5, {}, [])

            scores, warnings = await _score_route(polyline, None, weights)

            assert "shade" in scores
            assert "safety" in scores
            assert "noise" in scores
            assert "aqi" in scores
            assert "green" in scores
            assert "composite" in scores

            # Verify composite calculation
            expected = (0.8 * 0.3 + 0.9 * 0.25 + 0.7 * 0.15 + 0.6 * 0.15 + 0.5 * 0.15)
            assert abs(scores["composite"] - expected) < 0.01

    @pytest.mark.asyncio
    async def test_score_route_handles_scorer_exceptions(self):
        from backend.routers.comfort import _score_route

        polyline = [[-84.388, 33.749]]
        weights = {"shade": 0.5, "safety": 0.5, "noise": 0, "aqi": 0, "green": 0}

        with patch(
            "backend.routers.comfort._get_shade_score", new_callable=AsyncMock
        ) as mock_shade, patch(
            "backend.routers.comfort._get_safety_score", new_callable=AsyncMock
        ) as mock_safety:
            mock_shade.side_effect = Exception("Shade service down")
            mock_safety.return_value = (0.8, {}, [])

            scores, warnings = await _score_route(polyline, None, weights)

            # Should still return scores with warning
            assert scores["shade"] == 0.5  # Default fallback
            assert "shade scorer failed" in warnings[0].lower()


# ── Endpoint Tests ─────────────────────────────────────────────────


class TestRouteEndpoint:
    """Test the main /route endpoint."""

    def test_route_endpoint_validation_error(self, client):
        """Test invalid request returns 422."""
        response = client.post(
            "/api/v1/route",
            json={
                "origin_lat": "not a number",  # Invalid
                "origin_lng": -84.388,
                "dest_lat": 33.755,
                "dest_lng": -84.380,
            },
        )
        assert response.status_code == 422

    def test_route_endpoint_missing_required(self, client):
        """Test missing required fields."""
        response = client.post(
            "/api/v1/route",
            json={
                "origin_lat": 33.749,
                # Missing other required fields
            },
        )
        assert response.status_code == 422


class TestScoreEndpoints:
    """Test individual score endpoints."""

    def test_shade_score_endpoint_validation(self, client):
        """Test shade-score endpoint validation."""
        # Invalid: missing coordinates
        response = client.post("/api/v1/shade-score", json={})
        assert response.status_code == 422

    def test_aqi_endpoint_validation(self, client):
        """Test AQI endpoint validation."""
        # Invalid: missing lat/lng
        response = client.post("/api/v1/aqi", json={})
        assert response.status_code == 422


class TestBestTimeEndpoint:
    """Test best-time endpoint."""

    def test_best_time_invalid_date(self, client):
        """Test invalid date format."""
        response = client.post(
            "/api/v1/best-time",
            json={
                "origin_lat": 33.749,
                "origin_lng": -84.388,
                "dest_lat": 33.755,
                "dest_lng": -84.380,
                "date": "not-a-date",
            },
        )
        # Will fail during processing, not validation
        # The endpoint should return 400 for bad date
        assert response.status_code in [400, 502]  # 502 if routing fails


class TestHealthEndpoint:
    """Test health check endpoint."""

    def test_health_returns_scorer_status(self, client):
        """Test health endpoint returns scorer availability."""
        response = client.get("/api/v1/health")
        assert response.status_code == 200

        data = response.json()
        assert data["status"] == "healthy"
        assert "scorers" in data
        assert "shade" in data["scorers"]
        assert "safety" in data["scorers"]
        assert "noise" in data["scorers"]
        assert "green" in data["scorers"]
        assert "aqi" in data["scorers"]


class TestSegmentDetailEndpoint:
    """Test segment detail endpoint."""

    def test_segment_detail_requires_route_or_coords(self, client):
        """Without a route_id or coordinates the endpoint returns 404
        (we no longer return mock data)."""
        response = client.get("/api/v1/segment/0")
        assert response.status_code == 404

    def test_segment_detail_with_coords_in_active_city(self, client):
        """When called with coordinates inside an ACTIVE city whose graph
        is loaded, real per-edge intelligence is returned. Without a loaded
        graph (default in this test environment), 404 is acceptable."""
        response = client.get("/api/v1/segment/0?lat=33.749&lng=-84.388")
        assert response.status_code in (200, 404)
        if response.status_code == 200:
            data = response.json()
            assert "shade" in data
            assert "safety" in data
            assert "composite_score" in data
            assert "location" in data


# ── Integration Tests (require backend running) ────────────────────


@pytest.mark.integration
class TestIntegration:
    """Integration tests requiring full backend."""

    def test_full_route_flow(self, client, sample_route_request):
        """Test complete route request flow."""
        response = client.post("/api/v1/route", json=sample_route_request)

        # May fail if routing service unavailable
        if response.status_code == 502:
            pytest.skip("Routing service unavailable")

        assert response.status_code in [200, 404]

        if response.status_code == 200:
            data = response.json()
            assert "routes" in data
            assert "recommended_route_id" in data
            assert "comparison_summary" in data

            if data["routes"]:
                route = data["routes"][0]
                assert "route_id" in route
                assert "geometry" in route
                assert "analytics" in route
                assert route["geometry"]["type"] == "LineString"
