"""TTL cache and in-flight dedupe helpers for Google Places details."""
from __future__ import annotations

import asyncio
from typing import Any

from cachetools import TTLCache

from backend.api_tracker import APIProvider, track
from backend.field_mask_policy import PlaceDetailContext, get_fields
from backend.redis_store import async_get_json, async_set_json

_place_cache: TTLCache[str, dict[str, Any]] = TTLCache(maxsize=50_000, ttl=86_400)
_inflight: dict[str, asyncio.Event] = {}


async def get_place_details_cached(
    place_id: str,
    context: str,
    google_client: Any,
    tier: str = "paid",
) -> dict[str, Any]:
    cache_key = f"{place_id}:{context}"

    if cache_key in _place_cache:
        track(APIProvider.CACHE_HIT, tier=tier)
        return dict(_place_cache[cache_key])

    redis_cached = await async_get_json("places_details", cache_key)
    if isinstance(redis_cached, dict):
        track(APIProvider.CACHE_HIT, tier=tier)
        _place_cache[cache_key] = dict(redis_cached)
        return dict(redis_cached)

    if cache_key in _inflight:
        await _inflight[cache_key].wait()
        if cache_key in _place_cache:
            return dict(_place_cache.get(cache_key, {}))
        redis_after_wait = await async_get_json("places_details", cache_key)
        return dict(redis_after_wait) if isinstance(redis_after_wait, dict) else {}

    event = asyncio.Event()
    _inflight[cache_key] = event

    try:
        fields = get_fields(context)
        provider = (
            APIProvider.GOOGLE_PLACES_DETAILS_ATMOSPHERE
            if context == PlaceDetailContext.PLACE_DETAIL_SCREEN.value
            else APIProvider.GOOGLE_PLACES_DETAILS_CONTACT
            if context == PlaceDetailContext.ROUTE_WAYPOINT.value
            else APIProvider.GOOGLE_PLACES_DETAILS_BASIC
        )
        track(provider, tier=tier)
        result = await google_client.get_place_details(
            place_id=place_id,
            fields=fields,
        )
        _place_cache[cache_key] = result
        await async_set_json("places_details", cache_key, result, 86_400)
        return dict(result)
    finally:
        event.set()
        _inflight.pop(cache_key, None)
