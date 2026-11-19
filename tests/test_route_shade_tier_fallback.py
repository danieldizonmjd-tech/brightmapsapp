"""Tests for the Tier 1 -> Tier 2 fallback decision in backend/shade/route_shade.py."""
from datetime import datetime, timezone
from unittest.mock import AsyncMock, patch

import pytest

from backend.shade.pipeline import Coordinate, RouteShadeSegment
from backend.shade.route_shade import _compute_tier2_nlcd_national, _tier1_produced_no_usable_shade


def _segment(shade_percent: float, shade_source: str) -> RouteShadeSegment:
    a = Coordinate(lat=34.05, lon=-118.25)
    b = Coordinate(lat=34.06, lon=-118.26)
    return RouteShadeSegment(
        index=0,
        start=a,
        end=b,
        shade_percent=shade_percent,
        shade_source=shade_source,
        confidence=0.8,
        building_shade_pct=7.0,
        canopy_shade_pct=10.0,
        shadow_polygon_geojson=None,
    )


def test_moderate_sub_threshold_sources_are_not_treated_as_no_shade():
    """Regression test: two moderate contributions (building=7%, canopy=10%)
    individually fall under fuse_shade()'s 15% labeling threshold and get
    tagged shade_source="none", but the fused total is a real, usable result.
    This must NOT trigger the Tier 2 national-raster fallback."""
    segments = [_segment(shade_percent=16.5, shade_source="none")]

    assert _tier1_produced_no_usable_shade(segments) is False


def test_genuinely_zero_shade_does_trigger_fallback():
    segments = [_segment(shade_percent=0.0, shade_source="none")]

    assert _tier1_produced_no_usable_shade(segments) is True


def test_empty_segment_list_triggers_fallback():
    assert _tier1_produced_no_usable_shade([]) is True


# LA coordinates, well past sunset in UTC terms year-round.
_LA_NIGHT_COORDS = [(-118.25, 34.05), (-118.26, 34.06)]


@pytest.mark.asyncio
async def test_tier2_nlcd_national_zeroes_out_at_night():
    """At night, Tier 2 returns 100% shade (no sun means no exposure risk)
    via the shared night_shade_result() helper. The raster is not called because
    nighttime is determined before the raster lookup. Previously this returned 0.0,
    which was honest but inconsistent with Tier 1's now-correct 100% behavior."""
    night_dt = datetime(2026, 1, 1, 8, 0, tzinfo=timezone.utc)  # ~midnight PST
    with patch(
        "backend.shade.route_shade.sample_canopy_along_route_isolated",
        new_callable=AsyncMock,
    ) as mock_sample:
        result = await _compute_tier2_nlcd_national(
            _LA_NIGHT_COORDS, night_dt, {"avg_shade_percent": 0.0, "shade_segments": []},
        )
    assert result["avg_shade_percent"] == 100.0
    mock_sample.assert_not_called()


@pytest.mark.asyncio
async def test_tier2_nlcd_national_samples_raster_during_day():
    day_dt = datetime(2026, 1, 1, 20, 0, tzinfo=timezone.utc)  # ~noon PST
    with patch(
        "backend.shade.route_shade.sample_canopy_along_route_isolated",
        new_callable=AsyncMock,
        return_value={"avg_shade_percent": 42.0, "shade_segments": [], "shade_source": "nlcd_national"},
    ) as mock_sample:
        result = await _compute_tier2_nlcd_national(
            _LA_NIGHT_COORDS, day_dt, {"avg_shade_percent": 0.0, "shade_segments": []},
        )
    mock_sample.assert_called_once()
    assert result["avg_shade_percent"] == 42.0
