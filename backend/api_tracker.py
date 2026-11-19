"""Unified in-memory API usage tracking for paid-provider cost visibility."""
from __future__ import annotations

from collections import defaultdict
from datetime import date
from enum import Enum
from typing import Any


class APIProvider(str, Enum):
    GOOGLE_PLACES_AUTOCOMPLETE = "google_places_autocomplete"
    GOOGLE_PLACES_DETAILS_BASIC = "google_places_details_basic"
    GOOGLE_PLACES_DETAILS_CONTACT = "google_places_details_contact"
    GOOGLE_PLACES_DETAILS_ATMOSPHERE = "google_places_details_atmosphere"
    GOOGLE_PLACES_NEARBY = "google_places_nearby"
    GOOGLE_PLACES_RESTROOM_NEARBY = "google_places_restroom_nearby"
    GOOGLE_PLACES_TEXT_SEARCH = "google_places_text_search"
    GOOGLE_GEOCODE = "google_geocode"
    GOOGLE_AIR_QUALITY = "google_air_quality"
    GOOGLE_ELEVATION = "google_elevation"
    OPENAQ = "openaq"
    WEATHER = "weather_api"
    UV_INDEX = "uv_index_api"
    POLLEN = "pollen_api"
    POLLEN_FORECAST = "pollen_forecast"
    POLLEN_HEATMAP_TILE = "pollen_heatmap_tile"
    MULTIMODAL_ROUTE = "multimodal_route"
    ROUTE_COMFORT_TIMELINE = "route_comfort_timeline"
    INFRASTRUCTURE_QUERY = "infrastructure_query"
    TRANSIT_STOP_COMFORT = "transit_stop_comfort"
    CACHE_HIT = "cache_hit"


COSTS: dict[APIProvider, float] = {
    APIProvider.GOOGLE_PLACES_AUTOCOMPLETE: 0.00283,
    APIProvider.GOOGLE_PLACES_DETAILS_BASIC: 0.017,
    APIProvider.GOOGLE_PLACES_DETAILS_CONTACT: 0.034,
    APIProvider.GOOGLE_PLACES_DETAILS_ATMOSPHERE: 0.051,
    APIProvider.GOOGLE_PLACES_NEARBY: 0.032,
    APIProvider.GOOGLE_PLACES_RESTROOM_NEARBY: 0.051,
    APIProvider.GOOGLE_PLACES_TEXT_SEARCH: 0.032,
    APIProvider.GOOGLE_GEOCODE: 0.005,
    APIProvider.GOOGLE_AIR_QUALITY: 0.005,
    APIProvider.GOOGLE_ELEVATION: 0.005,
    APIProvider.OPENAQ: 0.0,
    APIProvider.WEATHER: 0.0002,
    APIProvider.UV_INDEX: 0.0002,
    APIProvider.POLLEN: 0.0005,
    APIProvider.POLLEN_FORECAST: 0.010,
    APIProvider.POLLEN_HEATMAP_TILE: 0.010,
    APIProvider.MULTIMODAL_ROUTE: 0.0,
    APIProvider.ROUTE_COMFORT_TIMELINE: 0.0,
    APIProvider.INFRASTRUCTURE_QUERY: 0.0,
    APIProvider.TRANSIT_STOP_COMFORT: 0.0,
    APIProvider.CACHE_HIT: 0.0,
}

_log: dict[str, defaultdict[str, defaultdict[str, int]]] = defaultdict(
    lambda: defaultdict(lambda: defaultdict(int))
)


def _normalized_tier(tier: str | None) -> str:
    value = (tier or "paid").strip().lower()
    if value == "pro":
        return "paid"
    return value if value in {"free", "paid", "system"} else "system"


def track(provider: APIProvider, tier: str = "paid") -> None:
    """Track one provider call or cache hit for today's in-memory summary."""
    today = str(date.today())
    _log[today][provider.value][_normalized_tier(tier)] += 1


def get_daily_summary(target_date: str | None = None) -> dict[str, Any]:
    d = target_date or str(date.today())
    day_data = _log.get(d, {})

    total_cost = 0.0
    breakdown: dict[str, dict[str, Any]] = {}
    cache_hits = 0
    api_calls = 0

    for provider_key, tier_counts in day_data.items():
        try:
            provider = APIProvider(provider_key)
        except ValueError:
            continue

        total_calls = sum(tier_counts.values())
        cost = total_calls * COSTS.get(provider, 0.0)
        total_cost += cost

        if provider == APIProvider.CACHE_HIT:
            cache_hits = total_calls
        else:
            api_calls += total_calls

        breakdown[provider_key] = {
            "calls": total_calls,
            "by_tier": dict(tier_counts),
            "estimated_cost_usd": round(cost, 5),
        }

    cache_rate = (
        round(cache_hits / (cache_hits + api_calls) * 100, 1)
        if (cache_hits + api_calls) > 0
        else 0.0
    )

    return {
        "date": d,
        "total_api_calls": api_calls,
        "total_cache_hits": cache_hits,
        "cache_hit_rate_percent": cache_rate,
        "estimated_cost_usd": round(total_cost, 4),
        "breakdown": breakdown,
    }


def get_all_history() -> list[dict[str, Any]]:
    return [get_daily_summary(d) for d in sorted(_log.keys(), reverse=True)]
