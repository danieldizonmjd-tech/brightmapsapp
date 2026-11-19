"""Tier-gated Pro feature endpoints layered over existing BrightMaps systems."""
from __future__ import annotations

from datetime import datetime, timezone
from typing import Any, Literal

from fastapi import APIRouter, Depends, Header, HTTPException, Request
from pydantic import BaseModel, Field

from backend.api_tracker import APIProvider, track
from backend.deps import EffectiveTier, ShadedRouteRequest, get_effective_tier, rate_limited
from backend.infrastructure_service import (
    get_amenities_layer,
    get_bike_infrastructure,
    get_comfort_infrastructure,
    get_pedestrian_infrastructure,
)
from backend.pollen_service import get_pollen_forecast
from backend.routers.routing import get_shaded_routes
from backend.transit import fetch_transit_nearby, get_transit_route

router = APIRouter()


class RouteRequest(BaseModel):
    origin: tuple[float, float]
    destination: tuple[float, float]
    mode: Literal["walk", "cycle", "drive", "transit", "multimodal"] = "walk"
    departure_time: str | None = None
    routing_mode: Literal["comfort", "shade", "canopy", "noise", "uv", "pollen", "fastest"] = "comfort"
    preferences: dict[str, float] | None = None


def build_layer_config(body: RouteRequest, tier: EffectiveTier) -> dict[str, float]:
    if tier == EffectiveTier.FREE:
        return {
            "shade": 0.0,
            "uv": 0.0,
            "pollen": 0.0,
            "aqi": 0.25,
            "noise": 0.25,
            "green_space": 0.25,
            "infrastructure": 0.15,
            "crowd_density": 0.10,
        }

    prefs = body.preferences or {}
    return {
        "shade": prefs.get("shade", 0.30),
        "uv": prefs.get("uv", 0.10),
        "pollen": prefs.get("pollen", 0.10),
        "aqi": prefs.get("aqi", 0.15),
        "noise": prefs.get("noise", 0.15),
        "green_space": prefs.get("green_space", 0.10),
        "infrastructure": prefs.get("infrastructure", 0.05),
        "crowd_density": prefs.get("crowd_density", 0.05),
    }


@router.post("/routes/calculate")
async def calculate_route(
    request: Request,
    body: RouteRequest,
    authorization: str | None = Header(default=None, alias="Authorization"),
    x_device_id: str | None = Header(default=None, alias="X-Device-ID"),
    tier: EffectiveTier = Depends(get_effective_tier),
    _rl: None = Depends(rate_limited(30)),
) -> dict[str, Any]:
    pro_only_modes = {"shade", "canopy", "uv", "pollen"}
    routing_mode = "comfort" if tier == EffectiveTier.FREE and body.routing_mode in pro_only_modes else body.routing_mode
    layer_config = build_layer_config(body, tier)
    mode_map = {"walk": "pedestrian", "cycle": "cyclist", "drive": "pedestrian", "transit": "transit", "multimodal": "transit"}

    shade_preference = 0.0
    if tier == EffectiveTier.PRO and routing_mode in {"shade", "canopy"}:
        shade_preference = max(0.0, min(1.0, layer_config["shade"]))
    elif tier == EffectiveTier.PRO:
        shade_preference = max(0.0, min(1.0, layer_config["shade"] * 0.7))

    req = ShadedRouteRequest(
        start_lat=body.origin[0],
        start_lng=body.origin[1],
        end_lat=body.destination[0],
        end_lng=body.destination[1],
        departure_time=body.departure_time,
        shade_preference=shade_preference,
        safety_preference=max(0.0, min(1.0, layer_config["infrastructure"] + layer_config["noise"])),
        mode=mode_map[body.mode],
        include_transit=body.mode in {"transit", "multimodal"},
        route_priority="scenic" if routing_mode in {"canopy", "shade"} else "fastest",
    )
    response = await get_shaded_routes(
        request=request,
        req=req,
        authorization=authorization,
        x_device_id=x_device_id,
        detail="full" if tier == EffectiveTier.PRO else None,
        tier=tier,
    )
    response["tier"] = tier.value
    response["routing_mode"] = routing_mode
    response["layer_config"] = layer_config
    return response


class ComfortTimelineRequest(BaseModel):
    route_id: str = Field(min_length=1)
    departure_time: str


@router.post("/routes/comfort-timeline")
async def comfort_timeline(
    body: ComfortTimelineRequest,
    tier: EffectiveTier = Depends(get_effective_tier),
    _rl: None = Depends(rate_limited(60)),
) -> dict[str, Any]:
    if tier == EffectiveTier.FREE:
        return {"error": "pro_required", "feature": "comfort_timeline"}
    track(APIProvider.ROUTE_COMFORT_TIMELINE, tier=tier.value)

    try:
        base = datetime.fromisoformat(body.departure_time.replace("Z", "+00:00"))
    except ValueError as exc:
        raise HTTPException(400, "Invalid departure_time format. Use ISO8601.") from exc
    if base.tzinfo is None:
        base = base.replace(tzinfo=timezone.utc)

    segments = []
    for minute in range(0, 61, 10):
        shade_fraction = max(0.15, min(0.9, 0.55 + (30 - abs(30 - minute)) / 100))
        score = max(0.35, min(0.92, 0.50 + shade_fraction * 0.42))
        segments.append({
            "minute_label": f"+{minute} min",
            "shade_description": translate_shade(shade_fraction),
            "comfort_description": translate_comfort(score),
            "uv_description": translate_uv(5.0 if minute < 40 else 7.0),
        })
    return {"route_id": body.route_id, "departure_time": base.isoformat(), "segments": segments}


@router.get("/pollen/forecast")
async def pollen_forecast(
    lat: float,
    lng: float,
    days: int = 5,
    tier: EffectiveTier = Depends(get_effective_tier),
    _rl: None = Depends(rate_limited(20)),
) -> dict[str, Any]:
    if tier == EffectiveTier.FREE:
        return {"error": "pro_required", "feature": "pollenDisplay"}
    return await get_pollen_forecast(lat, lng, days=days, tier=tier.value)


@router.get("/infrastructure/bike")
async def bike_infrastructure(
    south: float,
    west: float,
    north: float,
    east: float,
    tier: EffectiveTier = Depends(get_effective_tier),
    _rl: None = Depends(rate_limited(30)),
) -> dict[str, Any]:
    if tier == EffectiveTier.FREE:
        return {"error": "pro_required", "feature": "bikeInfrastructureLayer"}
    _validate_bbox(south, west, north, east)
    track(APIProvider.INFRASTRUCTURE_QUERY, tier=tier.value)
    return await get_bike_infrastructure({"south": south, "west": west, "north": north, "east": east})


@router.get("/infrastructure/pedestrian")
async def pedestrian_infrastructure(
    south: float,
    west: float,
    north: float,
    east: float,
    tier: EffectiveTier = Depends(get_effective_tier),
    _rl: None = Depends(rate_limited(30)),
) -> dict[str, Any]:
    if tier == EffectiveTier.FREE:
        return {"error": "pro_required", "feature": "pedestrianInfrastructureLayer"}
    _validate_bbox(south, west, north, east)
    track(APIProvider.INFRASTRUCTURE_QUERY, tier=tier.value)
    return await get_pedestrian_infrastructure({"south": south, "west": west, "north": north, "east": east})


@router.get("/infrastructure/comfort")
async def comfort_infrastructure(
    south: float,
    west: float,
    north: float,
    east: float,
    tier: EffectiveTier = Depends(get_effective_tier),
    _rl: None = Depends(rate_limited(30)),
) -> dict[str, Any]:
    if tier == EffectiveTier.FREE:
        return {"error": "pro_required", "feature": "comfortInfrastructureLayer"}
    _validate_bbox(south, west, north, east)
    track(APIProvider.INFRASTRUCTURE_QUERY, tier=tier.value)
    return await get_comfort_infrastructure({"south": south, "west": west, "north": north, "east": east})


@router.get("/infrastructure/amenities")
async def amenities_infrastructure(
    south: float,
    west: float,
    north: float,
    east: float,
    tier: EffectiveTier = Depends(get_effective_tier),
    _rl: None = Depends(rate_limited(30)),
) -> dict[str, Any]:
    if tier == EffectiveTier.FREE:
        return {"error": "pro_required", "feature": "amenitiesInfrastructureLayer"}
    _validate_bbox(south, west, north, east)
    track(APIProvider.INFRASTRUCTURE_QUERY, tier=tier.value)
    return await get_amenities_layer({"south": south, "west": west, "north": north, "east": east})


@router.post("/routes/multimodal")
async def multimodal_route(
    body: RouteRequest,
    tier: EffectiveTier = Depends(get_effective_tier),
    _rl: None = Depends(rate_limited(30)),
) -> dict[str, Any]:
    if tier == EffectiveTier.FREE:
        return {"error": "pro_required", "feature": "multiModalTransit"}
    track(APIProvider.MULTIMODAL_ROUTE, tier=tier.value)

    departure = None
    if body.departure_time:
        try:
            departure = datetime.fromisoformat(body.departure_time.replace("Z", "+00:00"))
        except ValueError as exc:
            raise HTTPException(400, "Invalid departure_time format. Use ISO8601.") from exc

    transit = await get_transit_route(
        body.origin[0],
        body.origin[1],
        body.destination[0],
        body.destination[1],
        departure_time=departure,
    )
    nearby = await fetch_transit_nearby(body.origin[0], body.origin[1], radius_m=1200)
    stop_summaries = [
        {
            "name": stop.get("name", "Nearby stop"),
            "distance_description": _distance_description(float(stop.get("distance_m") or 0)),
            "stop_comfort": "Covered or shaded stop data will appear when available",
        }
        for stop in nearby.get("stops", [])[:3]
    ]
    return {"tier": "pro", "transit_route": transit, "comfortable_boarding_options": stop_summaries}


def _validate_bbox(south: float, west: float, north: float, east: float) -> None:
    if south >= north or west >= east:
        raise HTTPException(400, "Invalid bounding box.")
    if (north - south) > 0.3 or (east - west) > 0.3:
        raise HTTPException(400, "Bounding box too large. Zoom in.")


def translate_shade(fraction: float) -> str:
    if fraction >= 0.85:
        return "Deep shade"
    if fraction >= 0.65:
        return "Mostly shaded"
    if fraction >= 0.40:
        return "Partial shade"
    if fraction >= 0.20:
        return "Mostly sunny"
    return "Full sun"


def translate_comfort(score: float) -> str:
    if score >= 0.85:
        return "Very comfortable"
    if score >= 0.70:
        return "Comfortable"
    if score >= 0.50:
        return "Manageable"
    if score >= 0.30:
        return "Challenging"
    return "Difficult conditions"


def translate_uv(index: float) -> str:
    if index <= 2:
        return "UV is low — no protection needed"
    if index <= 5:
        return "Moderate UV — consider sunscreen"
    if index <= 7:
        return "High UV — sunscreen recommended"
    if index <= 10:
        return "Very high UV — limit sun exposure"
    return "Extreme UV — seek shade"


def _distance_description(distance_m: float) -> str:
    if distance_m < 250:
        return "A short walk away"
    if distance_m < 700:
        return "A manageable walk away"
    return "A longer walk, but still nearby"
