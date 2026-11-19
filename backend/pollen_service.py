"""Google Pollen integration with aggressive cache and human-language output."""
from __future__ import annotations

import asyncio
import os
from typing import Any

import httpx
from cachetools import TTLCache

from backend.api_tracker import APIProvider, track
from backend.redis_store import async_get_json, async_set_json

POLLEN_BASE = "https://pollen.googleapis.com/v1"
_pollen_cache: TTLCache = TTLCache(maxsize=10_000, ttl=3600)
_inflight: dict[str, asyncio.Event] = {}


def _cache_key(lat: float, lng: float, days: int) -> str:
    return f"{round(lat, 2)},{round(lng, 2)}:{max(1, min(days, 5))}"


async def get_pollen_forecast(
    lat: float,
    lng: float,
    days: int = 5,
    tier: str = "pro",
) -> dict[str, Any]:
    """Return processed pollen forecast data. Raw Google payload never leaves this module."""
    key = _cache_key(lat, lng, days)
    cached = _pollen_cache.get(key)
    if cached is not None:
        track(APIProvider.CACHE_HIT, tier=tier)
        return cached
    redis_cached = await async_get_json("pollen_forecast", key)
    if isinstance(redis_cached, dict):
        track(APIProvider.CACHE_HIT, tier=tier)
        _pollen_cache[key] = redis_cached
        return redis_cached

    event = _inflight.get(key)
    if event is not None:
        await event.wait()
        cached_after_wait = _pollen_cache.get(key)
        if cached_after_wait is not None:
            track(APIProvider.CACHE_HIT, tier=tier)
            return cached_after_wait
        redis_after_wait = await async_get_json("pollen_forecast", key)
        if isinstance(redis_after_wait, dict):
            track(APIProvider.CACHE_HIT, tier=tier)
            _pollen_cache[key] = redis_after_wait
            return redis_after_wait

    api_key = os.getenv("GOOGLE_POLLEN_API_KEY") or os.getenv("GOOGLE_MAPS_API_KEY")
    if not api_key:
        return {"forecast": [], "overall_description": "Pollen data is unavailable right now"}

    event = asyncio.Event()
    _inflight[key] = event
    try:
        track(APIProvider.POLLEN_FORECAST, tier=tier)
        async with httpx.AsyncClient(timeout=12) as client:
            response = await client.get(
                f"{POLLEN_BASE}/forecast:lookup",
                params={
                    "key": api_key,
                    "location.longitude": lng,
                    "location.latitude": lat,
                    "days": max(1, min(days, 5)),
                    "languageCode": "en",
                    "plantsDescription": "true",
                },
            )
            response.raise_for_status()
            processed = process_pollen_response(response.json())
            _pollen_cache[key] = processed
            await async_set_json("pollen_forecast", key, processed, 3600)
            return processed
    finally:
        event.set()
        _inflight.pop(key, None)


def process_pollen_response(raw: dict[str, Any]) -> dict[str, Any]:
    days: list[dict[str, Any]] = []
    for day_data in raw.get("dailyInfo", []):
        pollen_types: dict[str, dict[str, Any]] = {}
        for pollen_type in day_data.get("pollenTypeInfo", []):
            type_name = str(pollen_type.get("code", "")).lower()
            index_info = pollen_type.get("indexInfo") or {}
            index_value = int(index_info.get("value") or 0)
            category = str(index_info.get("category") or "None")
            pollen_types[type_name] = {
                "category": category,
                "severity": _severity_token(index_value),
                "human_description": translate_pollen_index(type_name, index_value, category),
                "in_season": bool(pollen_type.get("inSeason", False)),
            }

        plants: list[dict[str, Any]] = []
        for plant in day_data.get("plantInfo", []):
            plant_index = int((plant.get("indexInfo") or {}).get("value") or 0)
            plants.append({
                "id": str(plant.get("code") or plant.get("displayName") or ""),
                "name": str(plant.get("displayName") or ""),
                "in_season": bool(plant.get("inSeason", False)),
                "severity": _severity_token(plant_index),
                "description": str((plant.get("plantDescription") or {}).get("crossReaction") or ""),
            })

        day = {
            "date": day_data.get("date", {}),
            "pollen_types": pollen_types,
            "plants": plants,
            "overall_description": build_overall_pollen_description(pollen_types),
        }
        days.append(day)

    overall = days[0]["overall_description"] if days else "Pollen data is unavailable right now"
    return {"forecast": days, "overall_description": overall}


def _severity_token(index: int) -> str:
    if index <= 0:
        return "none"
    if index == 1:
        return "very_low"
    if index == 2:
        return "low"
    if index == 3:
        return "moderate"
    if index == 4:
        return "high"
    return "very_high"


def translate_pollen_index(pollen_type: str, index: int, category: str) -> str:
    type_names = {
        "tree": "Tree pollen",
        "grass": "Grass pollen",
        "weed": "Weed pollen",
    }
    name = type_names.get(pollen_type, "Pollen")
    descriptions = {
        "None": f"{name} is absent today",
        "Very Low": f"{name} is very low — minimal impact expected",
        "Low": f"{name} is low — most people should feel fine",
        "Moderate": f"{name} is moderate — sensitive people may notice symptoms",
        "High": f"{name} is high — allergy sufferers should take precautions",
        "Very High": f"{name} is very high — symptoms are likely for sensitive people",
    }
    return descriptions.get(category, f"{name} is {category.lower()} today")


def build_overall_pollen_description(pollen_types: dict[str, dict[str, Any]]) -> str:
    elevated = [
        kind for kind, value in pollen_types.items()
        if value.get("severity") in {"moderate", "high", "very_high"} and value.get("in_season")
    ]
    if not elevated:
        return "Pollen is low today — good conditions for outdoor activity"

    labels = {"tree": "tree", "grass": "grass", "weed": "weed"}
    names = [labels.get(kind, kind) for kind in elevated]
    if len(names) == 1:
        return f"{names[0].capitalize()} pollen is elevated today"
    return f"{' and '.join(names).capitalize()} pollen are elevated today"


def pollen_penalty_from_forecast(forecast: dict[str, Any]) -> float:
    first_day = (forecast.get("forecast") or [{}])[0]
    types = first_day.get("pollen_types") or {}
    severity_weights = {
        "none": 0.0,
        "very_low": 0.1,
        "low": 0.25,
        "moderate": 0.55,
        "high": 0.8,
        "very_high": 1.0,
    }
    return max(
        (severity_weights.get(str(value.get("severity")), 0.0) for value in types.values()),
        default=0.0,
    )
