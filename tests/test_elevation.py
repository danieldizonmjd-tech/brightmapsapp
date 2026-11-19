from __future__ import annotations

from unittest.mock import AsyncMock, patch

import pytest

from backend import elevation


@pytest.mark.asyncio
async def test_get_elevations_retries_primary_provider() -> None:
    elevation._elevation_cache.clear()

    open_meteo = AsyncMock(side_effect=[RuntimeError("temporary miss"), [10.0, 12.0]])
    open_elevation = AsyncMock(return_value=[1.0, 1.0])

    with patch.object(elevation, "_fetch_open_meteo_elevations", open_meteo), patch.object(
        elevation, "_fetch_open_elevation", open_elevation
    ):
        values = await elevation.get_elevations([(33.749, -84.388), (33.75, -84.39)])

    assert values == [10.0, 12.0]
    assert open_meteo.await_count == 2
    open_elevation.assert_not_awaited()


@pytest.mark.asyncio
async def test_route_profile_returns_samples_when_providers_fail() -> None:
    elevation._elevation_cache.clear()
    polyline = [
        [-84.388, 33.749],
        [-84.386, 33.75],
        [-84.384, 33.752],
    ]

    with patch.object(elevation, "_fetch_open_meteo_elevations", AsyncMock(side_effect=RuntimeError("down"))), patch.object(
        elevation, "_fetch_open_elevation", AsyncMock(side_effect=RuntimeError("down"))
    ), patch("backend.google_environment.fetch_google_elevation_profile", AsyncMock(return_value=None)):
        profile = await elevation.get_route_elevation_profile(polyline, sample_count=8)

    assert profile["source"] == "open_elevation_fallback"
    assert len(profile["elevations"]) == len(polyline)
    assert profile["gain"] == 0
    assert profile["loss"] == 0
