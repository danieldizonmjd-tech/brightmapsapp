from __future__ import annotations

import json
from typing import Any, Optional

from fastapi import Header
from sqlalchemy import text

from backend.db import AsyncSessionLocal
from backend.deps import require_user
from backend.models.comfort_profile import (
    DEFAULT_COMFORT_WEIGHTS,
    ComfortProfile,
    ComfortProfileUpsert,
    profile_from_row,
)
from backend.redis_store import async_get_json, async_set_json

PROFILE_CACHE_TTL_S = 3600


def compute_weights_from_profile(profile: ComfortProfile | ComfortProfileUpsert) -> dict[str, float]:
    weights = dict(DEFAULT_COMFORT_WEIGHTS)

    if profile.overheats_easily:
        weights["shade"] += 0.10
        weights["green_space"] += 0.03

    if profile.has_respiratory_sensitivity:
        weights["aqi"] += 0.12
        weights["crowd_density"] += 0.03

    if profile.has_pollen_allergy:
        weights["aqi"] += 0.06

    if profile.walks_with_children:
        weights["safety"] += 0.08
        weights["infrastructure"] += 0.05
        weights["crowd_density"] += 0.03

    if profile.prefers_quiet:
        weights["noise"] += 0.10

    if profile.accessibility_needs:
        weights["infrastructure"] += 0.12
        weights["safety"] += 0.05

    total = sum(weights.values()) or 1.0
    return {key: round(value / total, 4) for key, value in weights.items()}


async def get_profile(user_id: str) -> ComfortProfile | None:
    cached = await async_get_json("comfort_profile", user_id)
    if cached:
        return ComfortProfile(**cached)

    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text("SELECT * FROM comfort_profiles WHERE user_id = :user_id"),
            {"user_id": str(user_id)},
        )
        row = result.mappings().first()
    if not row:
        return None

    profile = profile_from_row(row)
    await async_set_json("comfort_profile", user_id, profile.model_dump(mode="json"), PROFILE_CACHE_TTL_S)
    return profile


async def upsert_profile(user_id: str, body: ComfortProfileUpsert) -> ComfortProfile:
    weights = compute_weights_from_profile(body)
    payload = json.dumps(weights, separators=(",", ":"))
    async with AsyncSessionLocal() as session:
        await session.execute(
            text(
                """
            INSERT INTO comfort_profiles (
                user_id, overheats_easily, has_respiratory_sensitivity,
                has_pollen_allergy, walks_with_children, prefers_quiet,
                accessibility_needs, custom_weights, updated_at, created_at
            )
            VALUES (
                :user_id, :overheats_easily, :has_respiratory_sensitivity,
                :has_pollen_allergy, :walks_with_children, :prefers_quiet,
                :accessibility_needs, :custom_weights, CURRENT_TIMESTAMP,
                CURRENT_TIMESTAMP
            )
            ON CONFLICT (user_id) DO UPDATE SET
                overheats_easily = excluded.overheats_easily,
                has_respiratory_sensitivity = excluded.has_respiratory_sensitivity,
                has_pollen_allergy = excluded.has_pollen_allergy,
                walks_with_children = excluded.walks_with_children,
                prefers_quiet = excluded.prefers_quiet,
                accessibility_needs = excluded.accessibility_needs,
                custom_weights = excluded.custom_weights,
                updated_at = CURRENT_TIMESTAMP
            """
            ),
            {
                "user_id": str(user_id),
                "overheats_easily": int(body.overheats_easily),
                "has_respiratory_sensitivity": int(body.has_respiratory_sensitivity),
                "has_pollen_allergy": int(body.has_pollen_allergy),
                "walks_with_children": int(body.walks_with_children),
                "prefers_quiet": int(body.prefers_quiet),
                "accessibility_needs": int(body.accessibility_needs),
                "custom_weights": payload,
            },
        )
        await session.commit()
        result = await session.execute(
            text("SELECT * FROM comfort_profiles WHERE user_id = :user_id"),
            {"user_id": str(user_id)},
        )
        row = result.mappings().first()

    profile = profile_from_row(row)
    await async_set_json("comfort_profile", str(user_id), profile.model_dump(mode="json"), PROFILE_CACHE_TTL_S)
    return profile


async def get_user_weights(authorization: Optional[str] = Header(default=None, alias="Authorization")) -> dict[str, float]:
    if not authorization:
        return dict(DEFAULT_COMFORT_WEIGHTS)
    try:
        user, _ = await require_user(authorization)
    except Exception:
        return dict(DEFAULT_COMFORT_WEIGHTS)
    profile = await get_profile(str(user["id"]))
    if not profile:
        return dict(DEFAULT_COMFORT_WEIGHTS)
    return profile.custom_weights or compute_weights_from_profile(profile)


def _score_to_label(score: float) -> tuple[int, str]:
    rounded = round(score)
    if score >= 85:
        label = "Excellent"
    elif score >= 70:
        label = "Very comfortable"
    elif score >= 55:
        label = "Comfortable"
    elif score >= 40:
        label = "Decent"
    elif score >= 25:
        label = "Challenging"
    else:
        label = "Difficult"
    return rounded, label


def contribution_label(score: float) -> str:
    if score >= 80:
        return "Good"
    if score >= 55:
        return "Fair"
    return "Needs care"


def build_route_comfort(route: dict[str, Any], weights: dict[str, float] | None = None, include_layers: bool = False) -> dict[str, Any]:
    """Compute the weakest-link route comfort score from available route signals."""
    active_weights = weights or DEFAULT_COMFORT_WEIGHTS
    layer_scores = _layer_scores(route)
    segment_scores = _segment_scores(route, layer_scores, active_weights)
    if not segment_scores:
        segment_scores = [{"score": _weighted_score(layer_scores, active_weights), "distance_m": float(route.get("distance_m") or 1)}]

    total_distance = sum(max(1.0, item["distance_m"]) for item in segment_scores) or 1.0
    base = sum(item["score"] * max(1.0, item["distance_m"]) for item in segment_scores) / total_distance
    min_score = min(item["score"] for item in segment_scores)
    weakest_penalty = 0.0 if min_score >= 40 else (40 - min_score) / 40 * 15
    mean = sum(item["score"] for item in segment_scores) / len(segment_scores)
    variance = sum((item["score"] - mean) ** 2 for item in segment_scores) / len(segment_scores)
    variance_penalty = min((variance ** 0.5) / 25 * 5, 5.0)
    score = max(0.0, round(base - weakest_penalty - variance_penalty, 1))
    score_int, label = _score_to_label(score)

    result: dict[str, Any] = {
        "route_comfort_score": score_int,
        "route_comfort_label": label,
        "route_comfort_nudge": _worst_layer_nudge(layer_scores, active_weights) if score < 70 else None,
    }
    if include_layers:
        result["layer_breakdown"] = [
            {
                "layer": key,
                "label": _layer_label(key),
                "score": round(max(0, min(100, value))),
                "weight": round(active_weights.get(key, 0.0), 4),
                "contribution_label": contribution_label(value),
            }
            for key, value in layer_scores.items()
        ]
    else:
        result["layer_breakdown"] = []
    return result


def _layer_scores(route: dict[str, Any]) -> dict[str, float]:
    shade = route.get("shade_score") or {}
    environment = route.get("environment") or {}
    microclimate = route.get("microclimate") or {}
    return {
        "shade": _percent(shade.get("avg_shade_percent"), route.get("avg_shade_percent"), 45),
        "safety": _percent(route.get("safety_percent"), _ratio(route.get("safety_score")), 70),
        "noise": _percent(_ratio(route.get("traffic_speed_score")), 70),
        "aqi": _percent(_ratio(route.get("avg_aqi_score")), _ratio(environment.get("avg_aqi_score")), 70),
        "green_space": _percent(_ratio(route.get("green_score")), _ratio(microclimate.get("green_score")), 60),
        "infrastructure": _percent(route.get("infra_coverage_percent"), _ratio(route.get("infra_coverage")), 55),
        "crowd_density": 72,
    }


def _segment_scores(route: dict[str, Any], layer_scores: dict[str, float], weights: dict[str, float]) -> list[dict[str, float]]:
    shade_segments = route.get("shade_segments") or (route.get("shade_score") or {}).get("shade_segments") or []
    infra_segments = route.get("infra_segments") or []
    count = max(len(shade_segments), len(infra_segments), 0)
    if count <= 0:
        return []

    distance_each = max(1.0, float(route.get("distance_m") or 1) / count)
    scores: list[dict[str, float]] = []
    for idx in range(count):
        segment_layers = dict(layer_scores)
        if idx < len(shade_segments):
            segment_layers["shade"] = _percent(shade_segments[idx].get("shade_percent"), shade_segments[idx].get("shadePercent"), segment_layers["shade"])
        if idx < len(infra_segments):
            segment_layers["infrastructure"] = 85 if infra_segments[idx].get("has_infra") else 35
        scores.append({"score": _weighted_score(segment_layers, weights), "distance_m": distance_each})
    return scores


def _weighted_score(scores: dict[str, float], weights: dict[str, float]) -> float:
    total = sum(weights.values()) or 1.0
    return sum(scores.get(key, 50) * weight for key, weight in weights.items()) / total


def _worst_layer_nudge(layer_scores: dict[str, float], weights: dict[str, float]) -> str | None:
    layer_nudges = {
        "shade": "Limited shade on this route",
        "safety": "Some less safe stretches ahead",
        "noise": "Passes through noisier areas",
        "aqi": "Air quality is reduced on this path",
        "green_space": "Mostly urban, limited greenery",
        "infrastructure": "Some rougher sidewalk sections",
        "crowd_density": "Can get crowded along this route",
    }
    worst = max(layer_scores, key=lambda key: (100 - layer_scores[key]) * weights.get(key, 0.0))
    return layer_nudges.get(worst)


def _layer_label(key: str) -> str:
    return {
        "shade": "Shade",
        "safety": "Safety",
        "noise": "Noise",
        "aqi": "Air",
        "green_space": "Green Space",
        "infrastructure": "Infrastructure",
        "crowd_density": "Crowds",
    }.get(key, key.replace("_", " ").title())


def _ratio(value: Any) -> float | None:
    try:
        number = float(value)
    except (TypeError, ValueError):
        return None
    return number * 100 if number <= 1.5 else number


def _percent(*values: Any) -> float:
    for value in values:
        try:
            number = float(value)
        except (TypeError, ValueError):
            continue
        return max(0.0, min(100.0, number))
    return 50.0
