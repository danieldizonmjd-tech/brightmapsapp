"""First/last-mile enrichment for Transit Navigation Mode."""
from __future__ import annotations

import asyncio
import logging
from dataclasses import dataclass
from typing import Any, Literal

import httpx

from backend.config import GOOGLE_MAPS_API_KEY
from backend.http_clients import get_google_routes_client
from backend.models.transit import LatLng, WalkBikeStep
from backend.services.transit_text import clean_instruction, distance_label

logger = logging.getLogger("brightmaps.transit.first_last_mile")

_ROUTES_URL = "https://routes.googleapis.com/directions/v2:computeRoutes"
_FIELD_MASK = ",".join(
    [
        "routes.distanceMeters",
        "routes.duration",
        "routes.polyline",
        "routes.legs.steps.navigationInstruction",
        "routes.legs.steps.polyline",
        "routes.legs.steps.distanceMeters",
        "routes.legs.steps.staticDuration",
    ]
)


@dataclass(slots=True)
class FirstLastMileRoute:
    distance_m: float
    duration_s: int
    encoded_polyline: str
    steps: list[WalkBikeStep]
    comfort_score: float


def duration_seconds(value: str | None) -> int:
    if not value:
        return 0
    trimmed = value.strip().lower()
    if trimmed.endswith("s"):
        trimmed = trimmed[:-1]
    try:
        return max(0, int(float(trimmed)))
    except ValueError:
        return 0


async def fetch_first_last_mile_pair(
    origin: LatLng,
    first_stop: LatLng,
    last_stop: LatLng,
    destination: LatLng,
    mode: Literal["walk", "bike"],
) -> tuple[FirstLastMileRoute | None, FirstLastMileRoute | None]:
    travel_mode = "BICYCLE" if mode == "bike" else "WALK"
    first_task = _compute_route_leg(origin, first_stop, travel_mode)
    last_task = _compute_route_leg(last_stop, destination, travel_mode)
    first, last = await asyncio.gather(first_task, last_task, return_exceptions=True)
    return (
        first if isinstance(first, FirstLastMileRoute) else None,
        last if isinstance(last, FirstLastMileRoute) else None,
    )


async def _compute_route_leg(
    origin: LatLng,
    destination: LatLng,
    travel_mode: Literal["WALK", "BICYCLE"],
) -> FirstLastMileRoute | None:
    if not GOOGLE_MAPS_API_KEY:
        return None

    body = {
        "origin": {"location": {"latLng": {"latitude": origin.latitude, "longitude": origin.longitude}}},
        "destination": {"location": {"latLng": {"latitude": destination.latitude, "longitude": destination.longitude}}},
        "travelMode": travel_mode,
        "languageCode": "en-US",
        "units": "IMPERIAL",
    }
    headers = {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": GOOGLE_MAPS_API_KEY,
        "X-Goog-FieldMask": _FIELD_MASK,
    }

    try:
        client = get_google_routes_client()
        response = await client.post(_ROUTES_URL, headers=headers, json=body, timeout=8)
        response.raise_for_status()
        payload = response.json()
    except httpx.HTTPError as exc:
        logger.warning("First/last-mile Google Routes error: %s", exc)
        return None

    routes = payload.get("routes") or []
    if not routes:
        return None
    return _parse_route(routes[0], travel_mode)


def _parse_route(route: dict[str, Any], travel_mode: str) -> FirstLastMileRoute:
    distance_m = float(route.get("distanceMeters") or 0)
    duration_s = duration_seconds(route.get("duration"))
    encoded_polyline = (route.get("polyline") or {}).get("encodedPolyline") or ""
    steps: list[WalkBikeStep] = []

    for leg in route.get("legs") or []:
        for step in leg.get("steps") or []:
            instruction = clean_instruction(
                (step.get("navigationInstruction") or {}).get("instructions"),
                fallback="Continue toward the stop",
            )
            step_distance = float(step.get("distanceMeters") or 0)
            step_polyline = (step.get("polyline") or {}).get("encodedPolyline") or ""
            steps.append(
                WalkBikeStep(
                    instruction=instruction,
                    distance_label=distance_label(step_distance),
                    encoded_polyline=step_polyline,
                )
            )

    # Lightweight CPCS proxy for the transit context. Full CPCS remains on
    # BrightMaps route surfaces; transit uses only a warm walk/bike quality cue.
    base = 78.0 if travel_mode == "WALK" else 74.0
    distance_penalty = min(18.0, distance_m / 140.0)
    comfort_score = max(45.0, min(92.0, base - distance_penalty))
    return FirstLastMileRoute(
        distance_m=distance_m,
        duration_s=duration_s,
        encoded_polyline=encoded_polyline,
        steps=steps,
        comfort_score=comfort_score,
    )
