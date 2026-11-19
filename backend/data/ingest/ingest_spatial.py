"""Overpass-to-PostGIS ingest for BrightMaps spatial data."""
from __future__ import annotations

import argparse
import asyncio
import json
import logging
import math
import time
from collections.abc import Awaitable, Callable
from typing import Any

import httpx
from pyproj import Geod
from shapely import wkt as shapely_wkt
from shapely.geometry import LineString, MultiPolygon, Point, Polygon
from shapely.ops import unary_union
from sqlalchemy import text

from backend.config.cities import CITIES, CityConfig
from backend.data.ingest.ingest_db import ingest_session
from backend.pqs.crossings import classify_crossing_type

log = logging.getLogger(__name__)

OVERPASS_URL = "https://overpass-api.de/api/interpreter"
OVERPASS_DELAY_SECONDS = 1.0
OVERPASS_MAX_ATTEMPTS = 4

WAY_TAGS = [
    "highway", "surface", "bicycle", "footway", "access", "maxspeed",
    "lanes", "traffic_calming", "width", "name", "lit", "smoothness",
    "segregated", "cycleway",
]

BUILDING_SIMPLIFY_TOLERANCE_DEGREES = 0.000005
BUILDING_FORCE_TILE_DEPTH = 2
BUILDING_MAX_TILE_DEPTH = 5
MIN_BUILDING_AREA_M2 = 25.0
SKIP_BUILDING_TYPES = {
    "shed", "greenhouse", "barn", "stable", "sty", "slurry_tank",
    "storage_tank", "silo", "carport", "roof", "canopy",
    "tent", "kiosk", "toilets", "garbage_shed",
}
GEOD = Geod(ellps="WGS84")
BBox = tuple[float, float, float, float]  # south, west, north, east


def _bbox_query_parts(city: CityConfig) -> BBox:
    min_lon, min_lat, max_lon, max_lat = city.bbox
    return min_lat, min_lon, max_lat, max_lon


def _split_bbox(bbox: BBox) -> list[BBox]:
    south, west, north, east = bbox
    mid_lat = (south + north) / 2.0
    mid_lon = (west + east) / 2.0
    return [
        (south, west, mid_lat, mid_lon),
        (south, mid_lon, mid_lat, east),
        (mid_lat, west, north, mid_lon),
        (mid_lat, mid_lon, north, east),
    ]


def _merge_elements(payloads: list[dict[str, Any]]) -> list[dict[str, Any]]:
    merged: dict[tuple[str, int], dict[str, Any]] = {}
    for payload in payloads:
        for element in payload.get("elements") or []:
            raw_id = element.get("id")
            if raw_id is None:
                continue
            merged[(str(element.get("type") or "unknown"), int(raw_id))] = element
    return list(merged.values())


def _is_transient_overpass_error(exc: httpx.HTTPStatusError) -> bool:
    return exc.response.status_code in {502, 503, 504}


async def fetch_overpass(query: str) -> dict[str, Any]:
    headers = {
        "User-Agent": "BrightMaps/1.0 (spatial data ingest)",
        "Accept": "application/json",
    }
    async with httpx.AsyncClient(timeout=180.0) as client:
        for attempt in range(1, OVERPASS_MAX_ATTEMPTS + 1):
            await asyncio.sleep(OVERPASS_DELAY_SECONDS)
            try:
                response = await client.post(
                    OVERPASS_URL,
                    data={"data": query},
                    headers=headers,
                )
            except httpx.TransportError:
                if attempt >= OVERPASS_MAX_ATTEMPTS:
                    raise
                delay = min(15.0 * attempt, 60.0)
                log.warning(
                    "Overpass network error; retrying in %.0fs (%d/%d)",
                    delay,
                    attempt,
                    OVERPASS_MAX_ATTEMPTS,
                )
                await asyncio.sleep(delay)
                continue
            if response.status_code != 429:
                response.raise_for_status()
                return response.json()

            retry_after = response.headers.get("Retry-After")
            if retry_after and retry_after.isdigit():
                delay = min(float(retry_after), 120.0)
            else:
                delay = min(15.0 * attempt, 60.0)
            log.warning(
                "Overpass rate limited request; retrying in %.0fs (%d/%d)",
                delay,
                attempt,
                OVERPASS_MAX_ATTEMPTS,
            )
            await asyncio.sleep(delay)

        response.raise_for_status()
        return response.json()


async def _fetch_overpass_tiled(
    query_for_bbox: Callable[[BBox], str],
    bbox: BBox,
    *,
    label: str,
    depth: int = 0,
    max_depth: int = 3,
) -> dict[str, Any]:
    payloads: list[dict[str, Any]] = []
    for tile in _split_bbox(bbox):
        try:
            payloads.append(await fetch_overpass(query_for_bbox(tile)))
        except httpx.HTTPStatusError as exc:
            if not _is_transient_overpass_error(exc) or depth >= max_depth:
                raise
            log.warning(
                "%s tile fetch failed with %s; splitting deeper (%d/%d)",
                label,
                exc.response.status_code,
                depth + 1,
                max_depth,
            )
            payloads.append(
                await _fetch_overpass_tiled(
                    query_for_bbox,
                    tile,
                    label=label,
                    depth=depth + 1,
                    max_depth=max_depth,
                )
            )
    return {"elements": _merge_elements(payloads)}


async def _iter_overpass_tile_payloads(
    query_for_bbox: Callable[[BBox], str],
    bbox: BBox,
    *,
    label: str,
    depth: int = 0,
    max_depth: int = 3,
    min_depth: int = 0,
    split_on_empty: bool = False,
    skip_failed_at_max_depth: bool = False,
):
    if depth < min_depth:
        for tile in _split_bbox(bbox):
            async for payload in _iter_overpass_tile_payloads(
                query_for_bbox,
                tile,
                label=label,
                depth=depth + 1,
                max_depth=max_depth,
                min_depth=min_depth,
                split_on_empty=split_on_empty,
                skip_failed_at_max_depth=skip_failed_at_max_depth,
            ):
                yield payload
        return

    try:
        payload = await fetch_overpass(query_for_bbox(bbox))
        if payload.get("elements") or not split_on_empty or depth >= max_depth:
            yield payload
            return
        log.warning("%s tile returned no elements; splitting deeper (%d/%d)", label, depth + 1, max_depth)
    except httpx.HTTPStatusError as exc:
        if not _is_transient_overpass_error(exc):
            raise
        if depth >= max_depth:
            if skip_failed_at_max_depth:
                log.warning("%s tile failed at max depth with %s; skipping tile", label, exc.response.status_code)
                yield {"elements": []}
                return
            raise
        log.warning(
            "%s tile fetch failed with %s; splitting deeper (%d/%d)",
            label,
            exc.response.status_code,
            depth + 1,
            max_depth,
        )

    for tile in _split_bbox(bbox):
        async for payload in _iter_overpass_tile_payloads(
            query_for_bbox,
            tile,
            label=label,
            depth=depth + 1,
            max_depth=max_depth,
            min_depth=min_depth,
            split_on_empty=split_on_empty,
            skip_failed_at_max_depth=skip_failed_at_max_depth,
        ):
            yield payload


async def fetch_overpass_city(
    city: CityConfig,
    data_type: str,
    query_for_bbox: Callable[[BBox], str],
    *,
    split_on_empty: bool = False,
    max_depth: int = 5,
) -> dict[str, Any]:
    bbox = _bbox_query_parts(city)
    label = f"{city.slug} {data_type}"
    try:
        payload = await fetch_overpass(query_for_bbox(bbox))
        if payload.get("elements") or not split_on_empty:
            return payload
        log.warning("%s returned no elements; retrying with tiled bbox", label)
    except httpx.HTTPStatusError as exc:
        if not _is_transient_overpass_error(exc):
            raise
        log.warning("%s failed with %s; retrying with tiled bbox", label, exc.response.status_code)
    return await _fetch_overpass_tiled(query_for_bbox, bbox, label=label, max_depth=max_depth)


def nodes_to_linestring(nodes: list[dict[str, Any]]) -> str | None:
    coords = [(float(n["lon"]), float(n["lat"])) for n in nodes if "lon" in n and "lat" in n]
    if len(coords) < 2:
        return None
    return LineString(coords).wkt


def nodes_to_polygon(nodes: list[dict[str, Any]]) -> str | None:
    coords = [(float(n["lon"]), float(n["lat"])) for n in nodes if "lon" in n and "lat" in n]
    if len(coords) < 3:
        return None
    if coords[0] != coords[-1]:
        coords.append(coords[0])
    polygon = Polygon(coords)
    if not polygon.is_valid:
        polygon = polygon.buffer(0)
    if polygon.is_empty:
        return None
    return polygon.wkt


def _relation_polygon_wkt(element: dict[str, Any]) -> str | None:
    polygons: list[Polygon] = []
    for member in element.get("members") or []:
        if member.get("role") not in {"outer", ""}:
            continue
        coords = [
            (float(n["lon"]), float(n["lat"]))
            for n in member.get("geometry") or []
            if "lon" in n and "lat" in n
        ]
        if len(coords) < 3:
            continue
        if coords[0] != coords[-1]:
            coords.append(coords[0])
        poly = Polygon(coords)
        if not poly.is_valid:
            poly = poly.buffer(0)
        if not poly.is_empty:
            polygons.append(poly)
    if not polygons:
        return None
    merged = unary_union(polygons)
    if merged.is_empty:
        return None
    if isinstance(merged, Polygon):
        merged = MultiPolygon([merged])
    return merged.wkt


def polygon_wkt(element: dict[str, Any]) -> str | None:
    if element.get("type") == "relation":
        return _relation_polygon_wkt(element)
    return nodes_to_polygon(element.get("geometry") or [])


def point_wkt_from_element(element: dict[str, Any]) -> str | None:
    center = element.get("center") or {}
    lat = element.get("lat", center.get("lat"))
    lon = element.get("lon", center.get("lon"))
    if not isinstance(lat, (int, float)) or not isinstance(lon, (int, float)):
        geometry = element.get("geometry") or []
        if not geometry:
            return None
        lon = sum(float(n["lon"]) for n in geometry if "lon" in n) / len(geometry)
        lat = sum(float(n["lat"]) for n in geometry if "lat" in n) / len(geometry)
    return Point(float(lon), float(lat)).wkt


def element_pk(element: dict[str, Any]) -> int:
    raw_id = int(element.get("id") or 0)
    if element.get("type") == "node":
        return raw_id
    if element.get("type") == "way":
        return -raw_id
    return -(10_000_000_000 + raw_id)


BUILDING_TYPE_HEIGHT_ESTIMATES_M: dict[str, float] = {
    "house": 6.0,
    "detached": 6.0,
    "residential": 6.0,
    "semidetached_house": 6.0,
    "apartments": 12.0,
    "commercial": 9.0,
    "retail": 9.0,
    "office": 9.0,
    "industrial": 8.0,
    "warehouse": 8.0,
    "garage": 3.0,
    "garages": 3.0,
    "shed": 3.0,
    "carport": 3.0,
    "roof": 3.0,
    "skyscraper": 100.0,
    "tower": 100.0,
    "church": 12.0,
    "cathedral": 12.0,
}
DEFAULT_BUILDING_HEIGHT_M = 6.0


def estimate_building_height_m(building_tag: str | None) -> float:
    """Estimate a building's height from its OSM `building=*` type tag when
    no explicit height or level count is available. These are well-
    established community height heuristics (a house is roughly 2 stories,
    apartments run mid-rise, commercial/retail tends to be low-rise with a
    tall ground floor, etc.) rather than a single flat default applied to
    every building regardless of type — see the design doc for the measured
    22.3M-building dataset this replaces (65.9% previously defaulted to a
    flat 4.0m regardless of whether they were a house or a mid-rise
    apartment building)."""
    tag = (building_tag or "").strip().lower()
    return BUILDING_TYPE_HEIGHT_ESTIMATES_M.get(tag, DEFAULT_BUILDING_HEIGHT_M)


def extract_height_m(tags: dict[str, Any]) -> float:
    height_str = str(tags.get("height") or "").strip().lower()
    if height_str:
        try:
            height_val = float(height_str.replace("m", "").replace(" ", "").split(";")[0])
            return min(height_val, 500.0)
        except (ValueError, IndexError):
            pass

    levels_str = str(tags.get("building:levels") or "").strip()
    if levels_str:
        try:
            levels = float(levels_str.split(";")[0])
            return min(levels * 3.5, 500.0)
        except (ValueError, IndexError):
            pass

    return estimate_building_height_m(tags.get("building"))


def building_area_m2(wkt: str) -> float:
    try:
        geom = shapely_wkt.loads(wkt)
    except Exception:
        return 0.0
    if geom.is_empty:
        return 0.0
    try:
        return abs(GEOD.geometry_area_perimeter(geom)[0])
    except Exception:
        return 0.0


def parse_height_m(tags: dict[str, Any]) -> float:
    try:
        return extract_height_m(tags)
    except Exception:
        pass
    return 4.0


def parse_float_tag(value: Any) -> float | None:
    if value is None:
        return None
    cleaned = str(value).lower().replace("m", "").strip()
    try:
        return float(cleaned.split()[0])
    except (ValueError, IndexError):
        return None


async def _execute_many(
    sql: str,
    rows: list[dict[str, Any]],
    *,
    dry_run: bool,
    batch_size: int = 5000,
) -> int:
    if dry_run or not rows:
        return len(rows)
    total = 0
    for offset in range(0, len(rows), batch_size):
        batch = rows[offset : offset + batch_size]
        async with ingest_session() as session:
            await session.execute(text(sql), batch)
        total += len(batch)
        log.info("Committed %d/%d rows", total, len(rows))
    return len(rows)


async def ingest_ways(city_slug: str, *, dry_run: bool = False) -> int:
    city = CITIES[city_slug]

    def query_for_bbox(bbox: BBox) -> str:
        south, west, north, east = bbox
        return f"""
        [out:json][timeout:120][bbox:{south},{west},{north},{east}];
        (
          way["highway"~"^(footway|path|cycleway|track|residential|tertiary|secondary|primary|trunk|living_street|service|pedestrian|steps|unclassified)$"];
        );
        out body geom;
        """

    payload = await fetch_overpass_city(city, "ways", query_for_bbox)
    rows = []
    for element in payload.get("elements") or []:
        if element.get("type") != "way":
            continue
        wkt = nodes_to_linestring(element.get("geometry") or [])
        if not wkt:
            continue
        tags = element.get("tags") or {}
        row = {"id": int(element["id"]), "wkt": wkt, "city": city_slug, "osm_tags": json.dumps(tags)}
        for tag in WAY_TAGS:
            row[tag.replace(":", "_")] = tags.get(tag)
        row["lanes"] = int(tags["lanes"]) if str(tags.get("lanes") or "").isdigit() else None
        rows.append(row)
    sql = """
    INSERT INTO osm_ways (
      id, geom, highway, surface, bicycle, footway, access, maxspeed, lanes,
      traffic_calming, width, name, lit, smoothness, segregated, cycleway,
      osm_tags, city, ingested_at, updated_at
    )
    VALUES (
      :id, ST_GeomFromText(:wkt, 4326), :highway, :surface, :bicycle, :footway,
      :access, :maxspeed, :lanes, :traffic_calming, :width, :name, :lit,
      :smoothness, :segregated, :cycleway, CAST(:osm_tags AS jsonb), :city, NOW(), NOW()
    )
    ON CONFLICT (id) DO UPDATE SET
      geom = EXCLUDED.geom, highway = EXCLUDED.highway, surface = EXCLUDED.surface,
      bicycle = EXCLUDED.bicycle, footway = EXCLUDED.footway, access = EXCLUDED.access,
      maxspeed = EXCLUDED.maxspeed, lanes = EXCLUDED.lanes,
      traffic_calming = EXCLUDED.traffic_calming, width = EXCLUDED.width,
      name = EXCLUDED.name, lit = EXCLUDED.lit, smoothness = EXCLUDED.smoothness,
      segregated = EXCLUDED.segregated, cycleway = EXCLUDED.cycleway,
      osm_tags = EXCLUDED.osm_tags, city = EXCLUDED.city, updated_at = NOW()
    """
    return await _execute_many(sql, rows, dry_run=dry_run, batch_size=5000)


async def ingest_parks(city_slug: str, *, dry_run: bool = False) -> int:
    city = CITIES[city_slug]

    def query_for_bbox(bbox: BBox) -> str:
        south, west, north, east = bbox
        return f"""
        [out:json][timeout:120][bbox:{south},{west},{north},{east}];
        (
          way["leisure"~"^(park|nature_reserve|garden)$"]["access"!="private"];
          relation["leisure"~"^(park|nature_reserve|garden)$"]["access"!="private"];
          way["boundary"="national_park"];
          relation["boundary"="national_park"];
        );
        out body geom;
        """

    payload = await fetch_overpass_city(city, "parks", query_for_bbox)
    rows = []
    for element in payload.get("elements") or []:
        wkt = polygon_wkt(element)
        if not wkt:
            continue
        tags = element.get("tags") or {}
        rows.append({
            "id": element_pk(element),
            "wkt": wkt,
            "name": tags.get("name"),
            "leisure": tags.get("leisure"),
            "boundary": tags.get("boundary"),
            "access": tags.get("access"),
            "city": city_slug,
        })
    sql = """
    INSERT INTO park_polygons (id, geom, name, leisure, boundary, access, area_m2, city, ingested_at)
    VALUES (
      :id, ST_Multi(ST_GeomFromText(:wkt, 4326)), :name, :leisure, :boundary,
      :access, ST_Area(ST_GeomFromText(:wkt, 4326)::geography), :city, NOW()
    )
    ON CONFLICT (id) DO UPDATE SET
      geom = EXCLUDED.geom, name = EXCLUDED.name, leisure = EXCLUDED.leisure,
      boundary = EXCLUDED.boundary, access = EXCLUDED.access,
      area_m2 = EXCLUDED.area_m2, city = EXCLUDED.city, ingested_at = NOW()
    """
    return await _execute_many(sql, rows, dry_run=dry_run)


async def ingest_waterways(city_slug: str, *, dry_run: bool = False) -> int:
    city = CITIES[city_slug]

    def query_for_bbox(bbox: BBox) -> str:
        south, west, north, east = bbox
        return f"""
        [out:json][timeout:120][bbox:{south},{west},{north},{east}];
        (
          way["waterway"~"^(river|canal|stream)$"];
          way["natural"="water"]["water"~"^(lake|pond|reservoir)$"];
          relation["natural"="water"]["water"~"^(lake|reservoir)$"];
        );
        out body geom;
        """

    payload = await fetch_overpass_city(city, "waterways", query_for_bbox, split_on_empty=True)
    rows = []
    for element in payload.get("elements") or []:
        tags = element.get("tags") or {}
        wkt = polygon_wkt(element) if tags.get("natural") == "water" else nodes_to_linestring(element.get("geometry") or [])
        if not wkt:
            continue
        rows.append({
            "id": element_pk(element),
            "wkt": wkt,
            "name": tags.get("name"),
            "waterway": tags.get("waterway"),
            "natural_type": tags.get("natural"),
            "water": tags.get("water"),
            "width_m": parse_float_tag(tags.get("width")),
            "city": city_slug,
        })
    sql = """
    INSERT INTO waterways (id, geom, name, waterway, natural_type, water, width_m, area_m2, city, ingested_at)
    VALUES (
      :id, ST_GeomFromText(:wkt, 4326), :name, :waterway, :natural_type, :water, :width_m,
      CASE WHEN GeometryType(ST_GeomFromText(:wkt, 4326)) IN ('POLYGON','MULTIPOLYGON')
           THEN ST_Area(ST_GeomFromText(:wkt, 4326)::geography) ELSE NULL END,
      :city, NOW()
    )
    ON CONFLICT (id) DO UPDATE SET
      geom = EXCLUDED.geom, name = EXCLUDED.name, waterway = EXCLUDED.waterway,
      natural_type = EXCLUDED.natural_type, water = EXCLUDED.water, width_m = EXCLUDED.width_m,
      area_m2 = EXCLUDED.area_m2, city = EXCLUDED.city, ingested_at = NOW()
    """
    return await _execute_many(sql, rows, dry_run=dry_run)


async def ingest_buildings(city_slug: str, *, dry_run: bool = False, optimize: bool = True) -> int:
    city = CITIES[city_slug]

    def query_for_bbox(bbox: BBox) -> str:
        south, west, north, east = bbox
        return f"""
        [out:json][timeout:120][bbox:{south},{west},{north},{east}];
        (
          way["building"]["building"!="no"];
          relation["building"]["building"!="no"];
        );
        out body geom;
        """

    def rows_from_elements(elements: list[dict[str, Any]], seen_ids: set[int]) -> list[dict[str, Any]]:
        rows = []
        for element in elements:
            pk = element_pk(element)
            if pk in seen_ids:
                continue
            tags = element.get("tags") or {}
            building_tag = str(tags.get("building") or "yes").lower()
            if optimize and building_tag in SKIP_BUILDING_TYPES:
                continue

            wkt = polygon_wkt(element)
            if not wkt:
                continue
            if optimize and building_area_m2(wkt) < MIN_BUILDING_AREA_M2:
                continue

            seen_ids.add(pk)
            rows.append({
                "id": pk,
                "wkt": wkt,
                "height_m": extract_height_m(tags),
                "building": building_tag,
                "osm_tags": json.dumps(tags),
                "city": city_slug,
            })
        return rows

    geom_expression = (
        "ST_GeometryN(ST_Multi(ST_SimplifyPreserveTopology(ST_MakeValid(ST_GeomFromText(:wkt, 4326)), "
        f"{BUILDING_SIMPLIFY_TOLERANCE_DEGREES})), 1)"
        if optimize
        else "ST_GeometryN(ST_Multi(ST_GeomFromText(:wkt, 4326)), 1)"
    )
    sql = """
    INSERT INTO buildings (id, geom, height_m, confidence, source, building, osm_tags, city, updated_at)
    VALUES (
      :id, {geom_expression}, :height_m, 0.65, 'osm', :building,
      CAST(:osm_tags AS jsonb), :city, NOW()
    )
    ON CONFLICT (id) DO UPDATE SET
      geom = EXCLUDED.geom, height_m = EXCLUDED.height_m, building = EXCLUDED.building,
      osm_tags = EXCLUDED.osm_tags, city = EXCLUDED.city, updated_at = NOW()
    """.format(geom_expression=geom_expression)

    total = 0
    seen_ids: set[int] = set()
    label = f"{city.slug} buildings"
    async for payload in _iter_overpass_tile_payloads(
        query_for_bbox,
        _bbox_query_parts(city),
        label=label,
        max_depth=BUILDING_MAX_TILE_DEPTH,
        min_depth=BUILDING_FORCE_TILE_DEPTH,
        split_on_empty=False,
        skip_failed_at_max_depth=True,
    ):
        rows = rows_from_elements(payload.get("elements") or [], seen_ids)
        total += await _execute_many(sql, rows, dry_run=dry_run)
        log.info("%s: processed tile with %d rows (%d total)", label, len(rows), total)
    return total


async def ingest_trees(city_slug: str, *, dry_run: bool = False) -> int:
    city = CITIES[city_slug]
    label = f"{city.slug} trees"

    def query_for_bbox(bbox: BBox) -> str:
        south, west, north, east = bbox
        return f"""
        [out:json][timeout:120][bbox:{south},{west},{north},{east}];
        (
          node["natural"="tree"];
          way["natural"="tree_row"];
        );
        out body geom;
        """

    def rows_from_elements(elements: Iterable[dict[str, Any]], seen_ids: set[int]) -> list[dict[str, Any]]:
        rows = []
        for element in elements:
            element_id = element_pk(element)
            if element_id in seen_ids:
                continue
            tags = element.get("tags") or {}
            wkt = point_wkt_from_element(element)
            if not wkt:
                continue
            seen_ids.add(element_id)
            crown = parse_float_tag(tags.get("diameter_crown"))
            rows.append({
                "id": element_id,
                "wkt": wkt,
                "crown_radius_m": max(1.0, (crown / 2.0) if crown else 4.5),
                "height_m": parse_float_tag(tags.get("height")),
                "leaf_type": tags.get("leaf_type"),
                "is_deciduous": str(tags.get("leaf_cycle") or "").lower() == "deciduous" if tags.get("leaf_cycle") else None,
                "osm_tags": json.dumps(tags),
                "city": city_slug,
            })
        return rows

    sql = """
    INSERT INTO osm_trees (id, geom, crown_radius_m, height_m, leaf_type, is_deciduous, osm_tags, city, updated_at)
    VALUES (
      :id, ST_GeomFromText(:wkt, 4326), :crown_radius_m, :height_m, :leaf_type,
      :is_deciduous, CAST(:osm_tags AS jsonb), :city, NOW()
    )
    ON CONFLICT (id) DO UPDATE SET
      geom = EXCLUDED.geom, crown_radius_m = EXCLUDED.crown_radius_m,
      height_m = EXCLUDED.height_m, leaf_type = EXCLUDED.leaf_type,
      is_deciduous = EXCLUDED.is_deciduous, osm_tags = EXCLUDED.osm_tags,
      city = EXCLUDED.city, updated_at = NOW()
    """
    total = 0
    seen_ids: set[int] = set()
    async for payload in _iter_overpass_tile_payloads(
        query_for_bbox,
        _bbox_query_parts(city),
        label=label,
        max_depth=5,
        split_on_empty=True,
        skip_failed_at_max_depth=True,
    ):
        rows = rows_from_elements(payload.get("elements") or [], seen_ids)
        total += await _execute_many(sql, rows, dry_run=dry_run)
        log.info("%s: processed tile with %d rows (%d total)", label, len(rows), total)
    return total


async def ingest_heritage(city_slug: str, *, dry_run: bool = False) -> int:
    city = CITIES[city_slug]
    label = f"{city.slug} heritage"

    def query_for_bbox(bbox: BBox) -> str:
        south, west, north, east = bbox
        return f"""
        [out:json][timeout:120][bbox:{south},{west},{north},{east}];
        (
          node["historic"];
          node["tourism"~"^(museum|gallery|artwork|heritage|attraction)$"];
          node["amenity"="place_of_worship"]["historic"];
        );
        out body geom;
        """

    def rows_from_elements(elements: Iterable[dict[str, Any]], seen_ids: set[int]) -> list[dict[str, Any]]:
        rows = []
        for element in elements:
            element_id = element_pk(element)
            if element_id in seen_ids:
                continue
            wkt = point_wkt_from_element(element)
            if not wkt:
                continue
            seen_ids.add(element_id)
            tags = element.get("tags") or {}
            rows.append({
                "id": element_id,
                "wkt": wkt,
                "name": tags.get("name"),
                "historic": tags.get("historic"),
                "tourism": tags.get("tourism"),
                "amenity": tags.get("amenity"),
                "heritage": tags.get("heritage"),
                "city": city_slug,
            })
        return rows

    sql = """
    INSERT INTO heritage_pois (id, geom, name, historic, tourism, amenity, heritage, city, ingested_at)
    VALUES (:id, ST_GeomFromText(:wkt, 4326), :name, :historic, :tourism, :amenity, :heritage, :city, NOW())
    ON CONFLICT (id) DO UPDATE SET
      geom = EXCLUDED.geom, name = EXCLUDED.name, historic = EXCLUDED.historic,
      tourism = EXCLUDED.tourism, amenity = EXCLUDED.amenity, heritage = EXCLUDED.heritage,
      city = EXCLUDED.city, ingested_at = NOW()
    """
    total = 0
    seen_ids: set[int] = set()
    async for payload in _iter_overpass_tile_payloads(
        query_for_bbox,
        _bbox_query_parts(city),
        label=label,
        max_depth=5,
        split_on_empty=True,
        skip_failed_at_max_depth=True,
    ):
        rows = rows_from_elements(payload.get("elements") or [], seen_ids)
        total += await _execute_many(sql, rows, dry_run=dry_run)
        log.info("%s: processed tile with %d rows (%d total)", label, len(rows), total)
    return total


def crossing_row_from_element(element: dict[str, Any], *, city_slug: str) -> dict[str, Any] | None:
    """Pure transform: one Overpass node element -> one crossings table row,
    or None if the element has no usable coordinates. Extracted as a
    top-level function (unlike ingest_pois's inline closure) specifically so
    it's unit-testable without a live Overpass/DB round-trip."""
    wkt = point_wkt_from_element(element)
    if not wkt:
        return None
    tags = element.get("tags") or {}
    return {
        "id": element_pk(element),
        "wkt": wkt,
        "crossing_type": classify_crossing_type(tags),
        "osm_tags": json.dumps(tags),
        "city": city_slug,
    }


async def ingest_crossings(city_slug: str, *, dry_run: bool = False) -> int:
    """Crossing nodes (highway=crossing) for the min-not-averaged PQS
    severity-cap rule. parent_road_class is resolved with a correlated
    PostGIS subquery against the already-ingested osm_ways table (worst
    motorized class within 15m), not in Python — avoids a second full
    ways fetch per city. See docs/superpowers/specs/
    2026-08-03-path-quality-score-design.md §3.1.

    WARNING — ordering dependency: this must run AFTER ingest_ways() for
    the same city. The parent_road_class subquery reads from osm_ways, so
    if that city's ways haven't been ingested yet, every crossing row is
    inserted with parent_road_class = NULL. This is silent, not an error.
    It self-heals on a later re-run (ON CONFLICT DO UPDATE) once ways
    exist, but only if someone notices and re-runs crossings — nothing
    flags the NULLs automatically. backend/scripts/run_ingest.py's
    INGEST_ORDER enforces "ways" immediately before "crossings"; preserve
    that order if you touch it."""
    city = CITIES[city_slug]
    label = f"{city.slug} crossings"

    def query_for_bbox(bbox: BBox) -> str:
        south, west, north, east = bbox
        return f"""
        [out:json][timeout:120][bbox:{south},{west},{north},{east}];
        (
          node["highway"="crossing"];
        );
        out body;
        """

    def rows_from_elements(elements: Iterable[dict[str, Any]], seen_ids: set[int]) -> list[dict[str, Any]]:
        rows = []
        for element in elements:
            element_id = element_pk(element)
            if element_id in seen_ids:
                continue
            row = crossing_row_from_element(element, city_slug=city_slug)
            if not row:
                continue
            seen_ids.add(element_id)
            rows.append(row)
        return rows

    sql = """
    INSERT INTO crossings (id, geom, crossing_type, parent_road_class, osm_tags, city, ingested_at, updated_at)
    VALUES (
      :id, ST_GeomFromText(:wkt, 4326), :crossing_type,
      (
        SELECT w.highway FROM osm_ways w
        WHERE w.city = :city
          AND ST_DWithin(w.geom::geography, ST_GeomFromText(:wkt, 4326)::geography, 15)
          AND w.highway IN ('primary', 'trunk', 'secondary', 'tertiary', 'unclassified', 'residential', 'service')
        ORDER BY CASE w.highway
          WHEN 'trunk' THEN 1 WHEN 'primary' THEN 2 WHEN 'secondary' THEN 3
          WHEN 'tertiary' THEN 4 WHEN 'unclassified' THEN 5
          WHEN 'residential' THEN 6 WHEN 'service' THEN 7 ELSE 8 END
        LIMIT 1
      ),
      CAST(:osm_tags AS jsonb), :city, NOW(), NOW()
    )
    ON CONFLICT (id) DO UPDATE SET
      geom = EXCLUDED.geom, crossing_type = EXCLUDED.crossing_type,
      parent_road_class = EXCLUDED.parent_road_class, osm_tags = EXCLUDED.osm_tags,
      city = EXCLUDED.city, updated_at = NOW()
    """
    total = 0
    seen_ids: set[int] = set()
    async for payload in _iter_overpass_tile_payloads(
        query_for_bbox,
        _bbox_query_parts(city),
        label=label,
        max_depth=5,
        split_on_empty=True,
        skip_failed_at_max_depth=True,
    ):
        rows = rows_from_elements(payload.get("elements") or [], seen_ids)
        total += await _execute_many(sql, rows, dry_run=dry_run)
        log.info("%s: processed tile with %d rows (%d total)", label, len(rows), total)
    return total


async def ingest_pois(city_slug: str, *, dry_run: bool = False) -> int:
    city = CITIES[city_slug]
    label = f"{city.slug} pois"

    def query_for_bbox(bbox: BBox) -> str:
        south, west, north, east = bbox
        return f"""
        [out:json][timeout:120][bbox:{south},{west},{north},{east}];
        (
          node["amenity"~"^(bench|drinking_water|toilets|shelter|cafe|restaurant|fast_food|library|community_center|bus_station)$"];
          way["amenity"~"^(bench|drinking_water|toilets|shelter|cafe|restaurant|fast_food|library|community_center|bus_station)$"];
          relation["amenity"~"^(toilets|shelter|cafe|restaurant|fast_food|library|community_center|bus_station)$"];
          node["highway"="bus_stop"];
          node["railway"~"^(station|halt|tram_stop)$"];
          node["public_transport"~"^(stop_position|platform|station)$"];
          node["tourism"~"^(picnic_site|visitor_center|attraction)$"];
        );
        out center;
        """

    def rows_from_elements(elements: Iterable[dict[str, Any]], seen_ids: set[int]) -> list[dict[str, Any]]:
        rows = []
        for element in elements:
            element_id = element_pk(element)
            if element_id in seen_ids:
                continue
            wkt = point_wkt_from_element(element)
            if not wkt:
                continue
            seen_ids.add(element_id)
            tags = element.get("tags") or {}
            rows.append({
                "id": element_id,
                "wkt": wkt,
                "name": tags.get("name"),
                "amenity": tags.get("amenity"),
                "tourism": tags.get("tourism"),
                "historic": tags.get("historic"),
                "osm_tags": json.dumps(tags),
                "city": city_slug,
            })
        return rows

    sql = """
    INSERT INTO pois (id, geom, name, amenity, tourism, historic, city, osm_tags, ingested_at)
    VALUES (
      :id, ST_GeomFromText(:wkt, 4326), :name, :amenity, :tourism, :historic,
      :city, CAST(:osm_tags AS jsonb), NOW()
    )
    ON CONFLICT (id) DO UPDATE SET
      geom = EXCLUDED.geom, name = EXCLUDED.name, amenity = EXCLUDED.amenity,
      tourism = EXCLUDED.tourism, historic = EXCLUDED.historic, city = EXCLUDED.city,
      osm_tags = EXCLUDED.osm_tags, ingested_at = NOW()
    """
    total = 0
    seen_ids: set[int] = set()
    async for payload in _iter_overpass_tile_payloads(
        query_for_bbox,
        _bbox_query_parts(city),
        label=label,
        max_depth=5,
        split_on_empty=True,
        skip_failed_at_max_depth=True,
    ):
        rows = rows_from_elements(payload.get("elements") or [], seen_ids)
        total += await _execute_many(sql, rows, dry_run=dry_run)
        log.info("%s: processed tile with %d rows (%d total)", label, len(rows), total)
    return total


INGESTERS: dict[str, Callable[[str], Awaitable[int]]] = {
    "ways": ingest_ways,
    "parks": ingest_parks,
    "waterways": ingest_waterways,
    "buildings": ingest_buildings,
    "trees": ingest_trees,
    "heritage": ingest_heritage,
    "crossings": ingest_crossings,
    "pois": ingest_pois,
}


async def ingest_data_type(city_slug: str, data_type: str, *, dry_run: bool = False) -> int:
    if city_slug not in CITIES:
        raise ValueError(f"Unknown city: {city_slug}")
    if data_type not in INGESTERS:
        raise ValueError(f"Unknown data type: {data_type}")
    started = time.perf_counter()
    count = await INGESTERS[data_type](city_slug, dry_run=dry_run)
    elapsed = time.perf_counter() - started
    log.info("%s %s: %d rows upserted in %.1fs", city_slug, data_type, count, elapsed)
    return count


async def main() -> None:
    parser = argparse.ArgumentParser(description="Ingest BrightMaps spatial OSM data into PostGIS")
    parser.add_argument("--city", required=True, choices=sorted(CITIES))
    parser.add_argument("--data-type", required=True, choices=sorted(INGESTERS))
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    count = await ingest_data_type(args.city, args.data_type, dry_run=args.dry_run)
    print(f"{args.city} {args.data_type}: {count} rows {'would be ' if args.dry_run else ''}upserted")


if __name__ == "__main__":
    asyncio.run(main())
