"""Fetch nearby transit stops and compute transit-augmented routes."""
import logging
import math
from datetime import datetime, timezone
from typing import List, Optional

import httpx
from cachetools import TTLCache

from backend.config import GOOGLE_MAPS_API_KEY, MARTA_API_KEY, OVERPASS_URL
from backend.google_cache import cache_get, cache_set
from backend.redis_store import RedisBackedTTLCache
from backend.spatial_queries import fetch_pois_near_point_postgis, should_use_postgis_for_point

logger = logging.getLogger("brightmaps.transit")

OVERPASS_SERVERS = [
    OVERPASS_URL,
    "https://overpass.kumi.systems/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]

_transit_cache: TTLCache = RedisBackedTTLCache(
    maxsize=50,
    ttl=3600,
    namespace="transit_nearby",
)


def marta_realtime_configured() -> bool:
    return bool(MARTA_API_KEY)


async def fetch_marta_train_arrivals() -> list[dict]:
    """Fetch live MARTA rail arrivals when the API is configured."""
    if not MARTA_API_KEY:
        return []

    url = f"http://developer.itsmarta.com/RealtimeTrain/RestServiceNextTrain/GetRealtimeArrivals?apikey={MARTA_API_KEY}"
    try:
        async with httpx.AsyncClient() as client:
            resp = await client.get(url, timeout=10)
            resp.raise_for_status()
            data = resp.json()
            return data if isinstance(data, list) else []
    except Exception as e:
        logger.warning("MARTA API error: %s", e)
        return []


async def fetch_transit_nearby(
    lat: float, lng: float, radius_m: int = 1000
) -> dict:
    """
    Fetch transit stops near a point.

    Returns dict with 'stops': list of transit stop dicts, each with:
    - name, type (rail_station / bus_stop / tram_stop), lat, lng, distance_m
    """
    key = f"{round(lat,3)},{round(lng,3)},{radius_m}"
    if key in _transit_cache:
        return _transit_cache[key]

    city = should_use_postgis_for_point(lat, lng)
    if city:
        pois = await fetch_pois_near_point_postgis(city, lat, lng, radius_m, limit=80)
        stops = []
        seen_names = set()
        for poi in pois:
            tags = poi.get("osm_tags") or {}
            if isinstance(tags, str):
                import json
                tags = json.loads(tags)
            stop_type = _classify_stop(tags)
            if not stop_type:
                continue
            name = poi.get("name") or ""
            dedup_key = f"{name}_{stop_type}"
            if dedup_key in seen_names and name:
                continue
            seen_names.add(dedup_key)
            stops.append({
                "name": name or f"Unnamed {stop_type}",
                "type": stop_type,
                "lat": poi["lat"],
                "lng": poi["lng"],
                "distance_m": round(float(poi.get("distance_m") or _haversine(lat, lng, poi["lat"], poi["lng"]))),
                "network": tags.get("network", ""),
                "operator": tags.get("operator", ""),
                "routes": tags.get("route_ref", ""),
            })
        stops.sort(key=lambda s: s["distance_m"])
        result = {"stops": stops[:30]}
        _transit_cache[key] = result
        return result

    query = f"""
    [out:json][timeout:25];
    (
      node["railway"="station"](around:{radius_m},{lat},{lng});
      node["railway"="halt"](around:{radius_m},{lat},{lng});
      node["railway"="tram_stop"](around:{radius_m},{lat},{lng});
      node["highway"="bus_stop"](around:{radius_m},{lat},{lng});
      node["amenity"="bus_station"](around:{radius_m},{lat},{lng});
      node["public_transport"="stop_position"](around:{radius_m},{lat},{lng});
      node["public_transport"="platform"](around:{radius_m},{lat},{lng});
    );
    out body;
    """

    data = None
    async with httpx.AsyncClient() as client:
        for server_url in OVERPASS_SERVERS:
            try:
                resp = await client.post(server_url, data={"data": query}, timeout=25)
                resp.raise_for_status()
                data = resp.json()
                break
            except Exception as e:
                logger.warning("Overpass transit error (%s): %s", server_url, e)
                continue

    if data is None:
        logger.error("All Overpass servers failed for transit query")
        return {"stops": []}

    stops = []
    seen_names = set()

    for el in data.get("elements", []):
        if el["type"] != "node":
            continue
        tags = el.get("tags", {})
        name = tags.get("name", "")

        # Determine stop type
        stop_type = _classify_stop(tags)
        if not stop_type:
            continue

        # Deduplicate by name + type
        dedup_key = f"{name}_{stop_type}"
        if dedup_key in seen_names and name:
            continue
        seen_names.add(dedup_key)

        stop_lat = el["lat"]
        stop_lng = el["lon"]
        distance = _haversine(lat, lng, stop_lat, stop_lng)

        stop_info = {
            "name": name or f"Unnamed {stop_type}",
            "type": stop_type,
            "lat": stop_lat,
            "lng": stop_lng,
            "distance_m": round(distance),
            "network": tags.get("network", ""),
            "operator": tags.get("operator", ""),
            "routes": tags.get("route_ref", ""),
        }
        stops.append(stop_info)

    # Sort by distance
    stops.sort(key=lambda s: s["distance_m"])

    result = {"stops": stops[:30]}
    _transit_cache[key] = result

    return result


# ── Transit Route Comparison ─────────────────────────────────────────

_transit_route_cache: TTLCache = RedisBackedTTLCache(
    maxsize=50,
    ttl=600,
    namespace="transit_routes_legacy",
)


async def get_transit_route(
    start_lat: float, start_lng: float,
    end_lat: float, end_lng: float,
    departure_time: Optional[datetime] = None,
) -> Optional[dict]:
    """
    Get a transit route via Google Directions API.
    Falls back to None when no Google key is configured.
    """
    if not GOOGLE_MAPS_API_KEY:
        logger.info("Transit routing not available (no Google Directions API key).")
        return None

    dep_ts = int((departure_time or datetime.now(timezone.utc)).timestamp())
    cache_key = f"transit:{start_lat:.5f},{start_lng:.5f}:{end_lat:.5f},{end_lng:.5f}:{dep_ts // 60}"
    cached = cache_get("directions_transit", cache_key)
    if cached is not None:
        return cached

    url = "https://maps.googleapis.com/maps/api/directions/json"
    params = {
        "origin": f"{start_lat},{start_lng}",
        "destination": f"{end_lat},{end_lng}",
        "mode": "transit",
        "departure_time": str(dep_ts),
        "alternatives": "true",
        "key": GOOGLE_MAPS_API_KEY,
    }

    try:
        async with httpx.AsyncClient() as client:
            resp = await client.get(url, params=params, timeout=15)
            resp.raise_for_status()
            data = resp.json()

        if data.get("status") != "OK" or not data.get("routes"):
            logger.warning("Google Directions transit: status=%s", data.get("status"))
            return None

        groute = data["routes"][0]
        leg = groute["legs"][0]

        # Build polyline
        polyline_coords = _decode_polyline(groute["overview_polyline"]["points"])
        polyline_lnglat = [[pt[1], pt[0]] for pt in polyline_coords]

        # Parse steps with transit detail
        steps = []
        for step in leg.get("steps", []):
            step_info = {
                "instruction": step.get("html_instructions", "").replace("<b>", "").replace("</b>", "").replace("<div>", " ").replace("</div>", ""),
                "distance_text": step.get("distance", {}).get("text", ""),
                "distance_m": step.get("distance", {}).get("value", 0),
                "duration_text": step.get("duration", {}).get("text", ""),
                "duration_s": step.get("duration", {}).get("value", 0),
                "travel_mode": step.get("travel_mode", "WALKING"),
                "maneuver": step.get("maneuver", ""),
                "lat": step.get("start_location", {}).get("lat", 0),
                "lng": step.get("start_location", {}).get("lng", 0),
            }

            # Add transit details if present
            td = step.get("transit_details")
            if td:
                line = td.get("line", {})
                step_info["transit"] = {
                    "line_name": line.get("short_name") or line.get("name", ""),
                    "line_color": line.get("color", "#666"),
                    "vehicle_type": line.get("vehicle", {}).get("type", ""),
                    "vehicle_name": line.get("vehicle", {}).get("name", ""),
                    "departure_stop": td.get("departure_stop", {}).get("name", ""),
                    "arrival_stop": td.get("arrival_stop", {}).get("name", ""),
                    "num_stops": td.get("num_stops", 0),
                    "departure_time": td.get("departure_time", {}).get("text", ""),
                    "arrival_time": td.get("arrival_time", {}).get("text", ""),
                    "headsign": td.get("headsign", ""),
                }
            steps.append(step_info)

        result = {
            "duration_min": round(leg["duration"]["value"] / 60, 1),
            "distance_m": leg["distance"]["value"],
            "departure_time": leg.get("departure_time", {}).get("text", ""),
            "arrival_time": leg.get("arrival_time", {}).get("text", ""),
            "summary": groute.get("summary", ""),
            "polyline": polyline_lnglat,
            "steps": steps,
            "fare": groute.get("fare", {}).get("text", ""),
            "warnings": groute.get("warnings", []),
        }

        cache_set("directions_transit", cache_key, result)
        return result

    except Exception as e:
        logger.error("Google Directions transit error: %s", e)
        return None


def _decode_polyline(polyline_str: str) -> List[List[float]]:
    """Decode Google encoded polyline to [[lat, lng], ...]."""
    index, lat, lng = 0, 0, 0
    coordinates = []
    changes = {"lat": 0, "lng": 0}
    while index < len(polyline_str):
        for unit in ["lat", "lng"]:
            shift, result = 0, 0
            while True:
                byte = ord(polyline_str[index]) - 63
                index += 1
                result |= (byte & 0x1F) << shift
                shift += 5
                if byte < 0x20:
                    break
            changes[unit] = ~(result >> 1) if (result & 1) else (result >> 1)
        lat += changes["lat"]
        lng += changes["lng"]
        coordinates.append([lat / 100000.0, lng / 100000.0])
    return coordinates


def _classify_stop(tags: dict) -> str | None:
    """Classify transit stop type."""
    if tags.get("railway") in ("station", "halt"):
        return "rail_station"
    if tags.get("railway") == "tram_stop":
        return "tram_stop"
    if tags.get("highway") == "bus_stop" or tags.get("amenity") == "bus_station":
        return "bus_stop"
    if tags.get("public_transport") in ("stop_position", "platform"):
        if tags.get("bus") == "yes":
            return "bus_stop"
        if tags.get("train") == "yes" or tags.get("subway") == "yes":
            return "rail_station"
        if tags.get("tram") == "yes":
            return "tram_stop"
        return "bus_stop"
    return None


def _haversine(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    """Calculate distance in meters between two points."""
    R = 6371000
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlam = math.radians(lon2 - lon1)
    a = math.sin(dphi / 2) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(dlam / 2) ** 2
    return R * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))
