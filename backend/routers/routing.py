"""Shaded route calculation endpoint."""
import asyncio
import copy
import hashlib
import json
import logging
import math
import time
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Optional

from fastapi import APIRouter, Depends, HTTPException, Header, Query, Request
from pydantic import BaseModel, Field

logger = logging.getLogger("brightmaps.routing")

from backend.deps import EffectiveTier, get_effective_tier, limiter, ShadedRouteRequest, require_user_or_device
from backend.buildings import fetch_buildings_corridor
from backend.shade.nlcd_national import sample_canopy_along_route_isolated
from backend.shade.route_shade import compute_fused_route_shade, night_shade_result
from backend.routing import get_routes
from backend.shade_scorer import rank_routes
from backend.bike_infra import fetch_bike_infrastructure
from backend.sidewalk_infra import fetch_pedestrian_infrastructure
from backend.transit import get_transit_route
from backend.solar import get_sun_position
from backend.safety import fetch_crime_incidents, score_path_safety_from_incidents
from backend.elevation import get_route_elevation_profile
from backend.trees import fetch_tree_canopy_corridor
from backend.neighborhood import fetch_walkscore, get_zcta_for_coords, fetch_census_by_zcta, compute_neighborhood_vibe
from backend.landmarks import enrich_steps_with_landmarks
from backend.surface_scorer import SurfaceScorer
from backend.lighting_scorer import LightingScorer
from backend.traffic_speed_scorer import TrafficSpeedScorer
from backend.approved_cities import certification_for_point, route_shade_reliability
from backend.city_coverage import coverage_profile_for_point
from backend.google_environment import fetch_google_air_quality, fetch_google_elevation_profile, fetch_google_pollen
from backend.microclimate import score_route_microclimate
from backend.time_optimizer import compute_departure_windows
from backend.walk_score import compute_brightmaps_walk_score
from backend.multimodal import summarize_multimodal_options
from backend.redis_store import async_get_json, async_set_json
from backend.config.cities import city_for_polyline
from backend.services.classification_engine import classify_route_fields, default_route_classification_fields
from backend.services.comfort_profile_service import build_route_comfort, get_user_weights
from backend.spatial_queries import (
    fetch_crossings_corridor_postgis,
    fetch_osm_ways_corridor_postgis,
    should_use_postgis_for_polylines,
)
from backend.pqs.corridor import CorridorResult, CROSSING_MATCH_GATE_M, evaluate_polyline_with_crossings
from backend.pqs.crossings import crossing_severity_cap
from backend.pqs.contract import (
    build_path_quality_payload,
    should_replace_path_quality,
    unavailable_path_quality_payload,
)
from backend.pqs.incline import incline_modifier
from backend.pqs.lts import dominant_cycleway as _dominant_cycleway
from backend.pqs.scoring import aggregate_route_pqs

from cachetools import TTLCache

router = APIRouter()

_ROUTE_CACHE_TTL_S = 90
SHADE_RESPONSE_VERSION = "shade-available-via-v6-endpoint-guard"
_route_response_cache: TTLCache = TTLCache(maxsize=120, ttl=_ROUTE_CACHE_TTL_S)

_BASE_ROUTES_CACHE_TTL_S = 300
_base_routes_cache: TTLCache = TTLCache(maxsize=220, ttl=_BASE_ROUTES_CACHE_TTL_S)

_NEIGHBORHOOD_CACHE_TTL_S = 600
_neighborhood_cache: TTLCache = TTLCache(maxsize=80, ttl=_NEIGHBORHOOD_CACHE_TTL_S)

# Route envelope cache keyed by route_id (UUID per returned route). Allows the
# /api/routes/{route_id}/details endpoint to fetch heavy enrichment lazily after
# the geometry + summary scores have already been delivered to the client.
_ROUTE_ENVELOPE_TTL_S = 600
_route_envelope_cache: TTLCache = TTLCache(maxsize=400, ttl=_ROUTE_ENVELOPE_TTL_S)

_ROUTE_ENRICHMENT_TTL_S = 300
_route_enrichment_cache: TTLCache = TTLCache(maxsize=500, ttl=_ROUTE_ENRICHMENT_TTL_S)
_route_enrichment_tasks: dict[str, asyncio.Task] = {}
_graph_load_tasks: dict[str, asyncio.Task] = {}

# The Atlanta coverage box is intentionally broader than some loaded graph
# extracts. Never route from a distant graph edge when a suburb is outside the
# actual graph: fall back to Google/OSRM instead.
_GRAPH_MAX_ENDPOINT_SNAP_M = 500.0

SHADE_TYPE_COLORS = {
    "tree": "#2D6A4F",
    "building": "#D4A843",
    "combined": "#1A6E3A",
    "mixed": "#1A6E3A",
    "exposed": "#F5F0D0",
}

SHADE_TYPE_LABELS = {
    "tree": "Tree shade",
    "building": "Building shade",
    "combined": "Tree and building shade",
    "mixed": "Mixed shade",
    "exposed": "Exposed",
}


class ShadeSegmentPayload(BaseModel):
    segment_id: str
    geometry: dict[str, Any] | None = None
    shade_type: str
    shade_label: str
    shade_color_hex: str


class RouteShadeSummaryPayload(BaseModel):
    shade_percentage: int
    shade_label: str
    shade_narrative: str
    shaded_distance_meters: float
    dominant_shade_type: str
    dominant_shade_label: str
    shade_color_hex: str
    canopy_available: bool
    shadow_available: bool
    is_daylight: bool = True


async def _redis_backed_get(cache: TTLCache, namespace: str, key: str) -> Any | None:
    cached = cache.get(key)
    if cached is not None:
        return cached
    try:
        redis_cached = await asyncio.wait_for(async_get_json(namespace, key), timeout=0.8)
    except Exception as exc:
        logger.debug("Redis cache get skipped for %s:%s: %s", namespace, key[:32], exc)
        redis_cached = None
    if redis_cached is not None:
        cache[key] = redis_cached
    return redis_cached


async def _redis_backed_set(
    cache: TTLCache,
    namespace: str,
    key: str,
    value: Any,
    ttl_seconds: int,
) -> None:
    cache[key] = value
    try:
        await asyncio.wait_for(async_set_json(namespace, key, value, ttl_seconds), timeout=0.8)
    except Exception as exc:
        logger.debug("Redis cache set skipped for %s:%s: %s", namespace, key[:32], exc)


def _redis_backed_set_background(
    cache: TTLCache,
    namespace: str,
    key: str,
    value: Any,
    ttl_seconds: int,
) -> None:
    cache[key] = value
    try:
        async def _write() -> None:
            try:
                await asyncio.wait_for(async_set_json(namespace, key, value, ttl_seconds), timeout=0.8)
            except Exception as exc:
                logger.debug("Redis background cache set skipped for %s:%s: %s", namespace, key[:32], exc)

        asyncio.create_task(_write())
    except RuntimeError:
        pass


async def _fetch_neighborhood_cached(lat: float, lng: float) -> dict:
    """Fetch and cache neighborhood intelligence for a coordinate."""
    key = f"{round(lat, 4)},{round(lng, 4)}"
    cached = await _redis_backed_get(_neighborhood_cache, "route_neighborhood", key)
    if cached is not None:
        return cached

    try:
        end_walkscore, end_zcta = await asyncio.gather(
            fetch_walkscore(lat, lng),
            get_zcta_for_coords(lat, lng),
        )
        end_census = await fetch_census_by_zcta(end_zcta) if end_zcta else {}
        end_vibe = compute_neighborhood_vibe(end_census, end_walkscore)
        result = {
            "zcta": end_zcta,
            "walk_score": end_walkscore.get("walk_score", 0),
            "walk_desc": end_walkscore.get("description", ""),
            "vibe_tags": end_vibe.get("tags", []),
            "pulse_score": end_vibe.get("pulse_score", 50),
            "median_income": end_census.get("median_income", 0),
            "transit_commute_pct": end_census.get("commute", {}).get("transit_pct", 0),
            "walk_commute_pct": end_census.get("commute", {}).get("walk_pct", 0),
            "bike_commute_pct": end_census.get("commute", {}).get("bike_pct", 0),
        }
        await _redis_backed_set(
            _neighborhood_cache,
            "route_neighborhood",
            key,
            result,
            _NEIGHBORHOOD_CACHE_TTL_S,
        )
        return result
    except Exception as e:
        logger.warning("Neighborhood data error: %s", e)
        # Do NOT cache failures — allow retry on next request
        return {}


def _base_routes_cache_key(req: ShadedRouteRequest) -> str:
    # Routes themselves don't depend on shade/safety prefs; cache by endpoints + mode.
    # Round to reduce cache fragmentation while keeping routes stable.
    return "|".join([
        req.mode,
        req.bike_type,
        "avoidbusy" if req.avoid_busy_intersections else "standard",
        f"rest{req.rest_stop_interval_minutes}" if req.rest_stops_enabled else "norest",
        f"{round(req.start_lat, 5)}",
        f"{round(req.start_lng, 5)}",
        f"{round(req.end_lat, 5)}",
        f"{round(req.end_lng, 5)}",
    ])


def _haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371000
    p1 = math.radians(lat1)
    p2 = math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def _score_bike_infra(polyline: list, bike_geojson: dict) -> float:
    """Return bike infra support score [0..1] from route proximity to bike facilities."""
    features = bike_geojson.get("features", []) if bike_geojson else []
    if not polyline or not features:
        return 0.0

    weighted_points = []
    weights = {
        "protected_lane": 1.0,
        "bike_trail": 0.95,
        "bike_lane": 0.75,
        "bike_path": 0.70,
        "shared_path": 0.65,
        "shared_lane": 0.45,
    }

    for feature in features:
        props = feature.get("properties", {})
        # Only score ways that actually have cycling infrastructure
        if not props.get("has_infra", False):
            continue
        infra = props.get("infra_type", "")
        w = weights.get(infra, 0.4)
        coords = feature.get("geometry", {}).get("coordinates", [])
        for i in range(0, len(coords), 3):
            if len(coords[i]) >= 2:
                weighted_points.append((coords[i][1], coords[i][0], w))

    if not weighted_points:
        return 0.0

    cell_deg = 0.00045
    buckets: dict[tuple[int, int], list[tuple[float, float, float]]] = {}
    for p_lat, p_lng, p_w in weighted_points:
        key = (int(p_lat / cell_deg), int(p_lng / cell_deg))
        buckets.setdefault(key, []).append((p_lat, p_lng, p_w))

    sample_hits = []
    for i in range(0, len(polyline), 4):
        lng, lat = polyline[i][0], polyline[i][1]
        best = 0.0
        min_dist = 1e9
        c_lat = int(lat / cell_deg)
        c_lng = int(lng / cell_deg)
        candidates = []
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                candidates.extend(buckets.get((c_lat + dy, c_lng + dx), []))
        if not candidates:
            candidates = weighted_points

        for p_lat, p_lng, p_w in candidates:
            d = _haversine_m(lat, lng, p_lat, p_lng)
            if d < min_dist:
                min_dist = d
                best = p_w
            if min_dist <= 10:
                break

        proximity = max(0.0, min(1.0, 1.0 - (min_dist / 45.0)))
        sample_hits.append(best * proximity)

    if not sample_hits:
        return 0.0
    return max(0.0, min(1.0, sum(sample_hits) / len(sample_hits)))


PROTECTED_BIKE_TYPES = {"protected_lane", "bike_trail", "bike_path"}
CAR_FREE_BIKE_TYPES = {"bike_trail", "bike_path"}


def _bike_eta_minutes(distance_m: float, elevation_gain_m: float, bike_type: str) -> float:
    """Deterministic bike ETA used by both graph and Google/OSRM routes.

    Google's bicycling ETA is inconsistent across markets and does not know the
    user's pedal/e-bike mode. Use distance + climb so cards and mode switches do
    not jump unpredictably.
    """
    miles = max(0.05, float(distance_m or 0.0) / 1609.34)
    climb_ft = max(0.0, float(elevation_gain_m or 0.0) * 3.28084)
    if bike_type == "electric":
        moving = (miles / 17.0) * 60.0
        climb = (climb_ft / 5200.0) * 60.0
        stops = min(3.0, max(0.35, miles * 0.38))
    elif bike_type == "scooter":
        moving = (miles / 13.0) * 60.0
        climb = (climb_ft / 6800.0) * 60.0
        stops = min(3.5, max(0.4, miles * 0.42))
    else:
        moving = (miles / 11.5) * 60.0
        climb = (climb_ft / 2600.0) * 60.0
        stops = min(5.0, max(0.55, miles * 0.62))
    return round(max(1.0, moving + climb + stops), 1)


def _bike_infra_stats(infra_segments: list[dict]) -> dict:
    if not infra_segments:
        return {"coverage": 0.0, "protected_coverage": 0.0, "car_free_coverage": 0.0, "score": 0.0}
    covered = 0
    protected = 0
    car_free = 0
    weighted = 0.0
    weights = {
        "protected_lane": 1.0,
        "bike_trail": 0.98,
        "bike_path": 0.90,
        "bike_lane": 0.68,
        "shared_path": 0.58,
        "shared_lane": 0.34,
    }
    for seg in infra_segments:
        if not seg.get("has_infra"):
            continue
        covered += 1
        infra_type = seg.get("infra_type")
        if infra_type in PROTECTED_BIKE_TYPES:
            protected += 1
        if infra_type in CAR_FREE_BIKE_TYPES:
            car_free += 1
        weighted += weights.get(infra_type, 0.45)
    total = len(infra_segments)
    return {
        "coverage": covered / total,
        "protected_coverage": protected / total,
        "car_free_coverage": car_free / total,
        "score": weighted / total,
    }


def _max_grade_percent(elevation: dict, distance_m: float) -> float:
    elevations = elevation.get("elevations") or []
    if len(elevations) < 2 or distance_m <= 0:
        return 0.0
    segment_run_m = max(1.0, distance_m / max(1, len(elevations) - 1))
    max_grade = 0.0
    for prev, current in zip(elevations, elevations[1:]):
        max_grade = max(max_grade, abs(float(current) - float(prev)) / segment_run_m * 100.0)
    return round(max_grade, 1)


def _route_preference_penalty(route: dict, req: ShadedRouteRequest) -> float:
    elevation = route.get("elevation") or {}
    penalty = 0.0
    if req.max_elevation_gain_ft is not None:
        gain_ft = float(elevation.get("gain") or elevation.get("elevation_gain") or 0) * 3.28084
        if gain_ft > req.max_elevation_gain_ft:
            penalty += min(18.0, (gain_ft - req.max_elevation_gain_ft) / 40.0)
    if req.max_grade_percent is not None:
        max_grade = _max_grade_percent(elevation, float(route.get("distance_m", 0) or 0))
        route["max_grade_percent"] = max_grade
        if max_grade > req.max_grade_percent:
            penalty += min(18.0, (max_grade - req.max_grade_percent) * 1.8)
    return round(penalty, 1)


def _point_to_segment_dist_m(
    p_lat: float, p_lng: float,
    a_lat: float, a_lng: float,
    b_lat: float, b_lng: float,
) -> float:
    """
    Minimum distance in metres from point P to line segment A→B.

    Uses a flat-earth projection centred on P so that both axes are in metres.
    This avoids the node-sampling error of the old approach: a route point on the
    *middle* of a long OSM way segment is correctly matched even when that way's
    nodes are far apart.
    """
    lat_m = 111_320.0
    lng_m = 111_320.0 * math.cos(math.radians(p_lat))

    ax = (a_lng - p_lng) * lng_m
    ay = (a_lat - p_lat) * lat_m
    bx = (b_lng - p_lng) * lng_m
    by = (b_lat - p_lat) * lat_m

    dx, dy = bx - ax, by - ay
    len_sq = dx * dx + dy * dy

    if len_sq < 1e-10:          # degenerate: A == B, treat as point
        return math.sqrt(ax * ax + ay * ay)

    # Parameter of the closest point on the infinite line, clamped to [0, 1]
    t = max(0.0, min(1.0, -(ax * dx + ay * dy) / len_sq))

    cx = ax + t * dx
    cy = ay + t * dy
    return math.sqrt(cx * cx + cy * cy)


def _segment_infra_coverage(
    polyline: list,
    infra_geojson: dict | None,
    threshold_m: float = 20.0,
) -> list:
    """
    For every polyline coordinate, find the nearest OSM way LINE SEGMENT within
    threshold_m and return that way's has_infra / infra_type classification.

    Key differences from the old approach:
    - Uses point-to-LINE-SEGMENT distance (not point-to-node): midpoints of long
      OSM way segments are matched correctly.
    - Reads has_infra directly from the feature property rather than inferring it
      from proximity to exclusively-positive indicators. Both positive (footway,
      sidewalk-tagged road) AND negative (road without sidewalk) features are
      present in infra_geojson, so the nearest way's classification is authoritative.
    - Threshold acts as a sanity-check ceiling: if the nearest way is > threshold_m
      away something is anomalous; default to has_infra: False.
    """
    features = (infra_geojson or {}).get("features", [])
    if not features:
        return [{"has_infra": False, "infra_type": None}] * len(polyline)

    # Build a list of (a_lat, a_lng, b_lat, b_lng, has_infra, infra_type) segments.
    # Every consecutive pair of coordinates in every linestring becomes one segment.
    segments: list[tuple[float, float, float, float, bool, str | None]] = []
    for feature in features:
        props = feature.get("properties", {})
        has_infra: bool = bool(props.get("has_infra", False))
        infra_type: str | None = props.get("infra_type")
        coords = feature.get("geometry", {}).get("coordinates", [])
        for i in range(len(coords) - 1):
            a, b = coords[i], coords[i + 1]
            if len(a) >= 2 and len(b) >= 2:
                # store (a_lat, a_lng, b_lat, b_lng, …)
                segments.append((a[1], a[0], b[1], b[0], has_infra, infra_type))

    if not segments:
        return [{"has_infra": False, "infra_type": None}] * len(polyline)

    # Spatial grid: cell ≈ 33 m × 33 m at mid-latitudes.
    # Index each segment by midpoint cell AND both endpoint cells so no segment
    # is missed even when it spans multiple cells.
    cell_deg = 0.0003
    buckets: dict[tuple[int, int], list[int]] = {}
    for idx, (a_lat, a_lng, b_lat, b_lng, _hi, _it) in enumerate(segments):
        mid_lat = (a_lat + b_lat) * 0.5
        mid_lng = (a_lng + b_lng) * 0.5
        for lat_, lng_ in ((a_lat, a_lng), (b_lat, b_lng), (mid_lat, mid_lng)):
            k = (int(lat_ / cell_deg), int(lng_ / cell_deg))
            if idx not in buckets.setdefault(k, []):
                buckets[k].append(idx)

    result = []
    for coord in polyline:
        r_lng, r_lat = coord[0], coord[1]
        c_row = int(r_lat / cell_deg)
        c_col = int(r_lng / cell_deg)

        # 5×5 cell neighbourhood ≈ ±82 m — large enough for any plausible threshold
        candidate_idxs: set[int] = set()
        for dy in range(-2, 3):
            for dx in range(-2, 3):
                for sidx in buckets.get((c_row + dy, c_col + dx), []):
                    candidate_idxs.add(sidx)

        if not candidate_idxs:
            result.append({"has_infra": False, "infra_type": None})
            continue

        min_dist = float("inf")
        nearest_has_infra = False
        nearest_infra_type: str | None = None

        for sidx in candidate_idxs:
            a_lat, a_lng, b_lat, b_lng, hi, it = segments[sidx]
            d = _point_to_segment_dist_m(r_lat, r_lng, a_lat, a_lng, b_lat, b_lng)
            if d < min_dist:
                min_dist = d
                nearest_has_infra = hi
                nearest_infra_type = it

        if min_dist <= threshold_m:
            result.append({"has_infra": nearest_has_infra, "infra_type": nearest_infra_type})
        else:
            result.append({"has_infra": False, "infra_type": None})

    return result


def _route_cache_key(req: ShadedRouteRequest, dep_iso_5m: str, detail: str = "") -> str:
    return "|".join([
        SHADE_RESPONSE_VERSION,
        f"{round(req.start_lat, 5)},{round(req.start_lng, 5)}",
        f"{round(req.end_lat, 5)},{round(req.end_lng, 5)}",
        dep_iso_5m,
        req.mode,
        req.bike_type,
        f"{req.shade_preference:.2f}",
        f"{req.safety_preference:.2f}",
        f"{req.max_grade_percent or 0:.1f}",
        f"{req.max_elevation_gain_ft or 0:.1f}",
        "1" if req.avoid_busy_intersections else "0",
        "1" if req.avoid_gravel else "0",
        "1" if req.avoid_steep_grades else "0",
        f"{req.rest_stop_interval_minutes}" if req.rest_stops_enabled else "0",
        req.route_priority,
        "1" if req.include_transit else "0",
        detail,
    ])


def _compute_walkability_index(route: dict) -> int:
    """Compute 0-100 walkability index from shade, safety, infra, and effort scores."""
    shade = route.get("shade_score", {}).get("avg_shade_percent", 0)
    safety = route.get("safety_score", 1.0) * 100
    infra = route.get("infra_coverage", 0.0) * 100
    effort = route.get("effort_score", 50)
    # Weighted average: safety 35%, infra 25%, effort 20%, shade 20%
    return round(safety * 0.35 + infra * 0.25 + effort * 0.20 + shade * 0.20)


def _duration_seconds(route: dict[str, Any]) -> float:
    if route.get("duration_s") is not None:
        return float(route.get("duration_s") or 0)
    if route.get("duration_min") is not None:
        return float(route.get("duration_min") or 0) * 60.0
    return 0.0


def _duration_minutes(route: dict[str, Any]) -> int:
    if route.get("duration_min") is not None:
        return max(1, int(round(float(route.get("duration_min") or 0))))
    return max(1, int(round(_duration_seconds(route) / 60.0)))


def _route_city_slug(polyline: list[list[float]]) -> str | None:
    city = city_for_polyline([polyline]) if polyline else None
    return city.slug if city else None


def _route_is_daylight(polyline: list[list[float]], dt: datetime) -> bool:
    """Cheap daylight check at a route's rough centroid, for callers that
    don't already have a sun position computed for the whole request."""
    if not polyline:
        return True
    lngs = [c[0] for c in polyline]
    lats = [c[1] for c in polyline]
    center_lat = (min(lats) + max(lats)) / 2
    center_lng = (min(lngs) + max(lngs)) / 2
    return bool(get_sun_position(center_lat, center_lng, dt).get("is_daylight"))


def _elevation_gain_m(elevation: dict[str, Any] | None) -> float:
    elev = elevation or {}
    return float(elev.get("gain", elev.get("elevation_gain", elev.get("gain_m", 0))) or 0)


def _classification_route_set(
    routes: list[dict[str, Any]],
    route_ids: list[str],
    req: ShadedRouteRequest,
) -> list[dict[str, Any]]:
    return [
        {
            "route_id": route_id,
            "distance_m": float(route.get("distance_m") or 0),
            "estimated_time_s": _duration_seconds(route),
            "origin": {"lat": req.start_lat, "lng": req.start_lng},
            "destination": {"lat": req.end_lat, "lng": req.end_lng},
            "turn_count": len(route.get("directions_steps") or []),
        }
        for route, route_id in zip(routes, route_ids)
    ]


def _route_type_for_index(index: int, route: dict[str, Any]) -> str:
    existing = str(route.get("route_type") or route.get("type") or "").strip()
    if existing:
        return existing
    return ["fastest", "shadiest", "greenest"][min(index, 2)]


def _real_route_labels(routes: list[dict[str, Any]], shade_percents: list[float]) -> list[str]:
    """Assign fastest/shadiest/greenest labels from actual computed data.

    Google's route-alternative ordering has no relationship to which route is
    actually shadiest — labeling by list position (the old behavior) could tag
    a route "Shade Route" that later turns out to have less real shade than an
    unlabeled sibling once enrichment finishes. Call this once shade % is known
    for every route in the set so the label always matches reality.
    """
    n = len(routes)
    if n == 0:
        return []
    labels = [""] * n
    durations = [_duration_seconds(r) for r in routes]
    fastest_idx = min(range(n), key=lambda i: durations[i])
    labels[fastest_idx] = "fastest"
    remaining = [i for i in range(n) if i != fastest_idx]
    if remaining:
        shadiest_idx = max(remaining, key=lambda i: shade_percents[i] if i < len(shade_percents) else 0.0)
        if (shade_percents[shadiest_idx] if shadiest_idx < len(shade_percents) else 0.0) > 5.0:
            labels[shadiest_idx] = "shadiest"
    for i in range(n):
        if not labels[i]:
            labels[i] = "greenest"
    return labels


def _elevation_has_profile_or_summary(elevation: dict[str, Any] | None) -> bool:
    if not elevation:
        return False
    if elevation.get("elevations") or elevation.get("profile"):
        return True
    return any(
        elevation.get(key) not in (None, "", [])
        for key in ("gain", "loss", "elevation_gain", "elevation_loss", "gain_m", "loss_m")
    )


def _elevation_is_nonzero(elevation: dict[str, Any] | None) -> bool:
    """Distinguishes a real elevation result from the degenerate 0/0
    placeholder (`_ensure_elevation_profile`'s synthesized fallback, or a
    total provider-failure result) — both of which pass
    `_elevation_has_profile_or_summary` since a placeholder still has a
    (all-zero) `elevations` list."""
    if not isinstance(elevation, dict):
        return False
    gain = elevation.get("gain") or elevation.get("elevation_gain") or 0
    loss = elevation.get("loss") or elevation.get("elevation_loss") or 0
    try:
        return float(gain) > 0 or float(loss) > 0
    except (TypeError, ValueError):
        return False


def _ensure_elevation_profile(
    elevation: dict[str, Any] | None,
    *,
    fallback_gain_m: float = 0.0,
    fallback_loss_m: float = 0.0,
) -> dict[str, Any]:
    """Keep route cards unblocked even if an upstream elevation provider returns only a summary."""
    elev = dict(elevation or {})
    raw_elevations = elev.get("elevations")
    if isinstance(raw_elevations, list) and len(raw_elevations) >= 2:
        return elev

    gain = float(
        elev.get("gain")
        or elev.get("elevation_gain")
        or elev.get("gain_m")
        or fallback_gain_m
        or 0.0
    )
    loss = float(
        elev.get("loss")
        or elev.get("elevation_loss")
        or elev.get("loss_m")
        or fallback_loss_m
        or 0.0
    )
    net = max(0.0, gain - loss)
    elev["elevations"] = [0.0, round(net, 1)]
    elev.setdefault("gain", round(gain, 1))
    elev.setdefault("loss", round(loss, 1))
    elev.setdefault("elevation_gain", round(gain, 1))
    elev.setdefault("elevation_loss", round(loss, 1))
    elev.setdefault("source", "summary_profile")
    return elev


def _entry_has_shade(entry: dict[str, Any] | None) -> bool:
    if not isinstance(entry, dict):
        return False
    shade = entry.get("shade_score") if isinstance(entry.get("shade_score"), dict) else {}
    return (
        bool(entry.get("shade_available"))
        or bool(entry.get("shade_segments"))
        or bool(shade.get("shade_segments"))
        or float(entry.get("avg_shade_percent") or shade.get("avg_shade_percent") or 0.0) > 0
    )


def _merge_route_entry(existing: dict[str, Any] | None, incoming: dict[str, Any]) -> dict[str, Any]:
    """Merge partial enrichment payloads without dropping already-ready shade/elevation."""
    if not isinstance(existing, dict):
        return incoming
    merged = {**existing, **incoming}

    if _entry_has_shade(existing) and not _entry_has_shade(incoming):
        for key in (
            "avg_shade_percent",
            "shade_score",
            "shade_available",
            "shade_summary",
            "shade_source",
            "shade_tier",
            "shade_segments",
            "tree_shade_pct",
            "building_shade_pct",
            "combined_shade_pct",
            "exposed_pct",
            "building_shadows_included",
            "shade_data_year",
            "shade_status",
        ):
            if key in existing:
                merged[key] = existing[key]

    existing_elevation = existing.get("elevation") if isinstance(existing.get("elevation"), dict) else None
    incoming_elevation = incoming.get("elevation") if isinstance(incoming.get("elevation"), dict) else None
    # Root cause of elevation staying stuck at 0ft: the main enrichment flow
    # captures its own local `elev` early (subject to a ~2.5s timeout) and
    # writes it unconditionally when it finally finishes several seconds
    # later — by which point the separate late-elevation-publish task may
    # have ALREADY written real data to this same cache entry. A placeholder
    # (`_ensure_elevation_profile`'s synthesized 2-point [0, net] stub)
    # still passes `_elevation_has_profile_or_summary` — it "has a profile,"
    # just not a real one — so the old check here couldn't tell the two
    # writers apart and let whichever wrote last win, even when that was the
    # main flow's stale placeholder clobbering real data that had already
    # arrived. Comparing on `_elevation_is_nonzero` instead means real data
    # always wins over a placeholder, regardless of write order.
    if _elevation_is_nonzero(existing_elevation) and not _elevation_is_nonzero(incoming_elevation):
        merged["elevation"] = existing_elevation
        merged["elevation_status"] = existing.get("elevation_status", "complete")

    return merged


async def _fetch_immediate_route_elevation(
    polyline: list[list[float]],
    *,
    fallback_gain_m: float = 0.0,
    fallback_loss_m: float = 0.0,
) -> dict[str, Any]:
    """Race Google and free DEM providers under one short latency budget."""
    elevation = await _fetch_fast_route_elevation(polyline, sample_count=50)
    return _ensure_elevation_profile(
        elevation if isinstance(elevation, dict) else {},
        fallback_gain_m=fallback_gain_m,
        fallback_loss_m=fallback_loss_m,
    )


async def _fetch_fast_route_elevation(
    polyline: list[list[float]],
    *,
    sample_count: int,
    timeout_s: float = 5.5,
) -> dict[str, Any]:
    """Race Google elevation against the free-DEM fallback and take whichever
    result is actually real first.

    A provider that fails (or both underlying free-DEM sources fail) still
    returns a dict with a same-length all-zero `elevations` list — an honest
    "we don't know" placeholder — which passes `_elevation_has_profile_or_summary`
    just as a genuine result would. If that degenerate zero happens to resolve
    faster than the other, still-in-flight provider (e.g. a fast local failure
    racing a slower-but-successful HTTP round trip), it used to win the race
    outright and get returned immediately, discarding the real data that was
    about to arrive a moment later. This is why hilly routes could show 0ft
    gain/loss even though elevation providers were working fine. Now a
    zero/placeholder candidate is only used as a last resort if nothing real
    shows up before the timeout.
    """
    tasks = [
        asyncio.create_task(fetch_google_elevation_profile(polyline, sample_count=sample_count)),
        asyncio.create_task(
            get_route_elevation_profile(
                polyline,
                sample_count=sample_count,
                prefer_google=False,
            )
        ),
    ]
    best_placeholder: dict[str, Any] = {}
    try:
        for completed in asyncio.as_completed(tasks, timeout=timeout_s):
            try:
                candidate = await completed
            except Exception as exc:
                logger.debug("Elevation provider failed: %s", exc)
                continue
            if not isinstance(candidate, dict) or not _elevation_has_profile_or_summary(candidate):
                continue
            if _elevation_is_nonzero(candidate):
                return candidate
            best_placeholder = candidate
    except TimeoutError:
        logger.warning("Elevation providers exceeded %.1fs latency budget", timeout_s)
    finally:
        for task in tasks:
            if not task.done():
                task.cancel()
        await asyncio.gather(*tasks, return_exceptions=True)
    return best_placeholder


class RouteElevationRequest(BaseModel):
    route_coords: list[list[float]] = Field(min_length=2, max_length=400)
    sample_count: int = Field(default=48, ge=2, le=120)


@router.post("/routes/elevation")
@limiter.limit("20/minute")
async def route_elevation(
    request: Request,
    body: RouteElevationRequest,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
    x_device_id: Optional[str] = Header(default=None, alias="X-Device-ID"),
) -> dict[str, Any]:
    """Fast server-side elevation fill for route cards."""
    await require_user_or_device(authorization, x_device_id)
    polyline = body.route_coords
    if len(polyline) < 2:
        raise HTTPException(status_code=400, detail="Route needs at least two coordinates")
    if any(
        len(coordinate) < 2
        or not all(isinstance(value, (int, float)) and math.isfinite(value) for value in coordinate[:2])
        or not (-180 <= coordinate[0] <= 180 and -90 <= coordinate[1] <= 90)
        for coordinate in polyline
    ):
        raise HTTPException(status_code=422, detail="Route coordinates must be valid [longitude, latitude] pairs")
    elevation = await _fetch_fast_route_elevation(polyline, sample_count=body.sample_count)
    normalized = _ensure_elevation_profile(elevation if isinstance(elevation, dict) else {})
    return {
        "status": "complete" if _elevation_has_profile_or_summary(normalized) else "pending",
        "elevation": normalized,
    }


def _complete_route_enrichment_payload(route_id: str, entry: dict[str, Any]) -> dict[str, Any]:
    return {
        "status": "complete",
        "route_id": route_id,
        "route": entry,
        "enrichment": entry,
    }


async def _publish_route_classification_when_ready(
    *,
    route_id: str,
    entry: dict[str, Any],
    envelope_payload: dict[str, Any],
    classification_task: asyncio.Task,
) -> None:
    try:
        classification_fields = await classification_task
    except Exception as exc:
        logger.warning("Route classification background publish failed for %s: %s", route_id, exc)
        return
    entry.update(classification_fields)
    updated_envelope = dict(envelope_payload)
    updated_envelope["entry"] = entry
    await _redis_backed_set(
        _route_enrichment_cache,
        "route_enrichment",
        route_id,
        _complete_route_enrichment_payload(route_id, entry),
        _ROUTE_ENRICHMENT_TTL_S,
    )
    await _redis_backed_set(
        _route_envelope_cache,
        "route_envelopes",
        route_id,
        updated_envelope,
        _ROUTE_ENVELOPE_TTL_S,
    )


def _route_envelope_entry(route: dict[str, Any], route_id: str, index: int) -> dict[str, Any]:
    polyline = route.get("polyline") or []
    distance_m = float(route.get("distance_m") or 0)
    duration_min = _duration_minutes(route)
    elevation = route.get("elevation") or {}
    elevation_ready = _elevation_has_profile_or_summary(elevation)
    entry = {
        "route_id": route_id,
        "engine": "comfort_v2",
        "status": "enriching",
        "enrichment_status": "enriching",
        "name": route.get("name") or _route_type_for_index(index, route).replace("_", " ").title(),
        "route_type": _route_type_for_index(index, route),
        "polyline": polyline,
        "geometry": polyline,
        "waypoints": [{"lng": c[0], "lat": c[1]} for c in polyline],
        "distance_m": distance_m,
        "duration_s": _duration_seconds(route),
        "duration_min": duration_min,
        "avg_shade_percent": 0,
        "shade_score": {"avg_shade_percent": 0, "shade_segments": []},
        "shade_available": False,
        "shade_pro_gated": False,
        "safety_percent": 0,
        "safety_data_available": False,
        "composite_score": 0,
        "elevation": elevation,
        "elevation_status": "complete" if elevation_ready else "pending",
        "directions_steps": route.get("directions_steps", []),
        "description": f"{distance_m / 1000:.1f} km, {duration_min} min",
        "is_recommended": index == 0,
    }
    entry.update(build_route_comfort(route, include_layers=False))
    entry.update(default_route_classification_fields())
    return entry


async def _safe_result(task: asyncio.Task | None, default: Any) -> Any:
    if task is None:
        return default
    try:
        return await task
    except Exception as e:
        logger.warning("Route enrichment fetch failed: %s", e)
        return default


async def _safe_result_timeout(
    task: asyncio.Task | None,
    default: Any,
    *,
    timeout_s: float,
    label: str,
    shield: bool = False,
) -> Any:
    if task is None:
        return default
    try:
        awaitable = asyncio.shield(task) if shield else task
        return await asyncio.wait_for(awaitable, timeout=timeout_s)
    except asyncio.TimeoutError:
        logger.info("Route enrichment %s timed out after %.1fs", label, timeout_s)
        return default
    except Exception as e:
        logger.warning("Route enrichment %s failed: %s", label, e)
        return default


async def _safe_coro_timeout(coro, default: Any, *, timeout_s: float, label: str) -> Any:
    try:
        return await asyncio.wait_for(coro, timeout=timeout_s)
    except asyncio.TimeoutError:
        logger.info("Route enrichment %s timed out after %.1fs", label, timeout_s)
        return default
    except Exception as e:
        logger.warning("Route enrichment %s failed: %s", label, e)
        return default


def _route_geometry_hash(polyline: list[list[float]]) -> str:
    raw = json.dumps(
        [[round(float(c[0]), 5), round(float(c[1]), 5)] for c in polyline or [] if len(c) >= 2],
        separators=(",", ":"),
    )
    return hashlib.md5(raw.encode("utf-8")).hexdigest()[:16]


def _downsample_polyline(polyline: list[list[float]], max_points: int = 80) -> list[list[float]]:
    coords = [coord for coord in polyline or [] if len(coord) >= 2]
    if len(coords) <= max_points:
        return coords
    step = (len(coords) - 1) / (max_points - 1)
    return [coords[min(len(coords) - 1, int(round(i * step)))] for i in range(max_points)]


async def _national_nlcd_route_shade(polyline: list[list[float]], dt: datetime | None = None) -> dict[str, Any]:
    fallback = {"avg_shade_percent": 0, "shade_segments": [], "shade_available": False}
    sampled = _downsample_polyline(polyline)
    if len(sampled) < 2:
        return fallback

    # sample_canopy_along_route() is a pure raster lookup with no concept of
    # time of day. Without this check, stale daytime-cached values would leak
    # through at night, incorrectly reporting full canopy % at 3am. This check
    # must run before the cache lookup (whose key has no time component) to
    # guarantee we never serve a daytime result at nighttime.
    #
    # At night, we return a guaranteed 100% shade result via night_shade_result(),
    # the canonical helper shared across all tiers. No sun above the horizon
    # means no shade-relevant sun exposure risk at all, so shade is genuinely
    # 100% everywhere it's consumed (CPCS scoring, widget rendering, badges,
    # route-line coloring). This approach ensures consistent behavior across
    # Tier 1 (PostGIS) and Tier 2 (national NLCD), preventing the historic
    # three-way split where different tiers returned different nighttime values.
    if not _route_is_daylight(polyline, dt or datetime.now(timezone.utc)):
        coords = [(pt[0], pt[1]) for pt in polyline]
        return night_shade_result(coords, tier="nlcd_national")

    cache_key = _route_geometry_hash(sampled)
    cached = await _redis_backed_get(_route_enrichment_cache, "route_shade_nlcd", cache_key)
    if isinstance(cached, dict):
        return cached

    coords = [(float(coord[0]), float(coord[1])) for coord in sampled]
    shade = await _safe_coro_timeout(
        sample_canopy_along_route_isolated(coords),
        fallback,
        timeout_s=6.0,
        label="national NLCD shade",
    )
    if not isinstance(shade, dict):
        return fallback
    _normalize_shade_segments_for_client(shade)
    await _redis_backed_set(
        _route_enrichment_cache,
        "route_shade_nlcd",
        cache_key,
        shade,
        _ROUTE_ENRICHMENT_TTL_S,
    )
    return shade


def _apply_shade_to_entry(
    entry: dict[str, Any],
    shade: dict[str, Any],
    *,
    distance_m: float,
    is_pro: bool,
    identity_kind: str,
    is_daylight: bool = True,
    city_verified: bool = False,
) -> None:
    _normalize_shade_segments_for_client(shade)
    shade_available = (
        bool(shade.get("shade_available"))
        or bool(shade.get("shade_segments"))
        or float(shade.get("avg_shade_percent") or 0.0) > 0
    )
    # Prefer an explicit canopy_available flag when the shade dict carries
    # one (e.g. _national_nlcd_route_shade's honest-nighttime-zero case) —
    # otherwise "data exists but is honestly zeroed right now" collapses
    # into "no data at all" and the whole shade section disappears instead
    # of showing the same honest nighttime message verified cities get.
    canopy_available = (
        bool(shade["canopy_available"]) if "canopy_available" in shade else shade_available
    )
    shade_summary = _route_shade_summary(
        shade,
        distance_m=distance_m,
        canopy_available=canopy_available,
        shadow_available=bool(shade.get("building_shadows_included")),
        is_daylight=is_daylight,
        city_verified=city_verified,
    )
    entry.update(
        {
            "avg_shade_percent": shade.get("avg_shade_percent", 0),
            "shade_score": shade,
            "shade_available": shade_available,
            "shade_summary": shade_summary,
            "shade_source": shade.get("shade_source", "nlcd_national"),
            "shade_tier": shade.get("shade_tier", "nlcd_national"),
            "building_shadows_included": bool(shade.get("building_shadows_included", False)),
            "shade_data_year": shade.get("shade_data_year", "2023"),
            "shade_pro_gated": identity_kind == "guest" or not is_pro,
            "shade_segments": shade.get("shade_segments", []),
            **_shade_breakdown_response_fields(shade),
        }
    )


async def _enriched_route_shade(
    polyline: list[list[float]],
    dt: datetime,
    fallback_shade: dict[str, Any],
) -> dict[str, Any]:
    """Return refined shade when it is cheap; otherwise preserve fast canopy shade."""
    fallback = dict(fallback_shade or {"avg_shade_percent": 0, "shade_segments": []})
    fallback.setdefault("avg_shade_percent", 0)
    fallback.setdefault("shade_segments", [])
    _normalize_shade_segments_for_client(fallback)
    if len(polyline or []) < 2:
        return fallback

    hour_bucket = dt.astimezone(timezone.utc).strftime("%Y%m%d%H")
    cache_key = f"{_route_geometry_hash(polyline)}:{hour_bucket}:{round(float(fallback.get('avg_shade_percent') or 0), 1)}"
    cached = await _redis_backed_get(_route_enrichment_cache, "route_shade_refined", cache_key)
    if isinstance(cached, dict):
        return cached

    route_city = _route_city_slug(polyline)
    if route_city is None and str(fallback.get("shade_source") or "") == "nlcd_national":
        await _redis_backed_set(
            _route_enrichment_cache,
            "route_shade_refined",
            cache_key,
            fallback,
            _ROUTE_ENRICHMENT_TTL_S,
        )
        return fallback

    fused_fallback = fallback
    if not fallback.get("shade_segments"):
        fused_fallback = await _safe_coro_timeout(
            _postgis_route_shade_score(polyline, dt, city_slug=route_city),
            fallback,
            timeout_s=1.4,
            label="postgis shade fallback",
        ) or fallback

    shade_t0 = time.monotonic()
    refined = await _safe_coro_timeout(
        compute_fused_route_shade([polyline], dt, None, fused_fallback),
        fused_fallback,
        timeout_s=3.0,
        label="fused shade",
    )
    if not (
        isinstance(refined, dict)
        and (
            refined.get("shade_segments")
            or bool(refined.get("shade_available"))
            or float(refined.get("avg_shade_percent") or 0.0) > 0
        )
    ):
        refined = await _national_nlcd_route_shade(polyline, dt)
    _normalize_shade_segments_for_client(refined)
    logger.info(
        "route shade enrichment latency=%.3fs tier=%s source=%s",
        time.monotonic() - shade_t0,
        refined.get("shade_tier"),
        refined.get("shade_source"),
    )
    await _redis_backed_set(
        _route_enrichment_cache,
        "route_shade_refined",
        cache_key,
        refined,
        _ROUTE_ENRICHMENT_TTL_S,
    )
    return refined


async def _attach_immediate_google_elevation(routes: list[dict[str, Any]]) -> None:
    """Populate each base route with Google Elevation data before the fast envelope returns."""
    tasks = [
        asyncio.create_task(_fetch_immediate_route_elevation(route.get("polyline") or []))
        for route in routes
    ]
    results = await asyncio.gather(*tasks, return_exceptions=True)
    for route, result in zip(routes, results):
        if isinstance(result, dict) and result:
            route["elevation"] = result
        elif isinstance(result, Exception):
            logger.warning("Immediate Google elevation fetch failed: %s", result)


async def _publish_route_elevation_when_ready(
    *,
    route: dict[str, Any],
    route_id: str,
    index: int,
    elevation_task: asyncio.Task,
) -> None:
    try:
        elev = await elevation_task
    except Exception as e:
        logger.warning("Route elevation partial publish failed for %s: %s", route_id, e)
        elev = {}
    if not isinstance(elev, dict) or not _elevation_has_profile_or_summary(elev):
        elev = route.get("elevation") if isinstance(route.get("elevation"), dict) else elev
    elev = _ensure_elevation_profile(elev if isinstance(elev, dict) else {})
    route["elevation"] = elev

    current = await _redis_backed_get(_route_enrichment_cache, "route_enrichment", route_id)
    if current and current.get("status") == "complete":
        # The main enrichment flow only waits ~2.5s for this same elevation
        # task before moving on and marking the route "complete" with
        # whatever placeholder it had (often an honest 0/0 zero-gain
        # fallback). This task is shielded and keeps running past that
        # timeout, so it can resolve with real data well after "complete"
        # was already published. Previously that arrival was discarded
        # outright here, permanently freezing hilly routes at 0ft gain/loss
        # even once the real elevation was known. Only skip the update if
        # the completed entry already carries real (non-zero) elevation.
        existing_route = current.get("route") if isinstance(current, dict) else None
        existing_elevation = existing_route.get("elevation") if isinstance(existing_route, dict) else None
        if _elevation_is_nonzero(existing_elevation):
            return
        if not _elevation_is_nonzero(elev):
            return
        if isinstance(existing_route, dict):
            existing_route["elevation"] = elev
            existing_route["elevation_status"] = "complete"
            current["route"] = existing_route
            await _redis_backed_set(
                _route_enrichment_cache, "route_enrichment", route_id, current, _ROUTE_ENRICHMENT_TTL_S
            )
            envelope = await _redis_backed_get(_route_envelope_cache, "route_envelopes", route_id)
            if isinstance(envelope, dict) and isinstance(envelope.get("entry"), dict):
                envelope["entry"]["elevation"] = elev
                envelope["entry"]["elevation_status"] = "complete"
                await _redis_backed_set(
                    _route_envelope_cache, "route_envelopes", route_id, envelope, _ROUTE_ENVELOPE_TTL_S
                )
        return
    existing_entry = current.get("route") if isinstance(current, dict) else None

    distance_m = float(route.get("distance_m") or 0)
    duration_min = _duration_minutes(route)
    gain_m = (elev or {}).get("gain", (elev or {}).get("elevation_gain", 0)) or 0
    entry = {
        **_route_envelope_entry(route, route_id, index),
        "status": "enriching",
        "enrichment_status": "enriching",
        "elevation_status": "complete",
        "elevation": elev or {},
        "description": f"{distance_m / 1000:.1f} km, {duration_min} min, +{gain_m:.0f} m gain",
    }
    entry = _merge_route_entry(existing_entry, entry)
    envelope = await _redis_backed_get(_route_envelope_cache, "route_envelopes", route_id)
    if isinstance(envelope, dict):
        envelope["entry"] = _merge_route_entry(envelope.get("entry"), entry)
    await _redis_backed_set(
        _route_enrichment_cache,
        "route_enrichment",
        route_id,
        {
            "status": "elevation_ready",
            "route_id": route_id,
            "route": entry,
        },
        _ROUTE_ENRICHMENT_TTL_S,
    )
    if isinstance(envelope, dict):
        await _redis_backed_set(
            _route_envelope_cache,
            "route_envelopes",
            route_id,
            envelope,
            _ROUTE_ENVELOPE_TTL_S,
        )


async def _publish_route_initial_shade_when_ready(
    *,
    route: dict[str, Any],
    route_id: str,
    index: int,
    dt: datetime,
    is_pro: bool,
    identity_kind: str,
) -> None:
    try:
        polyline = route.get("polyline") or []
        # In-city routes have precomputed PostGIS canopy — fast and always available,
        # independent of NLCD_RASTER_PATH. Only fall back to the national raster
        # (Tier 2) for routes outside the 25 ingested cities.
        route_city = _route_city_slug(polyline)
        shade: dict[str, Any] | None = None
        if route_city is not None:
            shade = await _safe_coro_timeout(
                _postgis_route_shade_score(polyline, dt, city_slug=route_city),
                None,
                timeout_s=1.2,
                label=f"initial postgis shade {route_city}",
            )
        if not (isinstance(shade, dict) and (shade.get("shade_segments") or shade.get("avg_shade_percent"))):
            shade = await _national_nlcd_route_shade(polyline, dt)
    except Exception as e:
        logger.warning("Initial route shade partial publish failed for %s: %s", route_id, e)
        return
    if not isinstance(shade, dict):
        return
    shade_available = (
        bool(shade.get("shade_available"))
        or bool(shade.get("shade_segments"))
        or float(shade.get("avg_shade_percent") or 0.0) > 0
        # An honest nighttime zero (canopy_available=True, everything else
        # zeroed) is a real, publishable result — not "no data at all". See
        # _national_nlcd_route_shade's nighttime branch.
        or bool(shade.get("canopy_available"))
    )
    if not shade_available:
        return

    route["shade_score"] = shade
    route["avg_shade_percent"] = shade.get("avg_shade_percent", 0)
    route["shade_segments"] = shade.get("shade_segments", [])
    entry = {
        **_route_envelope_entry(route, route_id, index),
        "status": "enriching",
        "enrichment_status": "enriching",
        "shade_status": "complete",
    }
    _apply_shade_to_entry(
        entry,
        shade,
        distance_m=float(route.get("distance_m") or 0.0),
        is_pro=is_pro,
        identity_kind=identity_kind,
        is_daylight=_route_is_daylight(polyline, dt),
        city_verified=route_city is not None,
    )

    current = await _redis_backed_get(_route_enrichment_cache, "route_enrichment", route_id)
    if current and current.get("status") == "complete":
        return
    existing_entry = current.get("route") if isinstance(current, dict) else None
    entry = _merge_route_entry(existing_entry, entry)
    envelope = await _redis_backed_get(_route_envelope_cache, "route_envelopes", route_id)
    if isinstance(envelope, dict):
        envelope["entry"] = _merge_route_entry(envelope.get("entry"), entry)
    await _redis_backed_set(
        _route_enrichment_cache,
        "route_enrichment",
        route_id,
        {
            "status": "shade_ready",
            "route_id": route_id,
            "route": entry,
        },
        _ROUTE_ENRICHMENT_TTL_S,
    )
    if isinstance(envelope, dict):
        await _redis_backed_set(
            _route_envelope_cache,
            "route_envelopes",
            route_id,
            envelope,
            _ROUTE_ENVELOPE_TTL_S,
        )


def _schedule_route_enrichment(
    *,
    routes: list[dict[str, Any]],
    route_ids: list[str],
    req: ShadedRouteRequest,
    dt: datetime,
    detail_level: str,
    identity_kind: str,
    is_pro: bool,
    shade_requested: bool,
    comfort_weights: dict[str, float],
    seed_pending: bool = True,
) -> None:
    if seed_pending:
        for route_id in route_ids:
            _redis_backed_set_background(
                _route_enrichment_cache,
                "route_enrichment",
                route_id,
                {"status": "pending", "route_id": route_id},
                _ROUTE_ENRICHMENT_TTL_S,
            )

    task_key = ",".join(route_ids)
    existing = _route_enrichment_tasks.get(task_key)
    if existing is not None and not existing.done():
        return

    task = asyncio.create_task(
        _complete_route_enrichment(
            routes=copy.deepcopy(routes),
            route_ids=route_ids,
            req=req.copy(deep=True),
            dt=dt,
            detail_level=detail_level,
            identity_kind=identity_kind,
            is_pro=is_pro,
            shade_requested=shade_requested,
            task_key=task_key,
            comfort_weights=comfort_weights,
        )
    )
    _route_enrichment_tasks[task_key] = task


async def _complete_route_enrichment(
    *,
    routes: list[dict[str, Any]],
    route_ids: list[str],
    req: ShadedRouteRequest,
    dt: datetime,
    detail_level: str,
    identity_kind: str,
    is_pro: bool,
    shade_requested: bool,
    task_key: str,
    comfort_weights: dict[str, float],
) -> None:
    try:
        all_coords = [coord for route in routes for coord in (route.get("polyline") or [])]
        if not all_coords:
            return

        lngs = [c[0] for c in all_coords]
        lats = [c[1] for c in all_coords]
        pad = 0.002
        south, north = min(lats) - pad, max(lats) + pad
        west, east = min(lngs) - pad, max(lngs) + pad
        center_lat = (south + north) / 2
        center_lng = (west + east) / 2
        city_certification = certification_for_point(center_lat, center_lng)
        coverage = coverage_profile_for_point(center_lat, center_lng)
        shade_on = req.mode in {"pedestrian", "cyclist", "walking", "cycling"}
        safety_on = req.safety_preference > 0.02
        infra_enabled = True
        all_polylines = [route.get("polyline") or [] for route in routes]

        elevation_tasks = [asyncio.create_task(get_route_elevation_profile(route.get("polyline") or [])) for route in routes]
        for index, (route, route_id, elevation_task) in enumerate(zip(routes, route_ids, elevation_tasks)):
            asyncio.create_task(
                _publish_route_elevation_when_ready(
                    route=route,
                    route_id=route_id,
                    index=index,
                    elevation_task=elevation_task,
                )
            )
        environment_tasks = [asyncio.create_task(_score_google_route_environment(route.get("polyline") or [])) for route in routes]
        buildings_task = asyncio.create_task(fetch_buildings_corridor(all_polylines)) if shade_on else None
        trees_task = asyncio.create_task(fetch_tree_canopy_corridor(all_polylines)) if shade_on else None
        bike_task = asyncio.create_task(fetch_bike_infrastructure(south, west, north, east)) if infra_enabled and req.mode == "cyclist" else None
        walk_task = asyncio.create_task(fetch_pedestrian_infrastructure(south, west, north, east)) if infra_enabled and req.mode in ("pedestrian", "transit") else None
        crime_task = None
        if safety_on:
            crime_task = asyncio.create_task(fetch_crime_incidents(south - 0.003, west - 0.003, north + 0.003, east + 0.003))

        buildings, trees, bike_geojson, walk_geojson, crime_incidents = await asyncio.gather(
            _safe_result_timeout(buildings_task, [], timeout_s=2.0, label="buildings"),
            _safe_result_timeout(trees_task, [], timeout_s=2.0, label="trees"),
            _safe_result_timeout(bike_task, None, timeout_s=2.5, label="bike infra"),
            _safe_result_timeout(walk_task, None, timeout_s=2.5, label="pedestrian infra"),
            _safe_result_timeout(crime_task, [], timeout_s=1.8, label="crime"),
        )
        elevation_results = await asyncio.gather(
            *[
                _safe_result_timeout(task, {}, timeout_s=2.5, label="elevation", shield=True)
                for task in elevation_tasks
            ],
            return_exceptions=True,
        )
        environment_results = await asyncio.gather(
            *[
                _safe_result_timeout(task, {}, timeout_s=3.0, label="environment")
                for task in environment_tasks
            ],
            return_exceptions=True,
        )
        surface_scorer = SurfaceScorer()
        lighting_scorer = LightingScorer()
        traffic_scorer = TrafficSpeedScorer()
        sun_pos = get_sun_position(center_lat, center_lng, dt)
        time_context = "night" if sun_pos.get("elevation", 0) <= 0 else "day"
        classification_route_set = _classification_route_set(routes, route_ids, req)
        shade_results: list[Any] = [{"avg_shade_percent": 0, "shade_segments": []} for _ in routes]
        if shade_on:
            shade_results = await asyncio.gather(
                *[
                    _enriched_route_shade(
                        route.get("polyline") or [],
                        dt,
                        route.get("shade_score") or {"avg_shade_percent": 0, "shade_segments": []},
                    )
                    for route in routes
                ],
                return_exceptions=True,
            )

        real_shade_percents = [
            float((shade_results[i] if isinstance(shade_results[i], dict) else {}).get("avg_shade_percent") or 0.0)
            for i in range(len(routes))
        ]
        real_labels = _real_route_labels(routes, real_shade_percents)

        for index, route in enumerate(routes):
            route_id = route_ids[index]
            polyline = route.get("polyline") or []
            shade = {"avg_shade_percent": 0, "shade_segments": []}
            if shade_on:
                maybe_shade = shade_results[index] if index < len(shade_results) else None
                if isinstance(maybe_shade, dict):
                    shade = maybe_shade
                elif isinstance(maybe_shade, Exception):
                    logger.warning("Route shade enrichment failed for %s: %s", route_id, maybe_shade)
                    shade = route.get("shade_score") or shade
                _normalize_shade_segments_for_client(shade)
            shade_reliability = route_shade_reliability(
                city_certification,
                building_count=len(buildings),
                tree_count=len(trees),
                route_distance_m=route.get("distance_m", 0) or 0,
                shade_segments_count=len(shade.get("shade_segments", [])),
                shade_value_available=bool(shade_on and shade),
            )
            base_safety = score_path_safety_from_incidents(polyline, req.safety_preference, crime_incidents)
            bike_score = _score_bike_infra(polyline, bike_geojson) if req.mode == "cyclist" else 0.0
            elev = elevation_results[index] if index < len(elevation_results) else {}
            if isinstance(elev, Exception):
                logger.warning("Route enrichment elevation fetch failed: %s", elev)
                elev = {}
            if not isinstance(elev, dict) or not _elevation_has_profile_or_summary(elev):
                elev = route.get("elevation") if isinstance(route.get("elevation"), dict) else elev
            elev = _ensure_elevation_profile(elev if isinstance(elev, dict) else {})
            environment = environment_results[index] if index < len(environment_results) else {}
            if isinstance(environment, Exception):
                environment = {}

            infra_segments: list = []
            infra_coverage_percent = None
            if infra_enabled:
                if req.mode == "cyclist":
                    infra_segments = _segment_infra_coverage(polyline, bike_geojson, threshold_m=20.0)
                elif req.mode in ("pedestrian", "transit"):
                    infra_segments = _segment_infra_coverage(polyline, walk_geojson, threshold_m=12.0)
                if infra_segments:
                    covered = sum(1 for s in infra_segments if s["has_infra"])
                    infra_coverage_percent = round((covered / len(infra_segments)) * 100, 1)

            try:
                surface_result = await _safe_coro_timeout(
                    surface_scorer.score_route(polyline),
                    None,
                    timeout_s=1.2,
                    label="surface scoring",
                )
                if surface_result is None:
                    raise RuntimeError("surface scoring unavailable")
                surface_score = surface_result.score
                surface_dominant = surface_result.dominant_surface
                surface_breakdown = surface_result.surface_breakdown
            except Exception:
                surface_score = 0.7
                surface_dominant = ""
                surface_breakdown = {}

            try:
                lighting_result = await _safe_coro_timeout(
                    lighting_scorer.score_route(polyline, when=dt),
                    None,
                    timeout_s=1.2,
                    label="lighting scoring",
                )
                if lighting_result is None:
                    raise RuntimeError("lighting scoring unavailable")
                lighting_score = lighting_result.score
                is_dark = lighting_result.is_dark
                lighting_breakdown = lighting_result.lit_breakdown
            except Exception:
                lighting_score = 0.85
                is_dark = False
                lighting_breakdown = {}

            try:
                traffic_result = await _safe_coro_timeout(
                    traffic_scorer.score_route(polyline),
                    None,
                    timeout_s=1.2,
                    label="traffic scoring",
                )
                if traffic_result is None:
                    raise RuntimeError("traffic scoring unavailable")
                traffic_speed_score = traffic_result.score
                traffic_dominant_class = traffic_result.dominant_class
                traffic_speed_breakdown = traffic_result.speed_breakdown
            except Exception:
                traffic_speed_score = 0.7
                traffic_dominant_class = ""
                traffic_speed_breakdown = {}

            # Path Quality Score (PQS) — Google-candidate seam. PostGIS only
            # (CLAUDE.md §3.6: Overpass never enters this path); mirrors the
            # SurfaceScorer gate exactly. A PQS failure must never fail the
            # route request, so any gap or error collapses to the honest
            # "unavailable" payload. Graph-seam values come from the exact
            # traversed edges and must not be replaced by the corridor
            # approximation, so a real cached score short-circuits the
            # recompute (and skips the corridor fetch entirely).
            cached_for_pqs = await _redis_backed_get(_route_enrichment_cache, "route_enrichment", route_id)
            existing_pq = (
                (cached_for_pqs.get("route") or {}).get("path_quality")
                if isinstance(cached_for_pqs, dict) and isinstance(cached_for_pqs.get("route"), dict)
                else None
            )
            if not should_replace_path_quality(existing_pq):
                path_quality = existing_pq
            else:
                pqs_city = should_use_postgis_for_polylines([polyline])
                if pqs_city:
                    try:
                        pqs_ways, pqs_crossings = await asyncio.gather(
                            _safe_coro_timeout(
                                fetch_osm_ways_corridor_postgis(pqs_city, [polyline], buffer_m=120.0),
                                None,
                                timeout_s=1.2,
                                label="pqs corridor fetch",
                            ),
                            _safe_coro_timeout(
                                fetch_crossings_corridor_postgis(pqs_city, [polyline], buffer_m=20.0),
                                None,
                                timeout_s=1.2,
                                label="pqs crossings fetch",
                            ),
                        )
                        if pqs_ways is None:
                            raise RuntimeError("PQS corridor fetch unavailable")
                        if pqs_crossings is None:
                            raise RuntimeError("PQS crossings fetch unavailable")
                        pqs_coords = [(pt[1], pt[0]) for pt in polyline if len(pt) >= 2]
                        pqs_mode = "bike" if req.mode == "cyclist" else "walk"
                        pqs_corridor_result = evaluate_polyline_with_crossings(
                            pqs_coords, pqs_ways, pqs_crossings, mode=pqs_mode,
                            elevations_m=(elev or {}).get("elevations"),
                        )
                        path_quality = build_path_quality_payload(
                            pqs_corridor_result,
                            total_m=float(route.get("distance_m") or 0),
                            is_pro=is_pro,
                            crossing_street_name=pqs_corridor_result.capping_crossing_street,
                            avg_surface_mod=pqs_corridor_result.avg_surface_mod,
                            avg_incline_mod=pqs_corridor_result.avg_incline_mod,
                            mode=pqs_mode,
                            dominant_cycleway=pqs_corridor_result.dominant_cycleway,
                        )
                    except Exception as exc:
                        logger.warning("PQS corridor scoring failed for %s: %s", route_id, exc)
                        path_quality = unavailable_path_quality_payload()
                else:
                    path_quality = unavailable_path_quality_payload()

            air_quality = (environment or {}).get("air_quality") or {}
            pollen = (environment or {}).get("pollen") or {}
            shade_percent = shade.get("avg_shade_percent", 0)
            safety_percent = base_safety * 100
            elevation_gain_m = (elev or {}).get("gain", (elev or {}).get("elevation_gain", 0)) or 0
            microclimate = score_route_microclimate(
                polyline,
                shade_percent=shade_percent,
                shade_segments=shade.get("shade_segments", []),
                green_score=0.45 + min(0.35, shade_percent / 300.0),
                surface_score=surface_score,
                aqi_score=(environment or {}).get("avg_aqi_score"),
                when=dt,
            )
            route_for_walk_score = {
                **route,
                "shade_score": shade,
                "safety_score": base_safety,
                "surface_score": surface_score,
                "lighting_score": lighting_score,
                "traffic_speed_score": traffic_speed_score,
                "elevation": elev,
                "microclimate": microclimate,
                "environment": environment,
            }
            walk_score = compute_brightmaps_walk_score(route_for_walk_score, microclimate=microclimate, time_context=time_context)
            distance_m = float(route.get("distance_m") or 0)
            duration_min = _duration_minutes(route)
            # Prefer an explicit canopy_available flag when the shade dict
            # carries one (e.g. _national_nlcd_route_shade's honest-
            # nighttime-zero case) — otherwise "data exists but is honestly
            # zeroed right now" collapses into "no data at all" and the
            # whole shade section disappears for non-verified-city routes
            # at night instead of showing the same honest nighttime message
            # verified cities get.
            canopy_available = (
                bool(shade["canopy_available"])
                if "canopy_available" in shade
                else bool(shade.get("shade_segments")) or float(shade.get("avg_shade_percent") or 0.0) > 0
            )
            shade_summary = _route_shade_summary(
                shade,
                distance_m=distance_m,
                canopy_available=canopy_available,
                shadow_available=bool(shade.get("building_shadows_included")),
                is_daylight=(time_context == "day"),
                city_verified=_route_city_slug(polyline) is not None,
            )
            shade_available = (
                bool(shade.get("shade_available"))
                or bool(shade.get("shade_segments"))
                or bool(shade_summary["canopy_available"])
                or bool(shade_summary["shadow_available"])
            )
            enriched_steps = _append_shade_guidance_to_steps(
                route.get("directions_steps", []),
                shade.get("shade_segments", []),
                is_pro=is_pro,
                departure_time=dt,
            )
            real_route_type = str(route.get("route_type") or route.get("type") or "").strip() or real_labels[index]
            entry = {
                **_route_envelope_entry(route, route_id, index),
                "route_type": real_route_type,
                "name": route.get("name") or real_route_type.replace("_", " ").title(),
                "status": "complete",
                "enrichment_status": "complete",
                "shade_available": shade_available,
                "shade_pro_gated": identity_kind == "guest" or not is_pro,
                "avg_shade_percent": shade_percent,
                "shade_score": shade,
                "shade_summary": shade_summary,
                "shade_source": shade.get("shade_source", "canopy_fallback"),
                "shade_tier": shade.get("shade_tier", "canopy_fallback"),
                "building_shadows_included": bool(shade.get("building_shadows_included", False)),
                "shade_data_year": "2023",
                **_shade_breakdown_response_fields(shade),
                "safety_percent": safety_percent,
                "safety_data_available": city_certification.get("status") == "approved_city",
                "bike_score_percent": bike_score * 100,
                "composite_score": walk_score.get("score", 0),
                "elevation": elev,
                "elevation_status": "complete",
                "air_quality": air_quality,
                "pollen": pollen,
                "avg_aqi": (environment or {}).get("avg_aqi"),
                "avg_aqi_score": (environment or {}).get("avg_aqi_score"),
                "infra_coverage_percent": infra_coverage_percent,
                "microclimate": microclimate,
                "walk_score": walk_score,
                "shade_reliability": shade_reliability,
                "city_certification": city_certification,
                "coverage": microclimate.get("coverage", coverage),
                "surface_score": surface_score,
                "surface_dominant": surface_dominant,
                "surface_breakdown": surface_breakdown,
                "lighting_score": lighting_score,
                "is_dark": is_dark,
                "lighting_breakdown": lighting_breakdown,
                "traffic_speed_score": traffic_speed_score,
                "traffic_dominant_class": traffic_dominant_class,
                "traffic_speed_breakdown": traffic_speed_breakdown,
                "path_quality": path_quality,
                "directions_steps": enriched_steps,
                "description": (
                    f"{distance_m / 1000:.1f} km, {duration_min} min, "
                    f"+{elevation_gain_m:.0f} m gain, {shade_percent:.0f}% shade, "
                    f"{walk_score.get('score', 0):.0f} walk score"
                ),
            }
            entry.update(build_route_comfort(entry, comfort_weights, include_layers=is_pro))
            entry["shade_segments"] = shade.get("shade_segments", [])
            entry["infra_segments"] = infra_segments
            try:
                classification = await _safe_coro_timeout(
                    classify_route_fields(
                        route_id=route_id,
                        polyline=polyline,
                        route_length_m=distance_m,
                        elevation_gain_m=elevation_gain_m,
                        max_grade_pct=_max_grade_percent(elev, distance_m),
                        mode=req.mode,
                        city_slug=_route_city_slug(polyline),
                        departure_time=req.departure_time,
                        all_routes_in_set=classification_route_set,
                        existing_shade_pct=shade_percent,
                    ),
                    {},
                    timeout_s=0.8,
                    label="classification",
                )
                if isinstance(classification, dict):
                    entry.update(classification)
            except Exception as exc:
                logger.warning("Route classification failed for %s: %s", route_id, exc)

            current = await _redis_backed_get(_route_enrichment_cache, "route_enrichment", route_id)
            existing_entry = current.get("route") if isinstance(current, dict) else None
            entry = _merge_route_entry(existing_entry, entry)
            await _redis_backed_set(
                _route_enrichment_cache,
                "route_enrichment",
                route_id,
                {
                    "status": "complete",
                    "route_id": route_id,
                    "route": entry,
                    "enrichment": entry,
                    "completed_at": datetime.now(timezone.utc).isoformat(),
                },
                _ROUTE_ENRICHMENT_TTL_S,
            )
            await _redis_backed_set(
                _route_envelope_cache,
                "route_envelopes",
                route_id,
                {
                    "ranked_route": route_for_walk_score,
                    "entry": entry,
                    "directions_steps": enriched_steps,
                    "neighborhood": {},
                    "infra_segments": infra_segments,
                },
                _ROUTE_ENVELOPE_TTL_S,
            )
    except Exception as e:
        logger.warning("Background route enrichment failed: %s", e)
        for route_id in route_ids:
            current = await _redis_backed_get(_route_enrichment_cache, "route_enrichment", route_id)
            current_route = current.get("route") if isinstance(current, dict) else None
            if isinstance(current_route, dict) and (
                _entry_has_shade(current_route)
                or _elevation_has_profile_or_summary(
                    current_route.get("elevation") if isinstance(current_route.get("elevation"), dict) else None
                )
            ):
                current_route["enrichment_status"] = "complete"
                await _redis_backed_set(
                    _route_enrichment_cache,
                    "route_enrichment",
                    route_id,
                    _complete_route_enrichment_payload(route_id, current_route),
                    _ROUTE_ENRICHMENT_TTL_S,
                )
                continue
            await _redis_backed_set(
                _route_enrichment_cache,
                "route_enrichment",
                route_id,
                {"status": "failed", "route_id": route_id, "error": str(e)},
                _ROUTE_ENRICHMENT_TTL_S,
            )
    finally:
        _route_enrichment_tasks.pop(task_key, None)


async def _score_google_route_environment(polyline: list) -> dict:
    if not polyline:
        return {
            "air_quality": None,
            "pollen": None,
            "avg_aqi": None,
            "avg_aqi_score": None,
        }

    sample_indices = sorted(set([0, len(polyline) // 2, len(polyline) - 1]))
    samples = []
    for idx in sample_indices:
        coord = polyline[idx]
        if len(coord) >= 2:
            samples.append((coord[1], coord[0]))

    aqi_results = await asyncio.gather(
        *[fetch_google_air_quality(lat, lng) for lat, lng in samples],
        return_exceptions=True,
    )
    valid_aqi = [item for item in aqi_results if isinstance(item, dict)]

    if valid_aqi:
        avg_aqi = round(sum(item.get("aqi", 55) for item in valid_aqi) / len(valid_aqi))
        avg_score = round(sum(item.get("aqi_score", 0.7) for item in valid_aqi) / len(valid_aqi), 2)
        air_quality = {
            "source": "google_air_quality",
            "avg_aqi": avg_aqi,
            "avg_aqi_score": avg_score,
            "label": valid_aqi[0].get("label", "Air quality available"),
            "pedestrian_label": valid_aqi[0].get("pedestrian_label", "Air quality available"),
            "dominant_pollutant": valid_aqi[0].get("dominant_pollutant"),
            "confidence": min(item.get("confidence", 0.9) for item in valid_aqi),
            "segments": [
                {
                    "lat": samples[i][0],
                    "lng": samples[i][1],
                    "aqi": item.get("aqi", avg_aqi),
                    "aqi_score": item.get("aqi_score", avg_score),
                    "label": item.get("label"),
                }
                for i, item in enumerate(valid_aqi[: len(samples)])
            ],
        }
    else:
        avg_aqi = None
        avg_score = None
        air_quality = None

    mid = samples[len(samples) // 2] if samples else (polyline[0][1], polyline[0][0])
    pollen = await fetch_google_pollen(mid[0], mid[1], days=1)
    return {
        "air_quality": air_quality,
        "pollen": pollen,
        "avg_aqi": avg_aqi,
        "avg_aqi_score": avg_score,
    }


def _encode_polyline_inline(coords) -> str:
    """Inline Google polyline encoder for (lat, lng) tuples — keeps the graph
    router self-contained without adding a new dependency."""
    result = []
    prev_lat = prev_lng = 0
    for lat, lng in coords:
        lat_i = int(round(lat * 1e5))
        lng_i = int(round(lng * 1e5))
        for v in (lat_i - prev_lat, lng_i - prev_lng):
            v = (v << 1) ^ (v >> 31)
            while v >= 0x20:
                result.append(chr((0x20 | (v & 0x1f)) + 63))
                v >>= 5
            result.append(chr(v + 63))
        prev_lat, prev_lng = lat_i, lng_i
    return "".join(result)


def _shade_type_for_percent(shade_pct: float, *, source: str | None = None) -> str:
    normalized = (source or "").lower()
    if normalized in {"building", "tree", "combined", "mixed", "exposed"}:
        return "combined" if normalized == "mixed" else normalized
    # 30% matches the canopy-walk badge system's own Bronze tier (the
    # lowest bar this app already calls "meaningfully shaded" elsewhere).
    # The old 15% threshold let segments with barely-there canopy (e.g.
    # 21%, 26%) render identically green to a genuinely well-shaded 59%
    # segment, so a route that was mostly light, scattered tree cover
    # still painted 100% green with nothing showing as exposed.
    if shade_pct >= 30:
        return "tree"
    return "exposed"


def _shade_label_for_type(shade_type: str) -> str:
    return SHADE_TYPE_LABELS.get(shade_type, "Shade")


def _shade_color_for_type(shade_type: str) -> str:
    return SHADE_TYPE_COLORS.get(shade_type, SHADE_TYPE_COLORS["exposed"])


def _shade_narrative(
    shade_pct: float,
    dominant_type: str,
    *,
    canopy_available: bool,
    shadow_available: bool,
    is_daylight: bool = True,
    tree_share: float = 0.0,
    building_share: float = 0.0,
    city_verified: bool = False,
) -> str:
    # Canopy and building shade are both intentionally zeroed after dark
    # (there's no direct sun to block), so a 0% route at night is expected
    # behavior, not missing data — say so explicitly instead of letting it
    # read like the app has no shade information.
    if not is_daylight:
        return "It's nighttime, so there's little direct sun to block — shade isn't a meaningful factor on this route right now."
    if not canopy_available and not shadow_available:
        return "Shade data is not available for this route yet."
    if not canopy_available and shadow_available:
        return "Building shade is available here; canopy coverage is still being prepared."
    # `shadow_available` only means "buildings happened to contribute shade
    # on THIS route" — a verified-city route through a park or along a
    # sparse residential block can legitimately have no nearby buildings
    # without ever touching the nationwide NLCD tier. Whether this is really
    # the unverified nationwide estimate has to come from city_verified
    # (geography), not from shadow_available (this route's building count).
    if not city_verified:
        if shade_pct >= 70:
            return "Most of this route follows streets with strong tree canopy — this area is outside BrightMaps' verified cities, so this is a nationwide canopy estimate, not routed building shade."
        if shade_pct >= 40:
            return "This route mixes canopy cover with some open sunny stretches, based on nationwide tree canopy data (building shade isn't modeled outside verified cities)."
        if shade_pct > 0:
            return "This route has limited canopy cover, with longer exposed stretches, based on nationwide tree canopy data only."
        return "This route is mostly exposed based on the available nationwide canopy data."
    # In a verified city: both tree canopy and building shadows are modeled
    # for the whole city, even if this specific stretch has no buildings.
    if shade_pct <= 0:
        return "This route is mostly exposed right now, with little tree or building shade along the way."
    if not shadow_available or building_share <= 0.02:
        return "Shade here comes from tree canopy — this city also models building shadows, though none added extra coverage on this stretch."
    if tree_share >= 0.7:
        return "Shade here is mostly tree canopy, with building shadows filling in a few stretches."
    if building_share >= 0.7:
        return "Shade here is mostly building shadows, with tree canopy filling in a few stretches."
    if tree_share > 0 and building_share > 0:
        return "Shade here comes from a fairly even mix of tree canopy and building shadows."
    if dominant_type == "combined":
        return "Most shaded stretches combine tree cover with building shade."
    if dominant_type == "building":
        return "The strongest shaded stretches come from nearby buildings."
    if dominant_type == "tree":
        return "The strongest shaded stretches come from tree canopy."
    return "This route is mostly exposed, with limited shade along the way."


def _normalize_shade_segments_for_client(shade_score: dict[str, Any]) -> list[dict[str, Any]]:
    raw_segments = shade_score.get("shade_segments") or []
    # start_pct/end_pct (position along the whole route, 0..1) are only ever
    # set by one specific tier (the graph router's precomputed-canopy path).
    # Every other tier's segments arrive without them, but the iOS map
    # renderer matches shade color to route-line position using exactly
    # these fields — without them it was falling back to matching on raw
    # segment index against an unrelated index space (turn-by-turn step
    # index vs. per-polyline-point-pair shade segment index), so the color
    # segmentation on the map didn't correspond to the real geography at
    # all for the common (non-graph-router) tiers. Compute them here, once,
    # from each segment's own length_m — already present on every tier —
    # so every route gets correct, tier-independent position fractions.
    lengths_m = [max(1.0, float(raw.get("length_m") or 1.0)) for raw in raw_segments]
    total_length_m = sum(lengths_m) or 1.0

    normalized: list[dict[str, Any]] = []
    cumulative_m = 0.0
    for index, raw in enumerate(raw_segments):
        shade_pct = float(
            raw.get("shade_percent")
            if raw.get("shade_percent") is not None
            else raw.get("shade_pct")
            if raw.get("shade_pct") is not None
            else raw.get("shade_level", 0.0)
        )
        if shade_pct <= 1:
            shade_pct *= 100.0
        shade_pct = max(0.0, min(100.0, shade_pct))
        shade_type = _shade_type_for_percent(shade_pct, source=raw.get("shade_type") or raw.get("shade_source"))
        coordinates = raw.get("coordinates") or raw.get("coords") or raw.get("polyline") or []
        start_pct = cumulative_m / total_length_m
        cumulative_m += lengths_m[index]
        end_pct = cumulative_m / total_length_m
        segment = {
            **raw,
            "segment_id": str(raw.get("segment_id") or raw.get("id") or raw.get("index") or index),
            "index": int(raw.get("index") if raw.get("index") is not None else index),
            "coordinates": coordinates,
            "shade_percent": round(shade_pct, 1),
            "shade_pct": round(shade_pct, 1),
            "shade_type": shade_type,
            "shade_label": _shade_label_for_type(shade_type),
            "shade_color_hex": _shade_color_for_type(shade_type),
            "start_pct": round(max(0.0, min(1.0, start_pct)), 4),
            "end_pct": round(max(0.0, min(1.0, end_pct)), 4),
        }
        if coordinates:
            segment["geometry"] = {"type": "LineString", "coordinates": coordinates}
        for fraction_key in ("shade_fraction", "shade_level", "shade"):
            segment.pop(fraction_key, None)
        normalized.append(segment)
    shade_score["shade_segments"] = normalized
    return normalized


def _route_shade_summary(
    shade_score: dict[str, Any],
    *,
    distance_m: float,
    canopy_available: bool,
    shadow_available: bool,
    is_daylight: bool = True,
    city_verified: bool = False,
) -> dict[str, Any]:
    segments = _normalize_shade_segments_for_client(shade_score)
    shade_pct = max(0.0, min(100.0, float(shade_score.get("avg_shade_percent") or 0.0)))
    tree_share = 0.0
    building_share = 0.0
    if segments:
        weighted_total = 0.0
        total_length = 0.0
        type_lengths: dict[str, float] = {}
        for segment in segments:
            length = max(1.0, float(segment.get("length_m") or 0.0))
            pct = max(0.0, min(100.0, float(segment.get("shade_percent") or 0.0)))
            shade_type = str(segment.get("shade_type") or "exposed")
            weighted_total += pct * length
            total_length += length
            if pct >= 15:
                type_lengths[shade_type] = type_lengths.get(shade_type, 0.0) + length
        if total_length > 0:
            shade_pct = weighted_total / total_length
        dominant_type = max(type_lengths.items(), key=lambda item: item[1])[0] if type_lengths else "exposed"
        # Tree-vs-building composition, for narrative text — "combined"/"mixed"
        # segments count half toward each side since both sources contribute there.
        tree_len = type_lengths.get("tree", 0.0) + type_lengths.get("national", 0.0)
        building_len = type_lengths.get("building", 0.0)
        combined_len = type_lengths.get("combined", 0.0) + type_lengths.get("mixed", 0.0)
        shaded_len = tree_len + building_len + combined_len
        if shaded_len > 0:
            tree_share = (tree_len + combined_len * 0.5) / shaded_len
            building_share = (building_len + combined_len * 0.5) / shaded_len
    else:
        dominant_type = _shade_type_for_percent(shade_pct)

    rounded_pct = int(round(shade_pct))
    shaded_distance_m = max(0.0, float(distance_m or 0.0) * shade_pct / 100.0)
    data_available = canopy_available or shadow_available or bool(segments)
    canopy_sources = {
        "canopy",
        "tree",
        "fusion",
        "mixed",
        "nlcd_national",
        "nlcd_canopy_precomputed",
        "postgis_route_shade_segments",
    }
    has_canopy_segments = any(str(seg.get("shade_source") or "").lower() in canopy_sources for seg in segments)
    return {
        "shade_percentage": rounded_pct if data_available else 0,
        "shade_label": f"{rounded_pct}% shaded" if data_available else "Shade unavailable",
        "shade_narrative": _shade_narrative(
            shade_pct,
            dominant_type,
            canopy_available=canopy_available or has_canopy_segments,
            shadow_available=shadow_available,
            is_daylight=is_daylight,
            tree_share=tree_share,
            building_share=building_share,
            city_verified=city_verified,
        ),
        "shaded_distance_meters": round(shaded_distance_m, 1),
        "dominant_shade_type": dominant_type if data_available else "exposed",
        "dominant_shade_label": _shade_label_for_type(dominant_type) if data_available else "Shade unavailable",
        "shade_color_hex": _shade_color_for_type(dominant_type if data_available else "exposed"),
        "canopy_available": bool(canopy_available or has_canopy_segments),
        "shadow_available": bool(shadow_available),
        "is_daylight": is_daylight,
    }


def _shade_breakdown_response_fields(shade_score: dict[str, Any]) -> dict[str, Any]:
    return {
        "tree_shade_pct": shade_score.get("tree_shade_pct"),
        "building_shade_pct": shade_score.get("building_shade_pct"),
        "combined_shade_pct": shade_score.get("combined_shade_pct"),
        "exposed_pct": shade_score.get("exposed_pct"),
    }


def _shade_guidance_for_segment(
    current_pct: float,
    next_pct: float,
    duration_seconds: float,
    *,
    detour_available: bool = False,
    current_source: str | None = None,
    next_source: str | None = None,
    departure_time: datetime | None = None,
) -> str | None:
    duration_min = max(1, int(round(duration_seconds / 60.0)))
    if detour_available:
        return "Turn to stay shaded (30s longer)"

    # Source-aware strings when the fusion pipeline differentiates shade types.
    # Building shadow timing is geometric, so it gets an (approximate) clock time;
    # tree canopy is a static annual average and never implies real-time accuracy.
    entering_shade = current_pct < 35 and next_pct >= 45
    if entering_shade and next_source == "canopy":
        return "Entering tree cover ahead"
    if entering_shade and next_source == "building":
        if departure_time is not None:
            shadow_end = departure_time + timedelta(minutes=duration_min)
            return f"Building shadow ahead — shaded until approximately {shadow_end.strftime('%-I:%M %p')}"
        return "Building shadow ahead"
    if entering_shade and next_source == "mixed":
        return "Tree and building shade ahead"
    if current_pct >= 45 and next_source == "none" and next_pct < 25:
        return f"Leaving shade — exposed for about {duration_min} min"

    if current_pct >= 55 and next_pct >= 55 and duration_min >= 2:
        return f"Stay in shade for {duration_min} more minutes"
    if current_pct >= 35 and next_pct < 25:
        return f"Entering exposed area - {duration_min} minutes of sun ahead"
    if current_pct < 25 and next_pct < 25 and duration_min >= 2:
        return f"Exposed stretch ahead - {duration_min} minutes of sun"
    return None


def _append_shade_guidance_to_steps(
    steps: list[dict[str, Any]] | None,
    shade_segments: list[dict[str, Any]] | None,
    *,
    is_pro: bool,
    departure_time: datetime | None = None,
) -> list[dict[str, Any]]:
    """Append Pro-only shade context to existing instruction strings.

    The step schema is intentionally unchanged; callers still receive the same
    step objects, with richer text when paid shade guidance is allowed.
    """
    if not is_pro or not steps or not shade_segments:
        return steps or []

    enriched: list[dict[str, Any]] = []
    segment_count = len(shade_segments)
    step_count = max(1, len(steps))

    for index, step in enumerate(steps):
        item = dict(step)
        segment_index = min(segment_count - 1, int((index / step_count) * segment_count))
        next_index = min(segment_count - 1, segment_index + 1)
        current_segment = shade_segments[segment_index]
        next_segment = shade_segments[next_index]
        current_pct = float(current_segment.get("shade_percent") or current_segment.get("shade_pct") or 0.0)
        next_pct = float(next_segment.get("shade_percent") or next_segment.get("shade_pct") or current_pct)
        duration_seconds = float(
            item.get("duration_s")
            or item.get("duration_sec")
            or item.get("duration")
            or next_segment.get("duration_s")
            or 120
        )
        guidance = _shade_guidance_for_segment(
            current_pct,
            next_pct,
            duration_seconds,
            current_source=current_segment.get("shade_source"),
            next_source=next_segment.get("shade_source"),
            departure_time=departure_time,
        )
        instruction = str(item.get("instruction") or item.get("html_instructions") or "").strip()
        if guidance and instruction and guidance not in instruction:
            item["instruction"] = f"{instruction}. {guidance}."
        elif guidance and not instruction:
            item["instruction"] = guidance
        enriched.append(item)

    return enriched


def _line_length_m(coords: list[list[float]]) -> float:
    length = 0.0
    for start, end in zip(coords, coords[1:]):
        try:
            length += _haversine_m(float(start[1]), float(start[0]), float(end[1]), float(end[0]))
        except (IndexError, TypeError, ValueError):
            continue
    return length


async def _postgis_route_shade_score(
    polyline: list[list[float]],
    dt: datetime,
    *,
    city_slug: str | None,
) -> dict[str, Any] | None:
    if len(polyline or []) < 2:
        return None

    try:
        from sqlalchemy import text
        from backend.db import AsyncSessionLocal

        sql = text(
            """
            WITH coords AS (
                SELECT
                    (value->>0)::double precision AS lon,
                    (value->>1)::double precision AS lat,
                    ordinality
                FROM jsonb_array_elements(CAST(:coords AS jsonb)) WITH ORDINALITY
            ),
            route AS (
                SELECT ST_SetSRID(
                    ST_MakeLine(ST_MakePoint(lon, lat) ORDER BY ordinality),
                    4326
                ) AS geom
                FROM coords
            )
            SELECT
                segment_id,
                geometry,
                shade_type,
                shade_fraction,
                shade_label,
                shade_color_hex,
                canopy_available,
                shadow_available
            FROM brightmaps_route_shade_segments(
                (SELECT geom FROM route),
                CAST(:route_time AS timestamptz),
                :city
            )
            """
        )
        async with AsyncSessionLocal() as session:
            result = await session.execute(
                sql,
                {
                    "coords": json.dumps(polyline),
                    "route_time": dt,
                    "city": city_slug,
                },
            )
            rows = [dict(row._mapping) for row in result]
    except Exception as exc:
        logger.debug("PostGIS route shade function unavailable: %s", exc)
        return None

    if not rows:
        return None

    segments: list[dict[str, Any]] = []
    shade_values: list[float] = []
    for index, row in enumerate(rows):
        geometry = row.get("geometry")
        if isinstance(geometry, str):
            try:
                geometry = json.loads(geometry)
            except json.JSONDecodeError:
                geometry = None
        coords = (geometry or {}).get("coordinates") if isinstance(geometry, dict) else []
        length_m = max(1.0, _line_length_m(coords or []))
        raw_shade_fraction = float(row.get("shade_fraction") or 0.0)
        shade_pct = raw_shade_fraction if raw_shade_fraction > 1.0 else raw_shade_fraction * 100.0
        shade_pct = max(0.0, min(100.0, shade_pct))
        shade_values.append(shade_pct)
        segments.append(
            {
                "segment_id": str(row.get("segment_id") or index),
                "index": index,
                "geometry": geometry,
                "coordinates": coords or [],
                "length_m": round(length_m, 1),
                "shade_percent": round(shade_pct, 1),
                "shade_pct": round(shade_pct, 1),
                "shade_type": row.get("shade_type") or _shade_type_for_percent(shade_pct),
                "shade_label": row.get("shade_label") or _shade_label_for_type(_shade_type_for_percent(shade_pct)),
                "shade_color_hex": row.get("shade_color_hex") or _shade_color_for_type(_shade_type_for_percent(shade_pct)),
                "shade_source": "postgis_route_shade_segments",
                "canopy_available": bool(row.get("canopy_available")),
                "shadow_available": bool(row.get("shadow_available")),
            }
        )

    avg = sum(shade_values) / len(shade_values) if shade_values else 0.0
    if (city_slug or "").lower() == "atlanta":
        logger.info(
            "PostGIS route shade avg before rounding city=%s segments=%s avg=%s min=%s max=%s",
            city_slug,
            len(shade_values),
            avg,
            min(shade_values) if shade_values else None,
            max(shade_values) if shade_values else None,
        )
    score = {
        "avg_shade_percent": round(avg, 1),
        "shade_segments": segments,
        "shade_available": bool(segments),
    }
    _normalize_shade_segments_for_client(score)
    return score


def _graph_canopy_shade_score(graph: Any, node_path: list[int], fallback_shade_pct: float) -> dict[str, Any]:
    """Build route shade payload from precomputed osm_ways.avg_canopy_pct graph edges."""
    edge_segments: list[dict[str, Any]] = []
    total_length = 0.0
    shade_length = 0.0

    for u, v in zip(node_path, node_path[1:]):
        edge_data = graph.get_edge_data(u, v) if graph is not None else None
        if not edge_data:
            continue
        candidates = [data for data in edge_data.values() if isinstance(data, dict)]
        if not candidates:
            continue
        data = min(candidates, key=lambda item: float(item.get("length_m") or 0.0) or float("inf"))
        length_m = max(1.0, float(data.get("length_m") or 0.0))
        canopy_pct = data.get("avg_canopy_pct")
        shade_fraction = float(canopy_pct) / 100.0 if canopy_pct is not None else float(fallback_shade_pct) / 100.0
        shade_pct = max(0.0, min(100.0, shade_fraction * 100.0))
        geometry = list(data.get("geometry") or [])
        if len(geometry) < 2:
            u_node = graph.nodes[u] if graph is not None and u in graph.nodes else {}
            v_node = graph.nodes[v] if graph is not None and v in graph.nodes else {}
            geometry = [
                (float(u_node.get("lat", 0.0)), float(u_node.get("lng", 0.0))),
                (float(v_node.get("lat", 0.0)), float(v_node.get("lng", 0.0))),
            ]
        else:
            u_node = graph.nodes[u] if graph is not None and u in graph.nodes else {}
            u_lat = float(u_node.get("lat", geometry[0][0]))
            u_lng = float(u_node.get("lng", geometry[0][1]))
            first_distance = _haversine_m(u_lat, u_lng, float(geometry[0][0]), float(geometry[0][1]))
            last_distance = _haversine_m(u_lat, u_lng, float(geometry[-1][0]), float(geometry[-1][1]))
            if last_distance < first_distance:
                geometry.reverse()

        coords = [[round(float(lng), 7), round(float(lat), 7)] for lat, lng in geometry]
        edge_segments.append(
            {
                "coordinates": coords,
                "length_m": length_m,
                "shade_pct": shade_pct,
            }
        )
        total_length += length_m
        shade_length += shade_pct * length_m

    if not edge_segments:
        return {"avg_shade_percent": round(float(fallback_shade_pct or 0.0), 1), "shade_segments": []}

    max_segments = 64
    target_length = max(total_length / max_segments, 1.0)
    grouped: list[dict[str, Any]] = []
    current_coords: list[list[float]] = []
    current_length = 0.0
    current_shade = 0.0

    def flush_group() -> None:
        nonlocal current_coords, current_length, current_shade
        if len(current_coords) >= 2 and current_length > 0:
            grouped.append(
                {
                    "coordinates": current_coords,
                    "length_m": current_length,
                    "shade_pct": current_shade / current_length,
                }
            )
        current_coords = []
        current_length = 0.0
        current_shade = 0.0

    for segment in edge_segments:
        coords = segment.get("coordinates") or []
        length_m = max(1.0, float(segment.get("length_m") or 0.0))
        shade_pct = max(0.0, min(100.0, float(segment.get("shade_pct") or 0.0)))
        if not current_coords:
            current_coords = list(coords)
        elif coords:
            if current_coords[-1] == coords[0]:
                current_coords.extend(coords[1:])
            else:
                current_coords.extend(coords)
        current_length += length_m
        current_shade += shade_pct * length_m
        if current_length >= target_length and len(grouped) < max_segments - 1:
            flush_group()
    flush_group()

    shade_segments: list[dict[str, Any]] = []
    cumulative = 0.0
    for index, segment in enumerate(grouped):
        length_m = max(1.0, float(segment.get("length_m") or 0.0))
        shade_pct = round(max(0.0, min(100.0, float(segment.get("shade_pct") or 0.0))), 1)
        start_pct = cumulative / max(total_length, 1.0)
        cumulative += length_m
        end_pct = cumulative / max(total_length, 1.0)
        shade_segments.append(
            {
                "index": index,
                "coordinates": segment.get("coordinates") or [],
                "shade_percent": shade_pct,
                "shade_pct": shade_pct,
                "shade_type": "tree" if shade_pct >= 20 else "exposed",
                "shade_source": "nlcd_canopy_precomputed",
                "confidence": 0.72,
                "building_shade_pct": 0.0,
                "canopy_shade_pct": shade_pct,
                "start_pct": round(max(0.0, min(1.0, start_pct)), 4),
                "end_pct": round(max(0.0, min(1.0, end_pct)), 4),
            }
        )

    avg_shade = shade_length / max(total_length, 1.0)
    result = {"avg_shade_percent": round(avg_shade, 1), "shade_segments": shade_segments}
    _normalize_shade_segments_for_client(result)
    return result


def _bearing_deg(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    phi1, phi2 = math.radians(lat1), math.radians(lat2)
    d_lambda = math.radians(lon2 - lon1)
    y = math.sin(d_lambda) * math.cos(phi2)
    x = math.cos(phi1) * math.sin(phi2) - math.sin(phi1) * math.cos(phi2) * math.cos(d_lambda)
    return (math.degrees(math.atan2(y, x)) + 360) % 360


def _bearing_delta(old: float, new: float) -> float:
    delta = new - old
    while delta > 180:
        delta -= 360
    while delta < -180:
        delta += 360
    return delta


_CARDINAL_BOUNDS = [
    (22.5, "north"), (67.5, "northeast"), (112.5, "east"), (157.5, "southeast"),
    (202.5, "south"), (247.5, "southwest"), (292.5, "west"), (337.5, "northwest"),
]


def _cardinal_direction(bearing_deg_value: float) -> str:
    b = bearing_deg_value % 360
    for limit, name in _CARDINAL_BOUNDS:
        if b < limit:
            return name
    return "north"


def _maneuver_for_delta(delta: float) -> tuple[str, str]:
    magnitude = abs(delta)
    if magnitude < 20:
        return "straight", "Continue"
    if magnitude < 45:
        return ("turn-slight-right", "Slight right") if delta > 0 else ("turn-slight-left", "Slight left")
    if magnitude < 130:
        return ("turn-right", "Turn right") if delta > 0 else ("turn-left", "Turn left")
    return ("turn-sharp-right", "Sharp right") if delta > 0 else ("turn-sharp-left", "Sharp left")


def _graph_route_turn_by_turn_steps(
    graph: Any,
    node_path: list[int],
    *,
    speed_m_s: float,
) -> list[dict[str, Any]]:
    """Real turn-by-turn instructions for the internal graph router's output.

    comfort_router_v2 computes shade-optimized paths via A* directly over the
    pedestrian graph — it never calls Google Directions or OSRM, so unlike
    the "Fastest" route it had no natural source of turn-by-turn text and
    this always shipped as `"directions_steps": []`. That meant the app's
    own signature shade-optimized routes gave zero turn guidance during live
    navigation. Every graph edge still carries the real OSM street name and
    geometry, so a real instruction sequence can be derived directly: walk
    the path's edges, group consecutive same-name edges into one leg (the
    graph frequently splits a single street into many short edges at every
    driveway/cross-street), and emit a turn instruction wherever the bearing
    changes meaningfully between legs.
    """
    if graph is None or len(node_path) < 2:
        return []

    edges: list[dict[str, Any]] = []
    for u, v in zip(node_path, node_path[1:]):
        edge_data = graph.get_edge_data(u, v)
        if not edge_data:
            continue
        candidates = [data for data in edge_data.values() if isinstance(data, dict)]
        if not candidates:
            continue
        data = min(candidates, key=lambda item: float(item.get("length_m") or 0.0) or float("inf"))
        length_m = max(1.0, float(data.get("length_m") or 0.0))
        name = str(data.get("name") or "").strip()
        geometry = list(data.get("geometry") or [])
        if len(geometry) < 2:
            u_node = graph.nodes[u] if u in graph.nodes else {}
            v_node = graph.nodes[v] if v in graph.nodes else {}
            geometry = [
                (float(u_node.get("lat", 0.0)), float(u_node.get("lng", 0.0))),
                (float(v_node.get("lat", 0.0)), float(v_node.get("lng", 0.0))),
            ]
        else:
            u_node = graph.nodes[u] if u in graph.nodes else {}
            u_lat = float(u_node.get("lat", geometry[0][0]))
            u_lng = float(u_node.get("lng", geometry[0][1]))
            first_distance = _haversine_m(u_lat, u_lng, float(geometry[0][0]), float(geometry[0][1]))
            last_distance = _haversine_m(u_lat, u_lng, float(geometry[-1][0]), float(geometry[-1][1]))
            if last_distance < first_distance:
                geometry.reverse()
        edges.append({"name": name, "length_m": length_m, "geometry": geometry})

    if not edges:
        return []

    legs: list[dict[str, Any]] = []
    for edge in edges:
        if legs and legs[-1]["name"] == edge["name"]:
            legs[-1]["length_m"] += edge["length_m"]
            legs[-1]["geometry"].extend(edge["geometry"][1:])
        else:
            legs.append({"name": edge["name"], "length_m": edge["length_m"], "geometry": list(edge["geometry"])})

    def _leg_bearing(leg: dict[str, Any], *, from_end: bool = False) -> float:
        geometry = leg["geometry"]
        if len(geometry) < 2:
            return 0.0
        if from_end:
            (lat1, lon1), (lat2, lon2) = geometry[-2], geometry[-1]
        else:
            (lat1, lon1), (lat2, lon2) = geometry[0], geometry[1]
        return _bearing_deg(lat1, lon1, lat2, lon2)

    steps: list[dict[str, Any]] = []
    for index, leg in enumerate(legs):
        start_lat, start_lng = leg["geometry"][0]
        street = leg["name"] or "Unnamed Road"
        duration_s = leg["length_m"] / max(0.1, speed_m_s)

        if index == 0:
            direction = _cardinal_direction(_leg_bearing(leg))
            instruction = f"Head {direction} on {street}" if leg["name"] else f"Head {direction}"
            maneuver = "depart"
        else:
            previous = legs[index - 1]
            delta = _bearing_delta(_leg_bearing(previous, from_end=True), _leg_bearing(leg))
            maneuver, verb = _maneuver_for_delta(delta)
            instruction = f"{verb} onto {street}" if leg["name"] else verb

        steps.append({
            "instruction": instruction,
            "street_name": leg["name"],
            "distance_m": round(leg["length_m"], 1),
            "duration_s": round(duration_s, 1),
            "maneuver": maneuver,
            "lat": start_lat,
            "lng": start_lng,
        })

    last_lat, last_lng = legs[-1]["geometry"][-1]
    steps.append({
        "instruction": "Arrive at your destination",
        "street_name": "",
        "distance_m": 0,
        "duration_s": 0,
        "maneuver": "arrive",
        "lat": last_lat,
        "lng": last_lng,
    })

    return steps


async def _graph_route_path_quality(
    graph: Any,
    node_path: list[int],
    *,
    mode: str,
    city_slug: Optional[str] = None,
    is_pro: bool = False,
) -> dict:
    """path_quality for a graph-router route, built from the path's own
    edges instead of a PostGIS corridor fetch — comfort_router_v2's edges
    already carry a baked `lts_tier` (see backend.pedestrian_graph._score_from_tags),
    computed by the exact same classifier the Google corridor seam calls via
    backend.pqs.corridor.evaluate_polyline. One classifier, two producers,
    identical response shape (backend.pqs.contract.build_path_quality_payload).

    Walks edges with the same multi-edge selection as
    _graph_route_turn_by_turn_steps (shortest of any parallel edges between
    two nodes) so the tiers attributed here match the geometry the route
    actually rendered. Edges from a stale pre-PQS cached graph surface
    `lts_tier=None` (see CityGraphFacade.get_edge_data) — those still count
    toward total length but not matched length, so thin coverage degrades
    honestly to the "unavailable" payload via aggregate_route_pqs's coverage
    guard instead of inventing a tier.

    Crossing severity caps (PQS Phase 2, mirroring
    backend.pqs.corridor.evaluate_polyline_with_crossings on the Google
    seam): fetches crossings near the route via
    fetch_crossings_corridor_postgis and folds any applicable cap into the
    same aggregate_route_pqs call the ways-only score used. This is the only
    awaited I/O in this function, so there's nothing to asyncio.gather with
    (unlike the Google seam's ways+crossings gather) — a bare await is the
    concurrency-correct choice here.
    """
    if graph is None or len(node_path) < 2:
        return unavailable_path_quality_payload()
    try:
        segments_raw: list[tuple[Optional[int], float, float, float, Optional[str]]] = []  # (tier|None, length_m, surface_mod, incline_mod, cycleway|None)
        total_m = 0.0
        matched_m = 0.0
        tier_lengths_map: dict[int, float] = {}
        # Length-weighted per-category totals feeding dominant_cycleway (PQS
        # Phase 4 Task 4) — mirrors backend.pqs.corridor.evaluate_polyline's
        # cycleway_lengths accumulation, same matched-length aggregation
        # basis as avg_surface_mod/avg_incline_mod below.
        cycleway_lengths: dict[Optional[str], float] = {}
        route_coords: list[tuple[float, float]] = []  # (lat, lng), dense — from edge geometry
        for u, v in zip(node_path, node_path[1:]):
            edge_data = graph.get_edge_data(u, v)
            if not edge_data:
                continue
            candidates = [data for data in edge_data.values() if isinstance(data, dict)]
            if not candidates:
                continue
            data = min(candidates, key=lambda item: float(item.get("length_m") or 0.0) or float("inf"))
            length_m = max(0.0, float(data.get("length_m") or 0.0))
            if length_m <= 0:
                continue
            # Tiers are pre-baked per mode at graph build time; this just
            # selects the mode-correct value for the requesting route.
            tier = data.get("lts_tier_bike") if mode == "bike" else data.get("lts_tier")
            # Surface modifier is baked per mode at graph build time too
            # (backend.pedestrian_graph._score_from_tags, PQS Phase 3 Task 6).
            # Incline modifier is computed here from the edge's own grade,
            # mirroring the Google seam's per-step local grade (backend.pqs
            # .corridor.evaluate_polyline) but sourced from the pre-baked
            # uphill-only edge_elevation_gain_m instead of an elevation
            # profile sample.
            surface_mod = float(
                data.get("pqs_surface_mod_bike" if mode == "bike" else "pqs_surface_mod_walk") or 1.0
            )
            elevation_gain_m = float(data.get("elevation_gain_m") or 0.0)
            grade_pct = (elevation_gain_m / length_m * 100.0) if length_m > 0 else 0.0
            incline_mod = incline_modifier(grade_pct, mode=("bike" if mode == "bike" else "walk"))
            # Bike-lane provision is baked mode-independently (backend
            # .pedestrian_graph._score_from_tags's pqs_cycleway_rank, PQS
            # Phase 4 Task 4) — same field regardless of request mode,
            # unlike lts_tier/surface_mod above.
            cycleway = data.get("pqs_cycleway")
            total_m += length_m
            segments_raw.append((tier, length_m, surface_mod, incline_mod, cycleway))
            if tier is not None:
                matched_m += length_m
                tier_lengths_map[tier] = tier_lengths_map.get(tier, 0.0) + length_m
                cycleway_lengths[cycleway] = cycleway_lengths.get(cycleway, 0.0) + length_m

            geometry = data.get("geometry") or []
            for lat, lng in geometry:
                pt = (float(lat), float(lng))
                if not route_coords or route_coords[-1] != pt:
                    route_coords.append(pt)

        tier_lengths = sorted(tier_lengths_map.items())

        crossing_caps: list[int] = []
        crossing_cap_streets: list[Optional[str]] = []  # parallel to crossing_caps
        if city_slug and route_coords:
            try:
                crossings = await fetch_crossings_corridor_postgis(
                    city_slug, [route_coords], buffer_m=20.0
                )
                for crossing in crossings or []:
                    cap = crossing_severity_cap(
                        crossing.get("crossing_type"), crossing.get("parent_road_class")
                    )
                    if cap is None:
                        continue
                    c_lat = crossing.get("lat")
                    c_lon = crossing.get("lon")
                    if c_lat is None or c_lon is None:
                        continue
                    # Point-to-point against route_coords, not point-to-segment
                    # like backend.pqs.corridor's _point_seg_dist_m. Graph edges
                    # carry dense real OSM polyline vertices between junctions
                    # (unlike Google's sparser overview polyline), so "within
                    # gate distance of the nearest vertex" is a fine stand-in
                    # for true segment distance here.
                    on_route = any(
                        _haversine_m(float(c_lat), float(c_lon), lat, lng) < CROSSING_MATCH_GATE_M
                        for lat, lng in route_coords
                    )
                    if on_route:
                        crossing_caps.append(cap)
                        crossing_cap_streets.append(crossing.get("parent_road_name"))
            except Exception as exc:
                # Degrade honestly: keep the ways-based LTS score, drop the
                # crossing caps rather than losing path_quality entirely.
                logger.warning("Graph-seam crossing fetch failed: %s", exc)
                crossing_caps = []
                crossing_cap_streets = []

        # Name of the crossing whose cap is the binding min(crossing_caps) —
        # threaded into the Pro-gated callout clause below (mirrors
        # backend.pqs.corridor.evaluate_polyline_with_crossings's
        # capping_crossing_street, computed independently here since the
        # graph seam builds its own local caps list rather than a
        # CorridorResult).
        capping_crossing_street: Optional[str] = None
        if crossing_caps:
            min_cap = min(crossing_caps)
            capping_crossing_street = next(
                (
                    street
                    for cap, street in zip(crossing_caps, crossing_cap_streets)
                    if cap == min_cap and street
                ),
                None,
            )

        # Per-edge surface/incline modifiers (PQS Phase 3 Task 7), mirroring
        # backend.pqs.corridor.evaluate_polyline's agg_segments: each edge's
        # own surface_mod/incline_mod feeds the weighted average directly,
        # rather than collapsing to a single modifier per LTS tier (which
        # would lose per-edge variation between e.g. two LTS-2 edges where
        # one is gravel and the other paved). `tier_lengths` itself stays a
        # 2-tuple (tier, length) shape on CorridorResult since
        # backend.pqs.strings.pqs_detail still destructures it that way for
        # the calm/busy percentage split.
        agg_segments = [
            (tier, length, surface_mod, incline_mod)
            for tier, length, surface_mod, incline_mod, _cycleway in segments_raw
            if tier is not None
        ]
        pqs = aggregate_route_pqs(
            agg_segments, matched_m=matched_m, total_m=total_m, crossing_caps=crossing_caps
        )

        # Length-weighted average surface_mod/incline_mod across matched
        # edges (PQS Phase 3 Task 9), mirroring backend.pqs.corridor
        # .evaluate_polyline's identical computation over its agg_segments.
        avg_weight_total = sum(length for _tier, length, _s, _i in agg_segments)
        if avg_weight_total > 0:
            avg_surface_mod = sum(length * s for _tier, length, s, _i in agg_segments) / avg_weight_total
            avg_incline_mod = sum(length * i for _tier, length, _s, i in agg_segments) / avg_weight_total
        else:
            avg_surface_mod = 1.0
            avg_incline_mod = 1.0

        # Length-weighted dominant bike-lane classification (PQS Phase 4
        # Task 4), mirroring backend.pqs.corridor.evaluate_polyline's
        # identical computation over its cycleway_lengths.
        route_dominant_cycleway = _dominant_cycleway(cycleway_lengths)

        # Mirror backend.pqs.corridor.evaluate_polyline's segment merge:
        # cumulative length walk, fill unmatched gaps with the previous
        # tier for a smooth visual strip, merge contiguous same-tier runs.
        segments: list[dict] = []
        if pqs.score is not None and total_m > 0:
            cursor = 0.0
            for tier, length, _surface_mod, _incline_mod, _cycleway in segments_raw:
                start_pct = cursor / total_m
                cursor += length
                end_pct = cursor / total_m
                eff = tier if tier is not None else (segments[-1]["tier"] if segments else 1)
                if segments and segments[-1]["tier"] == eff:
                    segments[-1]["end_pct"] = round(end_pct, 4)
                else:
                    segments.append({"start_pct": round(start_pct, 4), "end_pct": round(end_pct, 4), "tier": eff})
            if segments:
                segments[-1]["end_pct"] = 1.0

        corridor_result = CorridorResult(
            pqs=pqs,
            stress_segments=segments,
            tier_lengths=tier_lengths,
            avg_surface_mod=avg_surface_mod,
            avg_incline_mod=avg_incline_mod,
            dominant_cycleway=route_dominant_cycleway,
        )
        return build_path_quality_payload(
            corridor_result,
            total_m=total_m,
            is_pro=is_pro,
            crossing_street_name=capping_crossing_street,
            avg_surface_mod=avg_surface_mod,
            avg_incline_mod=avg_incline_mod,
            mode=mode,
            dominant_cycleway=route_dominant_cycleway,
        )
    except Exception as exc:
        logger.warning("Graph-seam PQS scoring failed: %s", exc)
        return unavailable_path_quality_payload()


def _apply_avoidance_weight_boosts(
    weights: dict[str, float],
    req: ShadedRouteRequest,
) -> dict[str, float]:
    """Boost the graph seam's real A* edge-cost weights for the Pro
    "avoid gravel" / "avoid steep grades" preferences (spec §8).

    `weights` here is the dict `_try_graph_router` hands to
    `find_comfort_paths_arr(weights=...)` — comfort_router_v2's
    `_edge_discomfort` reads `weights["surface"]`/`weights["elevation"]`
    directly against each edge's baked surface/elevation-gain data, so
    boosting these keys measurably shifts which edges the A* search
    prefers. This is a different namespace than the CPCS `comfort_weights`
    (shade/safety/noise/aqi/...) threaded elsewhere in this router —
    avoidance preferences intentionally do not touch that pathway.

    Graph-seam only. The Google seam has no live candidate-ranking
    mechanism to plug avoidance into (confirmed dead code, tracked
    separately as backlog #86), so these flags are a no-op for
    Google-served routes — there is no corresponding boost anywhere in
    the Google-seam candidate-selection code, and that's intentional.
    """
    from backend.comfort_router_v2 import DEFAULT_WEIGHTS

    effective = dict(weights)
    if req.avoid_gravel:
        effective["surface"] = max(effective.get("surface", DEFAULT_WEIGHTS["surface"]), 0.35)
    if req.avoid_steep_grades:
        effective["elevation"] = max(effective.get("elevation", DEFAULT_WEIGHTS["elevation"]), 0.40)
    return effective


async def _try_graph_router(
    req: ShadedRouteRequest,
    dt: datetime,
    *,
    detail_level: str = "",
    identity_kind: str = "device",
    is_pro: bool = False,
    shade_requested: bool = True,
    comfort_weights: dict[str, float] | None = None,
) -> Optional[dict]:
    """Run the pedestrian-graph comfort router if both endpoints are in the same
    ACTIVE city and the graph is loaded. Returns the response shape consumed by
    iOS/web, or None if the graph router is not applicable.
    """
    from backend.city_coverage import active_city_for_point
    from backend.pedestrian_graph import get_city_graph, load_city_graph_async, nearest_node, should_load_shed
    from backend.comfort_router_v2 import find_comfort_paths_arr

    origin_city = active_city_for_point(req.start_lat, req.start_lng)
    dest_city = active_city_for_point(req.end_lat, req.end_lng)
    if origin_city is None or dest_city is None:
        return None
    if origin_city.slug != dest_city.slug:
        return None
    cg = get_city_graph(origin_city.slug)
    if cg is None:
        # load_city_graph_async also checks should_load_shed() itself (the
        # single choke point covering every caller), but checking here too
        # avoids logging "Started background graph load" immediately
        # followed by a silent no-op — under pressure, skip creating the
        # task at all and fall through to the NLCD canopy-only tier below.
        if should_load_shed():
            logger.info(
                "Skipping graph-router cold load for %s — server under memory pressure, "
                "falling back to NLCD canopy tier",
                origin_city.slug,
            )
            return None
        existing = _graph_load_tasks.get(origin_city.slug)
        if existing is None or existing.done():
            _graph_load_tasks[origin_city.slug] = asyncio.create_task(load_city_graph_async(origin_city.slug))
            logger.info("Started background graph load for %s", origin_city.slug)
        return None

    start = nearest_node(origin_city.slug, req.start_lat, req.start_lng)
    end = nearest_node(origin_city.slug, req.end_lat, req.end_lng)
    if start is None or end is None or start == end:
        return None

    start_data = cg.graph.nodes[start]
    end_data = cg.graph.nodes[end]
    start_snap_m = _haversine_m(
        req.start_lat,
        req.start_lng,
        float(start_data.get("lat", req.start_lat)),
        float(start_data.get("lng", req.start_lng)),
    )
    end_snap_m = _haversine_m(
        req.end_lat,
        req.end_lng,
        float(end_data.get("lat", req.end_lat)),
        float(end_data.get("lng", req.end_lng)),
    )
    if start_snap_m > _GRAPH_MAX_ENDPOINT_SNAP_M or end_snap_m > _GRAPH_MAX_ENDPOINT_SNAP_M:
        logger.warning(
            "Graph route rejected for %s: endpoint snaps were %.0fm and %.0fm",
            origin_city.slug,
            start_snap_m,
            end_snap_m,
        )
        return None

    hour = dt.astimezone(timezone.utc).hour
    weights = {
        "shade": float(req.shade_preference),
        "safety": float(req.safety_preference),
    }
    if req.avoid_busy_intersections:
        weights["traffic"] = 0.35
        weights["safety"] = max(weights["safety"], 0.65)
    if req.max_grade_percent is not None and req.max_grade_percent <= 8:
        weights["elevation"] = 0.35
    elif req.max_elevation_gain_ft is not None and req.max_elevation_gain_ft <= 300:
        weights["elevation"] = 0.24
    weights = _apply_avoidance_weight_boosts(weights, req)
    paths = find_comfort_paths_arr(cg.arrays, start, end, k=3, weights=weights, hour=hour)
    if not paths:
        return None

    paths = [
        path
        for path in paths
        if path.geometry
        and _haversine_m(req.start_lat, req.start_lng, path.geometry[0][0], path.geometry[0][1])
            <= _GRAPH_MAX_ENDPOINT_SNAP_M
        and _haversine_m(req.end_lat, req.end_lng, path.geometry[-1][0], path.geometry[-1][1])
            <= _GRAPH_MAX_ENDPOINT_SNAP_M
    ]
    if not paths:
        logger.warning("Graph route rejected for %s: geometry did not reach both endpoints", origin_city.slug)
        return None

    polylines = [
        [[lng, lat] for (lat, lng) in p.geometry]
        for p in paths
    ]
    all_coords = [coord for poly in polylines for coord in poly]
    lngs = [c[0] for c in all_coords]
    lats = [c[1] for c in all_coords]
    center_lat = (min(lats) + max(lats)) / 2
    center_lng = (min(lngs) + max(lngs)) / 2

    city_certification = certification_for_point(center_lat, center_lng)

    # The graph's own shade_by_hour edge data is not real per-hour sun-angle
    # data — it's a flat canopy percentage repeated for all 24 hours (the
    # "filled by shade_tiles" hook described in pedestrian_graph.py was never
    # implemented), and this path never computes building shadows at all. So
    # "hour" alone can't make graph-router shade correct at night. Gate it on
    # actual daylight so it least degrades honestly to 0% after dark instead
    # of reporting the same daytime canopy number at 2am.
    is_daylight = bool(get_sun_position(center_lat, center_lng, dt).get("is_daylight"))

    route_ids = [uuid.uuid4().hex for _ in paths]

    # _graph_route_path_quality's crossings fetch is the only I/O in this
    # otherwise-synchronous per-candidate loop below. Gather all k
    # candidates' calls up front instead of awaiting inline per-iteration —
    # their corridors differ, so the crossings memo cache doesn't help
    # across candidates, and running them sequentially would add k
    # avoidable serial PostGIS round trips to the graph-router hot path.
    pqs_mode = "bike" if req.mode == "cyclist" else "walk"
    path_quality_results = await asyncio.gather(*[
        _graph_route_path_quality(
            cg.graph,
            list(getattr(p, "nodes", []) or []),
            mode=pqs_mode,
            city_slug=origin_city.slug,
            is_pro=is_pro,
        )
        for p in paths
    ])

    response_routes = []
    enrichment_routes = []
    for idx, p in enumerate(paths):
        route_id = route_ids[idx]
        coord_pairs = polylines[idx]
        elev = _ensure_elevation_profile({}, fallback_gain_m=round(p.elevation_gain_m, 1))
        if is_daylight:
            canopy_shade = _graph_canopy_shade_score(
                cg.graph,
                list(getattr(p, "nodes", []) or []),
                round(float(p.shade_score or 0.0) * 100.0, 1),
            )
        else:
            canopy_shade = {"avg_shade_percent": 0.0, "shade_segments": []}
        shade = canopy_shade
        shade["shade_available"] = bool(shade.get("shade_segments")) or float(shade.get("avg_shade_percent") or 0.0) > 0
        shade["shade_source"] = "nlcd_canopy_precomputed"
        shade["shade_tier"] = "precomputed_canopy"
        shade["building_shadows_included"] = False
        shade["shade_data_year"] = "2023"
        shade_reliability = route_shade_reliability(
            city_certification,
            building_count=0,
            tree_count=0,
            route_distance_m=p.length_m,
            shade_segments_count=len(shade.get("shade_segments", [])),
            shade_value_available=True,
        )
        shade_summary = _route_shade_summary(
            shade,
            distance_m=float(p.length_m or 0.0),
            canopy_available=True,
            shadow_available=bool(shade.get("building_shadows_included")),
            is_daylight=is_daylight,
            city_verified=True,  # the graph router only runs for loaded, verified-city graphs
        )
        shade_available = (
            bool(shade.get("shade_available"))
            or bool(shade.get("shade_segments"))
            or bool(shade_summary["canopy_available"])
            or bool(shade_summary["shadow_available"])
        )

        duration_min = max(1, int(round(p.duration_s / 60)))
        if req.mode == "cyclist":
            duration_min = max(
                1,
                int(round(_bike_eta_minutes(p.length_m, elev.get("gain", p.elevation_gain_m), req.bike_type))),
            )
        # Backwards-compat shape for the iOS/web parser: `polyline` is a list
        # of [lng, lat] pairs (matching the existing Google/OSRM response).
        # The encoded Google-style polyline string is also exposed under
        # `polyline_encoded` for any consumer that prefers it.
        encoded = _encode_polyline_inline(p.geometry) if p.geometry else ""
        via_names = list(dict.fromkeys([name for name in getattr(p, "via_names", []) if name]))[:4]
        effective_speed_m_s = (p.length_m / p.duration_s) if p.duration_s else 1.35
        graph_steps = _graph_route_turn_by_turn_steps(
            cg.graph,
            list(getattr(p, "nodes", []) or []),
            speed_m_s=effective_speed_m_s,
        )
        path_quality = path_quality_results[idx]
        entry = {
            "route_id": route_id,
            "status": "enriching",
            "enrichment_status": "enriching",
            "engine": "comfort_v2",
            "route_type": p.label or "comfort",
            "name": p.label.title() if p.label else "Comfort",
            "polyline": coord_pairs,
            "polyline_encoded": encoded,
            "distance_m": p.length_m,
            "duration_min": duration_min,
            "duration_s": round(duration_min * 60.0, 1),
            "avg_shade_percent": shade.get("avg_shade_percent", round(p.shade_score * 100, 1)),
            "shade_score": shade,
            "shade_available": shade_available,
            "shade_summary": shade_summary,
            "shade_pro_gated": identity_kind == "guest" or not is_pro,
            "safety_percent": round(p.safety_score * 100, 1),
            "safety_data_available": True,
            "composite_score": round(p.comfort_score * 100, 1),
            "elevation": elev,
            "elevation_status": "pending",
            "surface_score": round(p.surface_score, 3),
            "lighting_score": round(p.lighting_score, 3),
            "sidewalk_score": round(p.sidewalk_score, 3),
            "bike_score_percent": 0.0,
            "bike_infra_coverage_percent": 0.0,
            "protected_bike_coverage_percent": 0.0,
            "car_free_bike_coverage_percent": 0.0,
            "bike_route_badge": None,
            "via_names": via_names,
            "main_streets": via_names,
            "infra_segments": [],
            "coverage_city": origin_city.name,
            "shade_reliability": shade_reliability,
            "description": (
                f"{p.length_m / 1000:.1f} km · {duration_min} min · "
                f"+{elev.get('gain', p.elevation_gain_m):.0f} m gain · "
                f"{shade.get('avg_shade_percent', round(p.shade_score * 100)):.0f}% shade"
            ),
            "shade_segments": shade.get("shade_segments", []),
            "shade_source": shade.get("shade_source", "canopy_fallback"),
            "shade_tier": shade.get("shade_tier", "canopy_fallback"),
            "building_shadows_included": bool(shade.get("building_shadows_included", False)),
            "shade_data_year": "2023",
            "path_quality": path_quality,
            "directions_steps": graph_steps,
            **_shade_breakdown_response_fields(shade),
        }
        entry.update(build_route_comfort(entry, comfort_weights, include_layers=is_pro))
        entry.update(default_route_classification_fields())

        enrichment_route = {
            "route_id": route_id,
            "name": entry["name"],
            "route_type": entry["route_type"],
            "polyline": coord_pairs,
            "distance_m": p.length_m,
            "duration_min": duration_min,
            "duration_s": round(duration_min * 60.0, 1),
            "elevation": elev,
            "shade_score": shade,
            "shade_segments": shade.get("shade_segments", []),
            "safety_score": p.safety_score,
            "surface_score": p.surface_score,
            "lighting_score": p.lighting_score,
            "sidewalk_score": p.sidewalk_score,
            "directions_steps": graph_steps,
        }
        enrichment_routes.append(enrichment_route)
        envelope_payload = {
            "ranked_route": enrichment_route,
            "entry": entry,
            "directions_steps": graph_steps,
            "neighborhood": {},
            "infra_segments": [],
        }
        await _redis_backed_set(
            _route_envelope_cache,
            "route_envelopes",
            route_id,
            envelope_payload,
            _ROUTE_ENVELOPE_TTL_S,
        )
        await _redis_backed_set(
            _route_enrichment_cache,
            "route_enrichment",
            route_id,
            {
                "status": "enriching",
                "route_id": route_id,
                "route": entry,
                "enrichment": entry,
            },
            _ROUTE_ENRICHMENT_TTL_S,
        )
        response_routes.append(entry)

    _schedule_route_enrichment(
        routes=enrichment_routes,
        route_ids=route_ids,
        req=req,
        dt=dt,
        detail_level=detail_level,
        identity_kind=identity_kind,
        is_pro=is_pro,
        shade_requested=shade_requested,
        comfort_weights=comfort_weights or {},
        seed_pending=False,
    )

    return {
        "routes": response_routes,
        "transit_route": None,
        "sun_position": None,
        "building_count": 0,
        "neighborhood": {},
        "coverage": {"status": "active_city", "active_city": origin_city.to_dict()},
        "city_certification": {"tier": "active", "city": {"name": origin_city.name}},
        "status": "enriching",
    }


@router.post("/routes/shaded")
@limiter.limit("30/minute")
async def get_shaded_routes(
    request: Request,
    req: ShadedRouteRequest,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
    x_device_id: Optional[str] = Header(default=None, alias="X-Device-ID"),
    detail: Optional[str] = Query(default=None, description="Set to 'full' to include shade_segments and infra_segments"),
    tier: EffectiveTier = Depends(get_effective_tier),
    comfort_weights: dict[str, float] = Depends(get_user_weights),
):
    """Get shade-optimized routes between two points."""
    identity_user, _, identity_kind = await require_user_or_device(authorization, x_device_id)
    is_pro = tier == EffectiveTier.PRO
    shade_requested = req.shade_preference > 0.02
    if not is_pro:
        # Guests can still compute routes, but shade weighting and shade segment payloads are Pro-gated.
        req.shade_preference = 0.0
        shade_requested = False
        # PQS avoidance preferences ("avoid gravel"/"avoid steep grades") are
        # Pro-gated client-side, but this endpoint is directly callable — a
        # non-Pro caller could otherwise still set these fields on the
        # request body and get the graph seam's avoidance weight boost for
        # free. Reset here the same way shade_preference is above.
        req.avoid_gravel = False
        req.avoid_steep_grades = False
    detail_level = detail or ""
    t0 = time.time()

    if req.departure_time:
        try:
            # Python < 3.11 fromisoformat does not support 'Z'
            ts = req.departure_time.replace('Z', '+00:00')
            dt = datetime.fromisoformat(ts)
            if dt.tzinfo is None:
                dt = dt.replace(tzinfo=timezone.utc)
        except ValueError:
            raise HTTPException(400, "Invalid departure_time format. Use ISO8601.")
    else:
        dt = datetime.now(timezone.utc)

    dep_bucket = dt.astimezone(timezone.utc).replace(second=0, microsecond=0, minute=(dt.minute // 5) * 5)
    weights_key = ",".join(f"{key}:{comfort_weights.get(key, 0):.3f}" for key in sorted(comfort_weights))
    cache_detail = f"{detail_level}|{tier.value}|{weights_key}"
    cache_key = _route_cache_key(req, dep_bucket.isoformat(), cache_detail)
    cached = await _redis_backed_get(_route_response_cache, "route_responses", cache_key)
    if cached:
        logger.info("Route cache hit: %s", cache_key[:60])
        return cached

    # ── Graph-router fast path for any loaded launch-city graph ──
    # If both endpoints are in the same ACTIVE city AND the city's pedestrian
    # graph has been loaded, run comfort_router_v2 and return its result. This
    # is the spec's "true comfort routing" path: weighted A* over the OSM
    # graph instead of re-ranking whatever Google returned.
    try:
        graph_response = await _try_graph_router(
            req,
            dt,
            detail_level=detail_level,
            identity_kind=identity_kind,
            is_pro=is_pro,
            shade_requested=shade_requested,
            comfort_weights=comfort_weights,
        )
    except Exception as ex:
        logger.warning("Graph router failed, falling back to Google/OSRM: %s", ex)
        graph_response = None
    if graph_response is not None:
        await _redis_backed_set(
            _route_response_cache,
            "route_responses",
            cache_key,
            graph_response,
            _ROUTE_CACHE_TTL_S,
        )
        try:
            from backend.perf_metrics import record as _perf_record
            _perf_record("routes_shaded_graph_v2", time.time() - t0)
        except Exception:
            pass
        return graph_response

    base_key = _base_routes_cache_key(req)
    cached_routes = await _redis_backed_get(_base_routes_cache, "base_routes", base_key)
    if cached_routes:
        routes = copy.deepcopy(cached_routes)
    else:
        routes = await get_routes(
            req.start_lat, req.start_lng,
            req.end_lat, req.end_lng,
            mode=req.mode,
            alternatives=True,
        )
        await _redis_backed_set(
            _base_routes_cache,
            "base_routes",
            base_key,
            copy.deepcopy(routes),
            _BASE_ROUTES_CACHE_TTL_S,
        )

    if not routes:
        raise HTTPException(404, "No routes found between the given points.")

    all_coords = []
    for route in routes:
        all_coords.extend(route["polyline"])

    if not all_coords:
        raise HTTPException(500, "Routes contain no coordinates.")

    route_ids = [uuid.uuid4().hex for _ in routes]
    response_routes = [
        _route_envelope_entry(route, route_id, index)
        for index, (route, route_id) in enumerate(zip(routes, route_ids))
    ]
    for index, (route_id, route, entry) in enumerate(zip(route_ids, routes, response_routes)):
       try:
        shade = route.get("shade_score")
        if isinstance(shade, dict) and (
            shade.get("shade_segments")
            or shade.get("avg_shade_percent")
            # Honest nighttime zero (see _national_nlcd_route_shade) is a
            # real, publishable result, not "nothing to show".
            or shade.get("canopy_available")
        ):
            _apply_shade_to_entry(
                entry,
                shade,
                distance_m=float(route.get("distance_m") or 0.0),
                is_pro=is_pro,
                identity_kind=identity_kind,
                is_daylight=_route_is_daylight(route.get("polyline") or [], dt),
                city_verified=_route_city_slug(route.get("polyline") or []) is not None,
            )
        await _redis_backed_set(
            _route_envelope_cache,
            "route_envelopes",
            route_id,
            {
                "ranked_route": route,
                "entry": entry,
                "directions_steps": route.get("directions_steps", []),
                "neighborhood": {},
                "infra_segments": [],
            },
            _ROUTE_ENVELOPE_TTL_S,
        )
        await _redis_backed_set(
            _route_enrichment_cache,
            "route_enrichment",
            route_id,
            {
                "status": "enriching",
                "route_id": route_id,
                "route": entry,
            },
            _ROUTE_ENRICHMENT_TTL_S,
        )
        if req.mode in {"pedestrian", "cyclist", "walking", "cycling"}:
            asyncio.create_task(
                _publish_route_initial_shade_when_ready(
                    route=copy.deepcopy(route),
                    route_id=route_id,
                    index=index,
                    dt=dt,
                    is_pro=is_pro,
                    identity_kind=identity_kind,
                )
            )
       except Exception as exc:
        # Per-route caching/scheduling must never 500 the whole response.
        logger.warning("Route envelope assembly failed for %s: %s", route_id, exc)
        continue

    lngs = [c[0] for c in all_coords]
    lats = [c[1] for c in all_coords]
    PAD = 0.002
    south, north = min(lats) - PAD, max(lats) + PAD
    west, east = min(lngs) - PAD, max(lngs) + PAD

    center_lat = (south + north) / 2
    center_lng = (west + east) / 2

    # These touch coverage/cert data and solar calc; never let a hiccup 500 the
    # whole route response — the client still needs its routes.
    try:
        city_certification = certification_for_point(center_lat, center_lng)
    except Exception as exc:
        logger.warning("certification_for_point failed: %s", exc)
        city_certification = {}
    try:
        coverage = coverage_profile_for_point(center_lat, center_lng)
    except Exception as exc:
        logger.warning("coverage_profile_for_point failed: %s", exc)
        coverage = {}
    try:
        sun_pos = get_sun_position(center_lat, center_lng, dt)
    except Exception as exc:
        logger.warning("get_sun_position failed: %s", exc)
        sun_pos = {}
    response = {
        "routes": response_routes,
        "transit_route": None,
        "sun_position": sun_pos,
        "building_count": 0,
        "neighborhood": {},
        "coverage": coverage,
        "city_certification": city_certification,
        "status": "enriching",
    }
    await _redis_backed_set(
        _route_response_cache,
        "route_responses",
        cache_key,
        response,
        _ROUTE_CACHE_TTL_S,
    )
    try:
        _schedule_route_enrichment(
            routes=routes,
            route_ids=route_ids,
            req=req,
            dt=dt,
            detail_level=detail_level,
            identity_kind=identity_kind,
            is_pro=is_pro,
            shade_requested=shade_requested,
            comfort_weights=comfort_weights,
            seed_pending=False,
        )
    except Exception as exc:
        logger.warning("Background route enrichment scheduling failed: %s", exc)
    try:
        from backend.perf_metrics import record as _perf_record
        _perf_record("routes_shaded_envelope", time.time() - t0)
    except Exception:
        pass
    return response

    shade_on = shade_requested
    safety_on = req.safety_preference > 0.02
    max_distance_m = max((r.get("distance_m", 0) or 0) for r in routes) if routes else 0

    # Infra enrichment always runs; truly heavy enrichment (landmarks, full
    # neighborhood detail) is deferred to /api/routes/{route_id}/details.
    infra_enabled = True

    # Start per-route elevation fetches early (network-bound) so they can run
    # while we also fetch buildings/trees/infra data.
    elevation_tasks = [
        asyncio.create_task(get_route_elevation_profile(route["polyline"]))
        for route in routes
    ]
    environment_tasks = [
        asyncio.create_task(_score_google_route_environment(route["polyline"]))
        for route in routes
    ]

    # Buildings and trees use corridor queries — only fetch data within ~120 m of
    # the actual route paths rather than the full rectangular bounding box.  For
    # diagonal or long routes this reduces fetched features by 60–80 %.
    all_polylines = [route["polyline"] for route in routes]
    buildings_task = asyncio.create_task(fetch_buildings_corridor(all_polylines)) if shade_on else None
    trees_task = asyncio.create_task(fetch_tree_canopy_corridor(all_polylines)) if shade_on else None
    bike_task = (
        asyncio.create_task(fetch_bike_infrastructure(south, west, north, east))
        if infra_enabled and req.mode == "cyclist"
        else None
    )
    walk_task = (
        asyncio.create_task(fetch_pedestrian_infrastructure(south, west, north, east))
        if infra_enabled and req.mode in ("pedestrian", "transit")
        else None
    )

    crime_task = None
    if safety_on:
        PAD_SAFETY = 0.003
        crime_task = asyncio.create_task(
            fetch_crime_incidents(
                south - PAD_SAFETY,
                west - PAD_SAFETY,
                north + PAD_SAFETY,
                east + PAD_SAFETY,
            )
        )

    async def _safe(task, default):
        if task is None:
            return default
        try:
            return await task
        except Exception as e:
            logger.warning("Route enrichment fetch failed: %s", e)
            return default

    buildings, trees, bike_geojson, walk_geojson, crime_incidents = await asyncio.gather(
        _safe(buildings_task, []),
        _safe(trees_task, []),
        _safe(bike_task, None),
        _safe(walk_task, None),
        _safe(crime_task, []),
    )

    elevation_results = await asyncio.gather(*elevation_tasks, return_exceptions=True)
    environment_results = await asyncio.gather(*environment_tasks, return_exceptions=True)

    # Tier 1: Surface quality scorer — instantiated once, reused for each route.
    surface_scorer = SurfaceScorer()
    lighting_scorer = LightingScorer()
    traffic_scorer = TrafficSpeedScorer()

    for i, route in enumerate(routes):
        # Shade computation is heavy. When the user isn't weighting shade, skip it
        # entirely for latency and throughput.
        if shade_on:
            fused_fallback = (
                await _postgis_route_shade_score(route["polyline"], dt, city_slug=_route_city_slug(route["polyline"]))
                or {"avg_shade_percent": 0, "shade_segments": []}
            )
            shade_t0 = time.monotonic()
            route["shade_score"] = await compute_fused_route_shade([route["polyline"]], dt, None, fused_fallback)
            _normalize_shade_segments_for_client(route["shade_score"])
            logger.info(
                "fused shade latency=%.3fs tier=%s source=%s (main)",
                time.monotonic() - shade_t0,
                route["shade_score"].get("shade_tier"),
                route["shade_score"].get("shade_source"),
            )
        else:
            route["shade_score"] = {"avg_shade_percent": 0, "shade_segments": []}
        shade_reliability = route_shade_reliability(
            city_certification,
            building_count=len(buildings),
            tree_count=len(trees),
            route_distance_m=route.get("distance_m", 0) or 0,
            shade_segments_count=len(route.get("shade_score", {}).get("shade_segments", [])),
            shade_value_available=bool(shade_on and route.get("shade_score")),
        )
        route["shade_reliability"] = shade_reliability

        base_safety = score_path_safety_from_incidents(route["polyline"], req.safety_preference, crime_incidents)
        bike_score = _score_bike_infra(route["polyline"], bike_geojson) if req.mode == "cyclist" else 0.0
        route["safety_score"] = (
            min(1.0, (base_safety * 0.65) + (bike_score * 0.35))
            if req.mode == "cyclist"
            else base_safety
        )
        route["bike_score"] = bike_score

        elev = elevation_results[i] if i < len(elevation_results) else {}
        route["elevation"] = {} if isinstance(elev, Exception) else elev
        route["preference_penalty"] = _route_preference_penalty(route, req)
        env = environment_results[i] if i < len(environment_results) else {}
        route["environment"] = {} if isinstance(env, Exception) else env

        # ── Per-segment infrastructure coverage ────────────────
        if infra_enabled:
            if req.mode == "cyclist":
                infra_geo = bike_geojson
                threshold = 20.0   # confirmed if a positive OSM cycling feature is within 20 m
            elif req.mode in ("pedestrian", "transit"):
                infra_geo = walk_geojson
                # Tight 12 m: only assert "confirmed" when an explicit OSM footway/sidewalk
                # is very close. No match = "no OSM data available", not "no sidewalk exists".
                threshold = 12.0
            else:
                infra_geo = None
                threshold = 15.0

            infra_segs = _segment_infra_coverage(route["polyline"], infra_geo, threshold)
            route["infra_segments"] = infra_segs
            covered = sum(1 for s in infra_segs if s["has_infra"])
            route["infra_coverage"] = covered / len(infra_segs) if infra_segs else 0.0
            if req.mode == "cyclist":
                bike_stats = _bike_infra_stats(infra_segs)
                route["bike_score"] = max(route.get("bike_score", 0.0), bike_stats["score"])
                route["protected_bike_coverage"] = bike_stats["protected_coverage"]
                route["car_free_bike_coverage"] = bike_stats["car_free_coverage"]
                route["bike_infra_coverage"] = bike_stats["coverage"]
                # For bike ranking, prefer protected facilities over painted or
                # shared facilities while still giving credit for any confirmed
                # OSM cycling infrastructure.
                route["infra_coverage"] = (
                    bike_stats["car_free_coverage"] * 0.78
                    + bike_stats["protected_coverage"] * 0.17
                    + bike_stats["coverage"] * 0.05
                )
                if bike_stats["car_free_coverage"] >= 0.70:
                    route["route_type"] = "car_free_trail"
                    route["name"] = "Car-free trail"
                    route["bike_route_badge"] = "Car-free designated trail"
                    route["bike_route_priority_bonus"] = 18.0
        else:
            route["infra_segments"] = []
            route["infra_coverage"] = 0.0
            route["protected_bike_coverage"] = 0.0
            route["car_free_bike_coverage"] = 0.0
            route["bike_infra_coverage"] = 0.0

        if req.mode == "cyclist":
            gain_m = (route.get("elevation") or {}).get("gain", 0) or 0
            adjusted_min = _bike_eta_minutes(route.get("distance_m", 0), gain_m, req.bike_type)
            route["duration_min"] = adjusted_min
            route["duration_s"] = round(adjusted_min * 60.0, 1)

        # ── Surface quality (Tier 1) ────────────────────────────
        try:
            surface_result = await surface_scorer.score_route(route["polyline"])
            route["surface_score"] = surface_result.score
            route["surface_dominant"] = surface_result.dominant_surface
            route["surface_breakdown"] = surface_result.surface_breakdown
        except Exception as e:
            logger.warning("Surface scoring failed: %s", e)
            route["surface_score"] = 0.7
            route["surface_dominant"] = ""
            route["surface_breakdown"] = {}

        # Lighting (Tier 1) — time-of-day aware
        try:
            lighting_result = await lighting_scorer.score_route(route["polyline"], when=dt)
            route["lighting_score"] = lighting_result.score
            route["is_dark"] = lighting_result.is_dark
            route["lighting_breakdown"] = lighting_result.lit_breakdown
        except Exception as e:
            logger.warning("Lighting scoring failed: %s", e)
            route["lighting_score"] = 0.85  # daytime neutral fallback
            route["is_dark"] = False
            route["lighting_breakdown"] = {}

        # Adjacent traffic speed (Tier 1 safety)
        try:
            traffic_result = await traffic_scorer.score_route(route["polyline"])
            route["traffic_speed_score"] = traffic_result.score
            route["traffic_dominant_class"] = traffic_result.dominant_class
            route["traffic_speed_breakdown"] = traffic_result.speed_breakdown
        except Exception as e:
            logger.warning("Traffic-speed scoring failed: %s", e)
            route["traffic_speed_score"] = 0.7
            route["traffic_dominant_class"] = ""
            route["traffic_speed_breakdown"] = {}

        if req.avoid_busy_intersections:
            traffic_score = float(route.get("traffic_speed_score") or 0.7)
            dominant = str(route.get("traffic_dominant_class") or "").lower()
            if traffic_score < 0.55:
                route["preference_penalty"] = route.get("preference_penalty", 0) + min(14.0, (0.55 - traffic_score) * 28.0)
            if dominant in {"motorway", "trunk", "primary", "primary_link", "secondary"}:
                route["preference_penalty"] = route.get("preference_penalty", 0) + 4.0

        # Phase 4: microclimate intelligence. This uses the already-fetched
        # shade/tree/surface signals and the global city coverage profile.
        try:
            shade_percent = route.get("shade_score", {}).get("avg_shade_percent", 0)
            dist_km_for_green = max(route.get("distance_m", 1) / 1000, 0.1)
            tree_density_score = min(
                1.0,
                (len(trees) / max(1, len(routes))) / max(1.0, dist_km_for_green * 32.0),
            ) if trees else 0.0
            route_green_score = max(
                0.22,
                min(
                    1.0,
                    tree_density_score * 0.65
                    + (shade_percent / 100.0) * 0.25
                    + route.get("surface_score", 0.7) * 0.10,
                ),
            )
            route["green_score"] = route_green_score
            route["microclimate"] = score_route_microclimate(
                route["polyline"],
                shade_percent=shade_percent,
                shade_segments=route.get("shade_score", {}).get("shade_segments", []),
                green_score=route_green_score,
                surface_score=route.get("surface_score", 0.7),
                aqi_score=(route.get("environment", {}) or {}).get("avg_aqi_score"),
                when=dt,
            )
        except Exception as e:
            logger.warning("Microclimate scoring failed: %s", e)
            route["green_score"] = 0.45
            route["microclimate"] = {"score": 55.0, "label": "microclimate unavailable", "segments": []}

    sun_pos = get_sun_position(center_lat, center_lng, dt)
    is_after_sunset = sun_pos.get("elevation", 0) <= 0 or any(route.get("is_dark") for route in routes)
    time_context = "night" if is_after_sunset else "day"
    shade_rank_enabled = any(
        route.get("shade_reliability", {}).get("routing_enabled")
        for route in routes
    )

    for route in routes:
        elev = route.get("elevation", {}) or {}
        gain_m = elev.get("gain", elev.get("elevation_gain", 0)) or 0
        route["departure_windows"] = compute_departure_windows(
            route["polyline"],
            base_time=dt,
            duration_min=route.get("duration_min", 0),
            shade_percent=route.get("shade_score", {}).get("avg_shade_percent", 0),
            safety_percent=route.get("safety_score", 1.0) * 100,
            elevation_gain_m=gain_m,
            microclimate=route.get("microclimate", {}),
            lighting_score=route.get("lighting_score", 0.85),
        )
        route["walk_score"] = compute_brightmaps_walk_score(
            route,
            microclimate=route.get("microclimate", {}),
            time_context=time_context,
        )

    # ── Time-aware auto-diverse scoring ───────────────────────
    # Daylight: shade matters. After sunset: shade is effectively irrelevant,
    # so prioritize personal safety, lighting, available pedestrian/cycling
    # facilities, and low-elevation effort.
    if is_after_sunset:
        shade_pref = 0.02 if shade_rank_enabled else 0.0
        safety_pref = 0.32
        effort_pref = 0.25
        infra_preference = 0.20 if infra_enabled else 0.0
        lighting_preference = 0.16
        traffic_preference = 0.05
        microclimate_preference = 0.02
        if not infra_enabled:
            safety_pref = 0.40
            effort_pref = 0.30
            lighting_preference = 0.20
            traffic_preference = 0.10
            microclimate_preference = 0.00
    else:
        shade_pref = 0.22 if shade_rank_enabled else 0.0
        safety_pref = 0.22
        effort_pref = 0.18
        infra_preference = 0.18 if infra_enabled else 0.0
        lighting_preference = 0.0
        traffic_preference = 0.0
        microclimate_preference = 0.15
        if req.mode in ("pedestrian", "transit") and infra_enabled:
            infra_preference = 0.22
        elif req.mode == "cyclist" and infra_enabled:
            infra_preference = 0.15

        if not shade_rank_enabled:
            safety_pref = 0.28
            effort_pref = 0.24
            infra_preference = 0.22 if infra_enabled else 0.0
            microclimate_preference = 0.12

        # When infra scoring is disabled (long routes), redistribute weight.
        if not infra_enabled:
            effort_pref = 0.27
            safety_pref = 0.28

    if req.max_grade_percent is not None and req.max_grade_percent <= 8:
        effort_pref += 0.10
    if req.max_elevation_gain_ft is not None and req.max_elevation_gain_ft <= 300:
        effort_pref += 0.08

    if req.mode == "cyclist" and req.bike_type == "electric":
        effort_pref *= 0.45
        safety_pref += 0.04
        microclimate_preference += 0.03
    elif req.mode == "cyclist" and req.bike_type == "scooter":
        effort_pref *= 0.35
        safety_pref += 0.06
        infra_preference += 0.03

    if req.avoid_busy_intersections:
        traffic_preference += 0.20
        safety_pref += 0.08

    ranked = rank_routes(
        routes,
        shade_pref,
        safety_pref,
        infra_preference,
        effort_pref,
        lighting_preference=lighting_preference,
        traffic_preference=traffic_preference,
        microclimate_preference=microclimate_preference,
    )

    if req.avoid_busy_intersections:
        viable_ranked = [
            route for route in ranked
            if float(route.get("traffic_speed_score") or 0.0) >= 0.45
            and str(route.get("traffic_dominant_class") or "").lower()
                not in {"motorway", "trunk", "primary", "primary_link"}
        ]
        if viable_ranked:
            ranked = viable_ranked
        else:
            coverage = coverage_profile_for_point(center_lat, center_lng)
            response = {
                "routes": [],
                "transit_route": None,
                "sun_position": sun_pos,
                "building_count": len(buildings),
                "neighborhood": {},
                "coverage": coverage,
                "city_certification": city_certification,
                "message": "No routes fit the selected preferences.",
            }
            await _redis_backed_set(
                _route_response_cache,
                "route_responses",
                cache_key,
                response,
                _ROUTE_CACHE_TTL_S,
            )
            return response

    # ── Parallel: transit + neighborhood (landmark enrichment moved to /details) ──
    transit_task = None
    if req.include_transit:
        transit_task = asyncio.create_task(
            get_transit_route(req.start_lat, req.start_lng, req.end_lat, req.end_lng, departure_time=dt)
        )

    neighborhood_task = asyncio.create_task(
        _fetch_neighborhood_cached(req.end_lat, req.end_lng)
    )

    transit_route = None
    neighborhood = {}
    if transit_task:
        transit_route = await _safe(transit_task, None)
    neighborhood = await _safe(neighborhood_task, {})
    # Landmark enrichment deferred to the /details endpoint to keep this path fast.
    landmark_results = [route.get("directions_steps", []) for route in ranked]

    response_routes = []
    coverage = coverage_profile_for_point(center_lat, center_lng)
    for i, route in enumerate(ranked):
        shade = route.get("shade_score", {})
        elev = route.get("elevation", {})
        infra_segments = route.get("infra_segments", [])
        infra_coverage_percent = round(route.get("infra_coverage", 0.0) * 100, 1) if infra_segments else None
        dist_km = route["distance_m"] / 1000

        enriched_steps = route.get("directions_steps", [])
        if i < len(landmark_results) and not isinstance(landmark_results[i], Exception):
            enriched_steps = landmark_results[i]

        calories_estimate = round(dist_km * 50)
        microclimate = route.get("microclimate", {})
        environment = route.get("environment", {}) or {}
        air_quality = environment.get("air_quality") or {}
        pollen = environment.get("pollen") or {}
        walk_score = route.get("walk_score", {})
        departure_windows = route.get("departure_windows", [])
        multimodal_summary = summarize_multimodal_options(route, transit_route)
        shade_reliability = route.get("shade_reliability", {})
        # route["shade_score"] is already the fused three-tier result computed above.
        shade_description = f"{shade.get('avg_shade_percent', 0):.0f}% shade"
        shade_summary = _route_shade_summary(
            shade,
            distance_m=float(route.get("distance_m") or 0.0),
            canopy_available=bool(shade.get("shade_segments")),
            shadow_available=bool(shade.get("building_shadows_included")),
            is_daylight=not is_after_sunset,
            city_verified=_route_city_slug(route.get("polyline") or []) is not None,
        )
        shade_available = (
            bool(shade.get("shade_available"))
            or bool(shade.get("shade_segments"))
            or bool(shade_summary["canopy_available"])
            or bool(shade_summary["shadow_available"])
        )
        enriched_steps = _append_shade_guidance_to_steps(
            enriched_steps,
            shade.get("shade_segments", []),
            is_pro=is_pro,
            departure_time=dt,
        )

        route_id = uuid.uuid4().hex
        route_entry = {
            "route_id": route_id,
            "name": route.get("name", "Route"),
            "route_type": route.get("route_type", "balanced"),
            "polyline": route["polyline"],
            "distance_m": route["distance_m"],
            "duration_min": route["duration_min"],
            "avg_shade_percent": shade.get("avg_shade_percent", 0),
            "shade_score": shade,
            "shade_available": shade_available,
            "shade_summary": shade_summary,
            "shade_source": shade.get("shade_source", "canopy_fallback"),
            "shade_tier": shade.get("shade_tier", "canopy_fallback"),
            "building_shadows_included": bool(shade.get("building_shadows_included", False)),
            "shade_data_year": "2023",
            **_shade_breakdown_response_fields(shade),
            "shade_pro_gated": identity_kind == "guest" or not is_pro,
            "safety_percent": route.get("safety_score", 1.0) * 100,
            "safety_data_available": city_certification.get("status") == "approved_city",
            "bike_score_percent": route.get("bike_score", 0.0) * 100,
            "bike_infra_coverage_percent": round(route.get("bike_infra_coverage", route.get("infra_coverage", 0.0)) * 100, 1),
            "protected_bike_coverage_percent": round(route.get("protected_bike_coverage", 0.0) * 100, 1),
            "car_free_bike_coverage_percent": round(route.get("car_free_bike_coverage", 0.0) * 100, 1),
            "bike_route_badge": route.get("bike_route_badge"),
            "composite_score": route.get("composite_score", 0),
            "effort_score": route.get("effort_score", 50),
            "elevation": elev,
            "air_quality": air_quality,
            "pollen": pollen,
            "avg_aqi": environment.get("avg_aqi"),
            "avg_aqi_score": environment.get("avg_aqi_score"),
            "directions_steps": enriched_steps,
            "infra_coverage_percent": infra_coverage_percent,
            "calories_estimate": calories_estimate,
            "walkability_index": _compute_walkability_index(route),
            "time_context": time_context,
            "microclimate": microclimate,
            "departure_windows": departure_windows,
            "walk_score": walk_score,
            "multimodal_summary": multimodal_summary,
            "shade_reliability": shade_reliability,
            "city_certification": city_certification,
            "coverage": microclimate.get("coverage", coverage),
            "coverage_city": (
                (city_certification.get("city") or {}).get("name")
                or (microclimate.get("city_context") or {}).get("name")
            ),
            # Tier 1 pedestrian intelligence scores
            "surface_score": route.get("surface_score"),
            "surface_dominant": route.get("surface_dominant"),
            "surface_breakdown": route.get("surface_breakdown"),
            "lighting_score": route.get("lighting_score"),
            "is_dark": route.get("is_dark"),
            "lighting_breakdown": route.get("lighting_breakdown"),
            "traffic_speed_score": route.get("traffic_speed_score"),
            "traffic_dominant_class": route.get("traffic_dominant_class"),
            "traffic_speed_breakdown": route.get("traffic_speed_breakdown"),
            "description": (
                f"{dist_km:.1f} km, {route['duration_min']} min, "
                f"+{elev.get('gain', elev.get('elevation_gain', 0)):.0f} m gain, "
                f"{shade_description}, "
                f"{walk_score.get('score', route.get('composite_score', 0)):.0f} walk score"
            ),
        }

        route_entry["shade_segments"] = shade.get("shade_segments", [])
        route_entry["infra_segments"] = infra_segments

        # Cache the underlying ranked route + summary entry for later detail lookup.
        await _redis_backed_set(
            _route_envelope_cache,
            "route_envelopes",
            route_id,
            {
                "ranked_route": route,
                "entry": route_entry,
                "directions_steps": enriched_steps,
                "neighborhood": neighborhood,
                "infra_segments": infra_segments,
            },
            _ROUTE_ENVELOPE_TTL_S,
        )

        response_routes.append(route_entry)

    response = {
        "routes": response_routes,
        "transit_route": transit_route,
        "sun_position": sun_pos,
        "building_count": len(buildings),
        "neighborhood": neighborhood,
        "coverage": coverage,
        "city_certification": city_certification,
    }

    await _redis_backed_set(
        _route_response_cache,
        "route_responses",
        cache_key,
        response,
        _ROUTE_CACHE_TTL_S,
    )

    elapsed = time.time() - t0
    logger.info(
        "Route calculated: %.1fkm %d routes %d buildings in %.2fs",
        routes[0]["distance_m"] / 1000 if routes else 0,
        len(response_routes),
        len(buildings),
        elapsed,
    )
    try:
        from backend.perf_metrics import record as _perf_record
        _perf_record("routes_shaded_legacy", elapsed)
    except Exception:
        pass
    return response


@router.get("/routes/{route_id}/enrichment")
@limiter.limit("60/minute")
async def get_route_enrichment(
    request: Request,
    route_id: str,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
    x_device_id: Optional[str] = Header(default=None, alias="X-Device-ID"),
):
    await require_user_or_device(authorization, x_device_id)
    payload = await _redis_backed_get(_route_enrichment_cache, "route_enrichment", route_id)
    envelope = await _redis_backed_get(_route_envelope_cache, "route_envelopes", route_id)
    if payload is None:
        if envelope is not None:
            entry = envelope.get("entry") if isinstance(envelope, dict) else None
            if isinstance(entry, dict) and entry.get("enrichment_status") == "complete":
                return _complete_route_enrichment_payload(route_id, entry)
            return {"status": "pending", "route_id": route_id}
        raise HTTPException(status_code=404, detail="Route not found or expired")
    if isinstance(payload, dict):
        payload_route = payload.get("route") if isinstance(payload.get("route"), dict) else None
        envelope_entry = envelope.get("entry") if isinstance(envelope, dict) else None
        if isinstance(payload_route, dict) and isinstance(envelope_entry, dict):
            merged = _merge_route_entry(envelope_entry, payload_route)
            payload = dict(payload)
            payload["route"] = merged
            if payload.get("enrichment") is not None:
                payload["enrichment"] = merged
    return payload


@router.get("/routes/{route_id}/details")
@limiter.limit("60/minute")
async def route_details(
    request: Request,
    route_id: str,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
    x_device_id: Optional[str] = Header(default=None, alias="X-Device-ID"),
):
    """Return heavy enrichment for a previously-computed route.

    Landmark enrichment (per-step Google calls) and full neighborhood data are
    fetched on demand here so the primary /api/routes/shaded endpoint can
    return geometry + summary scores quickly.
    """
    await require_user_or_device(authorization, x_device_id)
    envelope = await _redis_backed_get(_route_envelope_cache, "route_envelopes", route_id)
    if envelope is None:
        raise HTTPException(status_code=404, detail="Route not found or expired")

    raw_steps = envelope.get("directions_steps", [])
    try:
        enriched_steps = await enrich_steps_with_landmarks(raw_steps)
    except Exception as e:
        logger.warning("Landmark enrichment failed for %s: %s", route_id, e)
        enriched_steps = raw_steps

    return {
        "route_id": route_id,
        "directions_steps": enriched_steps,
        "neighborhood": envelope.get("neighborhood", {}),
        "infra_segments": envelope.get("infra_segments", []),
    }


class WarmCityRequest(BaseModel):
    city_slug: str


@router.post("/routes/warm-city")
@limiter.limit("10/minute")
async def warm_city(
    request: Request,
    req: WarmCityRequest,
    tier: EffectiveTier = Depends(get_effective_tier),
):
    """Pro feature: proactively load a city's pedestrian graph so shade-
    optimized routing (not just Google-route shade labeling) is ready before
    the user's first real request there, instead of warming lazily on
    whichever request happens to arrive first.

    In-memory graphs don't survive a server restart, so the client calls
    this once per launch (for Pro users with a home city set) rather than
    the backend needing to persist and re-warm a list on its own — it
    self-heals on the next app open after any deploy.
    """
    if tier != EffectiveTier.PRO:
        raise HTTPException(402, "Keeping a city warm for shade-optimized routing is a BrightMaps Pro feature.")

    from backend.city_coverage import get_active_cities
    from backend.pedestrian_graph import get_city_graph, load_city_graph_async

    city = get_active_cities().get(req.city_slug)
    if city is None:
        raise HTTPException(404, f"Unknown or inactive city: {req.city_slug}")

    if get_city_graph(req.city_slug) is not None:
        return {"status": "already_warm", "city_slug": req.city_slug}

    existing = _graph_load_tasks.get(req.city_slug)
    if existing is None or existing.done():
        _graph_load_tasks[req.city_slug] = asyncio.create_task(load_city_graph_async(req.city_slug))
        logger.info("Warm-city request started background graph load for %s", req.city_slug)

    return {"status": "warming", "city_slug": req.city_slug}
