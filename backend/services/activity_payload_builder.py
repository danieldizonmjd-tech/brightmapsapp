from __future__ import annotations

import logging
from datetime import datetime, timedelta, timezone
from typing import Any
from zoneinfo import ZoneInfo

from backend.config.cities import city_for_coordinate
from backend.google_environment import fetch_google_air_quality, fetch_google_current_weather
from backend.nav_models import NavSession
from backend.pollen_service import get_pollen_forecast
from backend.services.label_generators import (
    aqi_label,
    aqi_severity,
    build_condition_summary,
    format_distance,
    format_eta,
    generate_aqi_explanation,
    generate_heat_explanation,
    generate_pollen_explanation,
    heat_severity,
    pollen_label,
    pollen_severity,
)

logger = logging.getLogger("brightmaps.nav_activity")

DEFAULT_SHADE_BUCKETS = [0.72, 0.68, 0.62, 0.55, 0.48, 0.58, 0.76, 0.84, 0.7, 0.64]

_POLLEN_SEVERITY_TO_INDEX = {
    "none": 0,
    "very_low": 1,
    "low": 2,
    "moderate": 3,
    "high": 4,
    "very_high": 5,
}


async def build_activity_update(session: NavSession, user_profile: Any | None = None) -> dict[str, Any]:
    position = session.current_position
    progress = _progress_fraction(session)
    shade_buckets = _shade_buckets(session)
    shade_fraction = shade_buckets[0] if shade_buckets else 0.55
    aqi, feels_like_f, pollen_level = await _fetch_live_conditions(position)
    live_score = _live_comfort_score(session.current_comfort_score, shade_fraction, aqi, feels_like_f)
    current_segment, next_segment = _segments_around_current(session)
    minutes_remaining = _minutes_remaining(session)

    return {
        "nextInstruction": _next_instruction(session, current_segment),
        "nextInstructionDistance": _next_distance_label(session, current_segment),
        "followingInstruction": next_segment.instruction if next_segment else "",
        "etaLabel": format_eta(_local_arrival_time(position, minutes_remaining)),
        "minutesRemaining": minutes_remaining,
        "progressFraction": progress,
        "distanceRemainingLabel": format_distance(_remaining_distance_m(session)),
        "liveComfortScore": round(live_score),
        "shadeAheadFraction": shade_fraction,
        "shadeStripBuckets": shade_buckets,
        "aqiValue": aqi,
        "aqiLabel": aqi_label(aqi),
        "aqiSeverity": aqi_severity(aqi),
        "pollenLabel": pollen_label(pollen_level),
        "pollenSeverity": pollen_severity(pollen_level),
        "feelsLikeLabel": f"Feels {round(feels_like_f)}°F",
        "heatSeverity": heat_severity(feels_like_f),
        "conditionSummary": build_condition_summary(aqi, shade_fraction, feels_like_f),
        "rerouteAlertActive": bool(session.active_alerts),
        "rerouteAlertLabel": session.active_alerts[-1].message if session.active_alerts else "",
        "rerouteAlertDetail": session.active_alerts[-1].suggested_action or "" if session.active_alerts else "",
        "aqiExplanation": generate_aqi_explanation(aqi),
        "pollenExplanation": generate_pollen_explanation(pollen_level),
        "heatExplanation": generate_heat_explanation(feels_like_f, None),
        "isPro": session.is_pro,
    }


async def _fetch_live_conditions(position: Any | None) -> tuple[int, float, int]:
    """Real AQI/feels-like/pollen for the Live Activity's background push
    payload. This used to be three deterministic formulas keyed off lat/lng
    (e.g. `38 + int(abs(lat*11 + lng*7)) % 42`) that had no relationship to
    actual air quality, and a pollen level keyed off calendar month alone —
    every user everywhere saw the same fabricated numbers. These are the
    same Google APIs the rest of the app already uses for real conditions,
    reused here so the background push (the path that actually keeps the
    Live Activity current while the phone is locked) shows real data too.
    """
    if position is None:
        return 42, 78.0, 2

    aqi = 42
    feels_like_f = 78.0
    pollen_level = 2
    try:
        air = await fetch_google_air_quality(position.lat, position.lng)
        if air and isinstance(air.get("aqi"), (int, float)):
            aqi = int(air["aqi"])
    except Exception as exc:
        logger.debug("Live Activity AQI fetch failed: %s", exc)

    try:
        weather = await fetch_google_current_weather(position.lat, position.lng)
        if weather and isinstance(weather.get("feels_like_f"), (int, float)):
            feels_like_f = float(weather["feels_like_f"])
    except Exception as exc:
        logger.debug("Live Activity weather fetch failed: %s", exc)

    try:
        forecast = await get_pollen_forecast(position.lat, position.lng, days=1)
        days = forecast.get("forecast") or []
        if days:
            pollen_types = days[0].get("pollen_types") or {}
            severities = [
                _POLLEN_SEVERITY_TO_INDEX.get(info.get("severity"), 0)
                for info in pollen_types.values()
            ]
            if severities:
                pollen_level = max(severities)
    except Exception as exc:
        logger.debug("Live Activity pollen fetch failed: %s", exc)

    return aqi, feels_like_f, pollen_level


def _segments_around_current(session: NavSession) -> tuple[Any | None, Any | None]:
    if not session.segments:
        return None, None
    index = min(max(0, session.current_segment_index), len(session.segments) - 1)
    current = session.segments[index]
    next_segment = session.segments[index + 1] if index + 1 < len(session.segments) else None
    return current, next_segment


def _shade_buckets(session: NavSession) -> list[float]:
    if not session.segments:
        return DEFAULT_SHADE_BUCKETS
    remaining = session.segments[max(0, session.current_segment_index):]
    values: list[float] = []
    for segment in remaining[:10]:
        raw = segment.scores.get("shade", 0.55)
        values.append(max(0.0, min(1.0, raw if raw <= 1 else raw / 100)))
    while len(values) < 10:
        values.append(values[-1] if values else 0.55)
    return values[:10]


def _live_comfort_score(base_score: float, shade_fraction: float, aqi: int, feels_like_f: float) -> float:
    score = float(base_score or 75)
    if shade_fraction < 0.3:
        score -= 8
    if aqi > 100:
        score -= 10
    if feels_like_f >= 95:
        score -= 10
    return max(0.0, min(100.0, score))


def _local_arrival_time(position: Any | None, minutes_remaining: int) -> datetime:
    """The actual estimated arrival clock time, in the walker's local
    timezone. This used to just be `datetime.now(timezone.utc)` — the
    background push always showed the current moment (never a real arrival
    estimate) and in UTC, so it displayed the wrong wall-clock time for
    every user outside UTC.
    """
    arrival_utc = datetime.now(timezone.utc) + timedelta(minutes=minutes_remaining)
    if position is not None:
        city = city_for_coordinate(position.lat, position.lng)
        if city is not None:
            try:
                return arrival_utc.astimezone(ZoneInfo(city.timezone))
            except Exception as exc:
                logger.debug("Live Activity timezone lookup failed: %s", exc)
    return arrival_utc


def _progress_fraction(session: NavSession) -> float:
    if not session.segments:
        return 0.0
    return max(0.0, min(1.0, session.current_segment_index / max(1, len(session.segments))))


def _remaining_distance_m(session: NavSession) -> float:
    if not session.segments:
        return 0.0
    return sum(float(segment.distance_m or 0) for segment in session.segments[max(0, session.current_segment_index):])


def _minutes_remaining(session: NavSession) -> int:
    if not session.segments:
        return 0
    seconds = sum(float(segment.duration_s or 0) for segment in session.segments[max(0, session.current_segment_index):])
    return max(1, round(seconds / 60))


def _next_instruction(session: NavSession, current_segment: Any | None) -> str:
    if session.completed:
        return "Arrive at your destination"
    if current_segment is not None and current_segment.instruction:
        return current_segment.instruction
    if session.current_segment_index <= 0:
        return "Continue on route"
    return "Continue on route"


def _next_distance_label(session: NavSession, current_segment: Any | None) -> str:
    if current_segment is None:
        return "soon"
    meters = float(current_segment.distance_m or 0)
    if meters < 40:
        return "now"
    if meters < 300:
        return f"{round(meters * 3.28084 / 25) * 25:.0f} ft"
    return f"{meters / 1609.344:.1f} mi"

