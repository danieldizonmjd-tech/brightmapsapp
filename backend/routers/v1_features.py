"""BrightMaps v1 explore, trip summary, and GeoJSON layer endpoints."""
from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import math
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Literal

from fastapi import APIRouter, Header, HTTPException, Query, Request
from pydantic import BaseModel, Field
from sqlalchemy import bindparam, text

from backend.config.cities import CITIES, city_for_coordinate
from backend.db import AsyncSessionLocal
from backend.google_environment import fetch_google_air_quality, fetch_google_pollen
from backend.redis_store import async_get_json, async_set_json
from backend.services.comfort_profile_service import build_route_comfort
from backend.deps import check_rate_limit, require_user_or_device

router = APIRouter()
logger = logging.getLogger("brightmaps.v1_features")

Coord = list[float]
FeatureCollection = dict[str, Any]
_GRAPH_LOAD_LOCKS: dict[str, asyncio.Lock] = {}

WALKABLE_HIGHWAYS = ("footway", "path", "cycleway", "track", "bridleway", "living_street")
ROUTABLE_HIGHWAYS = (
    "footway",
    "path",
    "cycleway",
    "track",
    "bridleway",
    "living_street",
    "pedestrian",
    "residential",
    "service",
)


class RoundTripRequest(BaseModel):
    origin_lat: float = Field(..., ge=-90, le=90)
    origin_lng: float = Field(..., ge=-180, le=180)
    target_distance_m: float | None = Field(default=None, ge=500, le=25000)
    duration_minutes: int | None = Field(default=None, ge=10, le=240)
    travel_mode: Literal["pedestrian", "cyclist", "walking", "cycling", "bicycling"] = "pedestrian"
    mode: Literal["walk", "bike", "pedestrian", "cyclist"] | None = None
    comfort_preference: Literal["shade", "quiet", "green", "balanced"] = "balanced"
    departure_time: str | None = None
    city_slug: str | None = None


class TripCompleteRequest(BaseModel):
    route_id: str
    actual_start_time: str
    actual_end_time: str
    distance_walked_m: float = Field(..., ge=0)
    city_slug: str | None = None


def _canonical_mode(mode: str | None) -> str:
    raw = (mode or "").strip().lower()
    if raw in {"cycling", "bicycling", "bike", "cyclist"}:
        return "cyclist"
    return "pedestrian"


def _parse_dt(value: str | None) -> datetime | None:
    if not value:
        return None
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
        return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)
    except ValueError:
        raise HTTPException(status_code=400, detail="Invalid ISO 8601 datetime")


def _city_slug(lat: float, lng: float, explicit: str | None) -> str:
    if explicit:
        slug = explicit.strip().lower()
        if slug in CITIES:
            return slug
        raise HTTPException(status_code=400, detail=f"Unsupported city_slug: {explicit}")
    city = city_for_coordinate(lat, lng)
    if not city:
        raise HTTPException(status_code=400, detail="Location is outside supported BrightMaps cities")
    return city.slug


def _parse_bbox(raw: str) -> tuple[float, float, float, float]:
    try:
        west, south, east, north = [float(part.strip()) for part in raw.split(",")]
    except Exception:
        raise HTTPException(status_code=400, detail="bbox must be west,south,east,north")
    if not (-180 <= west <= 180 and -180 <= east <= 180 and -90 <= south <= 90 and -90 <= north <= 90):
        raise HTTPException(status_code=400, detail="bbox coordinates are out of range")
    if east <= west or north <= south:
        raise HTTPException(status_code=400, detail="bbox must have east > west and north > south")
    if (east - west) > 0.35 or (north - south) > 0.35:
        raise HTTPException(status_code=400, detail="Bounding box too large. Zoom in for layer data.")
    return west, south, east, north


def _bbox_hash(west: float, south: float, east: float, north: float) -> str:
    raw = f"{west:.4f},{south:.4f},{east:.4f},{north:.4f}"
    return hashlib.md5(raw.encode("utf-8")).hexdigest()[:12]


def _time_bucket(value: str | None, minutes: int = 15) -> tuple[datetime | None, str]:
    dt = _parse_dt(value)
    if not dt:
        return None, "notime"
    utc = dt.astimezone(timezone.utc)
    bucket_minute = (utc.minute // minutes) * minutes
    bucket = utc.replace(minute=bucket_minute, second=0, microsecond=0)
    return bucket, bucket.isoformat()


def _line_coords(geometry: Any) -> list[Coord]:
    geom = json.loads(geometry) if isinstance(geometry, str) else dict(geometry or {})
    if geom.get("type") == "LineString":
        return geom.get("coordinates") or []
    if geom.get("type") == "MultiLineString":
        return [coord for line in geom.get("coordinates") or [] for coord in line]
    return []


def _point_feature(lng: float, lat: float, properties: dict[str, Any]) -> dict[str, Any]:
    return {
        "type": "Feature",
        "geometry": {"type": "Point", "coordinates": [lng, lat]},
        "properties": properties,
    }


def _feature_collection(features: list[dict[str, Any]]) -> FeatureCollection:
    return {"type": "FeatureCollection", "features": features}


def _layer_cache_ttl(layer_type: str, has_time: bool) -> int:
    if layer_type == "shade":
        return 900 if has_time else 3600
    if layer_type == "heat-island":
        return 86400
    if layer_type == "comfort":
        return 1800
    if layer_type == "aqi":
        return 600
    if layer_type == "trails":
        return 21600
    return 3600


async def _cached_layer(
    *,
    layer_type: str,
    city_slug: str,
    west: float,
    south: float,
    east: float,
    north: float,
    time_key: str,
    loader,
) -> FeatureCollection:
    key = f"layer:{layer_type}:{city_slug}:{_bbox_hash(west, south, east, north)}:{time_key}"
    cached = await async_get_json("map_layers", key)
    if isinstance(cached, dict):
        return cached
    data = await loader()
    await async_set_json("map_layers", key, data, _layer_cache_ttl(layer_type, time_key != "notime"))
    return data


def _stress_expr() -> str:
    return """
        CASE
            WHEN w.traffic_calming IS NOT NULL THEN 1.0
            WHEN w.highway IN ('footway','path','cycleway','living_street') THEN 1.0
            WHEN w.highway = 'residential' THEN 2.0
            WHEN w.highway = 'tertiary' THEN 3.0
            WHEN w.highway IN ('secondary','primary','trunk') THEN 4.0
            ELSE 2.5
        END
    """


async def _query_layer_features(layer_type: str, city: str, west: float, south: float, east: float, north: float) -> FeatureCollection:
    stress = _stress_expr()
    if layer_type == "shade":
        sql = text(
            """
            SELECT ST_AsGeoJSON(geom) AS geometry,
                   tcc_percent,
                   CASE
                       WHEN tcc_percent >= 70 THEN '#1A6E3A'
                       WHEN tcc_percent >= 40 THEN '#5A9E6A'
                       WHEN tcc_percent >= 20 THEN '#9EC9A0'
                       ELSE '#D3D1C7'
                   END AS color_hex
            FROM canopy_grid
            WHERE city = :city
              AND ST_Intersects(geom, ST_MakeEnvelope(:west, :south, :east, :north, 4326))
              AND tcc_percent BETWEEN 0 AND 100
            LIMIT 5000
            """
        )
    elif layer_type == "heat-island":
        sql = text(
            f"""
            WITH way_heat AS (
                SELECT w.id, ST_AsGeoJSON(w.geom) AS geometry,
                       1.0 - COALESCE(w.avg_canopy_pct / 100.0, 0.5) AS heat_canopy_score,
                       ({stress}) / 4.0 AS heat_traffic_score,
                       0.35 AS heat_building_score
                FROM osm_ways w
                WHERE w.city = :city
                  AND ST_Intersects(w.geom, ST_MakeEnvelope(:west, :south, :east, :north, 4326))
                  AND w.highway IS NOT NULL
                LIMIT 3000
            )
            SELECT id, geometry,
                   (heat_canopy_score * 0.4 + heat_traffic_score * 0.35 + heat_building_score * 0.25) AS heat_score,
                   CASE
                       WHEN (heat_canopy_score * 0.4 + heat_traffic_score * 0.35 + heat_building_score * 0.25) >= 0.75 THEN '#C0392B'
                       WHEN (heat_canopy_score * 0.4 + heat_traffic_score * 0.35 + heat_building_score * 0.25) >= 0.55 THEN '#E67E22'
                       WHEN (heat_canopy_score * 0.4 + heat_traffic_score * 0.35 + heat_building_score * 0.25) >= 0.35 THEN '#F1C40F'
                       ELSE '#27AE60'
                   END AS color_hex
            FROM way_heat
            """
        )
    elif layer_type == "comfort":
        sql = text(
            f"""
            SELECT w.id, ST_AsGeoJSON(w.geom) AS geometry,
                   COALESCE(w.avg_canopy_pct, 35) AS shade_pct,
                   ({stress}) AS traffic_stress,
                   CASE WHEN COALESCE(w.surface, '') IN ('asphalt','concrete','paving_stones','compacted','paved') THEN 1.0 ELSE 0.65 END AS surface_score
            FROM osm_ways w
            WHERE w.city = :city
              AND ST_Intersects(w.geom, ST_MakeEnvelope(:west, :south, :east, :north, 4326))
              AND w.highway IS NOT NULL
            LIMIT 3000
            """
        )
    elif layer_type == "trails":
        sql = text(
            """
            SELECT w.id, ST_AsGeoJSON(w.geom) AS geometry, w.name, w.highway, w.surface,
                   COALESCE(w.avg_canopy_pct, 0) AS shade_pct,
                   '#0F6E56' AS color_hex
            FROM osm_ways w
            WHERE w.city = :city
              AND ST_Intersects(w.geom, ST_MakeEnvelope(:west, :south, :east, :north, 4326))
              AND w.highway IN ('footway','path','cycleway','track','bridleway')
              AND (w.footway IS NULL OR w.footway != 'sidewalk')
            ORDER BY shade_pct DESC
            LIMIT 1000
            """
        )
    elif layer_type == "noise":
        sql = text(
            f"""
            SELECT w.id, ST_AsGeoJSON(w.geom) AS geometry,
                   ({stress}) AS noise_stress,
                   CASE
                       WHEN ({stress}) >= 3.5 THEN '#C0392B'
                       WHEN ({stress}) >= 2.5 THEN '#E67E22'
                       WHEN ({stress}) >= 1.8 THEN '#D4A843'
                       ELSE '#1A6E3A'
                   END AS color_hex
            FROM osm_ways w
            WHERE w.city = :city
              AND ST_Intersects(w.geom, ST_MakeEnvelope(:west, :south, :east, :north, 4326))
              AND w.highway IS NOT NULL
            LIMIT 3000
            """
        )
    elif layer_type == "surface":
        sql = text(
            """
            SELECT w.id, ST_AsGeoJSON(w.geom) AS geometry, w.surface,
                   CASE
                       WHEN COALESCE(w.surface, '') IN ('asphalt','concrete','paving_stones','compacted','paved') THEN '#1A6E3A'
                       WHEN COALESCE(w.surface, '') IN ('gravel','fine_gravel') THEN '#D4A843'
                       WHEN COALESCE(w.surface, '') IN ('dirt','ground','mud','sand','grass') THEN '#BA7517'
                       ELSE '#5F5E5A'
                   END AS color_hex
            FROM osm_ways w
            WHERE w.city = :city
              AND ST_Intersects(w.geom, ST_MakeEnvelope(:west, :south, :east, :north, 4326))
              AND w.highway IS NOT NULL
            LIMIT 3000
            """
        )
    elif layer_type == "rest-stops":
        sql = text(
            """
            SELECT id, ST_AsGeoJSON(geom) AS geometry, name, amenity,
                   '#185FA5' AS color_hex
            FROM pois
            WHERE city = :city
              AND ST_Intersects(geom, ST_MakeEnvelope(:west, :south, :east, :north, 4326))
              AND amenity IN ('bench','drinking_water','toilets','shelter','cafe','restaurant','fast_food')
            LIMIT 500
            """
        )
    else:
        raise HTTPException(status_code=404, detail="Unsupported layer")

    async with AsyncSessionLocal() as session:
        rows = (await session.execute(sql, {"city": city, "west": west, "south": south, "east": east, "north": north})).mappings().all()

    features: list[dict[str, Any]] = []
    for row in rows:
        geom = json.loads(row["geometry"]) if isinstance(row["geometry"], str) else row["geometry"]
        props = {key: value for key, value in row.items() if key != "geometry"}
        if layer_type == "comfort":
            shade_pct = float(props.get("shade_pct") or 0)
            stress_val = float(props.get("traffic_stress") or 2.5)
            surface_val = float(props.get("surface_score") or 0.65)
            comfort = (shade_pct / 100.0 * 0.45) + ((4.0 - stress_val) / 4.0 * 0.35) + (surface_val * 0.20)
            props["comfort_score"] = round(comfort * 10.0, 2)
            props["color_hex"] = "#1A6E3A" if comfort >= 0.72 else "#D4A843" if comfort >= 0.50 else "#BA7517" if comfort >= 0.35 else "#C0392B"
        features.append({"type": "Feature", "geometry": geom, "properties": props})
    return _feature_collection(features)


async def _environment_point_layer(layer_type: str, west: float, south: float, east: float, north: float) -> FeatureCollection:
    lat = (south + north) / 2.0
    lng = (west + east) / 2.0
    if layer_type == "aqi":
        data = await fetch_google_air_quality(lat, lng) or {}
        aqi = float(data.get("aqi") or 0)
        color = "#1A6E3A" if 0 < aqi <= 50 else "#D4A843" if aqi <= 100 else "#E67E22" if aqi <= 150 else "#C0392B"
        return _feature_collection([_point_feature(lng, lat, {**data, "color_hex": color})])
    pollen = await fetch_google_pollen(lat, lng, days=1) or {}
    index = float(pollen.get("index") or pollen.get("upi") or 0)
    color = "#1A6E3A" if index <= 2 else "#D4A843" if index <= 3 else "#C0392B"
    return _feature_collection([_point_feature(lng, lat, {**pollen, "color_hex": color})])


@router.get("/v1/layers/{layer_type}")
async def get_v1_layer(
    layer_type: Literal["shade", "comfort", "heat-island", "aqi", "pollen", "trails", "noise", "surface", "rest-stops"],
    bbox: str,
    city_slug: str,
    time: str | None = None,
) -> FeatureCollection:
    west, south, east, north = _parse_bbox(bbox)
    _, time_key = _time_bucket(time, minutes=15)
    if city_slug not in CITIES:
        raise HTTPException(status_code=400, detail=f"Unsupported city_slug: {city_slug}")

    async def load() -> FeatureCollection:
        if layer_type in {"aqi", "pollen"}:
            return await _environment_point_layer(layer_type, west, south, east, north)
        return await _query_layer_features(layer_type, city_slug, west, south, east, north)

    return await _cached_layer(
        layer_type=layer_type,
        city_slug=city_slug,
        west=west,
        south=south,
        east=east,
        north=north,
        time_key=time_key,
        loader=load,
    )


async def _candidate_ways(
    city: str,
    lat: float,
    lng: float,
    radius_m: float,
    *,
    trails_only: bool = False,
    min_shade_pct: float | None = None,
    limit: int = 20,
) -> list[dict[str, Any]]:
    highway_filter = "AND w.highway IN :highways"
    footway_filter = "AND (w.footway IS NULL OR w.footway != 'sidewalk')" if trails_only else ""
    shade_filter = "WHERE shade_pct >= :min_shade_pct" if min_shade_pct is not None else ""
    sql = text(
        f"""
        WITH candidates AS (
            SELECT w.id, w.name, w.highway, w.surface, w.footway,
                   ST_AsGeoJSON(w.geom) AS geometry,
                   ST_Length(w.geom::geography) AS distance_m,
                   COALESCE(w.avg_canopy_pct, 0) AS shade_pct,
                   ({_stress_expr()}) AS traffic_stress
            FROM osm_ways w
            WHERE w.city = :city
              AND ST_DWithin(w.geom::geography, ST_SetSRID(ST_MakePoint(:lng, :lat), 4326)::geography, :radius_m)
              {highway_filter}
              {footway_filter}
            LIMIT 1200
        )
        SELECT *,
               ((shade_pct / 100.0) * 0.45 + ((4.0 - traffic_stress) / 4.0) * 0.35 +
                CASE WHEN COALESCE(surface, '') IN ('asphalt','concrete','paving_stones','compacted','paved') THEN 0.20 ELSE 0.12 END) AS comfort_score
        FROM candidates
        {shade_filter}
        ORDER BY comfort_score DESC, distance_m DESC
        LIMIT :limit
        """
    ).bindparams(bindparam("highways", expanding=True))
    highways = WALKABLE_HIGHWAYS if trails_only else ROUTABLE_HIGHWAYS
    async with AsyncSessionLocal() as session:
        rows = (
            await session.execute(
                sql,
                {
                    "city": city,
                    "lat": lat,
                    "lng": lng,
                    "radius_m": radius_m,
                    "highways": highways,
                    "min_shade_pct": min_shade_pct or 0,
                    "limit": limit,
                },
            )
        ).mappings().all()
    return [dict(row) for row in rows]


async def _classifications_for_way(row: dict[str, Any], route_id: str, mode: str, city: str, departure_time: str | None = None) -> list[dict[str, Any]]:
    return _quick_classification_fields(row, mode, departure_time=departure_time).get("classifications") or []


def _quick_classification(
    *,
    key: str,
    confidence: float,
    label: str,
    sublabel: str | None,
    priority: int,
    color: str,
    icon: str,
    mode: str,
    shade_type: str | None = None,
    canopy_tier: str | None = None,
    is_time_sensitive: bool = False,
    departure_time: str | None = None,
) -> dict[str, Any]:
    return {
        "key": key,
        "confidence": round(max(0.0, min(float(confidence), 1.0)), 3),
        "display_label": label,
        "display_sublabel": sublabel,
        "display_priority": priority,
        "badge_color_hex": color,
        "badge_icon": icon,
        "is_time_sensitive": is_time_sensitive,
        "valid_for_departure_time": departure_time if is_time_sensitive else None,
        "enrichment_label": None,
        "canopy_tier": canopy_tier,
        "shade_type": shade_type,
        "mode": mode,
    }


def _canopy_tier(shade_pct: float) -> str | None:
    if shade_pct >= 80:
        return "gold"
    if shade_pct >= 60:
        return "silver"
    if shade_pct >= 40:
        return "bronze"
    return None


def _quick_classification_fields(row: dict[str, Any], mode: str, departure_time: str | None = None) -> dict[str, Any]:
    shade_pct = float(row.get("shade_pct") or row.get("avg_canopy_pct") or 0)
    effective_departure_time = departure_time
    if not effective_departure_time:
        effective_departure_time = datetime.now(timezone.utc).isoformat()
    highway = (row.get("highway") or "").lower()
    surface = (row.get("surface") or "").lower()
    footway = (row.get("footway") or "").lower()
    traffic_stress = float(row.get("traffic_stress") or 2.5)
    paved = surface in {"asphalt", "concrete", "paving_stones", "compacted", "paved"}
    classifications: list[dict[str, Any]] = []

    if effective_departure_time and shade_pct >= 50:
        classifications.append(
            _quick_classification(
                key="shade_optimized",
                confidence=shade_pct / 100.0,
                label="Shade Optimized",
                sublabel=f"{shade_pct:.0f}% shade for this departure",
                priority=1,
                color="#1A6E3A",
                icon="sun.max.fill",
                mode=mode,
                shade_type="tree",
                is_time_sensitive=True,
                departure_time=effective_departure_time,
            )
        )
    if shade_pct >= 40:
        classifications.append(
            _quick_classification(
                key="canopy_walk",
                confidence=shade_pct / 100.0,
                label="Canopy Walk",
                sublabel=f"{shade_pct:.0f}% tree canopy overhead",
                priority=2,
                color="#1A6E3A",
                icon="leaf.fill",
                mode=mode,
                shade_type="tree",
                canopy_tier=_canopy_tier(shade_pct),
            )
        )
    if highway in WALKABLE_HIGHWAYS and footway != "sidewalk":
        classifications.append(
            _quick_classification(
                key="designated_trail",
                confidence=1.0,
                label="Bike Trail" if mode == "cyclist" else "Designated Trail",
                sublabel="Designated cycling infrastructure" if mode == "cyclist" else "Dedicated footpath, away from traffic",
                priority=3,
                color="#0F6E56",
                icon="bicycle" if mode == "cyclist" else "figure.walk",
                mode=mode,
            )
        )
    if traffic_stress <= 1.5:
        classifications.append(
            _quick_classification(
                key="low_traffic",
                confidence=max(0.5, 1.0 - traffic_stress / 4.0),
                label="Low Traffic",
                sublabel="Calmer corridor",
                priority=6,
                color="#185FA5",
                icon="car.fill",
                mode=mode,
            )
        )
    if paved:
        classifications.append(
            _quick_classification(
                key="paved_all_the_way",
                confidence=1.0,
                label="Paved All the Way",
                sublabel="Paved or compacted surface",
                priority=11 if mode == "pedestrian" else 4,
                color="#5A5F73",
                icon="road.lanes",
                mode=mode,
            )
        )

    classifications.sort(key=lambda item: int(item.get("display_priority") or 99))
    return {
        "classifications": classifications[:4],
        "ada_accessible": paved,
        "ada_data_complete": bool(surface),
        "classification_degraded": False,
    }


@router.get("/v1/explore/comfort-corridors")
async def comfort_corridors(
    lat: float = Query(..., ge=-90, le=90),
    lng: float = Query(..., ge=-180, le=180),
    budget_minutes: int = Query(..., ge=15, le=120),
    travel_mode: str = "pedestrian",
    city_slug: str | None = None,
) -> dict[str, Any]:
    city = _city_slug(lat, lng, city_slug)
    mode = _canonical_mode(travel_mode)
    avg_speed = 250 if mode == "cyclist" else 80
    max_m = budget_minutes * avg_speed
    rows = await _candidate_ways(city, lat, lng, max_m, limit=12)

    corridors = []
    for row in rows[:5]:
        coords = _line_coords(row.get("geometry"))
        if len(coords) < 2:
            continue
        labels = []
        if float(row.get("shade_pct") or 0) >= 60:
            labels.append("Canopy Walk")
        if (row.get("highway") or "") in WALKABLE_HIGHWAYS:
            labels.append("Designated Trail")
        color = "#1A6E3A" if float(row.get("shade_pct") or 0) >= 60 else "#D4A843"
        distance_m = float(row.get("distance_m") or 0)
        corridors.append(
            {
                "corridor_id": str(row.get("id") or uuid.uuid4().hex),
                "geometry": coords,
                "distance_m": round(distance_m, 1),
                "estimated_time_min": max(1, int(round(distance_m / avg_speed))),
                "shade_pct": round(float(row.get("shade_pct") or 0), 1),
                "comfort_score": round(float(row.get("comfort_score") or 0) * 10.0, 1),
                "dominant_shade_type": "tree" if float(row.get("shade_pct") or 0) >= 30 else "exposed",
                "labels": labels,
                "classification_color_hex": color,
            }
        )
    return {"corridors": corridors}


@router.get("/v1/explore/trails")
async def trail_discovery(
    lat: float = Query(..., ge=-90, le=90),
    lng: float = Query(..., ge=-180, le=180),
    radius_m: int = Query(default=3000, ge=500, le=12000),
    min_shade_pct: float = Query(default=0, ge=0, le=100),
    travel_mode: str = "pedestrian",
    city_slug: str | None = None,
) -> dict[str, Any]:
    city = _city_slug(lat, lng, city_slug)
    mode = _canonical_mode(travel_mode)
    rows = await _candidate_ways(city, lat, lng, radius_m, trails_only=True, min_shade_pct=min_shade_pct, limit=20)
    trails = []
    for row in rows:
        coords = _line_coords(row.get("geometry"))
        if len(coords) < 2:
            continue
        # Only surface named trails — unnamed ways are noisy and not useful to
        # browse/route to. (Requested for the Explore trails list.)
        trail_name = (row.get("name") or "").strip()
        if not trail_name:
            continue
        trail_id = str(row.get("id") or uuid.uuid4().hex)
        trails.append(
            {
                "trail_id": trail_id,
                "name": trail_name,
                "geometry": coords,
                "distance_m": round(float(row.get("distance_m") or 0), 1),
                "shade_pct": round(float(row.get("shade_pct") or 0), 1),
                "surface": row.get("surface") or "unknown",
                "is_designated": (row.get("highway") or "") in {"footway", "path", "cycleway", "track", "bridleway"},
                "classifications": await _classifications_for_way(row, trail_id, mode, city),
            }
        )
    return {"trails": trails}


def _haversine_m(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    radius_m = 6_371_000.0
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lng2 - lng1)
    h = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * radius_m * math.asin(math.sqrt(h))


def _bearing_deg(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    p1 = math.radians(lat1)
    p2 = math.radians(lat2)
    dl = math.radians(lng2 - lng1)
    y = math.sin(dl) * math.cos(p2)
    x = math.cos(p1) * math.sin(p2) - math.sin(p1) * math.cos(p2) * math.cos(dl)
    return (math.degrees(math.atan2(y, x)) + 360.0) % 360.0


def _node_lat_lng(graph: Any, node: int) -> tuple[float, float]:
    data = graph.nodes[node]
    return float(data["lat"]), float(data["lng"])


def _edge_candidates(edge_bundle: Any) -> list[dict[str, Any]]:
    if isinstance(edge_bundle, dict) and "length_m" not in edge_bundle:
        edges = [value for value in edge_bundle.values() if isinstance(value, dict)]
        if edges:
            return edges
    return [edge_bundle]


def _edge_length(edge: dict[str, Any]) -> float:
    try:
        return max(1.0, float(edge.get("length_m") or 0.0))
    except (TypeError, ValueError):
        return 1.0


def _best_edge(edge_bundle: Any) -> dict[str, Any]:
    return min(_edge_candidates(edge_bundle), key=_edge_length)


def _distance_weight(_u: int, _v: int, edge_bundle: Any) -> float:
    return _edge_length(_best_edge(edge_bundle))


def _return_weight(avoid_edges: set[tuple[int, int]]):
    def weight(u: int, v: int, edge_bundle: Any) -> float:
        multiplier = 20.0 if tuple(sorted((u, v))) in avoid_edges else 1.0
        return _distance_weight(u, v, edge_bundle) * multiplier

    return weight


def _edge_canopy_pct(edge: dict[str, Any]) -> float:
    raw = edge.get("avg_canopy_pct")
    if raw is not None:
        try:
            return max(0.0, min(100.0, float(raw)))
        except (TypeError, ValueError):
            pass
    return 50.0


def _edge_geometry_for_direction(graph: Any, u: int, v: int, edge: dict[str, Any]) -> list[Coord]:
    raw_coords = edge.get("geometry") or []
    coords: list[tuple[float, float]] = []
    for point in raw_coords:
        try:
            lat, lng = float(point[0]), float(point[1])
        except (TypeError, ValueError, IndexError):
            continue
        coords.append((lat, lng))
    if len(coords) < 2:
        coords = [_node_lat_lng(graph, u), _node_lat_lng(graph, v)]

    u_lat, u_lng = _node_lat_lng(graph, u)
    first_dist = _haversine_m(u_lat, u_lng, coords[0][0], coords[0][1])
    last_dist = _haversine_m(u_lat, u_lng, coords[-1][0], coords[-1][1])
    if last_dist < first_dist:
        coords = list(reversed(coords))
    return [[lng, lat] for lat, lng in coords]


def _path_stats(graph: Any, node_path: list[int]) -> dict[str, Any]:
    coords: list[Coord] = []
    length_m = 0.0
    shade_acc = 0.0
    quiet_acc = 0.0
    surface_acc = 0.0
    names: dict[str, float] = {}
    highways: dict[str, float] = {}
    surfaces: dict[str, float] = {}
    edge_segments: list[dict[str, Any]] = []

    for u, v in zip(node_path[:-1], node_path[1:]):
        edge_data = graph.get_edge_data(u, v)
        if not edge_data:
            continue
        edge = _best_edge(edge_data)
        edge_len = _edge_length(edge)
        edge_shade_pct = _edge_canopy_pct(edge)
        segment = _edge_geometry_for_direction(graph, u, v, edge)
        if segment:
            if coords and coords[-1] == segment[0]:
                coords.extend(segment[1:])
            else:
                coords.extend(segment)
            edge_segments.append(
                {
                    "coordinates": segment,
                    "length_m": edge_len,
                    "shade_pct": edge_shade_pct,
                }
            )

        length_m += edge_len
        shade_acc += edge_shade_pct * edge_len
        quiet_acc += max(0.0, min(1.0, float(edge.get("traffic_adjacency_score") or 0.7))) * edge_len
        surface_acc += max(0.0, min(1.0, float(edge.get("surface_score") or 0.75))) * edge_len

        name = str(edge.get("name") or "").strip()
        if name and len(name) <= 80:
            names[name] = names.get(name, 0.0) + edge_len
        highway = str(edge.get("highway") or "").strip().lower()
        if highway:
            highways[highway] = highways.get(highway, 0.0) + edge_len
        surface = str(edge.get("surface") or "").strip().lower()
        if surface:
            surfaces[surface] = surfaces.get(surface, 0.0) + edge_len

    denom = max(length_m, 1.0)
    via_names = [
        name
        for name, _ in sorted(names.items(), key=lambda item: (-item[1], item[0].lower()))
    ][:4]
    highway = max(highways.items(), key=lambda item: item[1])[0] if highways else "path"
    surface = max(surfaces.items(), key=lambda item: item[1])[0] if surfaces else "paved"
    return {
        "coords": coords,
        "distance_m": length_m,
        "shade_pct": shade_acc / denom,
        "shade_score": (shade_acc / denom) / 100.0,
        "quiet_score": quiet_acc / denom,
        "surface_score": surface_acc / denom,
        "via_names": via_names,
        "highway": highway,
        "surface": surface,
        "edge_segments": edge_segments,
    }


def _route_wkt(coords: list[Coord]) -> str | None:
    clean = [
        (float(lng), float(lat))
        for lng, lat in coords
        if -180 <= float(lng) <= 180 and -90 <= float(lat) <= 90
    ]
    if len(clean) < 2:
        return None
    return "LINESTRING(" + ",".join(f"{lng:.7f} {lat:.7f}" for lng, lat in clean) + ")"


def _sample_route_coords(coords: list[Coord], max_points: int = 36) -> list[Coord]:
    if len(coords) <= max_points:
        return coords
    cumulative = [0.0]
    for a, b in zip(coords[:-1], coords[1:]):
        cumulative.append(cumulative[-1] + _haversine_m(float(a[1]), float(a[0]), float(b[1]), float(b[0])))
    total = cumulative[-1]
    if total <= 0:
        return [coords[0], coords[-1]]

    samples: list[Coord] = []
    cursor = 0
    for i in range(max_points):
        target = total * i / max(max_points - 1, 1)
        while cursor < len(cumulative) - 2 and cumulative[cursor + 1] < target:
            cursor += 1
        start = coords[cursor]
        end = coords[cursor + 1]
        span = max(cumulative[cursor + 1] - cumulative[cursor], 1e-9)
        frac = max(0.0, min(1.0, (target - cumulative[cursor]) / span))
        lng = float(start[0]) + (float(end[0]) - float(start[0])) * frac
        lat = float(start[1]) + (float(end[1]) - float(start[1])) * frac
        samples.append([lng, lat])
    return samples


async def _load_roundtrip_graph(city: str) -> Any:
    from backend.pedestrian_graph import get_city_graph, load_city_graph_async

    city_graph = get_city_graph(city)
    if city_graph is not None and city_graph.graph.number_of_nodes() > 0:
        return city_graph

    lock = _GRAPH_LOAD_LOCKS.setdefault(city, asyncio.Lock())
    async with lock:
        city_graph = get_city_graph(city)
        if city_graph is not None and city_graph.graph.number_of_nodes() > 0:
            return city_graph
        city_graph = await load_city_graph_async(city)

    if city_graph is None or city_graph.graph.number_of_nodes() == 0:
        raise HTTPException(status_code=503, detail="Routing graph unavailable for this city")
    return city_graph


async def _park_score_for_loop(city: str, coords: list[Coord]) -> float:
    route_wkt = _route_wkt(coords)
    if not route_wkt:
        return 0.0
    sql = text(
        """
        WITH route AS (
            SELECT ST_GeomFromText(:wkt, 4326) AS geom
        ),
        route_len AS (
            SELECT ST_Length(geom::geography) AS length_m
            FROM route
        ),
        parks AS (
            SELECT COALESCE(SUM(
                ST_Length(
                    ST_Intersection(
                        ST_Buffer((SELECT geom FROM route)::geography, 60)::geometry,
                        pp.geom
                    )::geography
                )
            ), 0) AS park_m
            FROM park_polygons pp
            WHERE pp.city = :city
              AND pp.access IS DISTINCT FROM 'private'
              AND ST_DWithin(pp.geom::geography, (SELECT geom FROM route)::geography, 80)
        )
        SELECT LEAST(
            1.0,
            COALESCE((SELECT park_m FROM parks) / NULLIF((SELECT length_m FROM route_len), 0), 0)
        ) AS park_score
        """
    )
    try:
        async with AsyncSessionLocal() as session:
            row = (await session.execute(sql, {"city": city, "wkt": route_wkt})).mappings().first()
        return max(0.0, min(1.0, float((row or {}).get("park_score") or 0.0)))
    except Exception as exc:
        logger.warning("Roundtrip park score failed for %s: %s", city, exc)
        return 0.0


def _score_loop(candidate: dict[str, Any], preference: str) -> float:
    shade = float(candidate.get("shade_score") or 0.0)
    quiet = float(candidate.get("quiet_score") or 0.0)
    green = float(candidate.get("green_score") or 0.0)
    distance_fit = float(candidate.get("distance_fit") or 0.0)
    overlap_ratio = float(candidate.get("overlap_ratio") or 0.0)

    if preference == "shade":
        core = shade
    elif preference == "quiet":
        core = quiet
    elif preference == "green":
        core = green
    else:
        core = (shade + quiet + green) / 3.0

    score = (core * 0.82) + (distance_fit * 0.15) + ((1.0 - overlap_ratio) * 0.03)
    return round(max(0.0, min(1.0, score)), 4)


async def _generate_graph_loops(
    city: str,
    city_graph: Any,
    origin_node: int,
    origin_lat: float,
    origin_lng: float,
    target_distance_m: float,
    preference: str,
    max_loops: int = 3,
) -> list[dict[str, Any]]:
    import networkx as nx

    graph = city_graph.graph
    half_distance = target_distance_m / 2.0
    min_distance = target_distance_m * 0.85
    max_distance = target_distance_m * 1.15

    try:
        distances, paths = nx.single_source_dijkstra(
            graph,
            origin_node,
            cutoff=half_distance * 1.35,
            weight=_distance_weight,
        )
    except Exception as exc:
        logger.warning("Roundtrip outbound Dijkstra failed for %s: %s", city, exc)
        return []

    sectors: list[list[tuple[float, int, float, list[int]]]] = [[] for _ in range(8)]
    all_nodes: list[tuple[float, int, float, list[int]]] = []
    for node, distance in distances.items():
        if node == origin_node or distance < half_distance * 0.65 or distance > half_distance * 1.35:
            continue
        node_path = paths.get(node) or []
        if len(node_path) < 2:
            continue
        node_lat, node_lng = _node_lat_lng(graph, node)
        straight_m = _haversine_m(origin_lat, origin_lng, node_lat, node_lng)
        if straight_m < max(80.0, half_distance * 0.12):
            continue
        bearing = _bearing_deg(origin_lat, origin_lng, node_lat, node_lng)
        sector = int(((bearing + 22.5) % 360.0) // 45.0)
        item = (abs(distance - half_distance), int(node), float(distance), node_path)
        sectors[sector].append(item)
        all_nodes.append(item)

    selected: list[tuple[float, int, float, list[int]]] = []
    seen_nodes: set[int] = set()
    for sector_nodes in sectors:
        for item in sorted(sector_nodes, key=lambda value: value[0])[:4]:
            if item[1] not in seen_nodes:
                selected.append(item)
                seen_nodes.add(item[1])
                break
    for item in sorted(all_nodes, key=lambda value: value[0]):
        if len(selected) >= 8:
            break
        if item[1] not in seen_nodes:
            selected.append(item)
            seen_nodes.add(item[1])

    loop_candidates: list[dict[str, Any]] = []
    for _closeness, turnaround_node, _outbound_distance, outbound_path in selected:
        avoid_edges = {
            tuple(sorted((int(u), int(v))))
            for u, v in zip(outbound_path[:-1], outbound_path[1:])
        }
        try:
            _return_distance, return_path = nx.single_source_dijkstra(
                graph,
                turnaround_node,
                target=origin_node,
                cutoff=target_distance_m * 1.6,
                weight=_return_weight(avoid_edges),
            )
        except (nx.NetworkXNoPath, nx.NodeNotFound):
            continue
        except Exception as exc:
            logger.warning("Roundtrip return Dijkstra failed for %s: %s", city, exc)
            continue
        if len(return_path) < 2 or return_path[-1] != origin_node:
            continue

        node_path = list(outbound_path) + list(return_path[1:])
        stats = _path_stats(graph, node_path)
        distance_m = float(stats.get("distance_m") or 0.0)
        if distance_m < min_distance or distance_m > max_distance:
            continue
        coords = stats.get("coords") or []
        if len(coords) < 2:
            continue
        outbound_edges = avoid_edges
        return_edges = {
            tuple(sorted((int(u), int(v))))
            for u, v in zip(return_path[:-1], return_path[1:])
        }
        overlap_ratio = len(outbound_edges & return_edges) / max(1, min(len(outbound_edges), len(return_edges)))
        distance_fit = 1.0 - min(1.0, abs(distance_m - target_distance_m) / (target_distance_m * 0.15))
        loop_candidates.append(
            {
                **stats,
                "node_path": node_path,
                "turnaround_node": turnaround_node,
                "distance_fit": distance_fit,
                "overlap_ratio": overlap_ratio,
            }
        )

    if not loop_candidates:
        return []

    loop_candidates.sort(key=lambda item: (float(item.get("distance_fit") or 0), -float(item.get("overlap_ratio") or 0)), reverse=True)
    scored_candidates = loop_candidates[:18]
    if preference in {"green", "balanced"}:
        green_scores = await asyncio.gather(
            *[_park_score_for_loop(city, candidate["coords"]) for candidate in scored_candidates],
            return_exceptions=True,
        )
    else:
        green_scores = [0.0 for _ in scored_candidates]
    for candidate, green_score in zip(scored_candidates, green_scores):
        candidate["green_score"] = 0.0 if isinstance(green_score, Exception) else float(green_score)
        candidate["route_score"] = _score_loop(candidate, preference)

    scored_candidates.sort(key=lambda item: float(item.get("route_score") or 0.0), reverse=True)
    return scored_candidates[:max_loops]


def _shade_score_from_edge_segments(edge_segments: list[dict[str, Any]], fallback_shade_pct: float = 0.0) -> dict[str, Any]:
    if not edge_segments:
        return {"avg_shade_percent": round(float(fallback_shade_pct or 0.0), 1), "shade_segments": []}

    max_segments = 48
    total_length = sum(max(1.0, float(item.get("length_m") or 0.0)) for item in edge_segments)
    target_length = max(total_length / max_segments, 1.0)
    grouped: list[dict[str, Any]] = []
    current_coords: list[Coord] = []
    current_length = 0.0
    shade_acc = 0.0

    def flush() -> None:
        nonlocal current_coords, current_length, shade_acc
        if len(current_coords) >= 2 and current_length > 0:
            grouped.append(
                {
                    "coordinates": current_coords,
                    "length_m": current_length,
                    "shade_pct": shade_acc / current_length,
                }
            )
        current_coords = []
        current_length = 0.0
        shade_acc = 0.0

    for raw in edge_segments:
        segment_coords = raw.get("coordinates") or []
        segment_length = max(1.0, float(raw.get("length_m") or 0.0))
        segment_shade = max(0.0, min(100.0, float(raw.get("shade_pct") or 0.0)))
        if not current_coords:
            current_coords = list(segment_coords)
        elif segment_coords:
            if current_coords[-1] == segment_coords[0]:
                current_coords.extend(segment_coords[1:])
            else:
                current_coords.extend(segment_coords)
        current_length += segment_length
        shade_acc += segment_shade * segment_length
        if current_length >= target_length and len(grouped) < max_segments - 1:
            flush()
    flush()

    shade_segments: list[dict[str, Any]] = []
    cumulative = 0.0
    for index, raw in enumerate(grouped):
        length_m = max(1.0, float(raw.get("length_m") or 0.0))
        shade_pct = round(max(0.0, min(100.0, float(raw.get("shade_pct") or 0.0))), 1)
        shade_type = "tree" if shade_pct >= 20 else "exposed"
        start_pct = cumulative / max(total_length, 1.0)
        cumulative += length_m
        end_pct = cumulative / max(total_length, 1.0)
        coords = [
            [round(float(lng), 7), round(float(lat), 7)]
            for lng, lat in (raw.get("coordinates") or [])
        ]
        shade_segments.append(
            {
                "index": index,
                "coordinates": coords,
                "shade_percent": shade_pct,
                "shade_pct": shade_pct,
                "shade_type": shade_type,
                "shade_source": "nlcd_canopy_precomputed",
                "confidence": 0.7,
                "building_shade_pct": 0.0,
                "canopy_shade_pct": shade_pct,
                "start_pct": round(max(0.0, min(1.0, start_pct)), 4),
                "end_pct": round(max(0.0, min(1.0, end_pct)), 4),
            }
        )

    avg = sum(float(item["shade_percent"]) for item in shade_segments) / max(len(shade_segments), 1)
    return {"avg_shade_percent": round(avg, 1), "shade_segments": shade_segments}


@router.post("/v1/routes/round-trip")
@router.post("/v1/routes/roundtrip")
async def roundtrip_routes(body: RoundTripRequest) -> dict[str, Any]:
    city = _city_slug(body.origin_lat, body.origin_lng, body.city_slug)
    mode = _canonical_mode(body.mode or body.travel_mode)
    target_distance_m = body.target_distance_m
    if target_distance_m is None:
        if body.duration_minutes is None:
            raise HTTPException(status_code=422, detail="target_distance_m or duration_minutes is required")
        avg_speed = 250 if mode == "cyclist" else 80
        target_distance_m = max(500.0, min(25000.0, float(body.duration_minutes) * avg_speed))
    city_graph = await _load_roundtrip_graph(city)
    from backend.pedestrian_graph import nearest_node

    origin_node = nearest_node(city, body.origin_lat, body.origin_lng)
    if origin_node is None:
        raise HTTPException(status_code=503, detail="Routing graph unavailable for this city")

    try:
        if body.departure_time:
            _parse_dt(body.departure_time)
        classification_departure = body.departure_time or datetime.now(timezone.utc).isoformat()
    except HTTPException:
        classification_departure = datetime.now(timezone.utc).isoformat()

    candidates = await _generate_graph_loops(
        city,
        city_graph,
        origin_node,
        body.origin_lat,
        body.origin_lng,
        target_distance_m,
        body.comfort_preference,
    )
    if not candidates:
        raise HTTPException(status_code=404, detail="No street-following loop found within target distance tolerance")

    routes = []
    for index, candidate in enumerate(candidates[:3]):
        route_id = uuid.uuid4().hex
        distance_m = float(candidate["distance_m"])
        duration_min = max(1, int(round(distance_m / (250 if mode == "cyclist" else 80))))
        shade_score = _shade_score_from_edge_segments(
            candidate.get("edge_segments") or [],
            fallback_shade_pct=float(candidate.get("shade_pct") or 0.0),
        )
        shade_pct = float(shade_score.get("avg_shade_percent") or candidate.get("shade_pct") or 0.0)
        if not shade_score.get("shade_segments"):
            shade_score["avg_shade_percent"] = round(shade_pct, 1)
        quiet_score = float(candidate.get("quiet_score") or 0.7)
        green_score = float(candidate.get("green_score") or 0.0)
        via_names = list(candidate.get("via_names") or [])
        route_label = {
            "shade": "Shaded loop",
            "quiet": "Quiet loop",
            "green": "Green loop",
            "balanced": "Balanced loop",
        }.get(body.comfort_preference, "Balanced loop")
        route = {
            "route_id": route_id,
            "status": "complete",
            "enrichment_status": "complete",
            "engine": "graph_roundtrip_v1",
            "route_type": "round_trip",
            "name": route_label if index == 0 else f"{route_label} option {index + 1}",
            "polyline": candidate["coords"],
            "geometry": candidate["coords"],
            "distance_m": round(distance_m, 1),
            "duration_min": duration_min,
            "avg_shade_percent": round(shade_pct, 1),
            "shade_score": shade_score,
            "shade_segments": shade_score.get("shade_segments", []),
            "safety_percent": round(max(0.0, min(100.0, quiet_score * 100.0)), 1),
            "safety_data_available": True,
            "composite_score": round(max(45.0, min(98.0, float(candidate.get("route_score") or 0.0) * 100.0)), 1),
            "elevation": {"gain": 0, "loss": 0, "elevations": [0, 0], "source": "roundtrip_v1"},
            "elevation_status": "complete",
            "surface_score": round(float(candidate.get("surface_score") or 0.75), 3),
            "traffic_speed_score": quiet_score,
            "green_score": round(green_score * 100.0, 1),
            "infra_coverage_percent": 65,
            "via_names": via_names,
            "main_streets": via_names,
            "coverage_city": CITIES[city].name,
            "shade_available": bool(shade_score.get("shade_segments")),
            "shade_reliability": {
                "tier": "active",
                "label": "NLCD canopy shade",
                "routing_enabled": True,
                "map_segment_coloring_enabled": bool(shade_score.get("shade_segments")),
                "confidence": round(
                    sum(float(seg.get("confidence") or 0.0) for seg in shade_score.get("shade_segments", []))
                    / max(len(shade_score.get("shade_segments", [])), 1),
                    3,
                ),
            },
            "directions_steps": [],
            "description": f"{distance_m / 1000:.1f} km · {duration_min} min loop · {shade_pct:.0f}% shade",
            "is_recommended": index == 0,
        }
        route.update(build_route_comfort(route, include_layers=False))
        route.update(
            _quick_classification_fields(
                {
                    "shade_pct": shade_pct,
                    "avg_canopy_pct": candidate.get("shade_pct"),
                    "highway": candidate.get("highway") or "path",
                    "surface": candidate.get("surface") or "paved",
                    "traffic_stress": max(1.0, min(4.0, 4.0 - quiet_score * 3.0)),
                },
                mode,
                departure_time=classification_departure,
            )
        )
        routes.append(route)
        await async_set_json("route_enrichment", route_id, {"status": "complete", "route_id": route_id, "route": route, "enrichment": route}, 3600)
    routes.sort(key=lambda item: item.get("composite_score", 0), reverse=True)
    for idx, route in enumerate(routes):
        route["is_recommended"] = idx == 0
    return {"routes": routes}


async def _route_from_cache(route_id: str) -> dict[str, Any]:
    cached = await async_get_json("route_enrichment", route_id)
    if isinstance(cached, dict):
        route = cached.get("route") or cached.get("enrichment") or cached
        if isinstance(route, dict):
            return route
    raise HTTPException(status_code=404, detail="Route not found or expired")


@router.get("/v1/forecast/pre-walk")
async def pre_walk_forecast(route_id: str, departure_time: str, city_slug: str | None = None) -> dict[str, Any]:
    departure = _parse_dt(departure_time)
    if departure is None:
        raise HTTPException(status_code=400, detail="departure_time is required")
    route = await _route_from_cache(route_id)
    shade_score = route.get("shade_score") or {}
    shade_at_departure = float(route.get("avg_shade_percent") or shade_score.get("avg_shade_percent") or 0)
    if shade_at_departure <= 0 and route.get("shade_segments"):
        values = [float(seg.get("shade_percent") or seg.get("shade_pct") or 0) for seg in route["shade_segments"]]
        shade_at_departure = sum(values) / max(len(values), 1)
    optimal_windows = []
    for offset_hours, label, bonus in [(-1, "Best window today", 13), (9, "Good evening option", 7)]:
        start = departure + timedelta(hours=offset_hours)
        end = start + timedelta(hours=2)
        optimal_windows.append(
            {
                "start_time": start.isoformat(),
                "end_time": end.isoformat(),
                "shade_pct": round(min(100.0, shade_at_departure + bonus), 1),
                "comfort_score": round(min(10.0, 5.0 + (shade_at_departure + bonus) / 25.0), 1),
                "label": label,
            }
        )
    heat_advisory = shade_at_departure < 25 and 10 <= departure.hour <= 17
    return {
        "route_id": route_id,
        "departure_time": departure.isoformat(),
        "shade_at_departure": round(shade_at_departure, 1),
        "shade_type": "combined" if shade_at_departure >= 55 else "tree" if shade_at_departure >= 30 else "exposed",
        "comfort_score_at_departure": round(min(10.0, 5.0 + shade_at_departure / 25.0), 1),
        "optimal_windows": optimal_windows,
        "heat_advisory": heat_advisory,
        "heat_advisory_text": "This route has long exposed sections at that time." if heat_advisory else None,
    }


@router.post("/v1/trips/complete")
async def complete_trip(body: TripCompleteRequest) -> dict[str, Any]:
    route = await _route_from_cache(body.route_id)
    start = _parse_dt(body.actual_start_time)
    end = _parse_dt(body.actual_end_time)
    if start is None or end is None:
        raise HTTPException(status_code=400, detail="actual_start_time and actual_end_time are required")
    duration_min = max(1, int(round((end - start).total_seconds() / 60.0)))
    shade_score = route.get("shade_score") or {}
    shade_pct = float(route.get("avg_shade_percent") or shade_score.get("avg_shade_percent") or 0)
    tree_pct = round(shade_pct * 0.56, 1)
    building_pct = round(max(0.0, shade_pct - tree_pct), 1)
    sun_avoided = int(round(duration_min * shade_pct / 100.0))
    comfort = round(min(10.0, 5.0 + shade_pct / 25.0), 1)
    city_name = CITIES.get(body.city_slug or route.get("coverage_city") or "", None)
    city_label = city_name.name if city_name else (body.city_slug or "your city")
    badges = route.get("classifications") or []
    summary_id = uuid.uuid4().hex
    return {
        "summary_id": summary_id,
        "headline": "A great walk.",
        "body": (
            f"You traveled {body.distance_walked_m / 1609.34:.1f} miles and spent {shade_pct:.0f}% of it in shade - "
            f"{tree_pct:.0f}% from tree canopy, {building_pct:.0f}% from buildings. "
            f"You avoided about {sun_avoided} minutes of direct sun exposure."
        ),
        "stats": {
            "distance_m": round(body.distance_walked_m, 1),
            "duration_min": duration_min,
            "shade_pct": round(shade_pct, 1),
            "tree_shade_pct": tree_pct,
            "building_shade_pct": building_pct,
            "comfort_score": comfort,
            "sun_avoided_min": sun_avoided,
            "dominant_shade_type": "combined" if building_pct > 10 and tree_pct > 10 else "tree" if tree_pct >= building_pct else "building",
        },
        "badges_earned": badges,
        "shareable_card": {
            "headline": f"My walk was {comfort:.1f}/10",
            "subheadline": f"{shade_pct:.0f}% shaded · {body.distance_walked_m / 1609.34:.1f} miles · {city_label}",
            "shade_type": "combined" if building_pct > 10 and tree_pct > 10 else "tree",
            "badge_labels": [badge.get("display_label") for badge in badges[:3] if isinstance(badge, dict)],
        },
    }


# ---------------------------------------------------------------------------
# MARK: — Endpoint: GET /v1/routes/preview (pinned-destination shade preview)
# MARK: — Endpoint: POST /v1/routes/wander (time-budget comfort loop discovery)
# MARK: — Endpoint: GET /v1/shade/current (shade seek mode)
# ---------------------------------------------------------------------------

_GEOHASH_BASE32 = "0123456789bcdefghjkmnpqrstuvwxyz"


def _geohash(lat: float, lng: float, precision: int = 8) -> str:
    lat_range = [-90.0, 90.0]
    lng_range = [-180.0, 180.0]
    chars: list[str] = []
    bits = 0
    bit_count = 0
    even = True
    while len(chars) < precision:
        if even:
            mid = (lng_range[0] + lng_range[1]) / 2
            if lng >= mid:
                bits = (bits << 1) | 1
                lng_range[0] = mid
            else:
                bits <<= 1
                lng_range[1] = mid
        else:
            mid = (lat_range[0] + lat_range[1]) / 2
            if lat >= mid:
                bits = (bits << 1) | 1
                lat_range[0] = mid
            else:
                bits <<= 1
                lat_range[1] = mid
        even = not even
        bit_count += 1
        if bit_count == 5:
            chars.append(_GEOHASH_BASE32[bits])
            bits = 0
            bit_count = 0
    return "".join(chars)


def _city_local_now(city: str) -> datetime:
    from zoneinfo import ZoneInfo

    try:
        return datetime.now(ZoneInfo(CITIES[city].timezone))
    except Exception:
        return datetime.now(timezone.utc)


def _distance_label(distance_m: float) -> str:
    miles = distance_m / 1609.344
    if miles < 0.1:
        return f"{int(round(distance_m * 3.28084 / 10) * 10)} ft"
    return f"{miles:.1f} mi"


def _duration_label(minutes: int, mode: str) -> str:
    verb = "ride" if mode == "cyclist" else "walk"
    if minutes >= 60:
        hours, rem = divmod(minutes, 60)
        if rem:
            return f"{hours} hr {rem} min {verb}"
        return f"{hours} hr {verb}"
    return f"{minutes} min {verb}"


def _best_departure_label(city: str, shade_pct: float, sparse_shade_data: bool) -> str:
    """Server-generated departure guidance constrained to 6AM-8PM local time."""
    local_now = _city_local_now(city)
    hour = local_now.hour

    if hour < 6:
        suggestion = "Best time to walk: after sunrise, before 10 AM"
    elif hour >= 20:
        suggestion = "Best time to walk: tomorrow morning, before 10 AM"
    elif shade_pct >= 60:
        suggestion = "Best time to walk: now — this path stays well shaded"
    elif hour < 10:
        suggestion = "Best time to walk: now, while the sun is still low"
    elif hour < 17:
        evening = max(hour + 1, 17)
        suggestion = f"Best time to walk: after {evening - 12} PM, once the sun drops"
    else:
        suggestion = "Best time to walk: now — the sun is low"

    if sparse_shade_data:
        return f"{suggestion} · estimate"
    return suggestion


def _strip_segments(shade_segments: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Compact shade-strip payload: type + fraction per block, in route order."""
    strip: list[dict[str, Any]] = []
    for segment in shade_segments:
        start = float(segment.get("start_pct") or 0.0)
        end = float(segment.get("end_pct") or 0.0)
        strip.append(
            {
                "shade_type": segment.get("shade_type") or "exposed",
                "fraction": round(max(0.0, end - start), 4),
                "shade_pct": float(segment.get("shade_percent") or 0.0),
            }
        )
    return strip


@router.get("/v1/routes/preview")
async def route_preview(
    origin_lat: float = Query(..., ge=-90, le=90),
    origin_lng: float = Query(..., ge=-180, le=180),
    dest_lat: float = Query(..., ge=-90, le=90),
    dest_lng: float = Query(..., ge=-180, le=180),
    travel_mode: str = "pedestrian",
    city_slug: str | None = None,
) -> dict[str, Any]:
    """Lightweight shade-first preview for a pinned destination.

    Returns headline shade stats and a strip-ready segment list — no
    turn-by-turn. Cached on the origin/destination geohash pair so repeated
    pins in the same block are served from Redis.
    """
    import networkx as nx

    city = _city_slug(origin_lat, origin_lng, city_slug)
    mode = _canonical_mode(travel_mode)
    _, time_key = _time_bucket(datetime.now(timezone.utc).isoformat(), minutes=15)
    cache_key = f"preview:{_geohash(origin_lat, origin_lng)}_{_geohash(dest_lat, dest_lng)}:{mode}:{time_key}"
    cached = await async_get_json("route_preview", cache_key)
    if isinstance(cached, dict):
        return cached

    city_graph = await _load_roundtrip_graph(city)
    from backend.pedestrian_graph import nearest_node

    origin_node = nearest_node(city, origin_lat, origin_lng)
    dest_node = nearest_node(city, dest_lat, dest_lng)
    if origin_node is None or dest_node is None:
        raise HTTPException(status_code=503, detail="Routing graph unavailable for this city")
    if origin_node == dest_node:
        raise HTTPException(status_code=400, detail="Pin a destination a little farther away to preview a walk")

    try:
        node_path = nx.dijkstra_path(city_graph.graph, origin_node, dest_node, weight=_distance_weight)
    except (nx.NetworkXNoPath, nx.NodeNotFound):
        raise HTTPException(status_code=404, detail="No walkable path found to that pin")

    stats = _path_stats(city_graph.graph, node_path)
    distance_m = float(stats.get("distance_m") or 0.0)
    if distance_m <= 0 or len(stats.get("coords") or []) < 2:
        raise HTTPException(status_code=404, detail="No walkable path found to that pin")

    duration_min = max(1, int(round(distance_m / (250 if mode == "cyclist" else 80))))
    shade_score = _shade_score_from_edge_segments(
        stats.get("edge_segments") or [],
        fallback_shade_pct=float(stats.get("shade_pct") or 0.0),
    )
    shade_segments = shade_score.get("shade_segments") or []
    shade_pct = float(shade_score.get("avg_shade_percent") or 0.0)
    sparse = (
        sum(1 for seg in shade_segments if float(seg.get("confidence") or 0.0) >= 0.6)
        < max(1, len(shade_segments)) * 0.6
    )

    comfort = build_route_comfort(
        {
            "distance_m": distance_m,
            "avg_shade_percent": shade_pct,
            "shade_segments": shade_segments,
            "surface_score": stats.get("surface_score"),
            "traffic_speed_score": stats.get("quiet_score"),
        },
        include_layers=False,
    )

    payload = {
        "preview_id": uuid.uuid4().hex,
        "shade_pct": round(shade_pct, 1),
        "shade_headline": f"{shade_pct:.0f}% of this walk is shaded",
        "shade_segments": _strip_segments(shade_segments),
        "shade_source": "computed" if shade_segments and not sparse else "city_average" if not shade_segments else "computed",
        "cpcs_label": f"{comfort['route_comfort_score']} · {comfort['route_comfort_label']}",
        "comfort_score": comfort["route_comfort_score"],
        "comfort_label": comfort["route_comfort_label"],
        "distance_label": _distance_label(distance_m),
        "duration_label": _duration_label(duration_min, mode),
        "best_departure_label": _best_departure_label(city, shade_pct, sparse),
        "polyline": _sample_route_coords(stats.get("coords") or [], max_points=120),
        "via_names": stats.get("via_names") or [],
        "city": CITIES[city].name,
        "generated_at": datetime.now(timezone.utc).isoformat(),
    }
    await async_set_json("route_preview", cache_key, payload, 600)
    return payload


class WanderRequest(BaseModel):
    origin_lat: float = Field(..., ge=-90, le=90)
    origin_lng: float = Field(..., ge=-180, le=180)
    duration_minutes: int = Field(..., ge=20, le=120)
    mode: Literal["walk", "bike", "pedestrian", "cyclist"] = "walk"
    city_slug: str | None = None


@router.post("/v1/routes/wander")
async def wander_loops(body: WanderRequest) -> dict[str, Any]:
    """Comfort corridor discovery: every comfortable loop that fits a time budget."""
    city = _city_slug(body.origin_lat, body.origin_lng, body.city_slug)
    mode = _canonical_mode(body.mode)
    avg_speed = 250 if mode == "cyclist" else 80
    target_distance_m = max(500.0, min(25000.0, float(body.duration_minutes) * avg_speed))

    city_graph = await _load_roundtrip_graph(city)
    from backend.pedestrian_graph import nearest_node

    origin_node = nearest_node(city, body.origin_lat, body.origin_lng)
    if origin_node is None:
        raise HTTPException(status_code=503, detail="Routing graph unavailable for this city")

    candidates = await _generate_graph_loops(
        city,
        city_graph,
        origin_node,
        body.origin_lat,
        body.origin_lng,
        target_distance_m,
        "shade",
        max_loops=5,
    )
    if not candidates:
        raise HTTPException(status_code=404, detail="No comfortable loops found for that time budget")

    loops = []
    for index, candidate in enumerate(candidates):
        distance_m = float(candidate.get("distance_m") or 0.0)
        duration_min = max(1, int(round(distance_m / avg_speed)))
        shade_score = _shade_score_from_edge_segments(
            candidate.get("edge_segments") or [],
            fallback_shade_pct=float(candidate.get("shade_pct") or 0.0),
        )
        shade_segments = shade_score.get("shade_segments") or []
        shade_pct = float(shade_score.get("avg_shade_percent") or 0.0)
        comfort = build_route_comfort(
            {
                "distance_m": distance_m,
                "avg_shade_percent": shade_pct,
                "shade_segments": shade_segments,
                "surface_score": candidate.get("surface_score"),
                "traffic_speed_score": candidate.get("quiet_score"),
            },
            include_layers=False,
        )
        loop_id = uuid.uuid4().hex
        loops.append(
            {
                "loop_id": loop_id,
                "shade_pct": round(shade_pct, 1),
                "comfort_score": comfort["route_comfort_score"],
                "cpcs_label": f"{comfort['route_comfort_score']} · {comfort['route_comfort_label']}",
                "shade_segments": _strip_segments(shade_segments),
                "polyline": candidate.get("coords") or [],
                "distance_label": _distance_label(distance_m),
                "duration_label": _duration_label(duration_min, mode),
                "via_names": list(candidate.get("via_names") or []),
                "is_recommended": index == 0,
            }
        )

    best = loops[0]
    return {
        "loops": loops,
        "summary": (
            f"Found {len(loops)} comfortable loop{'s' if len(loops) != 1 else ''} nearby. "
            f"Best: {best['shade_pct']:.0f}% shaded, {best['cpcs_label']}."
        ),
        "generated_at": datetime.now(timezone.utc).isoformat(),
    }


def _shade_duration_label(shade_type: str, city: str) -> str:
    local_now = _city_local_now(city)
    hour = local_now.hour
    if shade_type == "tree":
        return "Tree shade available here through the day"
    if hour < 12:
        return "Building shadow — shaded through late morning"
    if hour < 16:
        return "Building shadow — shaded into the afternoon"
    return "Building shadow — shaded until approximately sunset"


@router.get("/v1/shade/current")
async def current_shade(
    lat: float = Query(..., ge=-90, le=90),
    lng: float = Query(..., ge=-180, le=180),
    radius_m: int = Query(default=600, ge=100, le=2000),
    city_slug: str | None = None,
) -> FeatureCollection:
    """Streets currently in shade near a point, as GeoJSON for shade seek mode.

    Canopy values come from precomputed NLCD avg_canopy_pct only; ways with
    NULL canopy are excluded rather than imputed. Cached per geohash-6 cell in
    15-minute buckets.
    """
    city = _city_slug(lat, lng, city_slug)
    _, time_key = _time_bucket(datetime.now(timezone.utc).isoformat(), minutes=15)
    cache_key = f"shade_current:{city}:{_geohash(lat, lng, precision=6)}:{radius_m}:{time_key}"
    cached = await async_get_json("map_layers", cache_key)
    if isinstance(cached, dict):
        return cached

    sql = text(
        """
        SELECT w.id, ST_AsGeoJSON(w.geom) AS geometry, w.name,
               w.avg_canopy_pct AS shade_pct
        FROM osm_ways w
        WHERE w.city = :city
          AND w.highway IS NOT NULL
          AND w.avg_canopy_pct IS NOT NULL
          AND ST_DWithin(w.geom::geography, ST_SetSRID(ST_MakePoint(:lng, :lat), 4326)::geography, :radius_m)
        ORDER BY w.avg_canopy_pct DESC
        LIMIT 800
        """
    )
    async with AsyncSessionLocal() as session:
        rows = (await session.execute(sql, {"city": city, "lat": lat, "lng": lng, "radius_m": radius_m})).mappings().all()

    features: list[dict[str, Any]] = []
    for row in rows:
        shade_pct = float(row.get("shade_pct") or 0.0)
        geom = json.loads(row["geometry"]) if isinstance(row["geometry"], str) else row["geometry"]
        shade_type = "tree" if shade_pct >= 40 else "exposed"
        features.append(
            {
                "type": "Feature",
                "geometry": geom,
                "properties": {
                    "way_id": row.get("id"),
                    "name": row.get("name"),
                    "shade_pct": round(shade_pct, 1),
                    "shade_type": shade_type,
                    "is_shaded_now": shade_pct >= 40,
                    "duration_label": _shade_duration_label(shade_type, city) if shade_pct >= 40 else "Exposed to the sun right now",
                },
            }
        )

    payload: FeatureCollection = {
        "type": "FeatureCollection",
        "crs": {"type": "name", "properties": {"name": "urn:ogc:def:crs:OGC:1.3:CRS84"}},
        "features": features,
        "generated_at": datetime.now(timezone.utc).isoformat(),
    }
    await async_set_json("map_layers", cache_key, payload, 900)
    return payload


# MARK: — Endpoint: POST /v1/routes/shade-polyline (nationwide polyline shade)
class PolylineShadeRequest(BaseModel):
    polyline: list[Coord] = Field(..., min_length=2, max_length=400)  # [[lng, lat], ...]
    departure_time: str | None = None


@router.post("/v1/routes/shade-polyline")
# NOTE: @limiter.limit("20/minute") deliberately removed — it broke request
# body parsing entirely. Every call (any client, any well-formed body) failed
# with a 422 "loc: query.body, Field required", meaning this endpoint has
# been completely non-functional in production: 100% of calls failed, so
# route.shadeSegments (the per-segment breakdown behind the map's shade-type
# line coloring) never got populated for any route in any city. Confirmed by
# direct reproduction — removing only this decorator fixed it immediately,
# no other change needed. Rate limiting is now done manually inside the
# function body via check_rate_limit() (see below) instead of a decorator,
# specifically to avoid whatever FastAPI/slowapi interaction caused this.
async def shade_for_polyline(
    request: Request,
    body: PolylineShadeRequest,
    authorization: str | None = Header(default=None, alias="Authorization"),
    x_device_id: str | None = Header(default=None, alias="X-Device-ID"),
) -> dict[str, Any]:
    """Three-tier shade for a CLIENT-PROVIDED polyline, independent of backend
    routing coverage.

    This is the nationwide shade path: it runs the same 3-tier engine as route
    enrichment (Tier 1 city fusion where ingested, Tier 2 NLCD national raster
    everywhere else in the contiguous US, Tier 3 graceful fallback) directly on
    the route geometry the client already has — so shade works anywhere, not
    only where the backend can graph-route.
    """
    _, identity_key, _ = await require_user_or_device(authorization, x_device_id)
    client_ip = request.client.host if request.client else "unknown"
    # Per-identity limit is the primary control; the looser per-IP limit is a
    # backstop against someone generating a fresh device ID per request to
    # dodge the first one.
    await check_rate_limit(f"shade-polyline:id:{identity_key}", limit=20, window_s=60)
    await check_rate_limit(f"shade-polyline:ip:{client_ip}", limit=60, window_s=60)

    from backend.routers.routing import _normalize_shade_segments_for_client
    from backend.shade.route_shade import compute_fused_route_shade

    clean = []
    for coordinate in body.polyline:
        if not isinstance(coordinate, (list, tuple)) or len(coordinate) < 2:
            continue
        try:
            lon, lat = float(coordinate[0]), float(coordinate[1])
        except (TypeError, ValueError):
            continue
        if math.isfinite(lon) and math.isfinite(lat) and -180 <= lon <= 180 and -90 <= lat <= 90:
            clean.append([lon, lat])
    if len(clean) < 2:
        raise HTTPException(status_code=422, detail="polyline must have at least 2 [lng, lat] points")

    dt = _parse_dt(body.departure_time) or datetime.now(timezone.utc)
    fallback = {"avg_shade_percent": 0.0, "shade_segments": []}
    shade = await compute_fused_route_shade([clean], dt, None, fallback)
    _normalize_shade_segments_for_client(shade)
    shade["generated_at"] = datetime.now(timezone.utc).isoformat()
    return shade


# MARK: — Endpoint: GET /v1/shade/raster-status (NLCD national raster diagnostics)
@router.get("/v1/shade/raster-status")
async def shade_raster_status() -> dict[str, Any]:
    """Secret-safe diagnostics for the NLCD national raster — surfaces why
    Tier-2 (nationwide) shade returns canopy_fallback instead of nlcd_national."""
    from backend.shade.nlcd_national import raster_diagnostics_isolated

    return await raster_diagnostics_isolated()
