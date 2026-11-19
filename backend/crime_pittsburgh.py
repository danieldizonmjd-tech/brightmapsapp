"""Pittsburgh crime incidents via WPRDC Police Blotter (30-day rolling).

WPRDC's CKAN datastore exposes the Pittsburgh Bureau of Police Blotter as a public
resource. No API key required. Incidents include OFFENSES (text), CCR (incident id),
INCIDENTTIME, X (lng), Y (lat), HIERARCHYDESC.

Coverage is Pittsburgh city limits only; queries outside this bbox return an empty list.
"""
import logging
from typing import List, Dict, Optional, Tuple

import httpx
from cachetools import TTLCache

from backend.redis_store import RedisBackedTTLCache

logger = logging.getLogger("brightmaps.crime_pittsburgh")

# 30-day Pittsburgh Police Blotter resource id on WPRDC.
WPRDC_RESOURCE_ID = "1797ead8-8262-41cc-9099-cbc8a161924b"
WPRDC_URL = "https://data.wprdc.org/api/3/action/datastore_search"

_cache: TTLCache = RedisBackedTTLCache(
    maxsize=64,
    ttl=3600,
    namespace="crime_pittsburgh",
)

# Pittsburgh approximate bounding box (city limits + small buffer).
PGH_BBOX: Tuple[float, float, float, float] = (40.36, -80.10, 40.50, -79.85)  # (south, west, north, east)


def is_in_pittsburgh(south: float, west: float, north: float, east: float) -> bool:
    """Return True if the bbox overlaps Pittsburgh city limits."""
    return south < 40.50 and north > 40.36 and west < -79.85 and east > -80.10


def in_pittsburgh_point(lat: float, lng: float) -> bool:
    s, w, n, e = PGH_BBOX
    return s <= lat <= n and w <= lng <= e


# Severity mapping — Pittsburgh's HIERARCHYDESC field uses UCR-style categories.
_HIGH_SEVERITY_KEYWORDS = (
    "HOMICIDE", "MURDER", "ROBBERY", "RAPE", "AGGRAVATED ASSAULT", "KIDNAP",
)
_MEDIUM_SEVERITY_KEYWORDS = (
    "BURGLARY", "THEFT FROM VEHICLE", "AUTO THEFT", "MOTOR VEHICLE THEFT",
    "ASSAULT", "ARSON",
)


def _classify_severity(description: str) -> str:
    upper = (description or "").upper()
    for kw in _HIGH_SEVERITY_KEYWORDS:
        if kw in upper:
            return "high"
    for kw in _MEDIUM_SEVERITY_KEYWORDS:
        if kw in upper:
            return "medium"
    return "low"


async def fetch_pittsburgh_incidents(
    south: float, west: float, north: float, east: float, *, limit: int = 5000,
) -> List[Dict]:
    """Fetch Pittsburgh police-blotter incidents inside the bbox.

    Cached 1h by rounded bbox. Returns the same shape as Atlanta's
    `fetch_crime_incidents`: list of {lat, lng, type, severity, neighborhood, date}.
    """
    key = (round(south, 3), round(west, 3), round(north, 3), round(east, 3))
    if key in _cache:
        return _cache[key]
    if not is_in_pittsburgh(south, west, north, east):
        _cache[key] = []
        return []

    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            resp = await client.get(
                WPRDC_URL,
                params={"resource_id": WPRDC_RESOURCE_ID, "limit": limit},
            )
            resp.raise_for_status()
            records = resp.json().get("result", {}).get("records", [])
    except Exception as e:
        logger.warning("WPRDC fetch failed: %s", e)
        _cache[key] = []
        return []

    incidents: List[Dict] = []
    for r in records:
        try:
            lat = r.get("Y") or r.get("INCIDENTLATITUDE")
            lng = r.get("X") or r.get("INCIDENTLONGITUDE")
            if lat is None or lng is None:
                continue
            lat = float(lat)
            lng = float(lng)
        except (TypeError, ValueError):
            continue
        if not (south <= lat <= north and west <= lng <= east):
            continue
        description = (
            r.get("HIERARCHYDESC")
            or r.get("OFFENSES")
            or r.get("INCIDENTHIERARCHYDESC")
            or "Unknown"
        )
        incidents.append({
            "lat": lat,
            "lng": lng,
            "type": str(description).strip(),
            "severity": _classify_severity(str(description)),
            "neighborhood": r.get("INCIDENTNEIGHBORHOOD") or "",
            "date": r.get("INCIDENTTIME") or "",
        })

    _cache[key] = incidents
    return incidents
