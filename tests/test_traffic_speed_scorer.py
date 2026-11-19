"""Unit tests for backend.traffic_speed_scorer."""
from __future__ import annotations

import pytest
from unittest.mock import AsyncMock, patch

from backend.traffic_speed_scorer import (
    TrafficSpeedScorer,
    score_maxspeed_kmh,
    parse_maxspeed,
    NEUTRAL_SCORE,
    HIGHWAY_RANK,
)


class TestParseMaxspeed:
    def test_plain_number_is_kmh(self):
        assert parse_maxspeed("50") == 50.0
        assert parse_maxspeed("30") == 30.0

    def test_mph_converts_to_kmh(self):
        assert parse_maxspeed("30 mph") == pytest.approx(48.28, abs=0.5)
        assert parse_maxspeed("25mph") == pytest.approx(40.23, abs=0.5)

    def test_walk_or_none_is_none(self):
        assert parse_maxspeed("walk") is None
        assert parse_maxspeed("none") is None
        assert parse_maxspeed("") is None
        assert parse_maxspeed(None) is None

    def test_unknown_string_is_none(self):
        assert parse_maxspeed("variable") is None
        assert parse_maxspeed("signals") is None


class TestScoreMaxspeed:
    def test_pedestrian_zone_is_perfect(self):
        assert score_maxspeed_kmh(None) == 1.0
        assert score_maxspeed_kmh(10) == 1.0
        assert score_maxspeed_kmh(20) == 1.0

    def test_residential_30_kmh_is_high(self):
        assert score_maxspeed_kmh(30) >= 0.85

    def test_arterial_50_kmh_is_mid(self):
        s = score_maxspeed_kmh(50)
        assert 0.5 <= s <= 0.75

    def test_70_kmh_is_low(self):
        s = score_maxspeed_kmh(70)
        assert s <= 0.3

    def test_highway_80_kmh_is_low(self):
        assert score_maxspeed_kmh(80) <= 0.3

    def test_freeway_100_kmh_is_low(self):
        assert score_maxspeed_kmh(100) <= 0.1

    def test_freeway_120_kmh_is_floor(self):
        assert score_maxspeed_kmh(120) <= 0.06


class TestTrafficSpeedScorer:
    @pytest.mark.asyncio
    async def test_quiet_residential_route_scores_high(self):
        scorer = TrafficSpeedScorer()
        polyline = [[-84.388, 33.749], [-84.3885, 33.7495]]
        fake = {
            "elements": [
                {
                    "type": "way",
                    "tags": {"highway": "residential", "maxspeed": "30"},
                    "geometry": [
                        {"lat": 33.749, "lon": -84.388},
                        {"lat": 33.7495, "lon": -84.3885},
                    ],
                }
            ]
        }
        with patch.object(scorer, "_fetch_speeds_overpass", new=AsyncMock(return_value=fake)):
            result = await scorer.score_route(polyline)
        assert result.score >= 0.85
        assert result.dominant_class == "residential"

    @pytest.mark.asyncio
    async def test_arterial_route_scores_lower(self):
        scorer = TrafficSpeedScorer()
        polyline = [[-84.388, 33.749], [-84.3885, 33.7495]]
        fake = {
            "elements": [
                {
                    "type": "way",
                    "tags": {"highway": "primary", "maxspeed": "80"},
                    "geometry": [
                        {"lat": 33.749, "lon": -84.388},
                        {"lat": 33.7495, "lon": -84.3885},
                    ],
                }
            ]
        }
        with patch.object(scorer, "_fetch_speeds_overpass", new=AsyncMock(return_value=fake)):
            result = await scorer.score_route(polyline)
        assert result.score < 0.4

    @pytest.mark.asyncio
    async def test_no_speed_falls_back_to_highway_class(self):
        # No maxspeed tag — uses HIGHWAY_RANK for residential (~0.9).
        scorer = TrafficSpeedScorer()
        polyline = [[-84.388, 33.749], [-84.3885, 33.7495]]
        fake = {
            "elements": [
                {
                    "type": "way",
                    "tags": {"highway": "residential"},
                    "geometry": [
                        {"lat": 33.749, "lon": -84.388},
                        {"lat": 33.7495, "lon": -84.3885},
                    ],
                }
            ]
        }
        with patch.object(scorer, "_fetch_speeds_overpass", new=AsyncMock(return_value=fake)):
            result = await scorer.score_route(polyline)
        # Should fall back to HIGHWAY_RANK['residential'] = 0.9
        assert result.score >= 0.85

    @pytest.mark.asyncio
    async def test_no_data_is_neutral(self):
        scorer = TrafficSpeedScorer()
        polyline = [[-84.388, 33.749], [-84.3885, 33.7495]]
        with patch.object(scorer, "_fetch_speeds_overpass", new=AsyncMock(return_value={"elements": []})):
            result = await scorer.score_route(polyline)
        assert result.score == pytest.approx(NEUTRAL_SCORE, abs=0.01)

    @pytest.mark.asyncio
    async def test_empty_polyline_is_neutral(self):
        scorer = TrafficSpeedScorer()
        result = await scorer.score_route([])
        assert result.score == pytest.approx(NEUTRAL_SCORE, abs=0.01)


class TestHighwayRank:
    def test_motorway_lowest(self):
        assert HIGHWAY_RANK["motorway"] <= 0.1

    def test_pedestrian_highest(self):
        assert HIGHWAY_RANK["pedestrian"] == 1.0
        assert HIGHWAY_RANK["footway"] == 1.0
