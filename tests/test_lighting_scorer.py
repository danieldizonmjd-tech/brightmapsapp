"""Unit tests for backend.lighting_scorer."""
from __future__ import annotations

from datetime import datetime, timezone

import pytest
from unittest.mock import AsyncMock, patch

from backend.lighting_scorer import (
    LightingScorer,
    score_lit_tag,
    is_dark_hour,
    DAYTIME_NEUTRAL,
    NIGHT_NEUTRAL,
    LIT_SCORES,
)


class TestLitTag:
    def test_yes_is_full(self):
        assert score_lit_tag("yes") == 1.0
        assert score_lit_tag("24/7") == 1.0
        assert score_lit_tag("automatic") == 0.9

    def test_no_is_zero(self):
        assert score_lit_tag("no") == 0.0

    def test_limited_is_partial(self):
        assert 0.3 <= score_lit_tag("limited") <= 0.6
        assert 0.3 <= score_lit_tag("disused") <= 0.6

    def test_unknown_is_neutral(self):
        assert score_lit_tag("") == NIGHT_NEUTRAL
        assert score_lit_tag(None) == NIGHT_NEUTRAL


class TestDarkHour:
    def test_evening_is_dark_atlanta(self):
        # 10pm UTC at Atlanta in early May — sun well below horizon.
        d = datetime(2026, 5, 5, 2, 0, tzinfo=timezone.utc)  # 10pm local previous day
        assert is_dark_hour(d, lat=33.749, lng=-84.388) is True

    def test_noon_is_not_dark_atlanta(self):
        # Noon UTC May 6 at Atlanta — sun at ~14° elevation (and rising); not dark.
        # We use 16:00 UTC = noon EDT to be safely above the 6° civil twilight threshold.
        d = datetime(2026, 5, 6, 16, 0, tzinfo=timezone.utc)
        assert is_dark_hour(d, lat=33.749, lng=-84.388) is False


class TestLightingScorer:
    @pytest.mark.asyncio
    async def test_daytime_returns_neutral_without_overpass(self):
        scorer = LightingScorer()
        polyline = [[-84.388, 33.749], [-84.3885, 33.7495]]
        # Noon EDT in Atlanta — definitely daylight.
        noon = datetime(2026, 5, 6, 16, 0, tzinfo=timezone.utc)
        with patch.object(scorer, "_fetch_lighting_overpass", new=AsyncMock(return_value={"elements": []})) as mock_fetch:
            result = await scorer.score_route(polyline, when=noon)
        assert result.score == DAYTIME_NEUTRAL
        assert mock_fetch.await_count == 0
        assert result.is_dark is False

    @pytest.mark.asyncio
    async def test_night_lit_route_scores_high(self):
        scorer = LightingScorer()
        polyline = [[-84.388, 33.749], [-84.3885, 33.7495]]
        # 10pm EDT = 02:00 UTC next day — night in Atlanta.
        night = datetime(2026, 5, 7, 2, 0, tzinfo=timezone.utc)
        fake = {
            "elements": [
                {
                    "type": "way",
                    "id": 1,
                    "tags": {"highway": "footway", "lit": "yes"},
                    "geometry": [
                        {"lat": 33.749, "lon": -84.388},
                        {"lat": 33.7495, "lon": -84.3885},
                    ],
                }
            ]
        }
        with patch.object(scorer, "_fetch_lighting_overpass", new=AsyncMock(return_value=fake)):
            result = await scorer.score_route(polyline, when=night)
        assert result.score >= 0.9
        assert result.is_dark is True

    @pytest.mark.asyncio
    async def test_night_unlit_route_scores_low(self):
        scorer = LightingScorer()
        polyline = [[-84.388, 33.749], [-84.3885, 33.7495]]
        night = datetime(2026, 5, 7, 2, 0, tzinfo=timezone.utc)
        fake = {
            "elements": [
                {
                    "type": "way",
                    "id": 1,
                    "tags": {"highway": "footway", "lit": "no"},
                    "geometry": [
                        {"lat": 33.749, "lon": -84.388},
                        {"lat": 33.7495, "lon": -84.3885},
                    ],
                }
            ]
        }
        with patch.object(scorer, "_fetch_lighting_overpass", new=AsyncMock(return_value=fake)):
            result = await scorer.score_route(polyline, when=night)
        assert result.score <= 0.2
        assert result.is_dark is True

    @pytest.mark.asyncio
    async def test_night_no_data_is_neutral(self):
        scorer = LightingScorer()
        polyline = [[-84.388, 33.749], [-84.3885, 33.7495]]
        night = datetime(2026, 5, 7, 2, 0, tzinfo=timezone.utc)
        with patch.object(scorer, "_fetch_lighting_overpass", new=AsyncMock(return_value={"elements": []})):
            result = await scorer.score_route(polyline, when=night)
        assert result.score == pytest.approx(NIGHT_NEUTRAL, abs=0.01)
        assert result.is_dark is True

    @pytest.mark.asyncio
    async def test_empty_polyline_returns_night_neutral(self):
        scorer = LightingScorer()
        result = await scorer.score_route([])
        assert result.score == pytest.approx(NIGHT_NEUTRAL, abs=0.01)


class TestLitScoresTable:
    def test_yes_present(self):
        assert "yes" in LIT_SCORES
        assert LIT_SCORES["yes"] == 1.0

    def test_no_present(self):
        assert "no" in LIT_SCORES
        assert LIT_SCORES["no"] == 0.0
