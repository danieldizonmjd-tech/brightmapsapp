"""Google Routes powered multi-modal transit planning."""
from __future__ import annotations

import logging
import uuid
from datetime import datetime, timezone
from typing import Any

import httpx
from cachetools import TTLCache

from backend.api_tracker import APIProvider, track
from backend.config import GOOGLE_MAPS_API_KEY
from backend.deps import EffectiveTier
from backend.http_clients import get_google_routes_client
from backend.models.transit import (
    LatLng,
    TransitLeg,
    TransitLegDetail,
    TransitRoute,
    TransitRouteError,
    TransitRouteRequest,
    TransitRouteResponse,
)
from backend.redis_store import async_get_json, async_set_json
from backend.services.first_last_mile import FirstLastMileRoute, duration_seconds, fetch_first_last_mile_pair
from backend.services.transit_text import (
    arrives_at_label,
    clean_instruction,
    comfort_label,
    comfort_nudge,
    distance_label,
    duration_label,
    headway_label,
    leg_duration_label,
    stop_count_label,
    summary_label,
    time_label,
    total_distance_label,
    vehicle_icon_label,
    vehicle_type_label,
)

logger = logging.getLogger("brightmaps.transit.service")

_ROUTES_URL = "https://routes.googleapis.com/directions/v2:computeRoutes"
_TRANSIT_CACHE_TTL_SECONDS = 180
_memory_cache: TTLCache = TTLCache(maxsize=300, ttl=_TRANSIT_CACHE_TTL_SECONDS)

_TRANSIT_FIELD_MASK = ",".join(
    [
        "routes.legs",
        "routes.legs.steps",
        "routes.legs.steps.transitDetails",
        "routes.legs.steps.transitDetails.stopDetails",
        "routes.legs.steps.transitDetails.stopDetails.arrivalStop",
        "routes.legs.steps.transitDetails.stopDetails.departureStop",
        "routes.legs.steps.transitDetails.stopDetails.arrivalTime",
        "routes.legs.steps.transitDetails.stopDetails.departureTime",
        "routes.legs.steps.transitDetails.localizedValues",
        "routes.legs.steps.transitDetails.headsign",
        "routes.legs.steps.transitDetails.headway",
        "routes.legs.steps.transitDetails.transitLine",
        "routes.legs.steps.transitDetails.transitLine.name",
        "routes.legs.steps.transitDetails.transitLine.nameShort",
        "routes.legs.steps.transitDetails.transitLine.color",
        "routes.legs.steps.transitDetails.transitLine.textColor",
        "routes.legs.steps.transitDetails.transitLine.agencies",
        "routes.legs.steps.transitDetails.transitLine.vehicle",
        "routes.legs.steps.transitDetails.stopCount",
        "routes.legs.steps.travelMode",
        "routes.legs.steps.navigationInstruction",
        "routes.legs.steps.polyline",
        "routes.legs.steps.distanceMeters",
        "routes.legs.steps.staticDuration",
        "routes.legs.duration",
        "routes.legs.distanceMeters",
        "routes.legs.polyline",
        "routes.distanceMeters",
        "routes.duration",
        "routes.polyline",
    ]
)


class TransitServiceException(Exception):
    def __init__(self, error: TransitRouteError, status_code: int = 503) -> None:
        self.error = error
        self.status_code = status_code
        super().__init__(error.value)


async def plan_transit_routes(
    request: TransitRouteRequest,
    tier: EffectiveTier,
    redis_client: Any | None = None,
) -> TransitRouteResponse:
    normalized = _normalized_request(request, tier)
    cache_key = _cache_key(normalized, tier)
    cached = await _cache_get(cache_key, redis_client)
    if cached is not None:
        track(APIProvider.CACHE_HIT, tier=tier.value)
        return cached

    if not GOOGLE_MAPS_API_KEY:
        raise TransitServiceException(TransitRouteError.GOOGLE_UNAVAILABLE)

    body = _google_request_body(normalized)
    headers = {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": GOOGLE_MAPS_API_KEY,
        "X-Goog-FieldMask": _TRANSIT_FIELD_MASK,
    }

    try:
        track(APIProvider.MULTIMODAL_ROUTE, tier=tier.value)
        client = get_google_routes_client()
        response = await client.post(_ROUTES_URL, headers=headers, json=body, timeout=12)
        response.raise_for_status()
        payload = response.json()
    except httpx.HTTPStatusError as exc:
        logger.warning("Google Routes transit HTTP error: %s", exc)
        raise TransitServiceException(TransitRouteError.NO_ROUTE, status_code=502) from exc
    except httpx.HTTPError as exc:
        logger.warning("Google Routes transit connection error: %s", exc)
        raise TransitServiceException(TransitRouteError.GOOGLE_UNAVAILABLE) from exc

    raw_routes = payload.get("routes") or []
    if not raw_routes:
        raise TransitServiceException(TransitRouteError.NO_ROUTE, status_code=404)

    alternatives: list[TransitRoute] = []
    for option_index, raw_route in enumerate(raw_routes[:3]):
        parsed = await _build_route(raw_route, normalized, option_index)
        if parsed is not None:
            alternatives.append(parsed)

    if not alternatives:
        raise TransitServiceException(TransitRouteError.NO_ROUTE, status_code=404)

    if tier == EffectiveTier.FREE:
        alternatives = alternatives[:1]

    response_model = TransitRouteResponse(
        route_id=str(uuid.uuid4()),
        alternatives=alternatives,
        generated_at=datetime.now(timezone.utc),
    )
    await _cache_set(cache_key, response_model, redis_client)
    return response_model


def _normalized_request(request: TransitRouteRequest, tier: EffectiveTier) -> TransitRouteRequest:
    data = request.model_dump()
    if tier == EffectiveTier.FREE:
        data["first_last_mile_mode"] = "walk"
        data["departure_time"] = None
        data["arrival_time"] = None
    data["user_tier"] = "pro" if tier == EffectiveTier.PRO else "free"
    return TransitRouteRequest.model_validate(data)


def _google_request_body(request: TransitRouteRequest) -> dict[str, Any]:
    departure = request.departure_time or datetime.now(timezone.utc)
    if departure.tzinfo is None:
        departure = departure.replace(tzinfo=timezone.utc)
    body: dict[str, Any] = {
        "origin": _google_latlng(request.origin),
        "destination": _google_latlng(request.destination),
        "travelMode": "TRANSIT",
        "computeAlternativeRoutes": True,
        "languageCode": "en-US",
        "units": "IMPERIAL",
    }
    if request.arrival_time is not None:
        arrival = request.arrival_time
        if arrival.tzinfo is None:
            arrival = arrival.replace(tzinfo=timezone.utc)
        body["arrivalTime"] = arrival.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")
    else:
        body["departureTime"] = departure.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")

    preferences = request.transit_preferences
    avoid = {mode.value for mode in preferences.avoid_modes}
    preferred = [mode.value for mode in preferences.preferred_modes if mode.value not in avoid]
    if not preferred and avoid:
        all_modes = [
            "BUS",
            "SUBWAY",
            "TRAIN",
            "LIGHT_RAIL",
            "RAIL",
            "TRAM",
            "MONORAIL",
            "FERRY",
            "CABLE_CAR",
            "GONDOLA_LIFT",
            "FUNICULAR",
            "OTHER",
        ]
        preferred = [mode for mode in all_modes if mode not in avoid]

    transit_preferences: dict[str, Any] = {
        "routingPreference": preferences.routing_preference,
    }
    if preferred:
        transit_preferences["allowedTravelModes"] = preferred
    body["transitPreferences"] = transit_preferences
    return body


async def _build_route(
    raw_route: dict[str, Any],
    request: TransitRouteRequest,
    option_index: int,
) -> TransitRoute | None:
    raw_steps = _all_steps(raw_route)
    transit_indices = [
        index for index, step in enumerate(raw_steps)
        if _step_travel_mode(step) == "TRANSIT" and step.get("transitDetails")
    ]

    first_mile: FirstLastMileRoute | None = None
    last_mile: FirstLastMileRoute | None = None
    if transit_indices:
        first_detail = raw_steps[transit_indices[0]].get("transitDetails") or {}
        last_detail = raw_steps[transit_indices[-1]].get("transitDetails") or {}
        first_stop = _stop_latlng((first_detail.get("stopDetails") or {}).get("departureStop"))
        last_stop = _stop_latlng((last_detail.get("stopDetails") or {}).get("arrivalStop"))
        if first_stop and last_stop:
            first_mile, last_mile = await fetch_first_last_mile_pair(
                origin=request.origin,
                first_stop=first_stop,
                last_stop=last_stop,
                destination=request.destination,
                mode=request.first_last_mile_mode,
            )

    legs: list[TransitLeg] = []
    first_transit = transit_indices[0] if transit_indices else None
    last_transit = transit_indices[-1] if transit_indices else None

    if first_mile is not None:
        legs.append(_walk_bike_leg(first_mile, request.first_last_mile_mode))

    for index, step in enumerate(raw_steps):
        mode = _step_travel_mode(step)
        if first_transit is not None and index < first_transit:
            continue
        if last_transit is not None and index > last_transit:
            continue
        if mode == "TRANSIT" and step.get("transitDetails"):
            legs.append(_transit_leg(step))
        elif first_transit is not None and last_transit is not None and first_transit < index < last_transit:
            legs.append(_generic_walk_bike_leg(step, "walk"))

    if last_mile is not None:
        legs.append(_walk_bike_leg(last_mile, request.first_last_mile_mode))

    if not legs:
        fallback = await fetch_first_last_mile_pair(
            origin=request.origin,
            first_stop=request.destination,
            last_stop=request.origin,
            destination=request.destination,
            mode=request.first_last_mile_mode,
        )
        if fallback[0] is not None:
            legs.append(_walk_bike_leg(fallback[0], request.first_last_mile_mode))

    if not legs:
        return None

    total_seconds = duration_seconds(raw_route.get("duration")) or sum(_leg_seconds_from_label(leg.duration_label) for leg in legs) * 60
    total_distance = float(raw_route.get("distanceMeters") or 0)
    if total_distance <= 0:
        total_distance = sum(_distance_m_from_leg(leg) for leg in legs)

    departure_base = request.departure_time or datetime.now(timezone.utc)
    if departure_base.tzinfo is None:
        departure_base = departure_base.replace(tzinfo=timezone.utc)
    arrival = request.arrival_time or departure_base.timestamp() + total_seconds
    if not isinstance(arrival, datetime):
        arrival_dt = datetime.fromtimestamp(float(arrival), tz=timezone.utc)
    else:
        arrival_dt = arrival if arrival.tzinfo else arrival.replace(tzinfo=timezone.utc)

    transit_legs = [leg for leg in legs if leg.leg_type == "transit" and leg.transit_detail is not None]
    transfer_count = max(0, len(transit_legs) - 1)
    first_line = transit_legs[0].transit_detail.line_short_name or transit_legs[0].transit_detail.line_name if transit_legs else "Transit"
    walk_scores = [leg.comfort_score for leg in legs if leg.leg_type in {"walk", "bike"} and leg.comfort_score is not None]
    best_walk_score = max(walk_scores) if walk_scores else None
    overview = (raw_route.get("polyline") or {}).get("encodedPolyline") or _first_polyline(legs)

    return TransitRoute(
        option_index=option_index,
        summary_label=summary_label(first_line, transfer_count),
        total_duration_label=duration_label(total_seconds),
        total_distance_label=total_distance_label(total_distance),
        arrives_at_label=arrives_at_label(arrival_dt),
        arrival_time_utc=arrival_dt,
        comfort_nudge=comfort_nudge(best_walk_score, request.first_last_mile_mode) if option_index == 0 else None,
        is_recommended=option_index == 0,
        legs=legs,
        encoded_overview_polyline=overview,
        transfer_count=transfer_count,
        first_last_mile_mode=request.first_last_mile_mode,
    )


def _walk_bike_leg(route: FirstLastMileRoute, mode: str) -> TransitLeg:
    return TransitLeg(
        leg_type="bike" if mode == "bike" else "walk",
        duration_label=leg_duration_label(route.duration_s, "bike" if mode == "bike" else "walk"),
        distance_label=distance_label(route.distance_m),
        encoded_polyline=route.encoded_polyline,
        comfort_score=round(route.comfort_score, 1),
        comfort_label=comfort_label(route.comfort_score),
        navigation_steps=route.steps,
        transit_detail=None,
    )


def _generic_walk_bike_leg(step: dict[str, Any], mode: str) -> TransitLeg:
    seconds = duration_seconds(step.get("staticDuration"))
    distance_m = float(step.get("distanceMeters") or 0)
    encoded = (step.get("polyline") or {}).get("encodedPolyline") or ""
    score = max(42.0, min(78.0, 72.0 - min(20.0, distance_m / 150.0)))
    instruction = clean_instruction((step.get("navigationInstruction") or {}).get("instructions"), "Walk between stops")
    return TransitLeg(
        leg_type="walk",
        duration_label=leg_duration_label(seconds, "walk"),
        distance_label=distance_label(distance_m),
        encoded_polyline=encoded,
        comfort_score=round(score, 1),
        comfort_label=comfort_label(score),
        navigation_steps=[
            {
                "instruction": instruction,
                "distance_label": distance_label(distance_m),
                "encoded_polyline": encoded,
            }
        ],
        transit_detail=None,
    )


def _transit_leg(step: dict[str, Any]) -> TransitLeg:
    detail = step.get("transitDetails") or {}
    stop_details = detail.get("stopDetails") or {}
    transit_line = detail.get("transitLine") or {}
    vehicle = transit_line.get("vehicle") or {}
    agencies = transit_line.get("agencies") or []
    first_agency = agencies[0] if agencies else {}

    line_name = transit_line.get("name") or transit_line.get("nameShort") or "Transit"
    line_short = transit_line.get("nameShort") or line_name
    vehicle_type = vehicle_type_label(vehicle.get("type") or vehicle.get("name"))
    seconds = duration_seconds(step.get("staticDuration"))
    distance_m = float(step.get("distanceMeters") or 0)
    encoded = (step.get("polyline") or {}).get("encodedPolyline") or ""
    departure_time = _parse_time(stop_details.get("departureTime"))
    arrival_time = _parse_time(stop_details.get("arrivalTime"))
    stop_count = int(detail.get("stopCount") or 0)

    line_detail = TransitLegDetail(
        line_name=line_name,
        line_short_name=line_short,
        line_color=_valid_hex(transit_line.get("color"), "#0F6E56"),
        line_text_color=_valid_hex(transit_line.get("textColor"), "#FFFFFF"),
        vehicle_type=vehicle_type,
        vehicle_icon_label=vehicle_icon_label(vehicle.get("type") or vehicle.get("name")),
        agency_name=first_agency.get("name") or "",
        headsign=detail.get("headsign") or "",
        departure_stop_name=(stop_details.get("departureStop") or {}).get("name") or "Departure stop",
        arrival_stop_name=(stop_details.get("arrivalStop") or {}).get("name") or "Arrival stop",
        departure_time_label=time_label(departure_time),
        arrival_time_label=time_label(arrival_time),
        stop_count=stop_count,
        stop_count_label=stop_count_label(stop_count),
        headway_label=headway_label(duration_seconds(detail.get("headway")) or None),
        intermediate_stops=[],
    )
    return TransitLeg(
        leg_type="transit",
        duration_label=leg_duration_label(seconds, "transit", line_name=line_short),
        distance_label=distance_label(distance_m),
        encoded_polyline=encoded,
        transit_detail=line_detail,
    )


def _all_steps(raw_route: dict[str, Any]) -> list[dict[str, Any]]:
    steps: list[dict[str, Any]] = []
    for leg in raw_route.get("legs") or []:
        steps.extend(leg.get("steps") or [])
    return steps


def _step_travel_mode(step: dict[str, Any]) -> str:
    return str(step.get("travelMode") or "").upper()


def _google_latlng(value: LatLng) -> dict[str, Any]:
    return {
        "location": {
            "latLng": {
                "latitude": value.latitude,
                "longitude": value.longitude,
            }
        }
    }


def _stop_latlng(stop: dict[str, Any] | None) -> LatLng | None:
    if not stop:
        return None
    latlng = ((stop.get("location") or {}).get("latLng") or {})
    lat = latlng.get("latitude")
    lng = latlng.get("longitude")
    if isinstance(lat, (int, float)) and isinstance(lng, (int, float)):
        return LatLng(latitude=float(lat), longitude=float(lng))
    return None


def _parse_time(value: str | None) -> datetime | None:
    if not value:
        return None
    try:
        return datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None


def _valid_hex(value: str | None, fallback: str) -> str:
    candidate = (value or "").strip()
    if candidate.startswith("#") and len(candidate) in {4, 7}:
        return candidate
    return fallback


def _cache_key(request: TransitRouteRequest, tier: EffectiveTier) -> str:
    dt = request.arrival_time or request.departure_time or datetime.now(timezone.utc)
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    minute = int(dt.timestamp() // 60)
    timing = "arrive" if request.arrival_time else "depart"
    return (
        "transit:route:"
        f"{request.origin.latitude:.6f}_{request.origin.longitude:.6f}:"
        f"{request.destination.latitude:.6f}_{request.destination.longitude:.6f}:"
        f"{timing}_{minute}:"
        f"{request.first_last_mile_mode}:"
        f"{tier.value}"
    )


async def _cache_get(key: str, redis_client: Any | None) -> TransitRouteResponse | None:
    if key in _memory_cache:
        cached = _memory_cache.get(key)
        if isinstance(cached, TransitRouteResponse):
            return cached

    try:
        if redis_client is not None:
            raw = await redis_client.get(key)
            cached_payload = raw if raw else None
        else:
            cached_payload = await async_get_json("transit_routes", key)
        if cached_payload is None:
            return None
        parsed = (
            TransitRouteResponse.model_validate_json(cached_payload)
            if isinstance(cached_payload, str)
            else TransitRouteResponse.model_validate(cached_payload)
        )
        _memory_cache[key] = parsed
        return parsed
    except Exception:
        return None


async def _cache_set(
    key: str,
    value: TransitRouteResponse,
    redis_client: Any | None,
) -> None:
    _memory_cache[key] = value
    try:
        if redis_client is not None:
            await redis_client.setex(key, _TRANSIT_CACHE_TTL_SECONDS, value.model_dump_json())
        else:
            await async_set_json(
                "transit_routes",
                key,
                value.model_dump(mode="json"),
                _TRANSIT_CACHE_TTL_SECONDS,
            )
    except Exception:
        logger.debug("Transit Redis cache set failed", exc_info=True)


def _leg_seconds_from_label(label: str) -> int:
    for token in label.split():
        if token.isdigit():
            return int(token)
    return 1


def _distance_m_from_leg(leg: TransitLeg) -> float:
    parts = leg.distance_label.split()
    if not parts:
        return 0
    try:
        value = float(parts[0])
    except ValueError:
        return 0
    if "ft" in leg.distance_label:
        return value / 3.28084
    return value * 1609.344


def _first_polyline(legs: list[TransitLeg]) -> str:
    for leg in legs:
        if leg.encoded_polyline:
            return leg.encoded_polyline
    return ""
