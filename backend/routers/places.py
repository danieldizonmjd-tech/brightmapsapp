"""Places, geocoding, weather, MARTA, and config endpoints."""
import asyncio
import logging
import os

import httpx
from fastapi import APIRouter, Depends, Header, HTTPException, Request

from backend.config import GOOGLE_MAPS_API_KEY
from backend.deps import EffectiveTier, UserTier, get_effective_tier, get_user_tier, limiter, rate_limited, require_admin_key
from backend.field_mask_policy import PlaceDetailContext
from backend.firebase_auth import public_firebase_config
from backend.google_cache import cache_stats, cache_size, cache_purge_expired
from backend.google_environment import fetch_google_current_weather
from backend.places_service import (
    FieldMaskPolicy,
    VALID_PLACE_TYPES,
    fetch_place_detail,
    fetch_place_reviews,
    fetch_places_autocomplete,
    fetch_places_nearby,
    fetch_places_text_search,
    fetch_reverse_geocode,
)
from backend.api_tracker import APIProvider, track as track_api
from backend.usage_tracking import usage_snapshot
from backend.transit import fetch_marta_train_arrivals

router = APIRouter()
logger = logging.getLogger("brightmaps.places")


def detail_field_mask_policy(
    enriched: bool = False,
    context: str | None = None,
) -> FieldMaskPolicy:
    if enriched or context == PlaceDetailContext.PLACE_DETAIL_SCREEN.value:
        return FieldMaskPolicy.ENRICHED
    return FieldMaskPolicy.BASIC


@router.get("/places/nearby")
@limiter.limit("30/minute")
async def get_places_nearby(
    request: Request,
    lat: float,
    lng: float,
    radius: int = 1500,
    type: str = "restaurant",
    tier: UserTier = Depends(get_user_tier),
):
    """Proxy Google Places (New) Nearby Search with a constrained field mask."""
    if tier == UserTier.FREE:
        return {"places": []}
    if type not in VALID_PLACE_TYPES:
        raise HTTPException(400, f"Invalid place type. Allowed: {', '.join(sorted(VALID_PLACE_TYPES))}")
    try:
        places = await fetch_places_nearby(
            lat,
            lng,
            radius=radius,
            place_type=type,
            max_results=20,
            tier=tier.value,
        )
        return {"places": places}
    except ValueError as exc:
        raise HTTPException(400, str(exc))
    except Exception as exc:
        raise HTTPException(503, f"Places API error: {exc}")


@router.get("/weather")
async def get_weather(lat: float, lng: float, _rl: None = Depends(rate_limited(30))):
    """Get current conditions + hourly + daily forecast via Open-Meteo."""
    google_current_task = asyncio.create_task(fetch_google_current_weather(lat, lng))
    url = "https://api.open-meteo.com/v1/forecast"
    params = {
        "latitude": lat,
        "longitude": lng,
        "current": "temperature_2m,apparent_temperature,uv_index,cloud_cover,precipitation,wind_speed_10m,weather_code,relative_humidity_2m,is_day",
        "hourly": "temperature_2m,weather_code,precipitation_probability,wind_speed_10m",
        "daily": "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset,uv_index_max",
        "temperature_unit": "fahrenheit",
        "wind_speed_unit": "mph",
        "timezone": "auto",
        "forecast_days": 7,
        "forecast_hours": 24,
    }
    try:
        track_api(APIProvider.WEATHER, tier="system")
        track_api(APIProvider.UV_INDEX, tier="system")
        async with httpx.AsyncClient() as client:
            resp = await client.get(url, params=params, timeout=8)
            resp.raise_for_status()
            data = resp.json()
            current = data.get("current", {})
            google_current = await google_current_task
            if google_current:
                current.update({
                    "temperature_2m": google_current["temp_f"],
                    "apparent_temperature": google_current["feels_like_f"],
                    "uv_index": google_current["uv_index"],
                    "weather_code": google_current["weather_code"],
                    "relative_humidity_2m": google_current.get("humidity") or current.get("relative_humidity_2m"),
                    "cloud_cover": google_current.get("cloud_cover") or current.get("cloud_cover"),
                    "is_day": google_current["is_day"],
                })
            hourly = data.get("hourly", {})
            daily = data.get("daily", {})

            # Build hourly array (next 24h)
            hourly_list = []
            h_times = hourly.get("time", [])
            h_temps = hourly.get("temperature_2m", [])
            h_codes = hourly.get("weather_code", [])
            h_precip = hourly.get("precipitation_probability", [])
            h_wind = hourly.get("wind_speed_10m", [])
            for i in range(min(24, len(h_times))):
                hourly_list.append({
                    "time": h_times[i] if i < len(h_times) else None,
                    "temp_f": h_temps[i] if i < len(h_temps) else None,
                    "weather_code": h_codes[i] if i < len(h_codes) else None,
                    "precip_pct": h_precip[i] if i < len(h_precip) else None,
                    "wind_mph": h_wind[i] if i < len(h_wind) else None,
                })

            # Build daily array (7 days)
            daily_list = []
            d_times = daily.get("time", [])
            d_max = daily.get("temperature_2m_max", [])
            d_min = daily.get("temperature_2m_min", [])
            d_codes = daily.get("weather_code", [])
            d_precip = daily.get("precipitation_probability_max", [])
            d_sunrise = daily.get("sunrise", [])
            d_sunset = daily.get("sunset", [])
            d_uv = daily.get("uv_index_max", [])
            for i in range(min(7, len(d_times))):
                daily_list.append({
                    "date": d_times[i] if i < len(d_times) else None,
                    "high_f": d_max[i] if i < len(d_max) else None,
                    "low_f": d_min[i] if i < len(d_min) else None,
                    "weather_code": d_codes[i] if i < len(d_codes) else None,
                    "precip_pct": d_precip[i] if i < len(d_precip) else None,
                    "sunrise": d_sunrise[i] if i < len(d_sunrise) else None,
                    "sunset": d_sunset[i] if i < len(d_sunset) else None,
                    "uv_max": d_uv[i] if i < len(d_uv) else None,
                })

            return {
                "temp_f": current.get("temperature_2m"),
                "feels_like_f": current.get("apparent_temperature"),
                "uv_index": current.get("uv_index"),
                "cloud_cover": current.get("cloud_cover"),
                "precip_mm": current.get("precipitation"),
                "wind_mph": current.get("wind_speed_10m"),
                "weather_code": current.get("weather_code"),
                "humidity": current.get("relative_humidity_2m"),
                "is_day": current.get("is_day"),
                "source": google_current.get("source") if google_current else "open_meteo",
                "hourly": hourly_list,
                "daily": daily_list,
            }
    except Exception:
        google_current = await google_current_task
        return google_current or {}


@router.get("/marta/trains")
async def get_marta_trains(_rl: None = Depends(rate_limited(30))):
    """Proxy for MARTA Real-Time Train API."""
    return await fetch_marta_train_arrivals()


@router.get("/config")
async def get_config(_rl: None = Depends(rate_limited(100))):
    """Get public application configuration for the frontend."""
    cfg = {
        "map_provider": "google",
        "firebase": public_firebase_config(),
    }
    # Never expose the server credential. The browser key must be a separate
    # Maps JavaScript key restricted to BrightMaps web origins.
    browser_key = os.getenv("GOOGLE_MAPS_BROWSER_KEY", "").strip()
    if browser_key:
        cfg["googleMapsApiKey"] = browser_key
    return cfg


@router.get("/cache-stats")
async def get_cache_stats(
    x_admin_key: str | None = Header(default=None, alias="X-Admin-Key"),
    _rl: None = Depends(rate_limited(60)),
):
    """Return Google API cache hit/miss/eviction stats."""
    await require_admin_key(x_admin_key)
    purged = cache_purge_expired()
    stats = cache_stats()
    stats["size"] = cache_size()
    stats["purged_this_call"] = purged
    return stats


@router.get("/places/autocomplete")
@limiter.limit("60/minute")
async def places_autocomplete(
    request: Request,
    q: str,
    lat: float,
    lng: float,
    radius: int = 10000,
    types: str | None = None,
    session_token: str | None = None,
    tier: EffectiveTier = Depends(get_effective_tier),
):
    """Google Places (New) autocomplete with short-term cache and session-token passthrough."""
    # Use the effective tier so 7-day-trial users (Pro access) get Google Places,
    # not just paid subscribers. get_user_tier ignores the trial header.
    if tier == EffectiveTier.FREE:
        return {"predictions": []}
    # Match the iOS trigger threshold (2 chars). A higher floor here silently
    # forced the client to fall back to MKLocalSearch on 2-char queries.
    if not q or len(q.strip()) < 2:
        return {"predictions": []}
    # Parse comma-separated place types from the caller (e.g. "gas_station,cafe")
    parsed_types = (
        [t.strip() for t in types.split(",") if t.strip()]
        if types
        else None
    )
    try:
        results = await fetch_places_autocomplete(
            q.strip(),
            lat,
            lng,
            radius=radius,
            session_token=session_token,
            included_types=parsed_types,
            tier=tier.value,
        )
        return {"predictions": results}
    except Exception as exc:
        raise HTTPException(503, f"Autocomplete error: {exc}")


@router.get("/places/details")
@limiter.limit("30/minute")
async def places_detail(
    request: Request,
    place_id: str,
    lat: float = 0,
    lng: float = 0,
    session_token: str | None = None,
    policy: FieldMaskPolicy = Depends(detail_field_mask_policy),
    tier: UserTier = Depends(get_user_tier),
):
    """Google Places (New) place detail with explicit BASIC vs ENRICHED masking."""
    if tier == UserTier.FREE:
        raise HTTPException(403, "Google place details are paid tier only.")
    result = await fetch_place_detail(
        place_id,
        origin_lat=lat,
        origin_lng=lng,
        session_token=session_token,
        policy=policy,
        tier=tier.value,
    )
    if not result:
        raise HTTPException(404, "Place not found")
    return result


@router.get("/places/detail/{place_id:path}")
@limiter.limit("30/minute")
async def places_detail_legacy(
    request: Request,
    place_id: str,
    lat: float = 0,
    lng: float = 0,
    session_token: str | None = None,
    policy: FieldMaskPolicy = Depends(detail_field_mask_policy),
    tier: UserTier = Depends(get_user_tier),
):
    return await places_detail(
        request=request,
        place_id=place_id,
        lat=lat,
        lng=lng,
        session_token=session_token,
        policy=policy,
        tier=tier,
    )


@router.get("/places/reviews")
@limiter.limit("30/minute")
async def places_reviews(
    request: Request,
    place_id: str,
):
    """Photos and written reviews are intentionally excluded from both tiers."""
    return await fetch_place_reviews(place_id)


@router.get("/geocode/reverse")
@limiter.limit("60/minute")
async def reverse_geocode(
    request: Request,
    lat: float,
    lng: float,
    tier: UserTier = Depends(get_user_tier),
):
    """Reverse geocode with 4-decimal cache-key rounding to absorb GPS jitter."""
    if tier == UserTier.FREE:
        return {"formatted_address": "", "street_address": "", "address_components": []}
    return await fetch_reverse_geocode(lat, lng, tier=tier.value)


@router.get("/places/search")
@limiter.limit("30/minute")
async def places_text_search(
    request: Request,
    q: str,
    lat: float,
    lng: float,
    radius: int = 5000,
    limit: int = 20,
    tier: UserTier = Depends(get_user_tier),
):
    """Compatibility text-search route backed by the same autocomplete pipeline."""
    if tier == UserTier.FREE:
        return {"places": []}
    if not q:
        return {"places": []}
    try:
        results = await fetch_places_text_search(
            q,
            lat,
            lng,
            radius=radius,
            max_results=min(limit, 40),
            tier=tier.value,
        )
        return {"places": results}
    except Exception as exc:
        raise HTTPException(503, f"Search error: {exc}")


@router.get("/admin/usage")
async def admin_usage_api(
    x_admin_key: str | None = Header(default=None, alias="X-Admin-Key"),
    _rl: None = Depends(rate_limited(60)),
):
    await require_admin_key(x_admin_key)
    return usage_snapshot()
