"""Phase 4/5 platform endpoints for BrightMaps.

These endpoints expose the microclimate, time-optimization, global coverage,
and data-product surfaces described in the technical specification.
"""
from __future__ import annotations

from datetime import datetime, timezone
from typing import Optional

from fastapi import APIRouter, Query, Request
from pydantic import BaseModel, Field

from backend.approved_cities import (
    audit_city,
    build_pipeline_manifest,
    certification_for_point,
    list_approved_city_profiles,
)
from backend.city_coverage import coverage_profile_for_point, list_supported_cities, nearest_supported_city
from backend.deps import limiter
from backend.microclimate import score_route_microclimate
from backend.time_optimizer import compute_departure_windows
from backend.walk_score import compute_brightmaps_walk_score

router = APIRouter(prefix="/v1/platform", tags=["Platform"])


class RouteIntelligenceRequest(BaseModel):
    coordinates: list[list[float]] = Field(..., description="Route coordinates as [[lng, lat], ...]")
    depart_at: Optional[datetime] = None
    shade_percent: float = Field(default=50, ge=0, le=100)
    safety_percent: float = Field(default=75, ge=0, le=100)
    green_score: float = Field(default=0.55, ge=0, le=1)
    surface_score: float = Field(default=0.70, ge=0, le=1)
    aqi_score: float = Field(default=0.74, ge=0, le=1)
    elevation_gain_m: float = Field(default=0, ge=0)
    duration_min: float = Field(default=20, ge=0)
    lighting_score: float = Field(default=0.85, ge=0, le=1)


def _time_context(dt: datetime, lat: float, lng: float) -> str:
    from backend.solar import get_sun_position

    sun = get_sun_position(lat, lng, dt)
    return "night" if sun.get("elevation", 0) <= 0 else "day"


@router.get("/coverage/cities")
@limiter.limit("60/minute")
async def coverage_cities(request: Request, region: str | None = Query(default=None)):
    cities = list_supported_cities(region)
    return {
        "count": len(cities),
        "cities": cities,
        "spec_target": "92 cities at launch, 100+ city scale target",
    }


@router.get("/coverage/nearest")
@limiter.limit("120/minute")
async def coverage_nearest(request: Request, lat: float, lng: float):
    return coverage_profile_for_point(lat, lng)


@router.get("/approved-cities")
@limiter.limit("60/minute")
async def approved_cities(request: Request, region: str | None = Query(default=None)):
    cities = list_approved_city_profiles(region)
    return {
        "count": len(cities),
        "cities": cities,
        "policy": "Only certified approved cities can use shade for route ranking and segment coloring.",
    }


@router.get("/approved-cities/pipeline")
@limiter.limit("30/minute")
async def approved_city_pipeline(request: Request):
    return build_pipeline_manifest()


@router.get("/certification/nearest")
@limiter.limit("120/minute")
async def certification_nearest(request: Request, lat: float, lng: float):
    return certification_for_point(lat, lng)


@router.get("/certification/audit")
@limiter.limit("60/minute")
async def certification_audit(request: Request, city: str = Query(...)):
    return audit_city(city)


@router.post("/microclimate/route")
@limiter.limit("60/minute")
async def microclimate_route(request: Request, body: RouteIntelligenceRequest):
    when = body.depart_at or datetime.now(timezone.utc)
    return score_route_microclimate(
        body.coordinates,
        shade_percent=body.shade_percent,
        green_score=body.green_score,
        surface_score=body.surface_score,
        aqi_score=body.aqi_score,
        when=when,
    )


@router.post("/departure-windows")
@limiter.limit("60/minute")
async def departure_windows(request: Request, body: RouteIntelligenceRequest):
    when = body.depart_at or datetime.now(timezone.utc)
    micro = score_route_microclimate(
        body.coordinates,
        shade_percent=body.shade_percent,
        green_score=body.green_score,
        surface_score=body.surface_score,
        aqi_score=body.aqi_score,
        when=when,
    )
    return {
        "windows": compute_departure_windows(
            body.coordinates,
            base_time=when,
            duration_min=body.duration_min,
            shade_percent=body.shade_percent,
            safety_percent=body.safety_percent,
            elevation_gain_m=body.elevation_gain_m,
            microclimate=micro,
            lighting_score=body.lighting_score,
        ),
        "microclimate": micro,
    }


@router.post("/data-products/walk-score")
@limiter.limit("60/minute")
async def walk_score_product(request: Request, body: RouteIntelligenceRequest):
    when = body.depart_at or datetime.now(timezone.utc)
    micro = score_route_microclimate(
        body.coordinates,
        shade_percent=body.shade_percent,
        green_score=body.green_score,
        surface_score=body.surface_score,
        aqi_score=body.aqi_score,
        when=when,
    )
    lat = sum(point[1] for point in body.coordinates) / len(body.coordinates) if body.coordinates else 33.749
    lng = sum(point[0] for point in body.coordinates) / len(body.coordinates) if body.coordinates else -84.388
    route = {
        "shade_score": {"avg_shade_percent": body.shade_percent},
        "safety_score": body.safety_percent / 100,
        "surface_score": body.surface_score,
        "lighting_score": body.lighting_score,
        "traffic_speed_score": 0.72,
        "infra_coverage": 0.55,
        "aqi_score": body.aqi_score,
        "distance_m": max(1, body.duration_min * 80),
        "elevation": {"gain": body.elevation_gain_m, "loss": 0},
    }
    return {
        "walk_score": compute_brightmaps_walk_score(
            route,
            microclimate=micro,
            time_context=_time_context(when, lat, lng),
        ),
        "coverage": coverage_profile_for_point(lat, lng),
        "nearest_city": nearest_supported_city(lat, lng),
        "api_product": "BrightMaps Walk Score Data Suite",
    }


@router.get("/api-product")
@limiter.limit("60/minute")
async def api_product(request: Request):
    return {
        "name": "BrightMaps Pedestrian Intelligence API",
        "phase": "Phase 4/5",
        "available_products": [
            "Route microclimate score",
            "Optimal departure windows",
            "BrightMaps Walk Score",
            "Global city coverage metadata",
            "Multimodal pedestrian summaries",
        ],
        "b2b_verticals": ["real_estate", "tourism", "city_planning", "senior_living", "climate_resilience"],
        "coverage": {
            "launch_cities": len(list_supported_cities()),
            "scale_target": "100+ cities",
        },
    }
