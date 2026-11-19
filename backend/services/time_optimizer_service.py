from __future__ import annotations

from datetime import datetime, time, timedelta

from backend.models.time_optimizer import TimeOptimizerRequest, TimeOptimizerResponse, TimeSlot
from backend.redis_store import async_get_json, async_set_json
from backend.services.comfort_profile_service import _score_to_label


async def compute_time_optimizer(body: TimeOptimizerRequest) -> TimeOptimizerResponse:
    key = (
        f"{body.origin.lat:.4f}_{body.origin.lng:.4f}:"
        f"{body.destination.lat:.4f}_{body.destination.lng:.4f}:"
        f"{body.target_date.isoformat()}:{body.travel_mode}"
    )
    cached = await async_get_json("time_optimizer", key)
    if cached:
        return TimeOptimizerResponse(**cached)

    slots: list[TimeSlot] = []
    current = datetime.combine(body.target_date, body.window_start)
    end = datetime.combine(body.target_date, body.window_end)
    while current <= end:
        score = _slot_score(current.time())
        rounded, label = _score_to_label(score)
        slots.append(
            TimeSlot(
                departure_time_label=current.strftime("%-I:%M %p"),
                forecast_comfort_score=rounded,
                forecast_comfort_label=label,
                conditions_label=_conditions_label(current.time(), score),
                is_recommended=False,
            )
        )
        current += timedelta(minutes=body.interval_minutes)

    if slots:
        best_index = max(range(len(slots)), key=lambda idx: slots[idx].forecast_comfort_score)
        slots[best_index].is_recommended = True
        best_label = slots[best_index].departure_time_label
    else:
        best_label = "a cooler part of the day"

    response = TimeOptimizerResponse(
        slots=slots,
        recommended_label=f"Best time: {best_label}",
        reasoning_label="Lower sun angle and gentler heat make that window more comfortable.",
    )
    await async_set_json("time_optimizer", key, response.model_dump(mode="json"), 1800)
    return response


def _slot_score(value: time) -> int:
    hour = value.hour + value.minute / 60
    score = 82
    if 11 <= hour <= 16:
        score -= 24
    elif 9 <= hour < 11 or 16 < hour <= 18:
        score -= 8
    elif hour < 8 or hour > 19:
        score -= 3
    return max(35, min(95, round(score)))


def _conditions_label(value: time, score: int) -> str:
    hour = value.hour
    if 11 <= hour <= 16:
        return "Peak sun, less forgiving"
    if 6 <= hour <= 9:
        return "Cooler, useful shade"
    if 17 <= hour <= 20:
        return "Gentler light, easier pace"
    return "Comfortable conditions"
