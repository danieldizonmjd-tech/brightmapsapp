from __future__ import annotations

import asyncio
import hashlib
import logging
import math
import os
import uuid
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Any

import httpx
from cachetools import TTLCache

from backend.api_tracker import APIProvider, track
from backend.config import GOOGLE_MAPS_API_KEY, OVERPASS_URL
from backend.http_clients import get_google_places_client, get_google_routes_client
from backend.models.rest_stop import LatLng, RestStop, RestStopCandidate, RestStopRequest, RestStopRouteResponse
from backend.redis_store import async_get_json, async_set_json
from backend.spatial_queries import fetch_pois_near_point_postgis, should_use_postgis_for_point
from backend.services.rest_stop_text import (
    accessibility_label,
    added_time_label,
    distance_label,
    duration_label,
    fee_label,
    no_stop_label,
    opening_hours_label,
    osm_opening_hours_label,
    place_type_label,
    target_elapsed_label,
    walking_detour_label,
)

logger = logging.getLogger("brightmaps.rest_stop_service")

_GOOGLE_NEARBY_URL = "https://places.googleapis.com/v1/places:searchNearby"
_GOOGLE_ROUTES_URL = "https://routes.googleapis.com/directions/v2:computeRoutes"
_RESTROOM_PLACES_API_KEY = (
    os.getenv("GOOGLE_RESTROOM_PLACES_API_KEY")
    or os.getenv("GOOGLE_PLACES_API_KEY")
    or GOOGLE_MAPS_API_KEY
)
_PLACES_FIELD_MASK = ",".join(
    [
        "places.id",
        "places.displayName",
        "places.location",
        "places.primaryType",
        "places.regularOpeningHours",
        "places.currentOpeningHours",
        "places.restroom",
        "places.accessibilityOptions",
        "places.rating",
        "places.userRatingCount",
    ]
)
_ROUTES_FIELD_MASK = "routes.distanceMeters,routes.duration,routes.polyline"
_INCLUDED_TYPES = [
    "park",
    "cafe",
    "restaurant",
    "fast_food_restaurant",
    "library",
    "community_center",
    "shopping_mall",
    "transit_station",
    "subway_station",
    "train_station",
    "bus_station",
    "visitor_center",
    "tourist_attraction",
    "sports_complex",
    "fitness_center",
    "gas_station",
    "convenience_store",
    "supermarket",
    "department_store",
]

_response_cache: TTLCache = TTLCache(maxsize=512, ttl=600)
_candidate_cache: TTLCache = TTLCache(maxsize=2048, ttl=600)
_candidate_inflight: dict[str, asyncio.Task[list[RestStopCandidate]]] = {}


@dataclass(slots=True)
class TargetWaypoint:
    location: LatLng
    elapsed_minutes: int
    distance_along_m: float


def compute_target_waypoints(
    encoded_polyline: str,
    interval_minutes: int,
    avg_speed_mpm: float,
) -> list[LatLng]:
    return [target.location for target in _compute_targets(encoded_polyline, interval_minutes, avg_speed_mpm)]


async def build_rest_stop_route(body: RestStopRequest, tier: str = "pro") -> RestStopRouteResponse:
    if body.travel_mode not in {"walk", "bike"}:
        raise ValueError("Rest stops are only available for walk and bike routes.")

    avg_speed_mpm = 200.0 if body.travel_mode == "bike" else 80.0
    cache_key = _route_cache_key(body)
    cached = _response_cache.get(cache_key)
    if isinstance(cached, dict):
        return RestStopRouteResponse.model_validate(cached)
    redis_cached = await async_get_json("rest_stop_routes", cache_key)
    if isinstance(redis_cached, dict):
        _response_cache[cache_key] = redis_cached
        track(APIProvider.CACHE_HIT, tier=tier)
        return RestStopRouteResponse.model_validate(redis_cached)

    targets = _compute_targets(body.encoded_polyline, body.interval_minutes, avg_speed_mpm)
    if not targets:
        response = _empty_response(body)
        await _cache_response(cache_key, response)
        return response

    search_tasks = [
        _best_candidate_for_target(
            target,
            excluded_place_ids=set(body.excluded_place_ids),
            excluded_osm_ids=set(body.excluded_osm_ids),
            tier=tier,
        )
        for target in targets
    ]
    selected = await asyncio.gather(*search_tasks)
    rest_stops = [_rest_stop_from_candidate(idx + 1, target, candidate, avg_speed_mpm) for idx, (target, candidate) in enumerate(zip(targets, selected))]
    confirmed = [candidate for candidate in selected if candidate is not None]
    updated_polyline = body.encoded_polyline
    updated_distance_m = _polyline_distance_m(_decode_polyline(body.encoded_polyline))
    updated_duration_s = updated_distance_m / max(avg_speed_mpm, 1.0) * 60.0

    if confirmed:
        recomputed = await _recompute_route_with_stops(body, confirmed, tier=tier)
        if recomputed is not None:
            updated_polyline = recomputed["encoded_polyline"] or updated_polyline
            updated_distance_m = recomputed["distance_m"] or updated_distance_m
            updated_duration_s = recomputed["duration_s"] or updated_duration_s

    base_distance_m = _polyline_distance_m(_decode_polyline(body.encoded_polyline))
    base_duration_s = base_distance_m / max(avg_speed_mpm, 1.0) * 60.0
    added_minutes = max(0.0, (updated_duration_s - base_duration_s) / 60.0)
    response = RestStopRouteResponse(
        base_route_id=str(uuid.uuid5(uuid.NAMESPACE_URL, cache_key)),
        rest_stops=rest_stops,
        updated_encoded_polyline=updated_polyline,
        updated_total_duration_label=duration_label(updated_duration_s / 60.0, including_stops=True),
        updated_total_distance_label=distance_label(updated_distance_m),
        stop_added_time_label=added_time_label(added_minutes),
    )
    await _cache_response(cache_key, response)
    return response


def _compute_targets(encoded_polyline: str, interval_minutes: int, avg_speed_mpm: float) -> list[TargetWaypoint]:
    coords = _decode_polyline(encoded_polyline)
    if len(coords) < 2:
        return []
    total = _polyline_distance_m(coords)
    if total <= 0:
        return []
    interval_m = max(1.0, interval_minutes * avg_speed_mpm)
    cutoff = total * 0.9
    targets: list[TargetWaypoint] = []
    target_distance = interval_m
    while target_distance < cutoff:
        location = _coordinate_at_distance(coords, target_distance)
        if location is not None:
            elapsed = int(round(target_distance / max(avg_speed_mpm, 1.0)))
            targets.append(TargetWaypoint(location=location, elapsed_minutes=elapsed, distance_along_m=target_distance))
        target_distance += interval_m
    return targets


async def _best_candidate_for_target(
    target: TargetWaypoint,
    *,
    excluded_place_ids: set[str],
    excluded_osm_ids: set[int],
    tier: str,
) -> RestStopCandidate | None:
    key = _candidate_cache_key(target.location)
    task = _candidate_inflight.get(key)
    if task is None:
        task = asyncio.create_task(_search_candidates(target.location, tier=tier))
        _candidate_inflight[key] = task
    try:
        candidates = await task
    finally:
        _candidate_inflight.pop(key, None)

    allowed = [
        candidate
        for candidate in candidates
        if (not candidate.place_id or candidate.place_id not in excluded_place_ids)
        and (not candidate.osm_id or candidate.osm_id not in excluded_osm_ids)
    ]
    scored = [(score_candidate(candidate), candidate) for candidate in allowed]
    scored = [item for item in scored if item[0] >= 15.0]
    if not scored:
        return None
    return max(scored, key=lambda item: item[0])[1]


async def _search_candidates(center: LatLng, tier: str) -> list[RestStopCandidate]:
    key = _candidate_cache_key(center)
    cached = _candidate_cache.get(key)
    if isinstance(cached, list):
        return [RestStopCandidate.model_validate(item) for item in cached]
    redis_cached = await async_get_json("rest_stop_candidates", key)
    if isinstance(redis_cached, list):
        _candidate_cache[key] = redis_cached
        track(APIProvider.CACHE_HIT, tier=tier)
        return [RestStopCandidate.model_validate(item) for item in redis_cached]

    google = await _query_google_restrooms(center, tier=tier)
    candidates = google
    if len(google) < 2:
        osm: list[RestStopCandidate] = []
        for radius_m in (400.0, 900.0):
            osm = await _query_osm_toilets(_bbox_around(center, radius_m=radius_m), center=center)
            if osm:
                break
        candidates = [*google, *osm]
    payload = [candidate.model_dump(mode="json") for candidate in candidates]
    _candidate_cache[key] = payload
    await async_set_json("rest_stop_candidates", key, payload, 600)
    return candidates


async def _query_google_restrooms(center: LatLng, tier: str) -> list[RestStopCandidate]:
    if not _RESTROOM_PLACES_API_KEY:
        return []
    body = {
        "includedTypes": _INCLUDED_TYPES,
        "maxResultCount": 10,
        "locationRestriction": {
            "circle": {
                "center": {"latitude": center.lat, "longitude": center.lng},
                "radius": 400.0,
            }
        },
    }
    headers = {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": _RESTROOM_PLACES_API_KEY,
        "X-Goog-FieldMask": _PLACES_FIELD_MASK,
    }
    try:
        track(APIProvider.GOOGLE_PLACES_RESTROOM_NEARBY, tier=tier)
        client = get_google_places_client()
        response = await client.post(_GOOGLE_NEARBY_URL, json=body, headers=headers, timeout=8)
        response.raise_for_status()
        payload = response.json()
    except httpx.HTTPError as exc:
        logger.warning("Google restroom nearby search failed: %s", exc)
        return []

    candidates: list[RestStopCandidate] = []
    for place in payload.get("places") or []:
        if place.get("restroom") is not True:
            continue
        location = place.get("location") or {}
        lat = location.get("latitude")
        lng = location.get("longitude")
        if not isinstance(lat, (int, float)) or not isinstance(lng, (int, float)):
            continue
        open_now, hours_label = opening_hours_label(place)
        accessibility = place.get("accessibilityOptions") or {}
        display = place.get("displayName") or {}
        candidates.append(
            RestStopCandidate(
                source="google",
                place_id=place.get("id"),
                name=display.get("text") or "Restroom stop",
                location=LatLng(lat=float(lat), lng=float(lng)),
                primary_type=place.get("primaryType"),
                is_open_now=open_now,
                opening_hours_label=hours_label,
                is_wheelchair_accessible=accessibility.get("wheelchairAccessibleRestroom"),
                has_fee=None,
                rating=float(place["rating"]) if isinstance(place.get("rating"), (int, float)) else None,
                rating_count=int(place["userRatingCount"]) if isinstance(place.get("userRatingCount"), int) else None,
                distance_from_target_m=_haversine_m(center.lat, center.lng, float(lat), float(lng)),
            )
        )
    return candidates


async def _query_osm_toilets(bbox: dict[str, float], *, center: LatLng) -> list[RestStopCandidate]:
    city = should_use_postgis_for_point(center.lat, center.lng)
    if city:
        rows = await fetch_pois_near_point_postgis(city, center.lat, center.lng, 400.0, limit=40)
        candidates: list[RestStopCandidate] = []
        for row in rows:
            tags = row.get("osm_tags") or {}
            if isinstance(tags, str):
                import json
                tags = json.loads(tags)
            if row.get("amenity") != "toilets" and tags.get("amenity") != "toilets":
                continue
            if tags.get("access") in {"private", "no"}:
                continue
            fee_value = str(tags.get("fee") or "").lower()
            wheelchair_value = str(tags.get("wheelchair") or "").lower()
            candidates.append(
                RestStopCandidate(
                    source="osm",
                    osm_id=int(row.get("id") or 0) or None,
                    name=str(row.get("name") or tags.get("name") or "").strip() or None,
                    location=LatLng(lat=float(row["lat"]), lng=float(row["lng"])),
                    primary_type="public_restroom",
                    is_open_now=None,
                    opening_hours_label=osm_opening_hours_label(tags),
                    is_wheelchair_accessible=True if wheelchair_value == "yes" else False if wheelchair_value == "no" else None,
                    has_fee=True if fee_value == "yes" else False if fee_value == "no" else None,
                    rating=None,
                    rating_count=None,
                    distance_from_target_m=_haversine_m(center.lat, center.lng, float(row["lat"]), float(row["lng"])),
                )
            )
        return candidates

    query = f"""
    [out:json][timeout:10];
    (
      node["amenity"="toilets"]({bbox["south"]},{bbox["west"]},{bbox["north"]},{bbox["east"]});
      way["amenity"="toilets"]({bbox["south"]},{bbox["west"]},{bbox["north"]},{bbox["east"]});
      relation["amenity"="toilets"]({bbox["south"]},{bbox["west"]},{bbox["north"]},{bbox["east"]});
    );
    out center;
    """
    try:
        client = get_google_places_client()
        # Overpass is free, but reuse an initialized provider client only if the
        # dedicated one is unavailable. Import lazily to avoid circular globals.
        from backend.http_clients import overpass_client

        overpass = overpass_client or client
        response = await overpass.get(OVERPASS_URL, params={"data": query}, timeout=10)
        response.raise_for_status()
        payload = response.json()
    except Exception as exc:
        logger.warning("OSM restroom fallback failed: %s", exc)
        return []

    candidates: list[RestStopCandidate] = []
    for element in payload.get("elements") or []:
        tags = element.get("tags") or {}
        if tags.get("access") in {"private", "no"}:
            continue
        element_center = element.get("center") or {}
        lat = element.get("lat", element_center.get("lat"))
        lng = element.get("lon", element_center.get("lon"))
        if not isinstance(lat, (int, float)) or not isinstance(lng, (int, float)):
            continue
        fee_value = str(tags.get("fee") or "").lower()
        wheelchair_value = str(tags.get("wheelchair") or "").lower()
        candidates.append(
            RestStopCandidate(
                source="osm",
                osm_id=int(element.get("id") or 0) or None,
                name=str(tags.get("name") or "").strip() or None,
                location=LatLng(lat=float(lat), lng=float(lng)),
                primary_type="public_restroom",
                is_open_now=None,
                opening_hours_label=osm_opening_hours_label(tags),
                is_wheelchair_accessible=True if wheelchair_value == "yes" else False if wheelchair_value == "no" else None,
                has_fee=True if fee_value == "yes" else False if fee_value == "no" else None,
                rating=None,
                rating_count=None,
                distance_from_target_m=_haversine_m(center.lat, center.lng, float(lat), float(lng)),
            )
        )
    return candidates


def score_candidate(candidate: RestStopCandidate) -> float:
    score = 100.0
    score -= (candidate.distance_from_target_m / 400.0) * 20.0
    if candidate.is_open_now is True:
        score += 15.0
    elif candidate.is_open_now is False:
        score -= 40.0
    if candidate.source == "google":
        score += 10.0
    if candidate.rating and candidate.rating_count and candidate.rating_count >= 50:
        score += (candidate.rating - 3.0) * 5.0
    if candidate.has_fee is True:
        score -= 8.0
    if candidate.primary_type in {"park", "library", "community_center", "visitor_center"}:
        score += 10.0
    return score


async def _recompute_route_with_stops(
    body: RestStopRequest,
    candidates: list[RestStopCandidate],
    *,
    tier: str,
) -> dict[str, Any] | None:
    if not GOOGLE_MAPS_API_KEY:
        return None
    travel_mode = "BICYCLE" if body.travel_mode == "bike" else "WALK"
    request_body: dict[str, Any] = {
        "origin": {"location": {"latLng": {"latitude": body.origin.lat, "longitude": body.origin.lng}}},
        "destination": {"location": {"latLng": {"latitude": body.destination.lat, "longitude": body.destination.lng}}},
        "intermediates": [
            {"location": {"latLng": {"latitude": c.location.lat, "longitude": c.location.lng}}}
            for c in candidates
        ],
        "travelMode": travel_mode,
        "languageCode": "en-US",
        "units": "IMPERIAL",
    }
    if body.departure_time:
        request_body["departureTime"] = body.departure_time.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")
    headers = {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": GOOGLE_MAPS_API_KEY,
        "X-Goog-FieldMask": _ROUTES_FIELD_MASK,
    }
    try:
        track(APIProvider.GOOGLE_GEOCODE, tier=tier)
        client = get_google_routes_client()
        response = await client.post(_GOOGLE_ROUTES_URL, json=request_body, headers=headers, timeout=12)
        response.raise_for_status()
        payload = response.json()
    except httpx.HTTPError as exc:
        logger.warning("Rest-stop route recompute failed: %s", exc)
        return None

    route = (payload.get("routes") or [{}])[0]
    return {
        "encoded_polyline": (route.get("polyline") or {}).get("encodedPolyline") or "",
        "distance_m": float(route.get("distanceMeters") or 0),
        "duration_s": _duration_seconds(route.get("duration")),
    }


def _rest_stop_from_candidate(
    index: int,
    target: TargetWaypoint,
    candidate: RestStopCandidate | None,
    avg_speed_mpm: float,
) -> RestStop:
    if candidate is None:
        return RestStop(
            stop_index=index,
            target_elapsed_label=target_elapsed_label(target.elapsed_minutes),
            name="No stop found",
            place_type_label="Rest Stop",
            location=target.location,
            walking_detour_label="",
            source="osm",
            no_stop_found=True,
            no_stop_label=no_stop_label(target.elapsed_minutes),
        )
    return RestStop(
        stop_index=index,
        target_elapsed_label=target_elapsed_label(target.elapsed_minutes),
        name=candidate.name or "Public Restroom",
        place_type_label=place_type_label(candidate.primary_type),
        location=candidate.location,
        walking_detour_label=walking_detour_label(candidate.distance_from_target_m, avg_speed_mpm),
        is_open_now=candidate.is_open_now,
        opening_hours_label=candidate.opening_hours_label,
        is_wheelchair_accessible=candidate.is_wheelchair_accessible,
        accessibility_label=accessibility_label(candidate.is_wheelchair_accessible),
        has_fee=candidate.has_fee,
        fee_label=fee_label(candidate.has_fee),
        source=candidate.source,
        place_id=candidate.place_id,
        osm_id=candidate.osm_id,
    )


def _empty_response(body: RestStopRequest) -> RestStopRouteResponse:
    coords = _decode_polyline(body.encoded_polyline)
    avg_speed_mpm = 200.0 if body.travel_mode == "bike" else 80.0
    distance_m = _polyline_distance_m(coords)
    duration_minutes = distance_m / max(avg_speed_mpm, 1.0)
    key = _route_cache_key(body)
    return RestStopRouteResponse(
        base_route_id=str(uuid.uuid5(uuid.NAMESPACE_URL, key)),
        rest_stops=[],
        updated_encoded_polyline=body.encoded_polyline,
        updated_total_duration_label=duration_label(duration_minutes, including_stops=True),
        updated_total_distance_label=distance_label(distance_m),
        stop_added_time_label="Adds almost no extra time",
    )


def _route_cache_key(body: RestStopRequest) -> str:
    departure = body.departure_time or datetime.now(timezone.utc)
    minute = departure.replace(second=0, microsecond=0).isoformat()
    raw = (
        f"{round(body.origin.lat, 4)}_{round(body.origin.lng, 4)}:"
        f"{round(body.destination.lat, 4)}_{round(body.destination.lng, 4)}:"
        f"{body.interval_minutes}:{body.travel_mode}:{minute}:"
        f"{','.join(sorted(body.excluded_place_ids))}:"
        f"{','.join(map(str, sorted(body.excluded_osm_ids)))}"
    )
    digest = hashlib.sha1(body.encoded_polyline.encode("utf-8")).hexdigest()[:12]
    return f"{raw}:{digest}"


def _candidate_cache_key(center: LatLng) -> str:
    return f"{round(center.lat, 4)}_{round(center.lng, 4)}"


async def _cache_response(key: str, response: RestStopRouteResponse) -> None:
    payload = response.model_dump(mode="json")
    _response_cache[key] = payload
    await async_set_json("rest_stop_routes", key, payload, 600)


def _bbox_around(center: LatLng, *, radius_m: float = 400.0) -> dict[str, float]:
    delta_lat = max(50.0, radius_m) / 111_000.0
    cos_lat = max(0.2, abs(math.cos(math.radians(center.lat))))
    delta_lng = delta_lat / cos_lat
    return {
        "south": center.lat - delta_lat,
        "west": center.lng - delta_lng,
        "north": center.lat + delta_lat,
        "east": center.lng + delta_lng,
    }


def _coordinate_at_distance(coords: list[LatLng], target_m: float) -> LatLng | None:
    traveled = 0.0
    for a, b in zip(coords, coords[1:]):
        segment = _haversine_m(a.lat, a.lng, b.lat, b.lng)
        if traveled + segment >= target_m:
            t = 0.0 if segment <= 0 else (target_m - traveled) / segment
            return LatLng(lat=a.lat + (b.lat - a.lat) * t, lng=a.lng + (b.lng - a.lng) * t)
        traveled += segment
    return coords[-1] if coords else None


def _polyline_distance_m(coords: list[LatLng]) -> float:
    return sum(_haversine_m(a.lat, a.lng, b.lat, b.lng) for a, b in zip(coords, coords[1:]))


def _haversine_m(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    radius = 6_371_000.0
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlambda = math.radians(lng2 - lng1)
    h = math.sin(dphi / 2) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(dlambda / 2) ** 2
    return radius * 2 * math.asin(math.sqrt(h))


def _duration_seconds(value: str | None) -> float:
    if not value:
        return 0.0
    trimmed = value.strip().lower()
    if trimmed.endswith("s"):
        trimmed = trimmed[:-1]
    try:
        return max(0.0, float(trimmed))
    except ValueError:
        return 0.0


def _decode_polyline(encoded: str) -> list[LatLng]:
    try:
        import polyline  # type: ignore

        return [LatLng(lat=float(lat), lng=float(lng)) for lat, lng in polyline.decode(encoded)]
    except Exception:
        return _decode_polyline_fallback(encoded)


def _decode_polyline_fallback(encoded: str) -> list[LatLng]:
    coords: list[LatLng] = []
    index = 0
    lat = 0
    lng = 0
    length = len(encoded)
    while index < length:
        result = 0
        shift = 0
        while index < length:
            b = ord(encoded[index]) - 63
            index += 1
            result |= (b & 0x1F) << shift
            shift += 5
            if b < 0x20:
                break
        lat += ~(result >> 1) if result & 1 else result >> 1
        result = 0
        shift = 0
        while index < length:
            b = ord(encoded[index]) - 63
            index += 1
            result |= (b & 0x1F) << shift
            shift += 5
            if b < 0x20:
                break
        lng += ~(result >> 1) if result & 1 else result >> 1
        coords.append(LatLng(lat=lat / 1e5, lng=lng / 1e5))
    return coords
