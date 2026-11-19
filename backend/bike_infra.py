"""Fetch confirmed cycling infrastructure from OpenStreetMap via Overpass API.

Design principle: only assert what OSM explicitly confirms.
Returns only positive features (has_infra always True).
Segments with no matching feature = "no OSM data", not "no bike lane".
"""
import logging
import asyncio
import httpx
from cachetools import TTLCache
from backend.config import OVERPASS_URL
from backend.redis_store import async_get_json, async_set_json
from backend.spatial_queries import fetch_bike_infrastructure_postgis, should_use_postgis_for_bbox

logger = logging.getLogger("brightmaps.bike_infra")

OVERPASS_SERVERS = [
    OVERPASS_URL,
    "https://overpass.kumi.systems/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]

_bike_cache: TTLCache = TTLCache(maxsize=50, ttl=3600)


async def fetch_bike_infrastructure(
    south: float, west: float, north: float, east: float
) -> dict:
    """
    Fetch confirmed cycling infrastructure from OSM for a bounding box.

    Returns GeoJSON FeatureCollection of positive cycling features:
      properties.has_infra   — always True
      properties.infra_type  — 'protected_lane' | 'bike_lane' | 'shared_lane' |
                                'bike_trail' | 'bike_path' | 'shared_path'
    """
    key = f"{round(south, 3)},{round(west, 3)},{round(north, 3)},{round(east, 3)}"
    if key in _bike_cache:
        return _bike_cache[key]
    redis_cached = await async_get_json("bike_infra", key)
    if isinstance(redis_cached, dict):
        _bike_cache[key] = redis_cached
        return redis_cached

    city = should_use_postgis_for_bbox(south, west, north, east)
    if city:
        result = await fetch_bike_infrastructure_postgis(city, south, west, north, east)
        _bike_cache[key] = result
        await async_set_json("bike_infra", key, result, 3600)
        logger.info(
            "PostGIS bike infra fetched: %d confirmed features bbox %.3f,%.3f,%.3f,%.3f",
            len(result.get("features", [])), south, west, north, east,
        )
        return result

    query = f"""
    [out:json][timeout:30];
    (
      way["highway"="cycleway"]({south},{west},{north},{east});
      way["highway"="path"]["bicycle"="designated"]({south},{west},{north},{east});
      way["highway"="footway"]["bicycle"~"(yes|designated|permissive)"]({south},{west},{north},{east});
      way["cycleway"~"^(track|lane|shared_lane|buffered_lane|opposite_lane|shared)$"]({south},{west},{north},{east});
      way["cycleway:right"~"^(track|lane|buffered_lane)$"]({south},{west},{north},{east});
      way["cycleway:left"~"^(track|lane|buffered_lane)$"]({south},{west},{north},{east});
      way["cycleway:both"~"^(track|lane)$"]({south},{west},{north},{east});
      way["bicycle"="designated"]["highway"~"^(path|footway|track)$"]({south},{west},{north},{east});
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
                    logger.warning("Overpass bike infra error: %s", e)
                    continue
        except Exception:
            data = None
        finally:
            for t in tasks:
                if not t.done():
                    t.cancel()

    if data is None:
        logger.error("All Overpass servers failed for bike infra query")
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

        infra_type = _classify_bike_infra(tags)
        if not infra_type:
            continue

        features.append({
            "type": "Feature",
            "geometry": {"type": "LineString", "coordinates": coords},
            "properties": {
                "has_infra": True,
                "infra_type": infra_type,
                "name": tags.get("name", ""),
                "surface": tags.get("surface", ""),
                "lit": tags.get("lit", ""),
            },
        })

    result = {"type": "FeatureCollection", "features": features}
    _bike_cache[key] = result
    await async_set_json("bike_infra", key, result, 3600)
    logger.info(
        "Bike infra fetched: %d confirmed features bbox %.3f,%.3f,%.3f,%.3f",
        len(features), south, west, north, east,
    )
    return result


def _classify_bike_infra(tags: dict) -> str | None:
    """Return infra_type if this way is confirmed cycling infrastructure, else None."""
    hw = tags.get("highway", "")
    cycleway = tags.get("cycleway", "")
    cl = tags.get("cycleway:left", "")
    cr = tags.get("cycleway:right", "")
    cb = tags.get("cycleway:both", "")

    if hw == "cycleway":
        return "bike_trail"
    if hw == "path" and tags.get("bicycle") in ("designated", "yes"):
        return "bike_path"
    if hw == "footway" and tags.get("bicycle") in ("yes", "designated", "permissive"):
        return "shared_path"
    if hw == "track" and tags.get("bicycle") == "designated":
        return "bike_path"

    if cycleway in ("track",) or cl == "track" or cr == "track" or cb == "track":
        return "protected_lane"
    if cycleway in ("lane", "buffered_lane") or cl in ("lane", "buffered_lane") or cr in ("lane", "buffered_lane"):
        return "bike_lane"
    if cycleway in ("shared_lane", "shared", "opposite_lane") or cl in ("shared_lane", "shared") or cr in ("shared_lane", "shared"):
        return "shared_lane"

    return None
