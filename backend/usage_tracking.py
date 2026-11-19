"""Compatibility wrapper around unified API usage tracking."""
from __future__ import annotations

from typing import Any

from fastapi import APIRouter, Depends, Header

from backend.api_tracker import APIProvider, get_all_history, get_daily_summary, track as track_api
from backend.deps import require_admin_key


async def _admin(x_admin_key: str | None = Header(default=None, alias="X-Admin-Key")) -> None:
    await require_admin_key(x_admin_key)


router = APIRouter(prefix="/admin", dependencies=[Depends(_admin)])

_LEGACY_PROVIDER_MAP: dict[str, APIProvider] = {
    "places_autocomplete": APIProvider.GOOGLE_PLACES_AUTOCOMPLETE,
    "places_details_basic": APIProvider.GOOGLE_PLACES_DETAILS_BASIC,
    "places_details_contact": APIProvider.GOOGLE_PLACES_DETAILS_CONTACT,
    "places_details_atmosphere": APIProvider.GOOGLE_PLACES_DETAILS_ATMOSPHERE,
    "places_nearby_search": APIProvider.GOOGLE_PLACES_NEARBY,
    "places_text_search": APIProvider.GOOGLE_PLACES_TEXT_SEARCH,
    "geocode": APIProvider.GOOGLE_GEOCODE,
    "places_details_cache_hit": APIProvider.CACHE_HIT,
    "places_details_api_call": APIProvider.GOOGLE_PLACES_DETAILS_CONTACT,
}


def track(endpoint: str, tier: str = "paid") -> None:
    provider = _LEGACY_PROVIDER_MAP.get(endpoint)
    if provider is not None:
        track_api(provider, tier=tier)


def usage_snapshot() -> dict[str, Any]:
    summary = get_daily_summary()
    calls_by_endpoint = {
        provider: data["calls"]
        for provider, data in summary["breakdown"].items()
    }
    return {
        **summary,
        "calls_by_endpoint": calls_by_endpoint,
        "total_calls_today": summary["total_api_calls"] + summary["total_cache_hits"],
        "history": get_all_history(),
    }


@router.get("/usage")
async def get_usage():
    return usage_snapshot()
