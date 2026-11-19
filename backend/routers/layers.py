"""Map layer endpoints — shadows, bike infra, transit, crime."""
import asyncio
import logging
from datetime import datetime, timezone, date as date_type
from typing import Optional, List

from fastapi import APIRouter, Depends, HTTPException, Request
from pydantic import BaseModel, Field
from cachetools import TTLCache
from shapely.geometry import Point

logger = logging.getLogger("brightmaps.layers")

from backend.deps import limiter, rate_limited
from backend.buildings import fetch_buildings, fetch_buildings_corridor
from backend.shadow import compute_shadow_map, get_hourly_shade_forecast, get_shadow_union_geometry
from backend.bike_infra import fetch_bike_infrastructure
from backend.transit import fetch_transit_nearby
from backend.safety import generate_crime_heatmap, get_crime_points_for_map
from backend.safety_scorer import score_route_safety
from backend.noise_scorer import score_route_noise
from backend.trees import fetch_tree_canopy, fetch_tree_canopy_corridor
from backend.shade_scorer import ShadeScorer
from backend.green_scorer import score_route_green
from backend.aqi_scorer import AQIScorer
from backend.google_environment import fetch_google_air_quality
from backend.solar import get_sun_position
from backend.rest_stops import fetch_rest_stops_for_route, fetch_rest_stops_nearby
from backend.redis_store import async_get_json, async_set_json

router = APIRouter()
_comfort_canvas_cache: TTLCache = TTLCache(maxsize=64, ttl=900)


# ── Request Models ─────────────────────────────────────────────────────────────

class ShadeForecastRequest(BaseModel):
    """Request body for shade forecast endpoint."""
    route_coords: List[List[float]] = Field(
        ...,
        description="Route coordinates as [[lng, lat], ...]",
        min_length=2,
    )
    date: str = Field(
        ...,
        description="Date for forecast in ISO8601 format (e.g., '2026-04-16')",
    )


class ShadeRouteScoreRequest(BaseModel):
    """Request body for route shade scoring endpoint."""
    route_coords: List[List[float]] = Field(
        ...,
        description="Route coordinates as [[lng, lat], ...]",
        min_length=2,
    )
    time: Optional[str] = Field(
        None,
        description="Time for scoring in ISO8601 format. Defaults to now.",
    )


class NoiseScoreRequest(BaseModel):
    """Request body for noise scoring endpoint."""
    route_coords: List[List[float]] = Field(
        ...,
        description="Route coordinates as [[lng, lat], ...] array",
        min_length=2,
    )
    time: Optional[str] = Field(
        default=None,
        description="ISO8601 timestamp for time-of-day adjustments (defaults to now)",
    )


class AQILocationRequest(BaseModel):
    """Request for AQI at a single location."""
    lat: float = Field(..., ge=-90, le=90)
    lng: float = Field(..., ge=-180, le=180)


class AQIRouteRequest(BaseModel):
    """Request for AQI along a route."""
    route_coords: List[List[float]] = Field(
        ...,
        min_length=2,
        description="List of [lng, lat] coordinates defining the route",
    )


class GreenScoreRequest(BaseModel):
    """Request body for green score endpoint."""
    route_coords: List[List[float]] = Field(
        ...,
        description="Route coordinates as [[lng, lat], ...]",
        min_length=2,
    )


class RestStopsRouteRequest(BaseModel):
    """Request body for route rest-stop intelligence."""
    route_coords: List[List[float]] = Field(
        ...,
        min_length=2,
        description="Route coordinates as [[lng, lat], ...]",
    )
    buffer_m: float = Field(
        default=90.0,
        ge=30.0,
        le=250.0,
        description="Route corridor half-width in metres.",
    )
    limit: int = Field(default=40, ge=1, le=80)


class SafetyScoreRequest(BaseModel):
    """Request body for safety score endpoint."""
    route_coords: List[List[float]] = Field(
        ...,
        description="Route coordinates as [[lng, lat], ...]",
        min_length=2,
    )
    time: Optional[str] = Field(
        None,
        description="ISO8601 timestamp for time-aware scoring (lighting, crime patterns). Defaults to now.",
    )
    safety_preference: float = Field(
        0.5,
        ge=0.0,
        le=1.0,
        description="Weight for safety scoring (0-1). Higher values weight crime data more heavily.",
    )


def _parse_iso_dt(value: Optional[str]) -> datetime:
    if value:
        try:
            value = value.replace("Z", "+00:00")
            dt = datetime.fromisoformat(value)
            if dt.tzinfo is None:
                dt = dt.replace(tzinfo=timezone.utc)
            return dt
        except ValueError:
            raise HTTPException(400, "Invalid time format. Use ISO8601.")
    return datetime.now(timezone.utc)


def _comfort_canvas_cache_key(
    south: float,
    west: float,
    north: float,
    east: float,
    resolution: int,
    dt: datetime,
) -> str:
    bucket_minute = (dt.minute // 15) * 15
    return "|".join([
        f"{round(south, 4)}",
        f"{round(west, 4)}",
        f"{round(north, 4)}",
        f"{round(east, 4)}",
        str(resolution),
        dt.strftime(f"%Y-%m-%dT%H:{bucket_minute:02d}"),
    ])


@router.get("/shadow-map")
async def get_shadow_map(
    request: Request,
    south: float,
    west: float,
    north: float,
    east: float,
    time: Optional[str] = None,
    _rl: None = Depends(rate_limited(20)),
):
    """Get shadow polygons for a map area at a given time."""
    dt = _parse_iso_dt(time)

    if (north - south) > 0.3 or (east - west) > 0.3:
        raise HTTPException(400, "Bounding box too large. Zoom in for shadow data.")

    try:
        buildings, trees = await asyncio.wait_for(
            asyncio.gather(
                fetch_buildings(south, west, north, east),
                fetch_tree_canopy(south, west, north, east),
            ),
            timeout=38,
        )
    except asyncio.TimeoutError:
        logger.warning("Shadow-map spatial layer fetch timed out; returning empty")
        buildings, trees = [], []
    center_lat = (south + north) / 2
    center_lng = (west + east) / 2

    result = compute_shadow_map(buildings, center_lat, center_lng, dt, trees=trees, bbox=(south, west, north, east))
    logger.info(
        "Shadow map: %d buildings, %d trees, bbox=%.3f,%.3f-%.3f,%.3f",
        len(buildings),
        len(trees),
        south,
        west,
        north,
        east,
    )
    return result


@router.get("/comfort-canvas")
async def get_comfort_canvas(
    request: Request,
    south: float,
    west: float,
    north: float,
    east: float,
    time: Optional[str] = None,
    resolution: int = 50,
    _rl: None = Depends(rate_limited(15)),
):
    """Return a lightweight comfort grid for the visible map region."""
    if (north - south) > 0.3 or (east - west) > 0.3:
        raise HTTPException(400, "Bounding box too large. Zoom in for comfort data.")
    if resolution < 12 or resolution > 80:
        raise HTTPException(400, "Resolution must be between 12 and 80.")

    dt = _parse_iso_dt(time)
    cache_key = _comfort_canvas_cache_key(south, west, north, east, resolution, dt)
    cached = _comfort_canvas_cache.get(cache_key)
    if cached is not None:
        return cached
    redis_cached = await async_get_json("comfort_canvas", cache_key)
    if isinstance(redis_cached, dict):
        _comfort_canvas_cache[cache_key] = redis_cached
        return redis_cached

    try:
        buildings, trees = await asyncio.wait_for(
            asyncio.gather(
                fetch_buildings(south, west, north, east),
                fetch_tree_canopy(south, west, north, east),
            ),
            timeout=38,
        )
    except asyncio.TimeoutError:
        logger.warning("Comfort-canvas spatial layer fetch timed out; returning empty")
        buildings, trees = [], []
    center_lat = (south + north) / 2
    center_lng = (west + east) / 2
    sun = get_sun_position(center_lat, center_lng, dt)
    shadow_geom = get_shadow_union_geometry(
        buildings, center_lat, center_lng, dt, trees=trees, bbox=(south, west, north, east)
    )

    daylight_intensity = max(0.0, min(1.0, sun["elevation"] / 70.0))
    lat_step = (north - south) / resolution
    lng_step = (east - west) / resolution
    cells = []

    for row in range(resolution):
        lat = south + (row + 0.5) * lat_step
        for col in range(resolution):
            lng = west + (col + 0.5) * lng_step
            in_shadow = bool(shadow_geom and shadow_geom.contains(Point(lng, lat)))
            shade = 1.0 if in_shadow else 0.0
            sun_exposure = 1.0 - shade
            comfort = 0.72 * shade + 0.28 * (1.0 - daylight_intensity * sun_exposure)
            cells.append({
                "row": row,
                "col": col,
                "lat": lat,
                "lng": lng,
                "shade": round(shade, 3),
                "sun_exposure": round(sun_exposure, 3),
                "comfort": round(max(0.0, min(1.0, comfort)), 3),
            })

    result = {
        "bbox": {
            "south": south,
            "west": west,
            "north": north,
            "east": east,
        },
        "resolution": resolution,
        "sun_position": sun,
        "daylight_intensity": round(daylight_intensity, 3),
        "generated_at": dt.isoformat(),
        "cells": cells,
    }
    _comfort_canvas_cache[cache_key] = result
    await async_set_json("comfort_canvas", cache_key, result, 900)
    logger.info(
        "Comfort canvas: %d buildings, %d trees, resolution=%d, bbox=%.3f,%.3f-%.3f,%.3f",
        len(buildings),
        len(trees),
        resolution,
        south,
        west,
        north,
        east,
    )
    return result


@router.get("/bike-infra")
async def get_bike_infra(
    south: float,
    west: float,
    north: float,
    east: float,
    _rl: None = Depends(rate_limited(30)),
):
    """Get cycling infrastructure for a map area."""
    if (north - south) > 0.3 or (east - west) > 0.3:
        raise HTTPException(400, "Bounding box too large. Zoom in.")

    return await fetch_bike_infrastructure(south, west, north, east)


@router.get("/transit-nearby")
async def get_transit_nearby(
    lat: float,
    lng: float,
    radius: int = 1000,
    _rl: None = Depends(rate_limited(30)),
):
    """Get nearby transit stops."""
    if radius > 5000:
        raise HTTPException(400, "Radius too large. Max 5000m.")

    return await fetch_transit_nearby(lat, lng, radius)


@router.get("/crime-heatmap")
async def get_crime_heatmap(
    south: float,
    west: float,
    north: float,
    east: float,
    _rl: None = Depends(rate_limited(30)),
):
    """Get crime heatmap grid and hotspots for a map area."""
    if (north - south) > 0.3 or (east - west) > 0.3:
        raise HTTPException(400, "Bounding box too large.")

    return await generate_crime_heatmap(south, west, north, east)


@router.get("/crime-points")
async def get_crime_points(
    south: float,
    west: float,
    north: float,
    east: float,
    _rl: None = Depends(rate_limited(30)),
):
    """Get individual crime incident points for map display."""
    if (north - south) > 0.3 or (east - west) > 0.3:
        raise HTTPException(400, "Bounding box too large.")

    points = await get_crime_points_for_map(south, west, north, east)
    return {"points": points}


@router.get("/tree-canopy")
async def get_tree_canopy(
    south: float,
    west: float,
    north: float,
    east: float,
    _rl: None = Depends(rate_limited(30)),
):
    """Get tree canopy data (individual trees + tree rows) for a map area."""
    if (north - south) > 0.3 or (east - west) > 0.3:
        raise HTTPException(400, "Bounding box too large. Zoom in.")

    return await fetch_tree_canopy(south, west, north, east)


# ── Air Quality Index Endpoints ────────────────────────────────────────────────

_aqi_scorer = AQIScorer()


@router.get("/aqi")
@limiter.limit("20/minute")
async def get_aqi_location(
    request: Request,
    lat: float,
    lng: float,
):
    """
    Get air quality index for a specific location.
    
    Uses Google Maps Air Quality API for live AQI. BrightMaps does not
    substitute estimated AQI when Google live AQI is unavailable.
    
    Returns:
        - aqi: EPA AQI value (0-500)
        - aqi_score: Normalized score (0.0 = hazardous, 1.0 = good)
        - label: EPA category label
        - pedestrian_label: Adjusted warning for active pedestrians
        - pm25, pm10, o3: Pollutant concentrations if available
        - confidence: Data quality indicator (0.0-1.0)
    """
    if not (-90 <= lat <= 90) or not (-180 <= lng <= 180):
        raise HTTPException(400, "Invalid coordinates.")
    
    google_aqi = await fetch_google_air_quality(lat, lng)
    if google_aqi:
        return {
            "aqi": google_aqi["aqi"],
            "aqi_score": google_aqi["aqi_score"],
            "label": google_aqi["label"],
            "pedestrian_label": google_aqi["pedestrian_label"],
            "pm25": google_aqi.get("pm25"),
            "pm10": google_aqi.get("pm10"),
            "o3": google_aqi.get("o3"),
            "confidence": google_aqi["confidence"],
            "data_age_minutes": 0,
            "stations_used": None,
            "nearest_station_km": None,
            "source": google_aqi["source"],
            "dominant_pollutant": google_aqi.get("dominant_pollutant"),
            "health_recommendations": google_aqi.get("health_recommendations", {}),
        }

    raise HTTPException(503, "Google Air Quality data is temporarily unavailable for this location.")


@router.post("/aqi")
@limiter.limit("20/minute")
async def post_aqi(
    request: Request,
    body: AQILocationRequest = None,
    route_body: AQIRouteRequest = None,
):
    """
    Get AQI for a location (POST with lat/lng) or route (POST with route_coords).
    
    For location requests: {"lat": 33.749, "lng": -84.388}
    For route requests: {"route_coords": [[lng,lat], [lng,lat], ...]}
    """
    # Parse the raw body to determine request type
    import json
    raw_body = await request.body()
    try:
        data = json.loads(raw_body)
    except json.JSONDecodeError:
        raise HTTPException(400, "Invalid JSON body.")
    
    if "route_coords" in data:
        # Route scoring request
        route_coords = data["route_coords"]
        if not isinstance(route_coords, list) or len(route_coords) < 2:
            raise HTTPException(400, "route_coords must be a list of at least 2 [lng, lat] pairs.")
        
        result = await _aqi_scorer.score_route(route_coords)
        return result
    
    elif "lat" in data and "lng" in data:
        # Location scoring request
        lat = data["lat"]
        lng = data["lng"]
        
        if not (-90 <= lat <= 90) or not (-180 <= lng <= 180):
            raise HTTPException(400, "Invalid coordinates.")
        
        estimate = await _aqi_scorer.score_location(lat, lng)
        
        return {
            "aqi": estimate.aqi,
            "aqi_score": estimate.aqi_score,
            "label": estimate.aqi_label,
            "pedestrian_label": estimate.pedestrian_risk_label,
            "pm25": estimate.pm25,
            "pm10": estimate.pm10,
            "o3": estimate.o3,
            "confidence": estimate.confidence,
            "data_age_minutes": estimate.data_age_minutes,
            "stations_used": estimate.stations_used,
            "nearest_station_km": estimate.nearest_station_km,
        }
    
    else:
        raise HTTPException(
            400,
            "Request must include either 'lat' and 'lng' or 'route_coords'.",
        )


@router.post("/aqi/route")
@limiter.limit("10/minute")
async def get_aqi_route(
    request: Request,
    body: AQIRouteRequest,
):
    """
    Score air quality along an entire route.
    
    Returns average AQI, warnings for high-pollution segments, and per-segment data.
    """
    result = await _aqi_scorer.score_route(body.route_coords)
    return result


# ── Rest Stop Intelligence ────────────────────────────────────────────────────


@router.get("/rest-stops/nearby")
@limiter.limit("20/minute")
async def get_rest_stops_nearby(
    request: Request,
    lat: float,
    lng: float,
    radius: int = 900,
    limit: int = 30,
):
    """Return benches, water, restrooms, shelters, and cafes near a point."""
    if not (-90 <= lat <= 90) or not (-180 <= lng <= 180):
        raise HTTPException(400, "Invalid coordinates.")
    return await fetch_rest_stops_nearby(lat, lng, radius_m=radius, limit=limit)


@router.post("/rest-stops/route")
@limiter.limit("12/minute")
async def post_rest_stops_route(
    request: Request,
    body: RestStopsRouteRequest,
):
    """Return rest-stop intelligence along a route corridor."""
    for coord in body.route_coords:
        if len(coord) != 2:
            raise HTTPException(400, "Each coordinate must be [lng, lat].")
        lng, lat = coord
        if not (-180 <= lng <= 180) or not (-90 <= lat <= 90):
            raise HTTPException(400, "Invalid coordinate values.")
    return await fetch_rest_stops_for_route(
        body.route_coords,
        buffer_m=body.buffer_m,
        limit=body.limit,
    )


@router.post("/noise-score")
@limiter.limit("20/minute")
async def get_noise_score(
    request: Request,
    body: NoiseScoreRequest,
):
    """
    Estimate noise levels for a route.
    
    Uses OSM data (highway types, railways, landuse) plus time-of-day
    adjustments to estimate ambient dB levels along the route.
    
    Request:
        {"route_coords": [[lng,lat],...], "time": "2026-04-16T14:00:00Z"}
    
    Response:
        {
            "avg_noise_db": 62,
            "noise_score": 0.63,
            "noise_label": "Moderate",
            "segments": [...],
            "noise_sources": ["highway traffic", ...],
            "confidence": 0.7
        }
    """
    # Parse time
    dt = None
    if body.time:
        try:
            time_str = body.time.replace("Z", "+00:00")
            dt = datetime.fromisoformat(time_str)
            if dt.tzinfo is None:
                dt = dt.replace(tzinfo=timezone.utc)
        except ValueError:
            raise HTTPException(400, "Invalid time format. Use ISO8601.")
    
    # Validate route coordinates
    if len(body.route_coords) < 2:
        raise HTTPException(400, "Route must have at least 2 coordinates.")
    
    # Check for valid coordinate format
    for coord in body.route_coords:
        if len(coord) != 2:
            raise HTTPException(400, "Each coordinate must be [lng, lat].")
        lng, lat = coord
        if not (-180 <= lng <= 180) or not (-90 <= lat <= 90):
            raise HTTPException(400, "Invalid coordinate values.")
    
    # Score the route
    result = await score_route_noise(body.route_coords, dt)
    
    logger.info(
        "Noise score: avg_db=%.1f, score=%.2f, %d segments",
        result["avg_noise_db"],
        result["noise_score"],
        len(result["segments"]),
    )
    
    return result


# ── Shade Forecast & Scoring Endpoints ─────────────────────────────────────────


@router.post("/shade-forecast")
@limiter.limit("30/minute")
async def post_shade_forecast(
    request: Request,
    body: ShadeForecastRequest,
):
    """
    Get hourly shade predictions for a route throughout a day.
    
    Returns shade percentage at each hour from sunrise to sunset,
    allowing users to plan their walks for maximum shade coverage.
    
    Request body:
        route_coords: [[lng, lat], ...] - Route coordinates
        date: "2026-04-16" - Date for forecast (ISO8601)
        
    Response:
        hourly_shade: [{"hour": 8, "shade_pct": 85.0, "intensity": 65.0, "elevation": 25.3}, ...]
        sunrise: "06:45"
        sunset: "19:30"
        best_hour: 8  (hour with highest shade)
        worst_hour: 13  (hour with lowest shade)
    """
    # Parse date
    try:
        date_str = body.date.replace("Z", "+00:00")
        # Handle date-only strings
        if "T" not in date_str:
            date_str += "T12:00:00+00:00"
        dt = datetime.fromisoformat(date_str)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
    except ValueError:
        raise HTTPException(400, "Invalid date format. Use ISO8601 (e.g., '2026-04-16').")
    
    if len(body.route_coords) < 2:
        raise HTTPException(400, "Route must have at least 2 coordinates.")
    
    # Calculate center of route for sun position
    lngs = [c[0] for c in body.route_coords]
    lats = [c[1] for c in body.route_coords]
    center_lat = sum(lats) / len(lats)
    center_lng = sum(lngs) / len(lngs)
    
    # Fetch buildings and trees along the route corridor
    try:
        buildings, trees = await asyncio.gather(
            fetch_buildings_corridor([body.route_coords], buffer_m=120.0),
            fetch_tree_canopy_corridor([body.route_coords], buffer_m=120.0),
        )
    except Exception as e:
        logger.warning("Failed to fetch corridor data: %s", e)
        buildings, trees = [], []
    
    # Convert coords to tuples
    coords = [(c[0], c[1]) for c in body.route_coords]
    
    # Get hourly forecast
    hourly = get_hourly_shade_forecast(
        coords, dt, center_lat, center_lng, buildings, trees
    )
    
    if not hourly:
        # Likely night time or polar conditions
        from backend.solar import SolarPositionCalculator
        calc = SolarPositionCalculator(center_lat, center_lng)
        if calc.is_polar_night(dt):
            return {
                "hourly_shade": [],
                "message": "No daylight at this location on this date (polar night).",
            }
        return {
            "hourly_shade": [],
            "message": "Unable to compute shade forecast.",
        }
    
    # Find best and worst hours
    best_hour = max(hourly, key=lambda x: x["shade_pct"])
    worst_hour = min(hourly, key=lambda x: x["shade_pct"])
    
    # Get sunrise/sunset
    from backend.solar import SolarPositionCalculator
    calc = SolarPositionCalculator(center_lat, center_lng)
    sunrise, sunset = calc.get_sunrise_sunset(dt)
    
    return {
        "hourly_shade": hourly,
        "sunrise": sunrise.strftime("%H:%M") if sunrise else None,
        "sunset": sunset.strftime("%H:%M") if sunset else None,
        "best_hour": best_hour["hour"],
        "best_shade_pct": best_hour["shade_pct"],
        "worst_hour": worst_hour["hour"],
        "worst_shade_pct": worst_hour["shade_pct"],
    }


@router.post("/shade-score")
@limiter.limit("60/minute")
async def post_shade_score(
    request: Request,
    body: ShadeRouteScoreRequest,
):
    """
    Score a route for shade coverage at a specific time.
    
    Returns detailed shade analysis including per-segment scores,
    shade sources (building/tree), and aggregate statistics.
    
    Request body:
        route_coords: [[lng, lat], ...] - Route coordinates
        time: "2026-04-16T10:30:00Z" - Time for scoring (optional, defaults to now)
        
    Response:
        avg_shade: 0.75  (0.0 = full sun, 1.0 = full shade)
        avg_shade_percent: 75.0
        shaded_distance_m: 450.5
        total_distance_m: 600.0
        sun_intensity: 0.85  (current sun strength)
        shade_by_source: {"building": 0.4, "tree": 0.25, "both": 0.1, "none": 0.25}
        is_night: false
    """
    # Parse time
    if body.time:
        try:
            time_str = body.time.replace("Z", "+00:00")
            dt = datetime.fromisoformat(time_str)
            if dt.tzinfo is None:
                dt = dt.replace(tzinfo=timezone.utc)
        except ValueError:
            raise HTTPException(400, "Invalid time format. Use ISO8601.")
    else:
        dt = datetime.now(timezone.utc)
    
    if len(body.route_coords) < 2:
        raise HTTPException(400, "Route must have at least 2 coordinates.")
    
    # Calculate center of route
    lngs = [c[0] for c in body.route_coords]
    lats = [c[1] for c in body.route_coords]
    center_lat = sum(lats) / len(lats)
    center_lng = sum(lngs) / len(lngs)
    
    # Fetch buildings and trees
    try:
        buildings, trees = await asyncio.gather(
            fetch_buildings_corridor([body.route_coords], buffer_m=120.0),
            fetch_tree_canopy_corridor([body.route_coords], buffer_m=120.0),
        )
    except Exception as e:
        logger.warning("Failed to fetch corridor data: %s", e)
        buildings, trees = [], []
    
    # Score the route
    scorer = ShadeScorer(
        buildings=buildings,
        trees=trees,
        lat=center_lat,
        lng=center_lng,
    )
    
    result = await scorer.score_route(body.route_coords, dt)
    
    # Add percentage for convenience
    result["avg_shade_percent"] = round(result["avg_shade"] * 100, 1)
    result["sun_intensity_percent"] = round(result.get("sun_intensity", 0) * 100, 1)
    
    logger.info(
        "Shade score: %.1f%% shade, %.1f%% intensity, %d buildings, %d trees",
        result["avg_shade_percent"],
        result.get("sun_intensity_percent", 0),
        len(buildings),
        len(trees),
    )
    
    return result


@router.post("/green-score")
@limiter.limit("30/minute")
async def get_green_score(
    request: Request,
    body: GreenScoreRequest,
):
    """
    Score a route for green space coverage.

    Returns green_score (0-1), canopy_pct, label, park proximity, sources, and highlights.
    """
    route_coords = body.route_coords

    # Validate coordinate format
    for coord in route_coords:
        if len(coord) != 2:
            raise HTTPException(400, "Each coordinate must be [lng, lat].")
        lng, lat = coord
        if not (-180 <= lng <= 180) or not (-90 <= lat <= 90):
            raise HTTPException(400, "Invalid coordinates. Longitude: -180 to 180, Latitude: -90 to 90.")

    # Check route length (prevent abuse)
    if len(route_coords) > 1000:
        raise HTTPException(400, "Route too long. Maximum 1000 coordinate points.")

    try:
        result = await score_route_green(route_coords)
        logger.info(
            "Green score: %.2f (%s) for route with %d points",
            result["green_score"],
            result["label"],
            len(route_coords),
        )
        return result
    except Exception as e:
        logger.error("Green scoring failed: %s", e)
        raise HTTPException(500, "Failed to compute green score.")


# ── Safety Score Endpoint ──────────────────────────────────────────────────────


@router.post("/safety-score")
@limiter.limit("30/minute")
async def get_safety_score(
    request: Request,
    body: SafetyScoreRequest,
):
    """
    Comprehensive multi-factor safety scoring for a pedestrian route.
    
    Scores routes on four dimensions:
    - Infrastructure: sidewalks, crosswalks, pedestrian signals
    - Crime: from Atlanta COBRA data (or landuse proxy for other areas)
    - Traffic danger: high-speed roads, unprotected crossings
    - Lighting: street lighting quality (time-aware, factors in after dark)
    
    Request body:
        route_coords: [[lng, lat], ...] - Route coordinates
        time: "2026-04-16T21:00:00Z" - Time for scoring (optional, defaults to now)
        safety_preference: 0.5 - Weight for safety scoring (0-1)
        
    Response:
        safety_score: 0.78 - Overall safety score (0=dangerous, 1=safe)
        factors:
            infrastructure_score: 0.82 - Sidewalks, crossings, pedestrian infrastructure
            crime_score: 0.65 - Based on crime data or landuse proxy
            traffic_danger_score: 0.88 - Traffic safety (higher = safer)
            lighting_score: 0.75 - Street lighting quality (1.0 during daylight)
            composite: 0.78 - Weighted average of all factors
        warnings: ["Higher crime area - consider alternative routes"]
        segment_scores: [...]  - Per-segment breakdown
    """
    # Parse time
    dt = None
    if body.time:
        try:
            time_str = body.time.replace("Z", "+00:00")
            dt = datetime.fromisoformat(time_str)
            if dt.tzinfo is None:
                dt = dt.replace(tzinfo=timezone.utc)
        except ValueError:
            raise HTTPException(400, "Invalid time format. Use ISO8601.")
    
    # Validate coordinates
    for coord in body.route_coords:
        if len(coord) != 2:
            raise HTTPException(400, "Each coordinate must be [lng, lat].")
        lng, lat = coord
        if not (-180 <= lng <= 180) or not (-90 <= lat <= 90):
            raise HTTPException(400, "Invalid coordinates.")
    
    # Check route length
    if len(body.route_coords) > 1000:
        raise HTTPException(400, "Route too long. Maximum 1000 coordinate points.")
    
    try:
        result = await score_route_safety(
            body.route_coords,
            dt=dt,
            safety_preference=body.safety_preference,
        )
        
        logger.info(
            "Safety score: %.2f, infra=%.2f, crime=%.2f, traffic=%.2f, light=%.2f, %d warnings",
            result["safety_score"],
            result["factors"]["infrastructure_score"],
            result["factors"]["crime_score"],
            result["factors"]["traffic_danger_score"],
            result["factors"]["lighting_score"],
            len(result["warnings"]),
        )
        
        return result
        
    except Exception as e:
        logger.error("Safety scoring failed: %s", e, exc_info=True)
        raise HTTPException(500, "Failed to compute safety score.")
