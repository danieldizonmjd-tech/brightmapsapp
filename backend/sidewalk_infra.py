"""Fetch confirmed pedestrian infrastructure from OpenStreetMap via Overpass API.

Design principle: only assert what OSM explicitly confirms.
- Returns ONLY features where OSM has explicit sidewalk/footway data.
- has_infra is always True on returned features (they are positive evidence).
- If no feature matches a route point, that means "no OSM data" — not "no sidewalk".
  The frontend renders no-data segments as neutral gray, not as danger.
"""
import logging
import asyncio
import httpx
from cachetools import TTLCache
from backend.config import OVERPASS_URL
from backend.redis_store import async_get_json, async_set_json
from backend.spatial_queries import fetch_pedestrian_infrastructure_postgis, should_use_postgis_for_bbox

logger = logging.getLogger("brightmaps.sidewalk_infra")

OVERPASS_SERVERS = [
    OVERPASS_URL,
    "https://overpass.kumi.systems/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]

_sidewalk_cache: TTLCache = TTLCache(maxsize=50, ttl=3600)


async def fetch_pedestrian_infrastructure(
    south: float, west: float, north: float, east: float
) -> dict:
    """
    Fetch confirmed pedestrian infrastructure from OSM for a bounding box.

    Returns GeoJSON FeatureCollection. Every returned feature represents
    confirmed, explicit OSM evidence of pedestrian infrastructure:
      properties.has_infra   — always True (positive indicators only)
      properties.infra_type  — 'footway' | 'pedestrian' | 'path' | 'steps' |
                                'living_street' | 'sidewalk'
    """
    key = f"{round(south, 3)},{round(west, 3)},{round(north, 3)},{round(east, 3)}"
    if key in _sidewalk_cache:
        return _sidewalk_cache[key]
    redis_cached = await async_get_json("sidewalk_infra", key)
    if isinstance(redis_cached, dict):
        _sidewalk_cache[key] = redis_cached
        return redis_cached

    city = should_use_postgis_for_bbox(south, west, north, east)
    if city:
        result = await fetch_pedestrian_infrastructure_postgis(city, south, west, north, east)
        _sidewalk_cache[key] = result
        await async_set_json("sidewalk_infra", key, result, 3600)
        logger.info(
            "PostGIS pedestrian infra fetched: %d confirmed features bbox %.3f,%.3f,%.3f,%.3f",
            len(result.get("features", [])), south, west, north, east,
        )
        return result

    # Query covers:
    #   1. Dedicated pedestrian geometry (separate ways in OSM)
    #   2. Roads that explicitly declare sidewalk presence via tags
    query = f"""
    [out:json][timeout:30];
    (
      way["highway"="footway"]({south},{west},{north},{east});
      way["highway"="pedestrian"]({south},{west},{north},{east});
      way["highway"="steps"]({south},{west},{north},{east});
      way["highway"="living_street"]({south},{west},{north},{east});
      way["highway"="path"]["foot"!="no"]["foot"!="private"]({south},{west},{north},{east});
      way["sidewalk"~"^(both|left|right|yes|separate)$"]({south},{west},{north},{east});
      way["sidewalk:left"~"^(yes|separate|raised)$"]({south},{west},{north},{east});
      way["sidewalk:right"~"^(yes|separate|raised)$"]({south},{west},{north},{east});
      way["sidewalk:both"~"^(yes|separate|raised)$"]({south},{west},{north},{east});
      way["footway"="sidewalk"]({south},{west},{north},{east});
    );
    out body;
    >;
    out skel qt;
    """

    async def _fetch_one(server_url: str, client: httpx.AsyncClient):
        resp = await client.post(server_url, data={"data": query}, timeout=30)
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
                    logger.warning("Overpass pedestrian infra error: %s", e)
                    continue
        except Exception:
            data = None
        finally:
            for t in tasks:
                if not t.done():
                    t.cancel()

    if data is None:
        logger.error("All Overpass servers failed for pedestrian infra query")
        return {"type": "FeatureCollection", "features": []}

    nodes: dict = {}
    for el in data.get("elements", []):
        if el["type"] == "node":
            nodes[el["id"]] = [el["lon"], el["lat"]]

    features = []
    for el in data.get("elements", []):
        if el["type"] != "way":
            continue
        tags = el.get("tags", {})
        coords = [nodes[nid] for nid in el.get("nodes", []) if nid in nodes]
        if len(coords) < 2:
            continue

        infra_type = _classify_pedestrian_infra(tags)
        if not infra_type:
            continue

        features.append({
            "type": "Feature",
            "geometry": {"type": "LineString", "coordinates": coords},
            "properties": {
                "has_infra": True,   # all returned features are confirmed positive
                "infra_type": infra_type,
                "surface": tags.get("surface", ""),
                "lit": tags.get("lit", ""),
                "name": tags.get("name", ""),
            },
        })

    result = {"type": "FeatureCollection", "features": features}
    _sidewalk_cache[key] = result
    await async_set_json("sidewalk_infra", key, result, 3600)
    logger.info(
        "Pedestrian infra fetched: %d confirmed features bbox %.3f,%.3f,%.3f,%.3f",
        len(features), south, west, north, east,
    )
    return result


_SIDEWALK_YES = frozenset(("yes", "separate", "raised", "both", "left", "right"))


def _classify_pedestrian_infra(tags: dict) -> str | None:
    """Return infra_type string if this way is confirmed pedestrian infrastructure, else None."""
    hw = tags.get("highway", "")

    if hw == "footway":
        return "footway"
    if hw == "pedestrian":
        return "pedestrian"
    if hw == "steps":
        return "steps"
    if hw == "living_street":
        return "living_street"
    if hw == "path":
        if tags.get("foot") not in ("no", "private"):
            return "path"

    # Roads with explicit sidewalk declarations
    sidewalk = tags.get("sidewalk", "").lower()
    if sidewalk in _SIDEWALK_YES:
        return "sidewalk"

    for compound_key in ("sidewalk:left", "sidewalk:right", "sidewalk:both"):
        if tags.get(compound_key, "").lower() in ("yes", "separate", "raised"):
            return "sidewalk"

    if tags.get("footway") == "sidewalk":
        return "sidewalk"

    return None
