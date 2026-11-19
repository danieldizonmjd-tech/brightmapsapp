"""Block-level microclimate scoring for BrightMaps routes.

The production vision uses Landsat thermal rasters, city heat-island datasets,
tree canopy, shade geometry, and surface data. This module is the deterministic
scoring layer that lets the app and API consume those signals today while each
city-specific feed is progressively swapped in behind the same contract.
"""
from __future__ import annotations

import math
from datetime import datetime, timezone
from typing import Iterable

from backend.city_coverage import coverage_profile_for_point


def _clamp(value: float, low: float = 0.0, high: float = 1.0) -> float:
    return max(low, min(high, value))


def _centroid(polyline: list[list[float]]) -> tuple[float, float]:
    if not polyline:
        return 33.749, -84.388
    return (
        sum(point[1] for point in polyline) / len(polyline),
        sum(point[0] for point in polyline) / len(polyline),
    )


def _hour_factor(dt: datetime) -> float:
    """Return 0 at cool hours and 1 near peak urban heat."""
    hour = dt.hour + dt.minute / 60
    return _clamp(math.sin((hour - 7.0) * math.pi / 12.0))


def _shade_values(shade_segments: Iterable[dict] | None, fallback_percent: float) -> list[float]:
    values: list[float] = []
    for raw in shade_segments or []:
        value = raw.get("shade_level", raw.get("shade", raw.get("shade_percent", 0)))
        try:
            numeric = float(value)
        except (TypeError, ValueError):
            numeric = 0.0
        values.append(_clamp(numeric / 100.0 if numeric > 1 else numeric))
    if values:
        return values
    return [_clamp(fallback_percent / 100.0)]


def _progress_wave(index: int, count: int) -> float:
    if count <= 1:
        return 0.0
    progress = index / (count - 1)
    return math.sin(progress * math.pi * 3.0) * 0.08 + math.sin(progress * math.pi * 9.0) * 0.04


def score_route_microclimate(
    polyline: list[list[float]],
    *,
    shade_percent: float = 0.0,
    shade_segments: list[dict] | None = None,
    green_score: float = 0.5,
    surface_score: float = 0.7,
    aqi_score: float | None = None,
    when: datetime | None = None,
) -> dict:
    """Score a route's block-level heat and cool-corridor experience.

    Returns a stable contract:
    - score: 0-100, higher means cooler and more comfortable
    - heat_delta_f: route-level estimated degrees above/below local baseline
    - cool_corridor_percent: percent of samples buffered by shade/greenery
    - segments: segment-level heat/cool data for map rendering and cards
    """
    dt = when or datetime.now(timezone.utc)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)

    center_lat, center_lng = _centroid(polyline)
    coverage = coverage_profile_for_point(center_lat, center_lng)
    city = coverage.get("nearest_city") or {}
    heat_urgency = float(city.get("heat_urgency", 0.55))
    quality = float(coverage.get("confidence", 0.62))

    shade = _shade_values(shade_segments, shade_percent)
    avg_shade = sum(shade) / len(shade)
    green = _clamp(green_score if green_score <= 1 else green_score / 100.0)
    surface = _clamp(surface_score if surface_score <= 1 else surface_score / 100.0)
    air = None if aqi_score is None else _clamp(aqi_score if aqi_score <= 1 else 1.0 - (aqi_score / 100.0))
    daytime_heat = _hour_factor(dt)

    # Positive heat_delta_f means hotter than the local weather baseline.
    heat_delta = (
        heat_urgency * 7.5
        + daytime_heat * 5.0
        + (1.0 - surface) * 3.2
        - avg_shade * 4.4
        - green * 3.1
        - ((air or 0.0) * 0.8)
    )
    heat_delta = max(-3.0, min(14.0, heat_delta))

    cool_corridor = _clamp(avg_shade * 0.62 + green * 0.28 + surface * 0.10)
    surface_heat_score = _clamp(surface * 0.55 + green * 0.25 + avg_shade * 0.20)
    wind_exposure_score = _clamp(0.72 - heat_urgency * 0.16 + green * 0.12)

    heat_penalty = _clamp((heat_delta + 3.0) / 17.0)
    score = (
        (1.0 - heat_penalty) * 0.42
        + cool_corridor * 0.30
        + surface_heat_score * 0.16
        + wind_exposure_score * 0.12
    ) * 100.0

    segment_count = max(len(shade), min(max(len(polyline), 1), 32))
    segments = []
    for index in range(segment_count):
        shade_value = shade[min(len(shade) - 1, int(index * len(shade) / segment_count))]
        local_cool = _clamp(shade_value * 0.64 + green * 0.26 + surface * 0.10 + _progress_wave(index, segment_count))
        local_heat = max(-3.0, min(14.0, heat_delta + (0.5 - shade_value) * 3.8 - green * 0.8))
        segments.append({
            "segment_index": index,
            "shade": round(shade_value, 3),
            "cool_corridor": round(local_cool, 3),
            "heat_delta_f": round(local_heat, 1),
            "surface_heat_score": round(surface_heat_score, 3),
            "confidence": round(quality, 2),
        })

    label = "cool corridor" if cool_corridor >= 0.68 else "balanced blocks" if cool_corridor >= 0.44 else "hot exposed blocks"
    if dt.hour >= 20 or dt.hour < 6:
        label = "night comfort"

    return {
        "score": round(score, 1),
        "label": label,
        "heat_delta_f": round(heat_delta, 1),
        "cool_corridor_percent": round(cool_corridor * 100, 1),
        "surface_heat_score": round(surface_heat_score * 100, 1),
        "wind_exposure_score": round(wind_exposure_score * 100, 1),
        "city_context": city,
        "coverage": coverage,
        "segments": segments,
    }
