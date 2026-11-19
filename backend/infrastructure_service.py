"""Pro infrastructure layer service backed by existing OSM/Overpass utilities."""
from __future__ import annotations

from typing import Any

from cachetools import TTLCache

from backend.bike_infra import fetch_bike_infrastructure
from backend.redis_store import async_get_json, async_set_json
from backend.sidewalk_infra import fetch_pedestrian_infrastructure
from backend.rest_stops import fetch_amenities_for_bounds, fetch_rest_stops_nearby

_infra_cache: TTLCache = TTLCache(maxsize=5_000, ttl=86400)


def _bounds_key(bounds: dict[str, float], layer: str) -> str:
    return (
        f"{layer}:"
        f"{round(bounds['south'], 3)},{round(bounds['west'], 3)},"
        f"{round(bounds['north'], 3)},{round(bounds['east'], 3)}"
    )


async def get_bike_infrastructure(bounds: dict[str, float]) -> dict[str, Any]:
    key = _bounds_key(bounds, "bike")
    cached = _infra_cache.get(key)
    if cached is not None:
        return cached
    redis_cached = await async_get_json("infrastructure", key)
    if isinstance(redis_cached, dict):
        _infra_cache[key] = redis_cached
        return redis_cached
    result = await fetch_bike_infrastructure(bounds["south"], bounds["west"], bounds["north"], bounds["east"])
    _infra_cache[key] = result
    await async_set_json("infrastructure", key, result, 86400)
    return result


async def get_pedestrian_infrastructure(bounds: dict[str, float]) -> dict[str, Any]:
    key = _bounds_key(bounds, "pedestrian")
    cached = _infra_cache.get(key)
    if cached is not None:
        return cached
    redis_cached = await async_get_json("infrastructure", key)
    if isinstance(redis_cached, dict):
        _infra_cache[key] = redis_cached
        return redis_cached
    result = await fetch_pedestrian_infrastructure(bounds["south"], bounds["west"], bounds["north"], bounds["east"])
    _infra_cache[key] = result
    await async_set_json("infrastructure", key, result, 86400)
    return result


async def get_comfort_infrastructure(bounds: dict[str, float]) -> dict[str, Any]:
    key = _bounds_key(bounds, "comfort")
    cached = _infra_cache.get(key)
    if cached is not None:
        return cached
    redis_cached = await async_get_json("infrastructure", key)
    if isinstance(redis_cached, dict):
        _infra_cache[key] = redis_cached
        return redis_cached

    center_lat = (bounds["south"] + bounds["north"]) / 2
    center_lng = (bounds["west"] + bounds["east"]) / 2
    radius_m = min(2500, max(500, int(_rough_radius_m(bounds))))
    rest_stops = await fetch_rest_stops_nearby(center_lat, center_lng, radius_m=radius_m, limit=80)
    features = []
    for stop in rest_stops.get("stops", []):
        lat = stop.get("lat")
        lng = stop.get("lng")
        if lat is None or lng is None:
            continue
        if not (bounds["south"] <= lat <= bounds["north"] and bounds["west"] <= lng <= bounds["east"]):
            continue
        features.append({
            "type": "Feature",
            "geometry": {"type": "Point", "coordinates": [lng, lat]},
            "properties": {
                "name": stop.get("name") or "",
                "infra_type": stop.get("type") or "comfort_stop",
                "layer": "comfort",
            },
        })
    result = {"type": "FeatureCollection", "features": features}
    _infra_cache[key] = result
    await async_set_json("infrastructure", key, result, 86400)
    return result


async def get_amenities_layer(bounds: dict[str, float]) -> dict[str, Any]:
    key = _bounds_key(bounds, "amenities")
    cached = _infra_cache.get(key)
    if cached is not None:
        return cached
    redis_cached = await async_get_json("infrastructure", key)
    if isinstance(redis_cached, dict):
        _infra_cache[key] = redis_cached
        return redis_cached
    result = await fetch_amenities_for_bounds(bounds["south"], bounds["west"], bounds["north"], bounds["east"])
    _infra_cache[key] = result
    await async_set_json("infrastructure", key, result, 86400)
    return result


def _rough_radius_m(bounds: dict[str, float]) -> float:
    lat_delta = abs(bounds["north"] - bounds["south"]) * 111_000
    lng_delta = abs(bounds["east"] - bounds["west"]) * 85_000
    return max(lat_delta, lng_delta) / 2
