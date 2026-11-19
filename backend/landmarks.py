"""Landmark-based navigation instructions.

Enhances turn-by-turn directions by looking up nearby Points of Interest
at each maneuver point. Uses Google Places API (cached) as primary source,
with Overpass API (OSM) as a free fallback.
"""
import logging
import asyncio
import hashlib
import httpx
from typing import List, Optional
from cachetools import TTLCache
from backend.api_tracker import APIProvider, track
from backend.config import GOOGLE_MAPS_API_KEY, OVERPASS_URL
from backend.google_cache import cache_get, cache_set
from backend.redis_store import RedisBackedTTLCache
from backend.spatial_queries import fetch_pois_near_point_postgis, should_use_postgis_for_point

logger = logging.getLogger("brightmaps.landmarks")

_landmark_cache: TTLCache = RedisBackedTTLCache(
    maxsize=500,
    ttl=3600,
    namespace="landmarks",
)

# POI types ranked by landmark quality (most distinctive first)
_LANDMARK_TYPE_PRIORITY = [
    "church", "mosque", "synagogue", "hindu_temple",
    "museum", "library", "hospital", "school", "university",
    "fire_station", "police", "post_office", "city_hall", "courthouse",
    "train_station", "subway_station", "bus_station",
    "gas_station", "bank",
    "shopping_mall", "department_store", "supermarket",
    "restaurant", "cafe", "bar",
    "pharmacy", "convenience_store", "store",
    "park", "stadium", "gym",
]
_LANDMARK_TYPE_RANK = {t: i for i, t in enumerate(_LANDMARK_TYPE_PRIORITY)}

_LANDMARK_RADIUS_M = 50  # search radius around each turn point

# Overpass QL query that fetches named POIs within a radius.
_OVERPASS_QUERY_TPL = """
[out:json][timeout:6];
(
  node(around:{radius},{lat},{lng})["name"]["amenity"];
  node(around:{radius},{lat},{lng})["name"]["shop"];
  node(around:{radius},{lat},{lng})["name"]["tourism"];
  node(around:{radius},{lat},{lng})["name"]["leisure"];
  way(around:{radius},{lat},{lng})["name"]["amenity"];
  way(around:{radius},{lat},{lng})["name"]["shop"];
);
out center 10;
"""

# Map OSM tags to our landmark type list for ranking
_OSM_TAG_TO_TYPE = {
    "place_of_worship": "church", "restaurant": "restaurant", "cafe": "cafe",
    "bar": "bar", "bank": "bank", "pharmacy": "pharmacy", "hospital": "hospital",
    "library": "library", "school": "school", "university": "university",
    "fire_station": "fire_station", "police": "police", "post_office": "post_office",
    "townhall": "city_hall", "courthouse": "courthouse", "bus_station": "bus_station",
    "fuel": "gas_station", "cinema": "museum", "theatre": "museum",
    "supermarket": "supermarket", "department_store": "department_store",
    "mall": "shopping_mall", "convenience": "convenience_store", "general": "store",
    "museum": "museum", "park": "park", "stadium": "stadium",
    "fitness_centre": "gym", "sports_centre": "gym",
    "station": "train_station", "subway_entrance": "subway_station",
}


def _cache_key(lat: float, lng: float) -> str:
    raw = f"{round(lat, 5)},{round(lng, 5)}"
    return hashlib.md5(raw.encode()).hexdigest()


def _rank_place(place: dict) -> int:
    """Lower score = better landmark. Ranks by type priority and name recognition."""
    types = place.get("types", [])
    fallback = len(_LANDMARK_TYPE_PRIORITY) + 1
    best = min((_LANDMARK_TYPE_RANK.get(t, fallback) for t in types), default=fallback)
    # Penalize generic/unnamed places
    name = place.get("name", "")
    if not name or len(name) < 3:
        best += 50
    return best


def _build_landmark_instruction(
    original_instruction: str,
    place_name: str,
    maneuver: str,
) -> str:
    """
    Generate a landmark-enhanced instruction.

    Examples:
      "Turn left" + "Starbucks" → "Turn left after Starbucks"
      "Continue straight" + "City Hall" → "Continue straight past City Hall"
      "Arrive" + anything → keep original (no landmark needed)
    """
    if not place_name:
        return original_instruction

    low = maneuver.lower() if maneuver else ""

    if "arrive" in low:
        return original_instruction
    if "depart" in low:
        return f"{original_instruction} — {place_name} is nearby"
    if "turn" in low or "fork" in low:
        return f"{original_instruction} after {place_name}"
    if "continue" in low or "new name" in low or "straight" in low:
        return f"{original_instruction} past {place_name}"
    if "roundabout" in low or "rotary" in low:
        return f"{original_instruction} near {place_name}"

    return f"{original_instruction} near {place_name}"


def _osm_types(element: dict) -> list:
    """Convert OSM tags to our internal type list for ranking."""
    tags = element.get("tags", {})
    types = []
    for key in ("amenity", "shop", "tourism", "leisure", "railway"):
        val = tags.get(key, "")
        mapped = _OSM_TAG_TO_TYPE.get(val)
        if mapped:
            types.append(mapped)
    if tags.get("amenity") == "place_of_worship":
        religion = tags.get("religion", "").lower()
        if "islam" in religion or "muslim" in religion:
            types.append("mosque")
        elif "judaism" in religion or "jewish" in religion:
            types.append("synagogue")
        elif "hindu" in religion:
            types.append("hindu_temple")
        else:
            types.append("church")
    return types if types else ["store"]


async def _fetch_nearby_place(
    lat: float,
    lng: float,
    client: httpx.AsyncClient,
) -> Optional[dict]:
    """Fetch the most distinctive nearby POI. Google Places (cached) → Overpass fallback."""
    key = _cache_key(lat, lng)
    cached = _landmark_cache.get(key)
    if cached is not None:
        return cached if cached else None

    # Try Overpass (OSM, free) first — excellent coverage in major cities.
    # Google Places is only used as a fallback to avoid per-call billing.
    place = await _fetch_overpass_nearby(lat, lng, client)
    if place:
        _landmark_cache[key] = place
        return place

    # Fallback to Google Places only when Overpass returns nothing.
    if GOOGLE_MAPS_API_KEY:
        place = await _fetch_google_nearby(lat, lng, client)
        if place:
            _landmark_cache[key] = place
            return place

    _landmark_cache[key] = {}
    return None


async def _fetch_google_nearby(
    lat: float,
    lng: float,
    client: httpx.AsyncClient,
) -> Optional[dict]:
    """Fetch nearby POI via Google Places Nearby Search (cached)."""
    google_cached = cache_get(
        "places_nearby",
        lat=round(lat, 5), lng=round(lng, 5), radius=_LANDMARK_RADIUS_M, purpose="landmark",
    )
    if google_cached is not None:
        track(APIProvider.CACHE_HIT, tier="system")
        return google_cached if google_cached else None

    url = "https://maps.googleapis.com/maps/api/place/nearbysearch/json"
    params = {
        "location": f"{lat},{lng}",
        "radius": _LANDMARK_RADIUS_M,
        "key": GOOGLE_MAPS_API_KEY,
    }
    try:
        track(APIProvider.GOOGLE_PLACES_NEARBY, tier="system")
        resp = await client.get(url, params=params, timeout=8)
        resp.raise_for_status()
        data = resp.json()
    except Exception as e:
        logger.warning("Google Places landmark error at (%.5f, %.5f): %s", lat, lng, e)
        return None

    results = data.get("results", [])
    if not results:
        cache_set("places_nearby", {}, lat=round(lat, 5), lng=round(lng, 5),
                  radius=_LANDMARK_RADIUS_M, purpose="landmark")
        return None

    # Pick the best-ranked result with a name
    best = None
    for r in results[:8]:
        name = r.get("name", "")
        if not name or len(name) < 3:
            continue
        types = r.get("types", [])
        place = {
            "name": name,
            "types": types,
            "lat": r.get("geometry", {}).get("location", {}).get("lat"),
            "lng": r.get("geometry", {}).get("location", {}).get("lng"),
        }
        if best is None or _rank_place(place) < _rank_place(best):
            best = place
    if best:
        cache_set("places_nearby", best, lat=round(lat, 5), lng=round(lng, 5),
                  radius=_LANDMARK_RADIUS_M, purpose="landmark")
    else:
        cache_set("places_nearby", {}, lat=round(lat, 5), lng=round(lng, 5),
                  radius=_LANDMARK_RADIUS_M, purpose="landmark")
    return best


async def _fetch_overpass_nearby(
    lat: float,
    lng: float,
    client: httpx.AsyncClient,
) -> Optional[dict]:
    """Fetch the most distinctive nearby POI from Overpass API (OSM fallback)."""
    city = should_use_postgis_for_point(lat, lng)
    if city:
        rows = await fetch_pois_near_point_postgis(city, lat, lng, _LANDMARK_RADIUS_M, limit=20)
        results = []
        for row in rows:
            tags = row.get("osm_tags") or {}
            if isinstance(tags, str):
                import json
                tags = json.loads(tags)
            name = row.get("name") or tags.get("name")
            if not name:
                continue
            element = {"tags": tags}
            results.append({
                "name": name,
                "types": _osm_types(element),
                "lat": row.get("lat"),
                "lng": row.get("lng"),
            })
        if not results:
            return None
        return sorted(results, key=_rank_place)[0]

    query = _OVERPASS_QUERY_TPL.format(
        radius=_LANDMARK_RADIUS_M,
        lat=lat,
        lng=lng,
    )

    try:
        resp = await client.post(
            OVERPASS_URL,
            data={"data": query},
            timeout=8,
        )
        resp.raise_for_status()
        data = resp.json()
    except Exception as e:
        logger.warning("Overpass landmark error at (%.5f, %.5f): %s", lat, lng, e)
        # Do NOT cache failures — allow retry on next request
        return None

    elements = data.get("elements", [])
    if not elements:
        return None

    # Normalize OSM elements and filter to named POIs
    results = []
    for elem in elements:
        tags = elem.get("tags", {})
        name = tags.get("name", "")
        if not name:
            continue
        e_lat = elem.get("lat") or elem.get("center", {}).get("lat")
        e_lng = elem.get("lon") or elem.get("center", {}).get("lon")
        results.append({
            "name": name,
            "types": _osm_types(elem),
            "lat": e_lat,
            "lng": e_lng,
        })

    if not results:
        return None

    # Rank and pick best landmark
    ranked = sorted(results, key=_rank_place)
    best = ranked[0]
    return best


_shared_client: Optional[httpx.AsyncClient] = None

def _get_shared_client() -> httpx.AsyncClient:
    global _shared_client
    if _shared_client is None or _shared_client.is_closed:
        _shared_client = httpx.AsyncClient(timeout=8, limits=httpx.Limits(max_connections=10))
    return _shared_client


async def enrich_steps_with_landmarks(
    directions_steps: List[dict],
    client: Optional[httpx.AsyncClient] = None,
) -> List[dict]:
    """
    Enrich direction steps with landmark-based instructions.

    Each step gets an additional `landmark_instruction` field.
    The original `instruction` is preserved as fallback.
    Steps without nearby landmarks keep `landmark_instruction = None`.
    """
    if not directions_steps:
        return directions_steps

    # Only enrich turn/maneuver points (skip depart/arrive and very short segments)
    enrichable = []
    for i, step in enumerate(directions_steps):
        maneuver = step.get("maneuver", "")
        if i == 0 or i == len(directions_steps) - 1:
            continue
        if (step.get("distance_m") or 0) < 15:
            continue
        enrichable.append((i, step))

    if not enrichable:
        return directions_steps

    sem = asyncio.Semaphore(8)
    http = client or _get_shared_client()

    async def _fetch(idx_step):
        idx, step = idx_step
        async with sem:
            place = await _fetch_nearby_place(
                step.get("lat", 0),
                step.get("lng", 0),
                http,
            )
            return idx, place

    results = await asyncio.gather(
        *[_fetch(item) for item in enrichable],
        return_exceptions=True,
    )

    # Apply landmark instructions
    enriched = [dict(s) for s in directions_steps]  # shallow copy each step
    for result in results:
        if isinstance(result, Exception):
            continue
        idx, place = result
        if not place or not place.get("name"):
            continue
        step = enriched[idx]
        step["landmark_instruction"] = _build_landmark_instruction(
            step.get("instruction", ""),
            place["name"],
            step.get("maneuver", ""),
        )
        step["landmark_name"] = place["name"]

    return enriched
