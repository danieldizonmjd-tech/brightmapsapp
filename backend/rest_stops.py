"""Rest-stop intelligence for pedestrian routes.

Queries OpenStreetMap for benches, drinking water, toilets, shelters, bus
stops, and climate refuge cafes along a route corridor or near a point.
"""
from __future__ import annotations

import hashlib
import logging
import math
from dataclasses import dataclass
from typing import Any, Iterable, Literal

import httpx
from cachetools import TTLCache

from backend.config import OVERPASS_URL
from backend.geoutil import route_corridor_poly_str
from backend.redis_store import async_get_json, async_set_json
from backend.spatial_queries import (
    fetch_pois_bounds_postgis,
    fetch_pois_corridor_postgis,
    fetch_pois_near_point_postgis,
    should_use_postgis_for_bbox,
    should_use_postgis_for_point,
    should_use_postgis_for_polylines,
)

logger = logging.getLogger("brightmaps.rest_stops")

_rest_stop_cache: TTLCache = TTLCache(maxsize=160, ttl=60 * 60)


RestStopKind = Literal["bench", "water", "restroom", "shelter", "cafe", "bicycle_parking"]


@dataclass
class RouteProjection:
    distance_to_route_m: float
    distance_along_route_m: float
    route_progress: float


def _haversine_m(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    radius_m = 6_371_000.0
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlambda = math.radians(lng2 - lng1)
    h = (
        math.sin(dphi / 2) ** 2
        + math.cos(phi1) * math.cos(phi2) * math.sin(dlambda / 2) ** 2
    )
    return radius_m * 2 * math.asin(math.sqrt(h))


def _project_point_to_route(lat: float, lng: float, route_coords: list[list[float]]) -> RouteProjection:
    """Project a point to a route polyline. Coordinates are [lng, lat]."""
    if len(route_coords) < 2:
        return RouteProjection(0.0, 0.0, 0.0)

    center_lat = sum(pt[1] for pt in route_coords) / len(route_coords)
    lat_scale = 111_320.0
    lng_scale = lat_scale * math.cos(math.radians(center_lat))

    px = lng * lng_scale
    py = lat * lat_scale

    cumulative = 0.0
    total = 0.0
    segment_lengths: list[float] = []
    projected = [(pt[0] * lng_scale, pt[1] * lat_scale) for pt in route_coords]
    for a, b in zip(projected, projected[1:]):
        length = math.hypot(b[0] - a[0], b[1] - a[1])
        segment_lengths.append(length)
        total += length

    best_distance = float("inf")
    best_along = 0.0
    for idx, (a, b) in enumerate(zip(projected, projected[1:])):
        vx = b[0] - a[0]
        vy = b[1] - a[1]
        seg_len_sq = max(vx * vx + vy * vy, 1.0)
        t = max(0.0, min(1.0, ((px - a[0]) * vx + (py - a[1]) * vy) / seg_len_sq))
        qx = a[0] + t * vx
        qy = a[1] + t * vy
        dist = math.hypot(px - qx, py - qy)
        if dist < best_distance:
            best_distance = dist
            best_along = cumulative + segment_lengths[idx] * t
        cumulative += segment_lengths[idx]

    return RouteProjection(
        distance_to_route_m=round(best_distance, 1),
        distance_along_route_m=round(best_along, 1),
        route_progress=round(best_along / total, 4) if total > 0 else 0.0,
    )


def _kind_from_tags(tags: dict[str, Any]) -> RestStopKind | None:
    amenity = tags.get("amenity")
    highway = tags.get("highway")
    tourism = tags.get("tourism")

    if amenity == "bench":
        return "bench"
    if amenity == "drinking_water":
        return "water"
    if amenity == "toilets":
        return "restroom"
    if amenity == "shelter" or highway == "bus_stop" or tourism == "picnic_site":
        return "shelter"
    if amenity in {"cafe", "restaurant", "fast_food"}:
        return "cafe"
    if amenity == "bicycle_parking":
        return "bicycle_parking"
    return None


def _display_name(kind: RestStopKind, tags: dict[str, Any]) -> str:
    name = str(tags.get("name") or "").strip()
    if name:
        return name
    return {
        "bench": "Bench",
        "water": "Drinking water",
        "restroom": "Restroom",
        "shelter": "Shelter",
        "cafe": "Cooling stop",
        "bicycle_parking": "Bike parking",
    }[kind]


def _comfort_tags(kind: RestStopKind, tags: dict[str, Any]) -> list[str]:
    values: list[str] = []
    if kind == "bench":
        values.append("seat")
    if kind == "water":
        values.append("water")
    if kind == "restroom":
        values.append("restroom")
    if kind == "shelter":
        values.append("covered")
    if kind == "cafe":
        values.append("indoor break")
        if tags.get("opening_hours"):
            values.append("hours listed")
    if kind == "bicycle_parking":
        if tags.get("capacity"):
            try:
                capacity = int(tags.get("capacity", 0))
                if capacity > 0:
                    values.append(f"{capacity} spaces")
            except (ValueError, TypeError):
                pass
    if tags.get("covered") == "yes" or tags.get("shelter") == "yes":
        values.append("covered")
    if tags.get("wheelchair") == "yes":
        values.append("accessible")
    if tags.get("fee") == "no":
        values.append("free")
    return list(dict.fromkeys(values))


def _element_coordinate(element: dict[str, Any]) -> tuple[float, float] | None:
    if "lat" in element and "lon" in element:
        return float(element["lat"]), float(element["lon"])
    center = element.get("center")
    if isinstance(center, dict) and "lat" in center and "lon" in center:
        return float(center["lat"]), float(center["lon"])
    return None


def _dedupe_key(kind: RestStopKind, lat: float, lng: float, name: str) -> str:
    return f"{kind}:{round(lat, 5)}:{round(lng, 5)}:{name.lower()}"


def _parse_elements(elements: Iterable[dict[str, Any]], route_coords: list[list[float]] | None = None) -> list[dict[str, Any]]:
    stops: list[dict[str, Any]] = []
    seen: set[str] = set()

    for element in elements:
        tags = element.get("tags") or {}
        kind = _kind_from_tags(tags)
        coord = _element_coordinate(element)
        if not kind or not coord:
            continue

        lat, lng = coord
        name = _display_name(kind, tags)
        key = _dedupe_key(kind, lat, lng, name)
        if key in seen:
            continue
        seen.add(key)

        projection = (
            _project_point_to_route(lat, lng, route_coords)
            if route_coords and len(route_coords) >= 2
            else RouteProjection(0.0, 0.0, 0.0)
        )

        stops.append({
            "id": str(element.get("id") or key),
            "kind": kind,
            "name": name,
            "lat": round(lat, 6),
            "lng": round(lng, 6),
            "distance_to_route_m": projection.distance_to_route_m,
            "distance_along_route_m": projection.distance_along_route_m,
            "route_progress": projection.route_progress,
            "comfort_tags": _comfort_tags(kind, tags),
            "source": "osm",
        })

    return sorted(stops, key=lambda item: (item["distance_along_route_m"], item["distance_to_route_m"]))


def _poi_rows_to_elements(rows: Iterable[dict[str, Any]]) -> list[dict[str, Any]]:
    elements = []
    for row in rows:
        tags = row.get("osm_tags") or {}
        if isinstance(tags, str):
            import json
            tags = json.loads(tags)
        if row.get("amenity"):
            tags.setdefault("amenity", row["amenity"])
        if row.get("tourism"):
            tags.setdefault("tourism", row["tourism"])
        if row.get("historic"):
            tags.setdefault("historic", row["historic"])
        if row.get("name"):
            tags.setdefault("name", row["name"])
        elements.append({
            "type": "node",
            "id": row.get("id"),
            "lat": row.get("lat"),
            "lon": row.get("lng"),
            "tags": tags,
        })
    return elements


async def _fetch_overpass(query: str, timeout_s: float = 12.0) -> dict[str, Any]:
    async with httpx.AsyncClient(timeout=timeout_s) as client:
        response = await client.post(OVERPASS_URL, data={"data": query})
        response.raise_for_status()
        return response.json()


def _summary(stops: list[dict[str, Any]], route_distance_m: float | None = None) -> dict[str, Any]:
    counts = {kind: 0 for kind in ("bench", "water", "restroom", "shelter", "cafe", "bicycle_parking")}
    for stop in stops:
        counts[stop["kind"]] = counts.get(stop["kind"], 0) + 1

    gap_points = [0.0]
    if route_distance_m and route_distance_m > 0:
        gap_points.extend(stop["distance_along_route_m"] for stop in stops)
        gap_points.append(route_distance_m)
    gap_points = sorted(gap_points)
    longest_gap = max(
        (b - a for a, b in zip(gap_points, gap_points[1:])),
        default=0.0,
    )

    return {
        "count": len(stops),
        "by_kind": counts,
        "longest_gap_m": round(longest_gap, 1),
    }


def _route_distance(route_coords: list[list[float]]) -> float:
    if len(route_coords) < 2:
        return 0.0
    return sum(
        _haversine_m(a[1], a[0], b[1], b[0])
        for a, b in zip(route_coords, route_coords[1:])
    )


def _cache_key(prefix: str, *parts: Any) -> str:
    raw = "|".join(str(part) for part in parts)
    digest = hashlib.sha1(raw.encode("utf-8")).hexdigest()
    return f"{prefix}:{digest}"


async def fetch_rest_stops_for_route(
    route_coords: list[list[float]],
    buffer_m: float = 90.0,
    limit: int = 40,
) -> dict[str, Any]:
    """Return rest stops inside a corridor around a route polyline."""
    if len(route_coords) < 2:
        return {"stops": [], "summary": _summary([])}

    compact_route = [
        [round(pt[0], 5), round(pt[1], 5)]
        for pt in route_coords
        if len(pt) >= 2
    ]
    key = _cache_key("route", compact_route, round(buffer_m), limit)
    cached = _rest_stop_cache.get(key)
    if cached is not None:
        return cached
    redis_cached = await async_get_json("rest_stops", key)
    if isinstance(redis_cached, dict):
        _rest_stop_cache[key] = redis_cached
        return redis_cached

    poly = route_corridor_poly_str([compact_route], buffer_m=buffer_m)
    if not poly:
        return {"stops": [], "summary": _summary([])}

    city = should_use_postgis_for_polylines([compact_route])
    if city:
        rows = await fetch_pois_corridor_postgis(city, [compact_route], buffer_m=buffer_m, limit=limit * 3)
        stops = _parse_elements(_poi_rows_to_elements(rows), compact_route)[:limit]
        result = {
            "stops": stops,
            "summary": _summary(stops, route_distance_m=_route_distance(compact_route)),
        }
        _rest_stop_cache[key] = result
        await async_set_json("rest_stops", key, result, 60 * 60)
        return result

    query = f"""
    [out:json][timeout:12];
    (
      node["amenity"~"^(bench|drinking_water|toilets|shelter|cafe|restaurant|fast_food|bicycle_parking)$"](poly:"{poly}");
      way["amenity"~"^(bench|drinking_water|toilets|shelter|cafe|restaurant|fast_food|bicycle_parking)$"](poly:"{poly}");
      node["highway"="bus_stop"](poly:"{poly}");
      way["highway"="bus_stop"](poly:"{poly}");
      node["tourism"="picnic_site"](poly:"{poly}");
      way["tourism"="picnic_site"](poly:"{poly}");
    );
    out tags center {limit};
    """

    try:
        payload = await _fetch_overpass(query)
        stops = _parse_elements(payload.get("elements", []), compact_route)[:limit]
    except Exception as exc:
        logger.warning("Rest-stop corridor fetch failed: %s", exc)
        stops = []

    result = {
        "stops": stops,
        "summary": _summary(stops, route_distance_m=_route_distance(compact_route)),
    }
    _rest_stop_cache[key] = result
    await async_set_json("rest_stops", key, result, 60 * 60)
    return result


async def fetch_rest_stops_nearby(
    lat: float,
    lng: float,
    radius_m: int = 900,
    limit: int = 30,
) -> dict[str, Any]:
    """Return rest stops near a coordinate for the map layer."""
    radius_m = max(100, min(radius_m, 3000))
    key = _cache_key("nearby", round(lat, 3), round(lng, 3), radius_m, limit)
    cached = _rest_stop_cache.get(key)
    if cached is not None:
        return cached
    redis_cached = await async_get_json("rest_stops", key)
    if isinstance(redis_cached, dict):
        _rest_stop_cache[key] = redis_cached
        return redis_cached

    city = should_use_postgis_for_point(lat, lng)
    if city:
        rows = await fetch_pois_near_point_postgis(city, lat, lng, radius_m, limit=limit * 3)
        stops = _parse_elements(_poi_rows_to_elements(rows))[:limit]
        for stop in stops:
            stop["distance_to_origin_m"] = round(
                _haversine_m(lat, lng, stop["lat"], stop["lng"]),
                1,
            )
        stops = sorted(stops, key=lambda item: item.get("distance_to_origin_m", 0))
        result = {"stops": stops, "summary": _summary(stops)}
        _rest_stop_cache[key] = result
        await async_set_json("rest_stops", key, result, 60 * 60)
        return result

    query = f"""
    [out:json][timeout:10];
    (
      node["amenity"~"^(bench|drinking_water|toilets|shelter|cafe|restaurant|fast_food|bicycle_parking)$"](around:{radius_m},{lat},{lng});
      way["amenity"~"^(bench|drinking_water|toilets|shelter|cafe|restaurant|fast_food|bicycle_parking)$"](around:{radius_m},{lat},{lng});
      node["highway"="bus_stop"](around:{radius_m},{lat},{lng});
      way["highway"="bus_stop"](around:{radius_m},{lat},{lng});
      node["tourism"="picnic_site"](around:{radius_m},{lat},{lng});
      way["tourism"="picnic_site"](around:{radius_m},{lat},{lng});
    );
    out tags center {limit};
    """

    try:
        payload = await _fetch_overpass(query, timeout_s=10)
        stops = _parse_elements(payload.get("elements", []))[:limit]
        origin_lat, origin_lng = lat, lng
        for stop in stops:
            stop["distance_to_origin_m"] = round(
                _haversine_m(origin_lat, origin_lng, stop["lat"], stop["lng"]),
                1,
            )
        stops = sorted(stops, key=lambda item: item.get("distance_to_origin_m", 0))
    except Exception as exc:
        logger.warning("Rest-stop nearby fetch failed: %s", exc)
        stops = []

    result = {"stops": stops, "summary": _summary(stops)}
    _rest_stop_cache[key] = result
    await async_set_json("rest_stops", key, result, 60 * 60)
    return result


async def fetch_amenities_for_bounds(
    south: float,
    west: float,
    north: float,
    east: float,
    limit: int = 150,
) -> dict[str, Any]:
    """Return amenities (rest stops + bike parking) inside a viewport bounds, for the map layer."""
    key = _cache_key("bounds", round(south, 4), round(west, 4), round(north, 4), round(east, 4), limit)
    cached = _rest_stop_cache.get(key)
    if cached is not None:
        return cached
    redis_cached = await async_get_json("rest_stops", key)
    if isinstance(redis_cached, dict):
        _rest_stop_cache[key] = redis_cached
        return redis_cached

    city = should_use_postgis_for_bbox(south, west, north, east)
    if city:
        rows = await fetch_pois_bounds_postgis(city, south, west, north, east, limit=limit * 3)
        stops = _parse_elements(_poi_rows_to_elements(rows))[:limit]
        result = {"stops": stops, "summary": _summary(stops)}
        _rest_stop_cache[key] = result
        await async_set_json("rest_stops", key, result, 60 * 60)
        return result

    query = f"""
    [out:json][timeout:12];
    (
      node["amenity"~"^(bench|drinking_water|toilets|shelter|cafe|restaurant|fast_food|bicycle_parking)$"]({south},{west},{north},{east});
      way["amenity"~"^(bench|drinking_water|toilets|shelter|cafe|restaurant|fast_food|bicycle_parking)$"]({south},{west},{north},{east});
      node["highway"="bus_stop"]({south},{west},{north},{east});
      way["highway"="bus_stop"]({south},{west},{north},{east});
      node["tourism"="picnic_site"]({south},{west},{north},{east});
      way["tourism"="picnic_site"]({south},{west},{north},{east});
    );
    out tags center {limit};
    """

    try:
        payload = await _fetch_overpass(query)
        stops = _parse_elements(payload.get("elements", []))[:limit]
    except Exception as exc:
        logger.warning("Amenities bounds fetch failed: %s", exc)
        stops = []

    result = {"stops": stops, "summary": _summary(stops)}
    _rest_stop_cache[key] = result
    await async_set_json("rest_stops", key, result, 60 * 60)
    return result
