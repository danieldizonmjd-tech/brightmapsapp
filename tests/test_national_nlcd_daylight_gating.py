"""_national_nlcd_route_shade() (backend/routers/routing.py) must return
100% shade at night via night_shade_result(), same as Tier 1 — 
sample_canopy_along_route() is a pure raster lookup with no time concept, 
so without this check Tier 2 routes kept reporting full daytime canopy % at 3am.
Now both show honest 100% nighttime shade via the shared helper."""
from datetime import datetime, timezone
from unittest.mock import AsyncMock, patch

import pytest

from backend.routers.routing import _national_nlcd_route_shade

_LA_POLYLINE = [[-118.25, 34.05], [-118.26, 34.06], [-118.27, 34.07]]


@pytest.mark.asyncio
async def test_returns_100_percent_at_night_without_touching_raster():
    night_dt = datetime(2026, 1, 1, 8, 0, tzinfo=timezone.utc)  # ~midnight PST
    with patch(
        "backend.routers.routing.sample_canopy_along_route_isolated",
        new_callable=AsyncMock,
    ) as mock_sample:
        result = await _national_nlcd_route_shade(_LA_POLYLINE, night_dt)
    assert result["avg_shade_percent"] == 100.0
    assert result["shade_available"] is True
    mock_sample.assert_not_called()


@pytest.mark.asyncio
async def test_samples_raster_during_day():
    day_dt = datetime(2026, 1, 1, 20, 0, tzinfo=timezone.utc)  # ~noon PST
    with patch(
        "backend.routers.routing.sample_canopy_along_route_isolated",
        new_callable=AsyncMock,
        return_value={"avg_shade_percent": 55.0, "shade_segments": [], "shade_source": "nlcd_national"},
    ) as mock_sample:
        result = await _national_nlcd_route_shade(_LA_POLYLINE, day_dt)
    mock_sample.assert_called_once()
    assert result["avg_shade_percent"] == 55.0
