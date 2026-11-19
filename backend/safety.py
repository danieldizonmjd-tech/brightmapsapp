"""Spatial crime data service — per-city dispatch.

Atlanta uses the COBRA dataset (ArcGIS FeatureServer); Pittsburgh uses the
WPRDC Police Blotter (public CKAN datastore). Bbox queries outside both city
limits return an empty list, which produces a neutral (1.0) safety score.
"""
import logging
import math
import time as _time
import httpx
from typing import List, Tuple, Optional
from cachetools import TTLCache
from backend.config import ATLANTA_CRIME_SOCRATA_URL, CRIME_CACHE_TTL, FBI_API_KEY
from backend.crime_pittsburgh import (
    is_in_pittsburgh,
    fetch_pittsburgh_incidents,
)
from backend.redis_store import RedisBackedTTLCache

logger = logging.getLogger("brightmaps.safety")

_crime_cache: TTLCache = RedisBackedTTLCache(
    maxsize=50,
    ttl=CRIME_CACHE_TTL,
    namespace="crime_safety",
)


def _cache_key(south: float, west: float, north: float, east: float) -> str:
    return f"{round(south, 3)},{round(west, 3)},{round(north, 3)},{round(east, 3)}"


def is_in_atlanta_metro(south: float, west: float, north: float, east: float) -> bool:
    """Return True if the bounding box overlaps the Atlanta metro area."""
    return south > 33.0 and north < 34.5 and west > -85.5 and east < -83.5


async def fetch_us_crime_score(lat: float, lng: float) -> Optional[float]:
    """
    Stub for a US-wide FBI UCR crime score lookup.
    Returns None when FBI_API_KEY is absent or when the stub has not been
    wired to a real ORI-code lookup yet.
    """
    if not FBI_API_KEY:
        return None
    # Placeholder — the FBI CDE API requires an ORI code for the jurisdiction.
    # Enhancement: resolve lat/lng → ORI via a mapping table, then call:
    #   https://api.usa.gov/crime/fbi/cde/arrest/offense/all/all?ori=<ORI>&from=2019&to=2022&API_KEY=<key>
    return None


async def fetch_crime_incidents(
    south: float, west: float, north: float, east: float
) -> List[dict]:
    """
    Fetch recent crime incidents for the bbox by dispatching to the city-specific source.

    Dispatch:
    - Pittsburgh bbox → WPRDC Police Blotter (30-day rolling).
    - Atlanta bbox → COBRA ArcGIS FeatureServer.
    - Anything else → [] (caller produces a neutral safety score).
    """
    key = _cache_key(south, west, north, east)
    cached = _crime_cache.get(key)
    if cached is not None:
        return cached

    if is_in_pittsburgh(south, west, north, east):
        incidents = await fetch_pittsburgh_incidents(south, west, north, east)
        _crime_cache[key] = incidents
        return incidents

    if not is_in_atlanta_metro(south, west, north, east):
        _crime_cache[key] = []
        return []

    # Query ArcGIS REST endpoint for crimes in bounding box
    # COBRA dataset uses x/y as lng/lat
    geometry = f"{west},{south},{east},{north}"
    params = {
        "where": "1=1",
        "geometry": geometry,
        "geometryType": "esriGeometryEnvelope",
        "inSR": "4326",
        "spatialRel": "esriSpatialRelIntersects",
        "outFields": "offense_id,rpt_date,occur_date,UC2_Literal,neighborhood,lng,lat",
        "outSR": "4326",
        "resultRecordCount": 2000,
        "orderByFields": "occur_date DESC",
        "f": "json",
    }

    try:
        async with httpx.AsyncClient() as client:
            resp = await client.get(ATLANTA_CRIME_SOCRATA_URL, params=params, timeout=15)
            resp.raise_for_status()
            data = resp.json()
    except Exception as e:
        logger.warning("Crime data fetch error: %s", e)
        return _crime_cache.get(key, [])

    incidents = []
    for feature in data.get("features", []):
        attrs = feature.get("attributes", {})
        geom = feature.get("geometry", {})
        if not geom:
            continue

        crime_type = (attrs.get("UC2_Literal") or "Unknown").strip()
        severity = _classify_severity(crime_type)

        incidents.append({
            "lat": geom.get("y", attrs.get("lat", 0)),
            "lng": geom.get("x", attrs.get("lng", 0)),
            "type": crime_type,
            "severity": severity,
            "neighborhood": attrs.get("neighborhood", ""),
            "date": attrs.get("occur_date", ""),
        })

    _crime_cache[key] = incidents

    return incidents


# ── Severity Classification ──────────────────────────────────────

HIGH_SEVERITY = {
    "HOMICIDE", "ROBBERY-COMMERCIAL", "ROBBERY-PEDESTRIAN", "ROBBERY-RESIDENCE",
    "AGG ASSAULT", "RAPE", "KIDNAPPING",
}
MEDIUM_SEVERITY = {
    "BURGLARY-RESIDENCE", "BURGLARY-NONRES", "AUTO THEFT",
    "LARCENY-FROM VEHICLE", "LARCENY-NON VEHICLE",
}


def _classify_severity(crime_type: str) -> str:
    upper = crime_type.upper()
    for pattern in HIGH_SEVERITY:
        if pattern in upper:
            return "high"
    for pattern in MEDIUM_SEVERITY:
        if pattern in upper:
            return "medium"
    return "low"


# ── Heatmap Grid Generation ─────────────────────────────────────

async def generate_crime_heatmap(
    south: float, west: float, north: float, east: float,
    grid_size: int = 20,
) -> dict:
    """
    Generate a crime heatmap grid for the given bounding box.
    Returns { grid: [[risk_level, ...], ...], bounds, incidents_count, hotspots }.
    Hotspots are the top-N cells with the highest risk.
    """
    incidents = await fetch_crime_incidents(south, west, north, east)

    lat_step = (north - south) / grid_size
    lng_step = (east - west) / grid_size

    # Initialize grid
    grid = [[0.0] * grid_size for _ in range(grid_size)]

    # Severity weights
    weights = {"high": 3.0, "medium": 1.5, "low": 0.5}

    for inc in incidents:
        row = int((inc["lat"] - south) / lat_step) if lat_step > 0 else 0
        col = int((inc["lng"] - west) / lng_step) if lng_step > 0 else 0
        row = max(0, min(grid_size - 1, row))
        col = max(0, min(grid_size - 1, col))
        grid[row][col] += weights.get(inc["severity"], 0.5)

    # Normalize to 0-1
    max_val = max(max(row) for row in grid) if incidents else 1.0
    if max_val > 0:
        grid = [[cell / max_val for cell in row] for row in grid]

    # Extract hotspots (cells with risk > 0.6)
    hotspots = []
    for r in range(grid_size):
        for c in range(grid_size):
            if grid[r][c] > 0.6:
                hotspots.append({
                    "lat": south + (r + 0.5) * lat_step,
                    "lng": west + (c + 0.5) * lng_step,
                    "risk": round(grid[r][c], 2),
                })

    return {
        "grid": grid,
        "grid_size": grid_size,
        "bounds": {"south": south, "west": west, "north": north, "east": east},
        "incidents_count": len(incidents),
        "hotspots": hotspots,
    }


# ── Route Safety Scoring ────────────────────────────────────────

async def score_path_safety(polyline: List[List[float]], safety_preference: float) -> float:
    """
    Score a route's safety by checking how many crime incidents are near the path.
    Returns 0.0 (most dangerous) to 1.0 (safest).
    """
    # If the user isn't weighting safety at all, skip the expensive fetch+score.
    if safety_preference <= 0:
        return 1.0

    if not polyline or len(polyline) < 2:
        return 1.0

    # Compute route bounding box with padding (~300m)
    lngs = [c[0] for c in polyline]
    lats = [c[1] for c in polyline]
    PAD = 0.003
    south, north = min(lats) - PAD, max(lats) + PAD
    west, east = min(lngs) - PAD, max(lngs) + PAD

    # Outside both Atlanta metro and Pittsburgh with no FBI key → conservative fallback
    # (0.85 rather than 1.0 to be honest that we have no data).
    if (
        not is_in_atlanta_metro(south, west, north, east)
        and not is_in_pittsburgh(south, west, north, east)
        and not FBI_API_KEY
    ):
        return 0.85

    incidents = await fetch_crime_incidents(south, west, north, east)
    if not incidents:
        return 1.0

    # Count incidents within proximity of the route (100m buffer)
    PROXIMITY_M = 100
    nearby_score = 0.0
    weights = {"high": 3.0, "medium": 1.5, "low": 0.5}

    # Sample every 5th point to reduce computation
    sample_points = polyline[::5] if len(polyline) > 10 else polyline

    for inc in incidents:
        for pt in sample_points:
            dist = _haversine(pt[1], pt[0], inc["lat"], inc["lng"])
            if dist < PROXIMITY_M:
                nearby_score += weights.get(inc["severity"], 0.5) * (1 - dist / PROXIMITY_M)
                break  # one hit per incident

    # Normalize: assume ~50 weighted incidents along a route is very dangerous
    risk = min(1.0, nearby_score / 50.0)
    safety = 1.0 - risk

    return safety


def score_path_safety_from_incidents(
    polyline: List[List[float]],
    safety_preference: float,
    incidents: List[dict],
) -> float:
    """
    Score route safety using an already-fetched incident list.

    This avoids one external ArcGIS request per candidate route. Callers should
    fetch incidents once for a covering bbox and reuse here.
    """
    if safety_preference <= 0:
        return 1.0
    if not polyline or len(polyline) < 2:
        return 1.0
    if not incidents:
        return 1.0

    lngs = [c[0] for c in polyline]
    lats = [c[1] for c in polyline]
    PAD = 0.003
    south, north = min(lats) - PAD, max(lats) + PAD
    west, east = min(lngs) - PAD, max(lngs) + PAD

    # Filter down to incidents that could plausibly influence this route.
    local = [
        inc for inc in incidents
        if (south <= inc.get("lat", 999) <= north) and (west <= inc.get("lng", 999) <= east)
    ]
    if not local:
        return 1.0

    PROXIMITY_M = 100
    nearby_score = 0.0
    weights = {"high": 3.0, "medium": 1.5, "low": 0.5}

    sample_points = polyline[::5] if len(polyline) > 10 else polyline

    for inc in local:
        inc_lat = inc.get("lat")
        inc_lng = inc.get("lng")
        if inc_lat is None or inc_lng is None:
            continue
        for pt in sample_points:
            dist = _haversine(pt[1], pt[0], inc_lat, inc_lng)
            if dist < PROXIMITY_M:
                nearby_score += weights.get(inc.get("severity", "low"), 0.5) * (1 - dist / PROXIMITY_M)
                break

    risk = min(1.0, nearby_score / 50.0)
    return 1.0 - risk


async def get_crime_points_for_map(
    south: float, west: float, north: float, east: float
) -> List[dict]:
    """
    Get individual crime points for map markers/heatmap display.
    Returns recent high+medium severity incidents as point data.
    """
    incidents = await fetch_crime_incidents(south, west, north, east)
    # Filter for display — only show high + medium severity
    display = [
        {
            "lat": inc["lat"],
            "lng": inc["lng"],
            "type": inc["type"],
            "severity": inc["severity"],
            "neighborhood": inc["neighborhood"],
        }
        for inc in incidents
        if inc["severity"] in ("high", "medium")
    ]
    return display


def _haversine(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    R = 6371000
    phi1, phi2 = math.radians(lat1), math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlam = math.radians(lon2 - lon1)
    a = math.sin(dphi / 2) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(dlam / 2) ** 2
    return R * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))
