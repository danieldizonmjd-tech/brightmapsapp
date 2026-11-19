"""Fetch tree canopy data from OpenStreetMap via Overpass API."""
import asyncio
import hashlib
import logging
import httpx
from typing import List
from cachetools import TTLCache

from backend.config import OVERPASS_URL
from backend.geoutil import route_corridor_poly_str
from backend.redis_store import async_get_json, async_set_json
from backend.spatial_queries import (
    fetch_tree_canopy_bbox_postgis,
    fetch_tree_canopy_corridor_postgis,
    should_use_postgis_for_bbox,
    should_use_postgis_for_polylines,
)

logger = logging.getLogger("brightmaps.trees")

OVERPASS_SERVERS = [
    OVERPASS_URL,
    "https://overpass.kumi.systems/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]

# Default canopy radius (meters) for a single tree with no spread tag
DEFAULT_TREE_RADIUS = 4.0

_tree_cache: TTLCache = TTLCache(maxsize=50, ttl=3600)


def _bbox_key(south: float, west: float, north: float, east: float) -> str:
    return f"{round(south,3)},{round(west,3)},{round(north,3)},{round(east,3)}"


async def _run_overpass_query(query: str) -> dict | None:
    """Execute an Overpass query against all mirrors; return the first success."""
    _timeout = httpx.Timeout(5.0, read=22.0)  # 5s connect, 22s read

    async def _fetch_one(server_url: str, client: httpx.AsyncClient):
        resp = await client.post(server_url, data={"data": query}, timeout=_timeout)
        resp.raise_for_status()
        return resp.json()

    data = None
    async with httpx.AsyncClient() as client:
        tasks = [asyncio.create_task(_fetch_one(url, client)) for url in OVERPASS_SERVERS]
        try:
            for fut in asyncio.as_completed(tasks, timeout=27):
                try:
                    data = await fut
                    return data
                except Exception as e:
                    logger.warning("Overpass tree query error: %s", e)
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


def _parse_trees(data: dict) -> List[dict]:
    """Extract tree and tree_row items from an Overpass JSON response."""
    nodes = {}
    for el in data.get("elements", []):
        if el["type"] == "node" and "lat" in el and "lon" in el:
            nodes[el["id"]] = (el["lon"], el["lat"])

    trees: List[dict] = []
    for el in data.get("elements", []):
        tags = el.get("tags", {})

        if el["type"] == "node" and tags.get("natural") == "tree":
            radius = DEFAULT_TREE_RADIUS
            if "diameter_crown" in tags:
                try:
                    radius = float(tags["diameter_crown"].replace("m", "").strip()) / 2
                except (ValueError, TypeError):
                    pass
            trees.append({
                "type": "tree",
                "lat": el["lat"],
                "lng": el["lon"],
                "radius": radius,
            })

        elif el["type"] == "way" and tags.get("natural") == "tree_row":
            coords = []
            for nid in el.get("nodes", []):
                if nid in nodes:
                    coords.append(list(nodes[nid]))
            if len(coords) >= 2:
                width = 6.0
                if "width" in tags:
                    try:
                        width = float(tags["width"].replace("m", "").strip())
                    except (ValueError, TypeError):
                        pass
                trees.append({
                    "type": "tree_row",
                    "coords": coords,
                    "width": width,
                })
        elif el["type"] == "way" and (
            tags.get("natural") == "wood"
            or tags.get("landuse") == "forest"
            or tags.get("leisure") == "park"
        ):
            coords = []
            for nid in el.get("nodes", []):
                if nid in nodes:
                    coords.append(list(nodes[nid]))
            if len(coords) >= 3:
                trees.append({
                    "type": "canopy_polygon",
                    "coords": coords,
                })
    return trees


async def fetch_tree_canopy(
    south: float, west: float, north: float, east: float
) -> List[dict]:
    """
    Fetch tree locations and tree rows from Overpass API for a bounding box.

    Returns list of dicts:
      - Point trees: { 'type': 'tree', 'lat': float, 'lng': float, 'radius': float }
      - Tree rows:   { 'type': 'tree_row', 'coords': [[lng, lat], ...], 'width': float }

    Used by the /shadow-map layer endpoint (viewport display). For route shadow
    scoring prefer ``fetch_tree_canopy_corridor``.
    """
    key = _bbox_key(south, west, north, east)
    if key in _tree_cache:
        return _tree_cache[key]
    redis_cached = await async_get_json("trees", key)
    if isinstance(redis_cached, list):
        _tree_cache[key] = redis_cached
        return redis_cached

    city = should_use_postgis_for_bbox(south, west, north, east)
    if city:
        trees = await fetch_tree_canopy_bbox_postgis(city, south, west, north, east)
        _tree_cache[key] = trees
        await async_set_json("trees", key, trees, 3600)
        logger.info("PostGIS tree canopy: %d items in bbox %.3f,%.3f-%.3f,%.3f", len(trees), south, west, north, east)
        return trees

    query = f"""
    [out:json][timeout:25];
    (
      node["natural"="tree"]({south},{west},{north},{east});
      way["natural"="tree_row"]({south},{west},{north},{east});
      way["natural"="wood"]({south},{west},{north},{east});
      way["landuse"="forest"]({south},{west},{north},{east});
      way["leisure"="park"]({south},{west},{north},{east});
    );
    out body;
    >;
    out skel qt;
    """

    data = await _run_overpass_query(query)
    if data is None:
        logger.error("All Overpass servers failed for tree canopy query")
        return []

    trees = _parse_trees(data)
    _tree_cache[key] = trees
    await async_set_json("trees", key, trees, 3600)
    logger.info("Tree canopy: %d items in bbox %.3f,%.3f-%.3f,%.3f", len(trees), south, west, north, east)
    return trees


async def fetch_tree_canopy_corridor(
    polylines: List[List],
    buffer_m: float = 120.0,
) -> List[dict]:
    """
    Fetch tree and tree-row data within a corridor around one or more route polylines.

    Uses an Overpass ``poly:`` filter so only trees near the actual route path are
    returned — far fewer results than the bounding-box approach for diagonal or
    long routes.

    Args:
        polylines: list of polylines, each a list of ``[lng, lat]`` pairs.
        buffer_m:  corridor half-width in metres (default 120 m).

    Returns list of dicts in the same format as ``fetch_tree_canopy``.
    """
    poly_str = route_corridor_poly_str(polylines, buffer_m=buffer_m)
    if not poly_str:
        return []

    key = "corridor:" + hashlib.md5(poly_str.encode()).hexdigest()[:16]
    if key in _tree_cache:
        return _tree_cache[key]
    redis_cached = await async_get_json("trees", key)
    if isinstance(redis_cached, list):
        _tree_cache[key] = redis_cached
        return redis_cached

    city = should_use_postgis_for_polylines(polylines)
    if city:
        trees = await fetch_tree_canopy_corridor_postgis(city, polylines, buffer_m=buffer_m)
        _tree_cache[key] = trees
        await async_set_json("trees", key, trees, 3600)
        logger.info("PostGIS tree canopy corridor: %d items for %d polylines", len(trees), len(polylines))
        return trees

    query = f"""
    [out:json][timeout:25];
    (
      node["natural"="tree"](poly:"{poly_str}");
      way["natural"="tree_row"](poly:"{poly_str}");
      way["natural"="wood"](poly:"{poly_str}");
      way["landuse"="forest"](poly:"{poly_str}");
      way["leisure"="park"](poly:"{poly_str}");
    );
    out body;
    >;
    out skel qt;
    """

    data = await _run_overpass_query(query)
    if data is None:
        logger.error("All Overpass servers failed for tree canopy corridor query")
        return []

    trees = _parse_trees(data)
    _tree_cache[key] = trees
    await async_set_json("trees", key, trees, 3600)
    logger.info("Tree canopy corridor: %d items for %d polylines", len(trees), len(polylines))
    return trees
