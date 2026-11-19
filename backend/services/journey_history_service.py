from __future__ import annotations

import json
from datetime import datetime, timedelta, timezone
from typing import Any

from sqlalchemy import text

from backend.db import AsyncSessionLocal
from backend.models.journey import JourneyCompleteRequest, JourneyListResponse, JourneyPreview, JourneySummaryResponse
from backend.redis_store import async_get_json
from backend.services.comfort_profile_service import _score_to_label


async def write_completed_journey(user_id: str, body: JourneyCompleteRequest) -> None:
    route = await _lookup_route(body.route_id)
    score = int(route.get("route_comfort_score") or route.get("composite_score") or 65)
    label = route.get("route_comfort_label") or _score_to_label(score)[1]
    layer_scores = _extract_layer_scores(route)
    shaded_distance = _shaded_distance(route)
    green_distance = (float(route.get("distance_m") or body.actual_distance_meters) * max(0, layer_scores.get("green_space", 55)) / 100)
    async with AsyncSessionLocal() as session:
        await session.execute(
            text(
                """
            INSERT INTO journey_history (
                user_id, completed_at, origin_label, destination_label, travel_mode,
                duration_seconds, distance_meters, route_comfort_score,
                route_comfort_label, layer_scores, encoded_polyline,
                avoided_aqi_zone, shaded_distance_meters, green_space_distance_meters,
                worst_layer, weather_summary, created_at
            )
            VALUES (
                :user_id, :completed_at, :origin_label, :destination_label,
                :travel_mode, :duration_seconds, :distance_meters,
                :route_comfort_score, :route_comfort_label, :layer_scores,
                :encoded_polyline, :avoided_aqi_zone, :shaded_distance_meters,
                :green_space_distance_meters, :worst_layer, :weather_summary,
                CURRENT_TIMESTAMP
            )
            """
            ),
            {
                "user_id": str(user_id),
                "completed_at": body.completed_at,
                "origin_label": route.get("origin_label") or "Start",
                "destination_label": route.get("destination_label") or "Destination",
                "travel_mode": route.get("mode") or "walk",
                "duration_seconds": body.actual_duration_seconds,
                "distance_meters": body.actual_distance_meters,
                "route_comfort_score": score,
                "route_comfort_label": label,
                "layer_scores": json.dumps(layer_scores),
                "encoded_polyline": route.get("polyline_encoded") or "",
                "avoided_aqi_zone": int(bool(route.get("avoided_aqi_zone"))),
                "shaded_distance_meters": shaded_distance,
                "green_space_distance_meters": green_distance,
                "worst_layer": route.get("route_comfort_nudge") or "",
                "weather_summary": route.get("air_quality", {}).get("label") if isinstance(route.get("air_quality"), dict) else "",
            },
        )
        await session.commit()


async def journey_summary(user_id: str, period: str) -> JourneySummaryResponse:
    rows = await _journey_rows(user_id, period)
    period_label = {"week": "This week", "month": "This month", "all_time": "All time"}.get(period, "This month")
    if not rows:
        empty = JourneyPreview(
            completed_at_label="No trips yet",
            destination_label="Your first comfortable route is waiting",
            comfort_score=0,
            comfort_label="No history yet",
            duration_label="",
        )
        return JourneySummaryResponse(
            period_label=period_label,
            trip_count=0,
            trip_count_label="No journeys yet",
            total_distance_label="No distance yet",
            total_duration_label="No time yet",
            avg_comfort_score=0,
            avg_comfort_label="No history yet",
            shaded_distance_label="Shade history will appear here",
            shaded_pct_label="Shade share will appear after your first trip",
            green_space_label="Green space history will appear here",
            aqi_avoided_count=0,
            aqi_avoided_label="No air quality reroutes yet",
            best_comfort_journey=empty,
            narrative="Finish a route with BrightMaps and your comfort story will appear here.",
            streak_label=None,
        )

    trip_count = len(rows)
    total_m = sum(float(row["distance_meters"] or 0) for row in rows)
    total_s = sum(int(row["duration_seconds"] or 0) for row in rows)
    avg_score = round(sum(float(row["route_comfort_score"] or 0) for row in rows) / trip_count)
    avg_label = _score_to_label(avg_score)[1]
    shaded_m = sum(float(row["shaded_distance_meters"] or 0) for row in rows)
    shaded_pct = round((shaded_m / total_m) * 100) if total_m > 0 else 0
    aqi_count = sum(1 for row in rows if row["avoided_aqi_zone"])
    best = max(rows, key=lambda row: float(row["route_comfort_score"] or 0))
    best_preview = _preview_from_row(best)
    return JourneySummaryResponse(
        period_label=period_label,
        trip_count=trip_count,
        trip_count_label=f"{trip_count} {'walk' if trip_count == 1 else 'walks'}",
        total_distance_label=_distance_label(total_m),
        total_duration_label=_duration_label(total_s),
        avg_comfort_score=avg_score,
        avg_comfort_label=avg_label,
        shaded_distance_label=f"{_distance_label(shaded_m)} in shade",
        shaded_pct_label=f"{shaded_pct}% of your walking was shaded",
        green_space_label=_green_label(rows),
        aqi_avoided_count=aqi_count,
        aqi_avoided_label=("No high-pollution stretches avoided yet" if aqi_count == 0 else f"Avoided {aqi_count} high-pollution {'stretch' if aqi_count == 1 else 'stretches'}"),
        best_comfort_journey=best_preview,
        narrative=_narrative(period_label, total_m, shaded_pct, aqi_count, best_preview),
        streak_label=_streak_label(rows),
    )


async def journey_list(user_id: str, page: int, page_size: int) -> JourneyListResponse:
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """
            SELECT * FROM journey_history
            WHERE user_id = :user_id
            ORDER BY completed_at DESC
            LIMIT :limit OFFSET :offset
            """
            ),
            {"user_id": str(user_id), "limit": page_size + 1, "offset": page * page_size},
        )
        rows = result.mappings().all()
    visible = rows[:page_size]
    return JourneyListResponse(
        journeys=[_preview_from_row(row) for row in visible],
        page=page,
        page_size=page_size,
        has_more=len(rows) > page_size,
    )


async def _lookup_route(route_id: str) -> dict[str, Any]:
    cached = await async_get_json("route_envelopes", route_id) or await async_get_json("route_enrichment", route_id)
    if isinstance(cached, dict):
        return cached.get("entry") or cached.get("route") or cached.get("enrichment") or {}
    return {}


async def _journey_rows(user_id: str, period: str):
    cutoff = None
    now = datetime.now(timezone.utc)
    if period == "week":
        cutoff = now - timedelta(days=7)
    elif period == "month":
        cutoff = now - timedelta(days=31)
    where = "WHERE user_id = :user_id"
    params: dict[str, Any] = {"user_id": str(user_id)}
    if cutoff:
        where += " AND completed_at >= :cutoff"
        params["cutoff"] = cutoff
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(f"SELECT * FROM journey_history {where} ORDER BY completed_at DESC"),
            params,
        )
        return result.mappings().all()


def _preview_from_row(row: Any) -> JourneyPreview:
    completed = _parse_dt(row["completed_at"])
    mode = str(row["travel_mode"] or "walk")
    return JourneyPreview(
        id=str(row["id"]),
        completed_at_label=completed.strftime("%A, %-I:%M %p") if completed else "Recently",
        destination_label=row["destination_label"] or "Destination",
        origin_label=row["origin_label"] or "Start",
        comfort_score=round(float(row["route_comfort_score"] or 0)),
        comfort_label=row["route_comfort_label"] or "Comfortable",
        duration_label=_duration_label(int(row["duration_seconds"] or 0)),
        travel_mode_icon={"bike": "bicycle", "transit": "tram.fill"}.get(mode, "figure.walk"),
    )


def _extract_layer_scores(route: dict[str, Any]) -> dict[str, float]:
    breakdown = route.get("layer_breakdown") or []
    if isinstance(breakdown, list) and breakdown:
        return {str(item.get("layer")): float(item.get("score") or 0) for item in breakdown}
    return {"shade": float(route.get("avg_shade_percent") or 0), "green_space": 60, "aqi": 70}


def _shaded_distance(route: dict[str, Any]) -> float:
    shade = float(route.get("avg_shade_percent") or 0) / 100
    return float(route.get("distance_m") or 0) * max(0, min(1, shade))


def _distance_label(meters: float) -> str:
    miles = meters / 1609.344
    if miles < 0.2:
        return "A short stretch"
    return f"{miles:.1f} miles"


def _duration_label(seconds: int) -> str:
    minutes = max(0, round(seconds / 60))
    if minutes < 60:
        return f"About {minutes} minutes"
    hours, rem = divmod(minutes, 60)
    return f"About {hours} hours {rem} minutes" if rem else f"About {hours} hours"


def _green_label(rows: list[Any]) -> str:
    good = 0
    for row in rows:
        try:
            scores = json.loads(row["layer_scores"] or "{}")
        except Exception:
            scores = {}
        if float(scores.get("green_space", 0)) >= 65:
            good += 1
    return f"Passed through {good} green {'route' if good == 1 else 'routes'}"


def _narrative(period_label: str, total_m: float, shaded_pct: int, aqi_count: int, best: JourneyPreview) -> str:
    distance = _distance_label(total_m)
    air = "The air quality was gentle for most of it." if aqi_count == 0 else f"You avoided {aqi_count} high-pollution {'stretch' if aqi_count == 1 else 'stretches'}."
    return f"{period_label}, you covered {distance}, with {shaded_pct}% of your route time in shade. {air} Your most comfortable trip was to {best.destination_label}."


def _streak_label(rows: list[Any]) -> str | None:
    days = {_parse_dt(row["completed_at"]).date() for row in rows if _parse_dt(row["completed_at"])}
    streak = 0
    cursor = datetime.now(timezone.utc).date()
    while cursor in days:
        streak += 1
        cursor -= timedelta(days=1)
    return f"{streak}-day walking streak" if streak >= 2 else None


def _parse_dt(value: str) -> datetime | None:
    try:
        return datetime.fromisoformat(str(value).replace("Z", "+00:00"))
    except Exception:
        return None
