"""Unit tests for backend.surface_scorer."""
from __future__ import annotations

import pytest
from unittest.mock import AsyncMock, patch

from backend.surface_scorer import (
    score_surface_tag,
    SurfaceScorer,
    SURFACE_SCORES,
    NEUTRAL_SCORE,
)


class TestSurfaceTagScoring:
    """Test the deterministic tag → score mapping."""

    def test_paved_is_perfect(self):
        assert score_surface_tag("paved") == 1.0
        assert score_surface_tag("asphalt") == 1.0
        assert score_surface_tag("concrete") == 1.0

    def test_cobblestone_is_low(self):
        assert score_surface_tag("cobblestone") <= 0.4
        assert score_surface_tag("sett") <= 0.4

    def test_gravel_is_mid(self):
        assert 0.4 <= score_surface_tag("gravel") <= 0.7

    def test_dirt_is_low_mid(self):
        assert 0.3 <= score_surface_tag("dirt") <= 0.6
        assert 0.3 <= score_surface_tag("ground") <= 0.6

    def test_grass_is_low(self):
        assert score_surface_tag("grass") <= 0.5

    def test_unknown_tag_is_neutral(self):
        # Unknown surface — neutral, never punitive (lack of data ≠ bad).
        assert score_surface_tag("") == NEUTRAL_SCORE
        assert score_surface_tag(None) == NEUTRAL_SCORE
        assert score_surface_tag("some_weird_tag") == NEUTRAL_SCORE


class TestSurfaceScorer:
    """Test the route-level scorer. Polylines use [lng, lat] (GeoJSON)."""

    @pytest.mark.asyncio
    async def test_score_route_all_paved_returns_one(self):
        scorer = SurfaceScorer()
        polyline = [
            [-84.3880, 33.7490],
            [-84.3881, 33.7491],
            [-84.3882, 33.7492],
        ]
        fake_segments = {
            "elements": [
                {
                    "type": "way",
                    "id": 1,
                    "tags": {"highway": "footway", "surface": "asphalt"},
                    "geometry": [
                        {"lat": 33.7490, "lon": -84.3880},
                        {"lat": 33.7492, "lon": -84.3882},
                    ],
                }
            ]
        }
        with patch.object(scorer, "_fetch_surface_overpass", new=AsyncMock(return_value=fake_segments)):
            result = await scorer.score_route(polyline)
        assert result.score == pytest.approx(1.0, abs=0.05)
        assert result.dominant_surface == "asphalt"

    @pytest.mark.asyncio
    async def test_score_route_cobblestone_pulls_score_down(self):
        scorer = SurfaceScorer()
        polyline = [
            [-84.3880, 33.7490],
            [-84.3885, 33.7495],
        ]
        fake_segments = {
            "elements": [
                {
                    "type": "way",
                    "id": 2,
                    "tags": {"highway": "footway", "surface": "cobblestone"},
                    "geometry": [
                        {"lat": 33.7490, "lon": -84.3880},
                        {"lat": 33.7495, "lon": -84.3885},
                    ],
                }
            ]
        }
        with patch.object(scorer, "_fetch_surface_overpass", new=AsyncMock(return_value=fake_segments)):
            result = await scorer.score_route(polyline)
        assert result.score < 0.5
        assert result.dominant_surface == "cobblestone"

    @pytest.mark.asyncio
    async def test_score_route_no_overpass_data_returns_neutral(self):
        scorer = SurfaceScorer()
        polyline = [
            [-84.3880, 33.7490],
            [-84.3885, 33.7495],
        ]
        with patch.object(scorer, "_fetch_surface_overpass", new=AsyncMock(return_value={"elements": []})):
            result = await scorer.score_route(polyline)
        assert result.score == pytest.approx(NEUTRAL_SCORE, abs=0.01)
        assert result.dominant_surface in ("", "unknown", None)

    @pytest.mark.asyncio
    async def test_score_route_empty_polyline_returns_neutral(self):
        scorer = SurfaceScorer()
        result = await scorer.score_route([])
        assert result.score == pytest.approx(NEUTRAL_SCORE, abs=0.01)


class TestSurfaceScoresTable:
    """Sanity-check the lookup table is comprehensive enough."""

    def test_paved_family_present(self):
        for k in ("paved", "asphalt", "concrete"):
            assert k in SURFACE_SCORES

    def test_unpaved_family_present(self):
        for k in ("cobblestone", "sett", "gravel", "dirt", "ground", "grass"):
            assert k in SURFACE_SCORES
