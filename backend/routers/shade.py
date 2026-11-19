"""FastAPI router for Phase 7 shade computation endpoints."""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Optional

from fastapi import APIRouter, Depends, Request
from pydantic import BaseModel, Field, field_validator

from backend.config.cities import city_for_coordinate
from backend.redis_store import get_async_redis
from backend.shade.pipeline import Coordinate, compute_route_shade
from backend.shade.solar import compute_solar_position

router = APIRouter(prefix="/v1/shade", tags=["shade"])


class ShadeRouteRequest(BaseModel):
    coordinates: list[tuple[float, float]] = Field(
        description="List of [lat, lon] pairs forming the route",
        min_length=2,
    )
    datetime_utc: Optional[datetime] = Field(
        default=None,
        description="UTC datetime for shade computation. Defaults to now.",
    )

    @field_validator("coordinates")
    @classmethod
    def validate_coordinates(cls, value: list[tuple[float, float]]) -> list[tuple[float, float]]:
        if len(value) > 200:
            raise ValueError("Maximum 200 coordinates per request")
        for lat, lon in value:
            if not -90 <= lat <= 90 or not -180 <= lon <= 180:
                raise ValueError("Coordinates must be [lat, lon] pairs in valid ranges")
        return value


class SegmentShadeResponse(BaseModel):
    index: int
    shade_percent: float
    shade_source: str
    confidence: float
    building_shade_pct: float
    canopy_shade_pct: float
    shadow_polygon_geojson: Optional[str]


class ShadeRouteResponse(BaseModel):
    segments: list[SegmentShadeResponse]
    computed_at_utc: str
    solar_elevation_deg: float
    is_daylight: bool


class _InMemoryRedis:
    def __init__(self):
        self._store: dict[str, str] = {}

    async def get(self, key: str):
        return self._store.get(key)

    async def setex(self, key: str, seconds: int, value: str):
        del seconds
        self._store[key] = value


async def get_redis(request: Request):
    redis_client = getattr(request.app.state, "shade_redis", None)
    if redis_client is not None:
        return redis_client

    redis_client = await get_async_redis()
    if redis_client is None:
        redis_client = _InMemoryRedis()
    request.app.state.shade_redis = redis_client
    return redis_client


@router.post("/route", response_model=ShadeRouteResponse)
async def compute_shade_for_route(
    request: ShadeRouteRequest,
    redis=Depends(get_redis),
):
    dt = request.datetime_utc or datetime.now(timezone.utc)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    else:
        dt = dt.astimezone(timezone.utc)

    coords = [Coordinate(lat=c[0], lon=c[1]) for c in request.coordinates]
    solar = compute_solar_position(coords[0].lat, coords[0].lon, dt)
    # Without resolving a city, compute_route_shade()'s city_slug=None branch
    # short-circuits to a hardcoded shade_percent=0.0 for every segment,
    # regardless of location or time — this endpoint was never actually
    # computing real shade for any request. Resolve from the route's
    # midpoint (a route can cross a city boundary; the midpoint is a better
    # single-city guess than the first coordinate).
    mid = coords[len(coords) // 2]
    city = city_for_coordinate(mid.lat, mid.lon, enabled_only=True)
    results = await compute_route_shade(coords, dt, redis, city_slug=city.slug if city else None)

    return ShadeRouteResponse(
        segments=[
            SegmentShadeResponse(
                index=segment.index,
                shade_percent=segment.shade_percent,
                shade_source=segment.shade_source,
                confidence=segment.confidence,
                building_shade_pct=segment.building_shade_pct,
                canopy_shade_pct=segment.canopy_shade_pct,
                shadow_polygon_geojson=segment.shadow_polygon_geojson,
            )
            for segment in results
        ],
        computed_at_utc=dt.isoformat(),
        solar_elevation_deg=round(solar.elevation_deg, 2),
        is_daylight=solar.is_daylight,
    )
