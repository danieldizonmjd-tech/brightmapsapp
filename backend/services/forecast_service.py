from __future__ import annotations

from datetime import datetime, timedelta, timezone

from backend.models.forecast import DepartureForecastResponse
from backend.redis_store import async_get_json, async_set_json
from backend.services.comfort_profile_service import _score_to_label


async def saved_route_forecast(route_id: str, departure_time: datetime | None = None) -> DepartureForecastResponse:
    departure = departure_time or datetime.now(timezone.utc) + timedelta(minutes=20)
    cache_key = f"{route_id}:{departure.replace(second=0, microsecond=0).isoformat()}"
    cached = await async_get_json("departure_forecast", cache_key)
    if cached:
        return DepartureForecastResponse(**cached)

    hour = departure.hour
    score = 78
    if 11 <= hour <= 16:
        score -= 12
    if 6 <= hour <= 9 or 18 <= hour <= 20:
        score += 6
    score = max(35, min(94, score))
    score_int, label = _score_to_label(score)
    best_window = "Best to leave before late morning" if 11 <= hour <= 16 else None
    response = DepartureForecastResponse(
        route_id=route_id,
        departure_time_label=_departure_label(departure),
        forecast_comfort_score=score_int,
        forecast_comfort_label=label,
        conditions_summary="Warm with useful shade along the way" if score >= 70 else "Warmer sun exposure on parts of the route",
        best_window_label=best_window,
        worst_condition_label="Afternoon sun is the main comfort risk" if 11 <= hour <= 16 else None,
        widget_headline="Good shade today" if score >= 70 else "Plan for warmer sun",
        widget_subline=best_window or "Conditions look comfortable for your route",
        notification_body=(best_window or "Your commute looks comfortable right now."),
    )
    await async_set_json("departure_forecast", cache_key, response.model_dump(mode="json"), 1800)
    return response


def _departure_label(departure: datetime) -> str:
    local = departure.astimezone()
    tomorrow = (datetime.now(local.tzinfo).date() + timedelta(days=1))
    prefix = "Tomorrow at " if local.date() == tomorrow else ""
    return prefix + local.strftime("%-I:%M %p")
