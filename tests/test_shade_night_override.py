"""Regression coverage for night = 100% shade, applied everywhere (CPCS,
route-line coloring, badges) via a single shared helper instead of three
previously-inconsistent per-tier implementations.
"""
from __future__ import annotations

import asyncio
from datetime import datetime, timezone

from backend.config.cities import CityConfig
from backend.shade.route_shade import (
    NIGHT_SHADE_PERCENT,
    _compute_tier1_fusion,
    _compute_tier2_nlcd_national,
    night_shade_result,
)


def test_night_shade_result_avg_is_100():
    coords = [(-84.388, 33.749), (-84.386, 33.751), (-84.384, 33.753)]
    result = night_shade_result(coords, tier="tier1_night")
    assert result["avg_shade_percent"] == NIGHT_SHADE_PERCENT == 100.0


def test_night_shade_result_builds_real_segments_not_empty():
    coords = [(-84.388, 33.749), (-84.386, 33.751), (-84.384, 33.753)]
    result = night_shade_result(coords, tier="tier1_night")
    assert len(result["shade_segments"]) == 2
    for seg in result["shade_segments"]:
        assert seg["shade_percent"] == 100.0
        assert seg["shade_source"] == "night"
        assert seg["length_m"] > 0


def test_night_shade_result_breakdown_is_not_contradictory():
    """Previously-fixed class of bug (see the live-nav Shade Ahead widget
    fix): a headline % must never be paired with a breakdown that implies
    the opposite. 100% shade with 100% exposed would be exactly that."""
    coords = [(-84.388, 33.749), (-84.386, 33.751)]
    result = night_shade_result(coords, tier="nlcd_national")
    assert result["exposed_pct"] == 0.0
    assert result["combined_shade_pct"] == 100.0
    assert result["shade_available"] is True
    assert result["canopy_available"] is True


def test_night_shade_result_tier_is_preserved():
    coords = [(-84.388, 33.749), (-84.386, 33.751)]
    result = night_shade_result(coords, tier="tier1_night")
    assert result["shade_tier"] == "tier1_night"


def test_tier1_fusion_returns_100_percent_at_night():
    coords = [(-84.388, 33.749), (-84.386, 33.751), (-84.384, 33.753)]
    night_dt = datetime(2026, 1, 1, 6, 0, tzinfo=timezone.utc)  # ~1am Atlanta local
    city = CityConfig(slug="atlanta", name="Atlanta", bbox=(-84.6, 33.6, -84.2, 33.9), timezone="America/New_York", has_buildings=True)

    result = asyncio.run(_compute_tier1_fusion(coords, night_dt, city, {"avg_shade_percent": 20.0, "shade_segments": []}))

    assert result["avg_shade_percent"] == 100.0
    assert result["shade_tier"] != "canopy_fallback"  # not the old static-canopy behavior


def test_tier2_nlcd_national_returns_100_percent_at_night():
    coords = [(-98.0, 39.0), (-97.998, 39.002)]  # rural CONUS point, outside the 25 cities
    night_dt = datetime(2026, 1, 1, 8, 0, tzinfo=timezone.utc)  # night across CONUS

    result = asyncio.run(_compute_tier2_nlcd_national(coords, night_dt, {"avg_shade_percent": 0.0, "shade_segments": []}))

    assert result["avg_shade_percent"] == 100.0
    assert result["shade_available"] is True
