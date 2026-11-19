"""Google Maps Platform environmental data helpers.

These wrappers keep Google API keys on the backend and normalize Air Quality,
Pollen, and Elevation responses into the shape BrightMaps already uses.
"""
from __future__ import annotations

import hashlib
import logging
from typing import Iterable

import httpx
from cachetools import TTLCache

from backend.api_tracker import APIProvider, track
from backend.config import (
    GOOGLE_AIR_QUALITY_API_KEY,
    GOOGLE_ELEVATION_API_KEY,
    GOOGLE_MAPS_API_KEY,
    GOOGLE_WEATHER_API_KEY,
)
from backend.aqi_scorer import pedestrian_aqi_label
from backend.elevation import compute_gain_loss
from backend.redis_store import async_get_json, async_set_json

logger = logging.getLogger("brightmaps.google_environment")

_AIR_QUALITY_URL = "https://airquality.googleapis.com/v1/currentConditions:lookup"
_POLLEN_URL = "https://pollen.googleapis.com/v1/forecast:lookup"
_ELEVATION_URL = "https://maps.googleapis.com/maps/api/elevation/json"
_WEATHER_URL = "https://weather.googleapis.com/v1/currentConditions:lookup"

_air_cache: TTLCache = TTLCache(maxsize=256, ttl=900)
_pollen_cache: TTLCache = TTLCache(maxsize=256, ttl=6 * 3600)
_elevation_cache: TTLCache = TTLCache(maxsize=160, ttl=24 * 3600)
_weather_cache: TTLCache = TTLCache(maxsize=256, ttl=300)


def google_environment_enabled() -> bool:
    return bool(
        GOOGLE_AIR_QUALITY_API_KEY
        or GOOGLE_ELEVATION_API_KEY
        or GOOGLE_WEATHER_API_KEY
        or GOOGLE_MAPS_API_KEY
    )


def google_weather_code(condition_type: str | None) -> int:
    condition = (condition_type or "").upper()
    if "THUNDER" in condition:
        return 95
    if any(token in condition for token in ("SNOW", "SLEET", "ICE", "BLIZZARD")):
        return 71
    if any(token in condition for token in ("RAIN", "DRIZZLE", "SHOWER")):
        return 61
    if any(token in condition for token in ("FOG", "HAZE", "SMOKE")):
        return 45
    if "PARTLY" in condition or "MOSTLY_CLEAR" in condition:
        return 2
    if any(token in condition for token in ("OVERCAST", "CLOUDY")):
        return 3
    return 0


async def fetch_google_current_weather(lat: float, lng: float) -> dict | None:
    if not GOOGLE_WEATHER_API_KEY:
        return None
    key = _coord_key(lat, lng)
    cached = _weather_cache.get(key)
    if cached is not None:
        track(APIProvider.CACHE_HIT, tier="system")
        return cached

    params = {
        "key": GOOGLE_WEATHER_API_KEY,
        "location.latitude": lat,
        "location.longitude": lng,
        "unitsSystem": "IMPERIAL",
        "languageCode": "en",
    }
    try:
        track(APIProvider.WEATHER, tier="system")
        async with httpx.AsyncClient() as client:
            response = await client.get(_WEATHER_URL, params=params, timeout=3.5)
            response.raise_for_status()
        payload = response.json()
        temperature = payload.get("temperature") or {}
        feels_like = payload.get("feelsLikeTemperature") or {}
        condition = payload.get("weatherCondition") or {}
        degrees = temperature.get("degrees")
        if not isinstance(degrees, (int, float)):
            return None
        result = {
            "temp_f": float(degrees),
            "feels_like_f": float(feels_like.get("degrees", degrees)),
            "uv_index": float(payload.get("uvIndex") or 0),
            "weather_code": google_weather_code(condition.get("type")),
            "humidity": payload.get("relativeHumidity"),
            "cloud_cover": payload.get("cloudCover"),
            "is_day": 1 if payload.get("isDaytime", True) else 0,
            "source": "google_weather",
        }
        _weather_cache[key] = result
        return result
    except Exception as exc:
        logger.warning("Google Weather API failed: %s", exc)
        return None


def _coord_key(lat: float, lng: float, places: int = 3) -> str:
    return f"{round(lat, places)},{round(lng, places)}"


def _score_from_aqi(aqi: int) -> float:
    if aqi <= 50:
        return 1.0
    if aqi <= 100:
        return 0.8
    if aqi <= 150:
        return 0.6
    if aqi <= 200:
        return 0.4
    if aqi <= 300:
        return 0.2
    return 0.0


def parse_google_air_quality(payload: dict) -> dict:
    indexes = payload.get("indexes") or []
    local_index = next((idx for idx in indexes if idx.get("code") == "usa_epa"), None)
    primary = local_index or (indexes[0] if indexes else {})
    aqi = int(primary.get("aqi") or 55)
    pollutants = payload.get("pollutants") or []
    pollutant_by_code = {str(p.get("code", "")).lower(): p for p in pollutants}

    def concentration(code: str) -> float | None:
        raw = pollutant_by_code.get(code, {}).get("concentration", {}).get("value")
        return float(raw) if isinstance(raw, (int, float)) else None

    return {
        "source": "google_air_quality",
        "aqi": aqi,
        "aqi_score": _score_from_aqi(aqi),
        "label": primary.get("category") or primary.get("displayName") or "Air quality available",
        "pedestrian_label": pedestrian_aqi_label(aqi),
        "dominant_pollutant": primary.get("dominantPollutant"),
        "pm25": concentration("pm25"),
        "pm10": concentration("pm10"),
        "o3": concentration("o3"),
        "confidence": 0.92,
        "date_time": payload.get("dateTime"),
        "region_code": payload.get("regionCode"),
        "health_recommendations": payload.get("healthRecommendations") or {},
    }


async def fetch_google_air_quality(lat: float, lng: float) -> dict | None:
    if not GOOGLE_AIR_QUALITY_API_KEY:
        return None
    key = _coord_key(lat, lng)
    cached = _air_cache.get(key)
    if cached is not None:
        track(APIProvider.CACHE_HIT, tier="system")
        return cached
    redis_cached = await async_get_json("google_air_quality", key)
    if isinstance(redis_cached, dict):
        track(APIProvider.CACHE_HIT, tier="system")
        _air_cache[key] = redis_cached
        return redis_cached

    body = {
        "universalAqi": True,
        "location": {"latitude": lat, "longitude": lng},
        "extraComputations": [
            "HEALTH_RECOMMENDATIONS",
            "DOMINANT_POLLUTANT_CONCENTRATION",
            "POLLUTANT_CONCENTRATION",
            "LOCAL_AQI",
        ],
        "languageCode": "en",
    }
    try:
        track(APIProvider.GOOGLE_AIR_QUALITY, tier="system")
        async with httpx.AsyncClient() as client:
            resp = await client.post(
                _AIR_QUALITY_URL,
                params={"key": GOOGLE_AIR_QUALITY_API_KEY},
                json=body,
                timeout=8,
            )
            resp.raise_for_status()
        parsed = parse_google_air_quality(resp.json())
        _air_cache[key] = parsed
        await async_set_json("google_air_quality", key, parsed, 900)
        return parsed
    except Exception as exc:
        logger.warning("Google Air Quality API failed: %s", exc)
        return None


def parse_google_pollen(payload: dict) -> dict:
    daily = payload.get("dailyInfo") or []
    first_day = daily[0] if daily else {}
    type_info = first_day.get("pollenTypeInfo") or []
    by_type: dict[str, dict] = {}
    max_value = 0
    max_category = "No pollen data"
    recommendations: list[str] = []

    for item in type_info:
        code = str(item.get("code") or "").lower()
        index = item.get("indexInfo") or {}
        value = int(index.get("value") or 0)
        category = index.get("category") or ("Low" if value <= 1 else "Pollen available")
        if value >= max_value:
            max_value = value
            max_category = category
        recs = item.get("healthRecommendations") or []
        if isinstance(recs, str):
            recommendations.append(recs)
        elif isinstance(recs, list):
            recommendations.extend(str(rec) for rec in recs[:2])
        if code:
            by_type[code] = {
                "value": value,
                "category": category,
                "display_name": item.get("displayName") or code.title(),
                "in_season": item.get("inSeason"),
            }

    return {
        "source": "google_pollen",
        "region_code": payload.get("regionCode"),
        "date": first_day.get("date"),
        "upi": max_value,
        "score": max(0.0, min(1.0, 1.0 - (max_value / 5.0))),
        "category": max_category,
        "human_description": _pollen_description(max_value, max_category),
        "overall_description": _pollen_description(max_value, max_category),
        "types": by_type,
        "health_recommendations": recommendations[:4],
    }


def _pollen_description(value: int, category: str) -> str:
    if value <= 0 or category == "No pollen data":
        return "Pollen data is limited here"
    if value <= 1:
        return "Pollen is very low today"
    if value == 2:
        return "Pollen is low today"
    if value == 3:
        return "Pollen is moderate today"
    if value == 4:
        return "Pollen is high today"
    return "Pollen is very high today"


async def fetch_google_pollen(lat: float, lng: float, days: int = 1) -> dict | None:
    if not GOOGLE_MAPS_API_KEY:
        return None
    key = f"{_coord_key(lat, lng)}:{max(1, min(5, days))}"
    cached = _pollen_cache.get(key)
    if cached is not None:
        track(APIProvider.CACHE_HIT, tier="system")
        return cached
    redis_cached = await async_get_json("google_pollen", key)
    if isinstance(redis_cached, dict):
        track(APIProvider.CACHE_HIT, tier="system")
        _pollen_cache[key] = redis_cached
        return redis_cached

    params = {
        "key": GOOGLE_MAPS_API_KEY,
        "location.latitude": lat,
        "location.longitude": lng,
        "days": max(1, min(5, days)),
        "languageCode": "en",
        "plantsDescription": "false",
    }
    try:
        track(APIProvider.POLLEN, tier="system")
        async with httpx.AsyncClient() as client:
            resp = await client.get(_POLLEN_URL, params=params, timeout=8)
            resp.raise_for_status()
        parsed = parse_google_pollen(resp.json())
        _pollen_cache[key] = parsed
        await async_set_json("google_pollen", key, parsed, 6 * 3600)
        return parsed
    except Exception as exc:
        logger.warning("Google Pollen API failed: %s", exc)
        return None


def _sample_path(polyline: list[list[float]], max_vertices: int = 80) -> list[list[float]]:
    if len(polyline) <= max_vertices:
        return polyline
    step = (len(polyline) - 1) / float(max_vertices - 1)
    return [polyline[int(round(i * step))] for i in range(max_vertices)]


def _elevation_cache_key(polyline: Iterable[list[float]], samples: int) -> str:
    raw = "|".join(f"{p[1]:.5f},{p[0]:.5f}" for p in polyline)
    return hashlib.sha1(f"{samples}:{raw}".encode("utf-8")).hexdigest()


async def fetch_google_elevation_profile(polyline: list[list[float]], sample_count: int = 50) -> dict | None:
    if not GOOGLE_ELEVATION_API_KEY or len(polyline) < 2:
        return None

    samples = max(2, min(100, sample_count))
    path_points = _sample_path(polyline)
    key = _elevation_cache_key(path_points, samples)
    cached = _elevation_cache.get(key)
    if cached is not None:
        track(APIProvider.CACHE_HIT, tier="system")
        return cached
    redis_cached = await async_get_json("google_elevation", key)
    if isinstance(redis_cached, dict):
        track(APIProvider.CACHE_HIT, tier="system")
        _elevation_cache[key] = redis_cached
        return redis_cached

    path = "|".join(f"{coord[1]:.5f},{coord[0]:.5f}" for coord in path_points)
    try:
        track(APIProvider.GOOGLE_ELEVATION, tier="system")
        async with httpx.AsyncClient() as client:
            resp = await client.get(
                _ELEVATION_URL,
                params={"path": path, "samples": samples, "key": GOOGLE_ELEVATION_API_KEY},
                timeout=4,
            )
            resp.raise_for_status()
        payload = resp.json()
        if payload.get("status") != "OK":
            logger.warning("Google Elevation API returned %s", payload.get("status"))
            return None
        results = payload.get("results") or []
        elevations = [float(result.get("elevation", 0.0)) for result in results]
        resolutions = [
            float(result.get("resolution"))
            for result in results
            if isinstance(result.get("resolution"), (int, float))
        ]
        if not elevations:
            return None
        total_gain, total_loss = compute_gain_loss(elevations)
        result = {
            "source": "google_elevation",
            "elevations": [round(e, 1) for e in elevations],
            "min": round(min(elevations), 1),
            "max": round(max(elevations), 1),
            "gain": round(total_gain, 1),
            "loss": round(total_loss, 1),
            "min_elevation": round(min(elevations), 1),
            "max_elevation": round(max(elevations), 1),
            "elevation_gain": round(total_gain, 1),
            "elevation_loss": round(total_loss, 1),
            "resolution_m": round(sum(resolutions) / len(resolutions), 1) if resolutions else None,
        }
        _elevation_cache[key] = result
        await async_set_json("google_elevation", key, result, 24 * 3600)
        return result
    except Exception as exc:
        logger.warning("Google Elevation API failed: %s", exc)
        return None
