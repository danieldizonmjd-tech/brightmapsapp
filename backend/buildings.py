"""Fetch building footprints from OpenStreetMap via Overpass API."""
import asyncio
import hashlib
import logging
import httpx
from typing import List
from cachetools import TTLCache
from backend.config import OVERPASS_URL, DEFAULT_BUILDING_HEIGHT, METERS_PER_LEVEL, BUILDING_CACHE_TTL
from backend.geoutil import route_corridor_poly_str
from backend.redis_store import async_get_json, async_set_json
from backend.spatial_queries import (
    fetch_buildings_bbox_postgis,
    fetch_buildings_corridor_postgis,
    should_use_postgis_for_bbox,
    should_use_postgis_for_polylines,
)

logger = logging.getLogger("brightmaps.buildings")

# Fallback Overpass servers
OVERPASS_SERVERS = [
    OVERPASS_URL,
    "https://overpass.kumi.systems/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]

_building_cache: TTLCache = TTLCache(maxsize=100, ttl=BUILDING_CACHE_TTL)


def _bbox_key(south: float, west: float, north: float, east: float) -> str:
    return f"{round(south,3)},{round(west,3)},{round(north,3)},{round(east,3)}"


async def _run_overpass_query(query: str) -> dict | None:
    """Execute an Overpass query against all mirrors; return the first success."""
    _timeout = httpx.Timeout(5.0, read=28.0)  # 5s connect, 28s read

    async def _fetch_one(server_url: str, client: httpx.AsyncClient):
        resp = await client.post(server_url, data={"data": query}, timeout=_timeout)
        resp.raise_for_status()
        return resp.json()

    data = None
    async with httpx.AsyncClient() as client:
        tasks = [asyncio.create_task(_fetch_one(url, client)) for url in OVERPASS_SERVERS]
        try:
            for fut in asyncio.as_completed(tasks, timeout=32):
                try:
                    data = await fut
                    break
                except Exception as e:
                    logger.warning(
                        "Overpass API error (%s): %s",
                        getattr(e, "request", None) and e.request.url, e,
                    )
                    continue
        except Exception:
            data = None
        finally:
            for t in tasks:
                if not t.done():
                    t.cancel()
            # Await all tasks so httpx client can close cleanly
            await asyncio.gather(*tasks, return_exceptions=True)

    return data


def _parse_buildings(data: dict) -> List[dict]:
    """Extract building footprints and heights from an Overpass JSON response."""
    nodes = {}
    for el in data.get("elements", []):
        if el["type"] == "node":
            nodes[el["id"]] = (el["lon"], el["lat"])

    buildings = []
    for el in data.get("elements", []):
        if el["type"] != "way":
            continue
        tags = el.get("tags", {})
        if "building" not in tags:
            continue

        coords = []
        for nid in el.get("nodes", []):
            if nid in nodes:
                coords.append(list(nodes[nid]))
        if len(coords) < 3:
            continue

        height = DEFAULT_BUILDING_HEIGHT
        if "height" in tags:
            try:
                height = float(tags["height"].replace("m", "").strip())
            except (ValueError, TypeError):
                pass
        elif "building:levels" in tags:
            try:
                height = int(tags["building:levels"]) * METERS_PER_LEVEL
            except (ValueError, TypeError):
                pass

        buildings.append({"footprint": coords, "height": height})

    return buildings


async def fetch_buildings(
    south: float, west: float, north: float, east: float
) -> List[dict]:
    """
    Fetch building footprints with heights from Overpass API for a bounding box.

    Returns list of dicts: { 'footprint': [[lng, lat], ...], 'height': float }

    Used by the /shadow-map layer endpoint (viewport display). For route shadow
    scoring prefer ``fetch_buildings_corridor`` which only fetches buildings
    within a tight corridor around the route path.
    """
    key = _bbox_key(south, west, north, east)
    if key in _building_cache:
        return _building_cache[key]
    redis_cached = await async_get_json("buildings", key)
    if isinstance(redis_cached, list):
        _building_cache[key] = redis_cached
        return redis_cached

    city = should_use_postgis_for_bbox(south, west, north, east)
    if city:
        buildings = await fetch_buildings_bbox_postgis(city, south, west, north, east)
        _building_cache[key] = buildings
        await async_set_json("buildings", key, buildings, BUILDING_CACHE_TTL)
        return buildings

    query = f"""
    [out:json][timeout:30];
    (
      way["building"]({south},{west},{north},{east});
    );
    out body;
    >;
    out skel qt;
    """

    data = await _run_overpass_query(query)
    if data is None:
        logger.error("All Overpass servers failed for buildings bbox query")
        return []

    buildings = _parse_buildings(data)
    _building_cache[key] = buildings
    await async_set_json("buildings", key, buildings, BUILDING_CACHE_TTL)
    return buildings


async def fetch_buildings_corridor(
    polylines: List[List],
    buffer_m: float = 120.0,
) -> List[dict]:
    """
    Fetch building footprints within a corridor around one or more route polylines.

    Uses an Overpass ``poly:`` filter instead of a bounding box, so only buildings
    physically near the route path are returned. For a diagonal route this can
    reduce the building count by 60–80 % versus the rectangular-bbox approach,
    making shadow geometry computation significantly faster.

    Args:
        polylines: list of polylines, each a list of ``[lng, lat]`` pairs.
        buffer_m:  corridor half-width in metres (default 120 m — wide enough to
                   catch buildings that cast shadows onto the route).

    Returns list of dicts: { 'footprint': [[lng, lat], ...], 'height': float }
    """
    poly_str = route_corridor_poly_str(polylines, buffer_m=buffer_m)
    if not poly_str:
        return []

    key = "corridor:" + hashlib.md5(poly_str.encode()).hexdigest()[:16]
    if key in _building_cache:
        return _building_cache[key]
    redis_cached = await async_get_json("buildings", key)
    if isinstance(redis_cached, list):
        _building_cache[key] = redis_cached
        return redis_cached

    city = should_use_postgis_for_polylines(polylines)
    if city:
        buildings = await fetch_buildings_corridor_postgis(city, polylines, buffer_m=buffer_m)
        _building_cache[key] = buildings
        await async_set_json("buildings", key, buildings, BUILDING_CACHE_TTL)
        logger.info("PostGIS buildings corridor: %d buildings for %d polylines", len(buildings), len(polylines))
        return buildings

    query = f"""
    [out:json][timeout:30];
    (
      way["building"](poly:"{poly_str}");
    );
    out body;
    >;
    out skel qt;
    """

    data = await _run_overpass_query(query)
    if data is None:
        logger.error("All Overpass servers failed for buildings corridor query")
        return []

    buildings = _parse_buildings(data)
    _building_cache[key] = buildings
    await async_set_json("buildings", key, buildings, BUILDING_CACHE_TTL)
    logger.info("Buildings corridor: %d buildings for %d polylines", len(buildings), len(polylines))
    return buildings
