"""Time-of-day route optimization.

Phase 4 asks BrightMaps to recommend not just which route to take, but when to
walk it. These helpers combine sun position, heat, safety, elevation, and
microclimate into departure windows that can be returned with every route.
"""
from __future__ import annotations

from datetime import datetime, timedelta, timezone

from backend.solar import get_sun_position


def _clamp(value: float, low: float = 0.0, high: float = 1.0) -> float:
    return max(low, min(high, value))


def _route_center(polyline: list[list[float]]) -> tuple[float, float]:
    if not polyline:
        return 33.749, -84.388
    return (
        sum(point[1] for point in polyline) / len(polyline),
        sum(point[0] for point in polyline) / len(polyline),
    )


def _iso(dt: datetime) -> str:
    return dt.astimezone(timezone.utc).replace(second=0, microsecond=0).isoformat().replace("+00:00", "Z")


def compute_departure_windows(
    polyline: list[list[float]],
    *,
    base_time: datetime | None = None,
    duration_min: float = 20,
    shade_percent: float = 0,
    safety_percent: float = 75,
    elevation_gain_m: float = 0,
    microclimate: dict | None = None,
    lighting_score: float = 0.85,
) -> list[dict]:
    """Return the top departure windows for the current route.

    Daylight windows favor shade and heat relief. After sunset, the model
    pivots to lighting, safety, facilities, and lower effort.
    """
    start = base_time or datetime.now(timezone.utc)
    if start.tzinfo is None:
        start = start.replace(tzinfo=timezone.utc)

    lat, lng = _route_center(polyline)
    micro = microclimate or {}
    heat_delta = float(micro.get("heat_delta_f", 0.0))
    cool_corridor = float(micro.get("cool_corridor_percent", 45.0)) / 100.0
    shade = _clamp(shade_percent / 100.0)
    safety = _clamp(safety_percent / 100.0)
    lighting = _clamp(lighting_score)
    effort = _clamp(1.0 - min(1.0, elevation_gain_m / 120.0))

    # Evaluate every hour for the next 18 hours. This keeps the response useful
    # for "leave later today" without doing an expensive date-range forecast.
    candidates: list[dict] = []
    anchor = start.replace(minute=0, second=0, microsecond=0)
    if anchor < start:
        anchor += timedelta(hours=1)

    for offset in range(0, 18):
        depart = anchor + timedelta(hours=offset)
        sun = get_sun_position(lat, lng, depart)
        is_dark = sun.get("elevation", 0) <= 0

        if is_dark:
            score = (
                safety * 0.40
                + lighting * 0.28
                + effort * 0.18
                + cool_corridor * 0.06
                + 0.08
            )
            reason = "Safer night window: lighting, low effort, and reliable facilities matter most."
        else:
            sun_elevation = max(0.0, float(sun.get("elevation", 0.0)))
            midday_penalty = _clamp((sun_elevation - 28.0) / 42.0)
            heat_penalty = _clamp((heat_delta + 2.0) / 13.0)
            score = (
                shade * 0.30
                + cool_corridor * 0.24
                + safety * 0.18
                + effort * 0.14
                + (1.0 - heat_penalty) * 0.10
                + (1.0 - midday_penalty) * 0.04
            )
            reason = "Best daylight comfort: shade, cooler blocks, and manageable climb line up."

        # Very late night walking is less desirable even with good lighting.
        local_hour = depart.hour
        if 0 <= local_hour < 5:
            score -= 0.10

        candidates.append({
            "depart_at": _iso(depart),
            "hour": depart.hour,
            "score": round(max(0.0, min(1.0, score)), 3),
            "label": depart.strftime("%-I %p") if hasattr(depart, "strftime") else f"{depart.hour}:00",
            "reason": reason,
            "is_dark": is_dark,
            "shade_percent": round(shade * 100, 1),
            "safety_percent": round(safety * 100, 1),
            "lighting_percent": round(lighting * 100, 1),
            "heat_delta_f": round(heat_delta, 1),
            "duration_min": round(duration_min, 1),
        })

    candidates.sort(key=lambda item: item["score"], reverse=True)
    top = candidates[:3]
    for index, item in enumerate(top):
        item["rank"] = index + 1
        if index == 0:
            item["label"] = f"Best around {item['label']}"
    return top

