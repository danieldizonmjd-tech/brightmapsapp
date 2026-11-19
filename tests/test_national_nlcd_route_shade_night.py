"""_national_nlcd_route_shade (routing.py) is a second, parallel
implementation of the Tier 2 NLCD-national nighttime check that already
existed alongside route_shade.py's — it must show the same 100% night
result via the same shared helper, not its own independent 0% value.
"""
from __future__ import annotations

import asyncio
from datetime import datetime, timezone

from backend.routers.routing import _national_nlcd_route_shade


def test_national_nlcd_route_shade_returns_100_at_night():
    polyline = [[-98.0, 39.0], [-97.998, 39.002], [-97.996, 39.004]]
    night_dt = datetime(2026, 1, 1, 8, 0, tzinfo=timezone.utc)

    result = asyncio.run(_national_nlcd_route_shade(polyline, night_dt))

    assert result["avg_shade_percent"] == 100.0
    assert result["shade_available"] is True
