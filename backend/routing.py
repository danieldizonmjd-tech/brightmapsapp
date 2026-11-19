"""Pedestrian, cyclist & car routing — Google Directions API (primary) with OSRM fallback.

All Google API calls are cached via the SQLite-backed google_cache module
to minimize billing. OSRM serves as a free fallback when the Google key
is missing or rate-limited.
"""
import logging
import re
import asyncio
import httpx
import math
from typing import List, Tuple
from backend.config import GOOGLE_MAPS_API_KEY, OSRM_FOOT_URL, OSRM_BIKE_URL, OSRM_CAR_URL
from backend.google_cache import cache_get, cache_set

logger = logging.getLogger("brightmaps.routing")

GOOGLE_DIRECTIONS_URL = "https://maps.googleapis.com/maps/api/directions/json"


# ── Utilities ──────────────────────────────────────────────────────────────────

def _strip_html(text: str) -> str:
    """Strip HTML tags and decode basic entities from a Directions instruction."""
    clean = re.sub(r'<[^>]+>', ' ', text)
    clean = re.sub(r'\s+', ' ', clean).strip()
    clean = (
        clean.replace('&amp;', '&').replace('&lt;', '<')
             .replace('&gt;', '>').replace('&nbsp;', ' ').replace('&quot;', '"')
    )
    return clean


def _format_distance(meters: float) -> str:
    if meters < 1000:
        rounded = int(round(meters / 5) * 5)
        return f"{max(5, rounded)} m"
    return f"{meters / 1000:.1f} km"


def _format_duration(seconds: float) -> str:
    m = int(seconds / 60)
    if m < 1:
        return "< 1 min"
    return f"{m} min"


def _osrm_instruction(m_type: str, modifier: str, street: str) -> str:
    """Convert an OSRM maneuver into a human-readable walking instruction."""
    onto = f" onto {street}" if street else ""
    turn_map = {
        "left":        "Turn left",
        "slight left": "Bear left",
        "sharp left":  "Turn sharply left",
        "right":       "Turn right",
        "slight right":"Bear right",
        "sharp right": "Turn sharply right",
        "straight":    "Continue straight",
        "uturn":       "Make a U-turn",
    }
    if m_type == "depart":
        return f"Head {modifier or 'forward'}{onto}"
    if m_type == "arrive":
        side = f" on the {modifier}" if modifier in ("left", "right") else ""
        return f"Arrive at your destination{side}"
    if m_type in ("turn", "end of road"):
        return turn_map.get(modifier, f"Turn {modifier}") + onto
    if m_type in ("new name", "continue"):
        return f"Continue{onto}"
    if m_type == "fork":
        direction = "left" if "left" in modifier else "right"
        return f"Keep {direction} at the fork{onto}"
    if m_type in ("roundabout", "rotary"):
        return f"Enter the roundabout{onto}"
    if m_type in ("exit roundabout", "exit rotary"):
        return f"Exit the roundabout{onto}"
    if m_type == "merge":
        return f"Merge{onto}"
    if m_type == "use lane":
        return f"Use the correct lane{onto}"
    return f"Continue{onto}"


# ── Google Directions API ──────────────────────────────────────────────────────

_GOOGLE_MODE_MAP = {
    "pedestrian": "walking",
    "cyclist": "bicycling",
    "car": "driving",
    "transit": "transit",
}


async def _get_google_routes(
    start_lat: float, start_lng: float,
    end_lat: float, end_lng: float,
    mode: str = "pedestrian",
    alternatives: bool = True,
    departure_time: str | None = None,
) -> List[dict]:
    """Route via Google Directions API with caching."""
    if not GOOGLE_MAPS_API_KEY:
        return []

    google_mode = _GOOGLE_MODE_MAP.get(mode, "walking")
    cache_category = "directions_transit" if google_mode == "transit" else "directions"

    try:
        cached = await asyncio.wait_for(
            asyncio.to_thread(
                cache_get,
                cache_category,
                start_lat=round(start_lat, 5), start_lng=round(start_lng, 5),
                end_lat=round(end_lat, 5), end_lng=round(end_lng, 5),
                mode=google_mode, alternatives=alternatives,
            ),
            timeout=0.8,
        )
    except Exception as exc:
        logger.debug("Google Directions cache read skipped: %s", exc)
        cached = None
    if cached is not None:
        logger.info("Google Directions cache HIT for %s route", google_mode)
        return cached

    params = {
        "origin": f"{start_lat},{start_lng}",
        "destination": f"{end_lat},{end_lng}",
        "mode": google_mode,
        "alternatives": "true" if alternatives else "false",
        "key": GOOGLE_MAPS_API_KEY,
    }
    if departure_time and google_mode == "transit":
        try:
            from datetime import datetime
            dt = datetime.fromisoformat(departure_time.replace("Z", "+00:00"))
            params["departure_time"] = str(int(dt.timestamp()))
        except Exception:
            pass

    try:
        async with httpx.AsyncClient() as client:
            resp = await client.get(GOOGLE_DIRECTIONS_URL, params=params, timeout=15)
            resp.raise_for_status()
            data = resp.json()
    except Exception as e:
        logger.warning("Google Directions %s error: %s", google_mode, e)
        return []

    status = data.get("status")
    if status != "OK":
        logger.warning("Google Directions returned: %s", status)
        return []

    routes = []
    for i, route in enumerate(data.get("routes", [])):
        legs = route.get("legs", [])
        if not legs:
            continue
        leg = legs[0]
        total_distance = leg.get("distance", {}).get("value", 0)
        total_duration = leg.get("duration", {}).get("value", 0)

        overview = route.get("overview_polyline", {}).get("points", "")
        lat_lng_pairs = decode_polyline(overview)
        lng_lat_coords = [[p[1], p[0]] for p in lat_lng_pairs]

        directions_steps = []
        for step in leg.get("steps", []):
            loc = step.get("start_location", {})
            step_dict = {
                "instruction": _strip_html(step.get("html_instructions", "")),
                "distance_text": step.get("distance", {}).get("text", ""),
                "distance_m": step.get("distance", {}).get("value", 0),
                "duration_text": step.get("duration", {}).get("text", ""),
                "maneuver": step.get("maneuver", ""),
                "lat": loc.get("lat", 0),
                "lng": loc.get("lng", 0),
            }
            if step.get("travel_mode") == "TRANSIT" and step.get("transit_details"):
                td = step["transit_details"]
                step_dict["transit_details"] = {
                    "line_name": td.get("line", {}).get("short_name", ""),
                    "line_color": td.get("line", {}).get("color", ""),
                    "vehicle_type": td.get("line", {}).get("vehicle", {}).get("type", ""),
                    "departure_stop": td.get("departure_stop", {}).get("name", ""),
                    "arrival_stop": td.get("arrival_stop", {}).get("name", ""),
                    "num_stops": td.get("num_stops", 0),
                }
            directions_steps.append(step_dict)

        summary = route.get("summary", "")
        name = summary if summary else f"Route {i + 1}"
        routes.append({
            "index": i,
            "name": name,
            "polyline": lng_lat_coords,
            "distance_m": total_distance,
            "duration_s": total_duration,
            "duration_min": round(total_duration / 60, 1),
            "directions_steps": directions_steps,
            "source": f"google_{google_mode}",
        })

    if routes:
        try:
            await asyncio.wait_for(
                asyncio.to_thread(
                    cache_set,
                    cache_category, routes,
                    start_lat=round(start_lat, 5), start_lng=round(start_lng, 5),
                    end_lat=round(end_lat, 5), end_lng=round(end_lng, 5),
                    mode=google_mode, alternatives=alternatives,
                ),
                timeout=0.8,
            )
        except Exception as exc:
            logger.debug("Google Directions cache write skipped: %s", exc)
        logger.info("Google Directions cache SET for %s: %d routes", google_mode, len(routes))

    return routes


# ── Generic OSRM routing helper (fallback) ─────────────────────────────────────

async def _get_osrm_routes(
    start_lat: float,
    start_lng: float,
    end_lat: float,
    end_lng: float,
    base_url: str,
    profile: str,
    source_label: str,
    alternatives: bool = True,
) -> List[dict]:
    """
    Generic OSRM routing for any profile (foot, bike, car).

    Returns list of route dicts in the standard format.
    """
    coords = f"{start_lng},{start_lat};{end_lng},{end_lat}"
    url = f"{base_url}/route/v1/{profile}/{coords}"
    params = {
        "overview": "full",
        "steps": "true",
        "alternatives": "3" if alternatives else "false",
        "geometries": "geojson",
        "annotations": "false",
    }

    try:
        async with httpx.AsyncClient() as client:
            resp = await client.get(url, params=params, timeout=15)
            resp.raise_for_status()
            data = resp.json()
    except Exception as e:
        logger.warning("OSRM %s routing unavailable: %s", profile, e)
        return []

    if data.get("code") != "Ok":
        logger.warning("OSRM %s routing returned: %s", profile, data.get("code"))
        return []

    routes = []
    for i, route in enumerate(data.get("routes", [])):
        lng_lat_coords = route.get("geometry", {}).get("coordinates", [])

        total_distance = route.get("distance", 0)
        total_duration = route.get("duration", 0)

        directions_steps = []
        for leg in route.get("legs", []):
            for step in leg.get("steps", []):
                maneuver = step.get("maneuver", {})
                m_type    = maneuver.get("type", "")
                m_mod     = maneuver.get("modifier", "")
                street    = step.get("name", "") or ""
                loc       = maneuver.get("location", [0.0, 0.0])

                directions_steps.append({
                    "instruction":   _osrm_instruction(m_type, m_mod, street),
                    "distance_text": _format_distance(step.get("distance", 0)),
                    "distance_m":    step.get("distance", 0),
                    "duration_text": _format_duration(step.get("duration", 0)),
                    "maneuver":      f"{m_type}-{m_mod}".strip("-"),
                    "lat":           loc[1],
                    "lng":           loc[0],
                })

        legs = route.get("legs", [])
        summary = legs[0].get("summary", "") if legs else ""
        name = summary if summary else f"Route {i + 1}"

        routes.append({
            "index":            i,
            "name":             name,
            "polyline":         lng_lat_coords,
            "distance_m":       total_distance,
            "duration_s":       total_duration,
            "duration_min":     round(total_duration / 60, 1),
            "directions_steps": directions_steps,
            "source":           source_label,
        })

    return routes


# ── Public interface ───────────────────────────────────────────────────────────

async def get_routes(
    start_lat: float,
    start_lng: float,
    end_lat: float,
    end_lng: float,
    mode: str = "pedestrian",
    alternatives: bool = True,
    departure_time: str | None = None,
) -> List[dict]:
    """
    Get routes — Google Directions API (cached) with OSRM fallback.

    1. Try Google Directions (if API key present) — cached to SQLite
    2. Fall back to OSRM (free, no key needed)
    """
    # Try Google first
    if GOOGLE_MAPS_API_KEY:
        try:
            routes = await asyncio.wait_for(
                _get_google_routes(
                    start_lat, start_lng, end_lat, end_lng,
                    mode, alternatives, departure_time,
                ),
                timeout=12.0,
            )
        except asyncio.TimeoutError:
            logger.warning("Google Directions timed out for %s route", mode)
            routes = []
        if routes:
            logger.info("Google Directions: %d %s routes", len(routes), mode)
            return routes

    # OSRM fallback
    if mode == "transit":
        logger.info("Transit routing requires Google Directions API key")
        return []

    osrm_map = {
        "pedestrian": (OSRM_FOOT_URL, "foot", "osrm_foot"),
        "cyclist": (OSRM_BIKE_URL, "bike", "osrm_bike"),
        "car": (OSRM_CAR_URL, "car", "osrm_car"),
    }
    base, profile, label = osrm_map.get(mode, osrm_map["pedestrian"])
    try:
        routes = await asyncio.wait_for(
            _get_osrm_routes(
                start_lat, start_lng, end_lat, end_lng,
                base, profile, label, alternatives,
            ),
            timeout=10.0,
        )
    except asyncio.TimeoutError:
        logger.warning("OSRM %s routing timed out", profile)
        routes = []
    if routes:
        logger.info("OSRM %s routing: %d routes (fallback)", profile, len(routes))
    return routes


# ── Geometry utilities ─────────────────────────────────────────────────────────

def decode_polyline(polyline_str: str) -> List[List[float]]:
    """Decode a Google encoded polyline string into [[lat, lng], ...] pairs."""
    index, lat, lng = 0, 0, 0
    coordinates = []
    changes = {'lat': 0, 'lng': 0}

    while index < len(polyline_str):
        for unit in ['lat', 'lng']:
            shift, result = 0, 0
            while True:
                byte = ord(polyline_str[index]) - 63
                index += 1
                result |= (byte & 0x1f) << shift
                shift += 5
                if byte < 0x20:
                    break
            changes[unit] = ~(result >> 1) if (result & 1) else (result >> 1)

        lat += changes['lat']
        lng += changes['lng']
        coordinates.append([lat / 100000.0, lng / 100000.0])

    return coordinates


def sample_points_along_route(
    polyline: List[List[float]], interval_m: float = 10.0
) -> List[Tuple[float, float]]:
    """Sample points along route at regular intervals."""
    if len(polyline) < 2:
        return [(polyline[0][0], polyline[0][1])] if polyline else []

    samples = [(polyline[0][0], polyline[0][1])]
    accumulated = 0.0

    for i in range(1, len(polyline)):
        p1 = polyline[i - 1]
        p2 = polyline[i]
        seg_dist = _haversine(p1[1], p1[0], p2[1], p2[0])

        if seg_dist == 0:
            continue

        remaining = interval_m - accumulated
        while remaining <= seg_dist:
            frac = remaining / seg_dist
            lng = p1[0] + frac * (p2[0] - p1[0])
            lat = p1[1] + frac * (p2[1] - p1[1])
            samples.append((lng, lat))
            seg_dist -= remaining
            p1 = [lng, lat]
            remaining = interval_m

        accumulated = seg_dist

    return samples


def _haversine(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    R = 6371000
    phi1, phi2 = math.radians(lat1), math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlam = math.radians(lon2 - lon1)
    a = math.sin(dphi / 2) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(dlam / 2) ** 2
    return R * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))
