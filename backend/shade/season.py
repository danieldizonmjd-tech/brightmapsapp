"""Seasonal canopy correction factors for deciduous tree cover."""

from __future__ import annotations

import math


def seasonal_canopy_factor(
    lat: float,
    day_of_year: int,
    is_deciduous: bool | None = None,
) -> float:
    """Return canopy correction factor between 0 and 1."""
    if is_deciduous is False:
        return 1.0

    peak_day = 172
    phase = 2.0 * math.pi * (day_of_year - peak_day) / 365.0
    raw_factor = (math.cos(phase) + 1.0) / 2.0

    lat_abs = abs(lat)
    if lat_abs < 25:
        amplitude = 0.1
        min_factor = 0.9
    elif lat_abs < 30:
        amplitude = 0.18
        min_factor = 0.82
    elif lat_abs < 35:
        amplitude = 0.50
        min_factor = 0.50
    elif lat_abs < 40:
        amplitude = 0.70
        min_factor = 0.30
    else:
        amplitude = 0.85
        min_factor = 0.10

    factor = min_factor + (amplitude * raw_factor)
    if is_deciduous is None:
        factor = 1.0 - (1.0 - factor) * 0.6

    return max(0.0, min(1.0, factor))
