"""Main route shade computation pipeline."""

from __future__ import annotations

import asyncio
from dataclasses import asdict, dataclass
from datetime import datetime
import hashlib
import json
import logging
import math
from typing import Any, Optional

from shapely.geometry import LineString, Point, mapping, shape
from shapely.ops import unary_union
from shapely.strtree import STRtree

from .building_shadow import BuildingRecord, compute_segment_building_shade, project_shadow
from .canopy import CANOPY_QUERY_BUFFER_M, compute_segment_canopy_shade
from .db import get_city_db
from .fusion import fuse_shade
from .solar import compute_solar_position

log = logging.getLogger(__name__)

BUILDING_QUERY_BUFFER_M = 80.0
# OSM tree crown-shade reach — a physical distance unrelated to the NLCD grid's
# point spacing, so it's a fixed constant rather than derived from
# CANOPY_QUERY_BUFFER_M (previously 30m * 3 = 90m; kept at 90m after bumping
# the NLCD buffer so this doesn't balloon to 450m and dilute segment-local
# tree relevance).
TREE_QUERY_BUFFER_M = 90.0


@dataclass
class Coordinate:
    lat: float
    lon: float


@dataclass
class RouteShadeSegment:
    index: int
    start: Coordinate
    end: Coordinate
    shade_percent: float
    shade_source: str
    confidence: float
    building_shade_pct: float
    canopy_shade_pct: float
    shadow_polygon_geojson: Optional[str]


def _meters_to_degrees(meters: float, lat: float) -> float:
    """Generous (over-)estimate of `meters` in degrees at `lat` — used only to size
    a spatial-index candidate query, not for the precise shade geometry itself."""
    cos_lat = max(0.01, abs(math.cos(math.radians(lat))))
    return meters / (111320.0 * cos_lat)


@dataclass
class _CorridorIndex:
    """Buildings/canopy/trees fetched once for the whole route, indexed for
    cheap in-memory per-segment lookups (no further PostGIS round trips)."""

    building_records: list[BuildingRecord]
    building_tree: STRtree | None
    canopy_rows: list[dict[str, Any]]
    canopy_tree: STRtree | None
    tree_rows: list[dict[str, Any]]
    tree_tree: STRtree | None


def _parse_building_rows(rows: list[dict[str, Any]]) -> list[BuildingRecord]:
    records: list[BuildingRecord] = []
    for row in rows:
        try:
            geom = shape(json.loads(row["geom_json"]))
            if geom.is_empty:
                continue
            records.append(
                BuildingRecord(
                    footprint=geom,
                    height_m=float(row["height_m"]),
                    centroid_lat=float(row["centroid_lat"]),
                )
            )
        except Exception as exc:
            log.warning("Failed to parse building geometry: %s", exc)
    return records


async def _fetch_corridor_index(
    city_slug: str,
    route_lonlat: list[tuple[float, float]],
) -> _CorridorIndex:
    """Fetch buildings, canopy grid cells, and trees for the whole route corridor
    in three queries total (vs. up to three queries per segment previously)."""
    db = get_city_db()
    building_rows, canopy_rows, tree_rows = await asyncio.gather(
        db.fetch_buildings_for_route(city_slug, route_lonlat, BUILDING_QUERY_BUFFER_M),
        db.fetch_canopy_for_route(city_slug, route_lonlat, CANOPY_QUERY_BUFFER_M),
        db.fetch_trees_for_route(city_slug, route_lonlat, TREE_QUERY_BUFFER_M),
    )

    building_records = _parse_building_rows(building_rows)
    building_tree = STRtree([b.footprint for b in building_records]) if building_records else None

    canopy_tree = None
    if canopy_rows:
        canopy_tree = STRtree([Point(float(r["lon"]), float(r["lat"])) for r in canopy_rows])

    tree_tree = None
    if tree_rows:
        tree_tree = STRtree([Point(float(r["lon"]), float(r["lat"])) for r in tree_rows])

    return _CorridorIndex(
        building_records=building_records,
        building_tree=building_tree,
        canopy_rows=canopy_rows,
        canopy_tree=canopy_tree,
        tree_rows=tree_rows,
        tree_tree=tree_tree,
    )


def _query_index(
    tree: STRtree | None,
    rows: list[Any],
    centroid_lon: float,
    centroid_lat: float,
    buffer_m: float,
) -> list[Any]:
    if tree is None:
        return []
    center = Point(centroid_lon, centroid_lat)
    radius_deg = _meters_to_degrees(buffer_m, centroid_lat)
    indices = tree.query(center, predicate="dwithin", distance=radius_deg)
    return [rows[i] for i in indices]


def segment_length_meters(start: Coordinate, end: Coordinate) -> float:
    """Haversine distance between two coordinates in meters."""
    radius_m = 6371000.0
    lat1, lon1 = math.radians(start.lat), math.radians(start.lon)
    lat2, lon2 = math.radians(end.lat), math.radians(end.lon)
    dlat = lat2 - lat1
    dlon = lon2 - lon1
    a = math.sin(dlat / 2.0) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon / 2.0) ** 2
    return 2.0 * radius_m * math.asin(math.sqrt(a))


def compute_segment_shade(
    index: int,
    start: Coordinate,
    end: Coordinate,
    dt: datetime,
    corridor: _CorridorIndex,
) -> RouteShadeSegment:
    """Compute shade for one route segment from the pre-fetched corridor index.

    Purely in-memory (geometry math only) — the corridor's buildings/canopy/trees
    were already fetched once for the whole route, so this does no PostGIS I/O.
    """
    centroid_lat = (start.lat + end.lat) / 2.0
    centroid_lon = (start.lon + end.lon) / 2.0

    seg_len_m = segment_length_meters(start, end)
    solar = compute_solar_position(centroid_lat, centroid_lon, dt)
    segment_line = LineString([(start.lon, start.lat), (end.lon, end.lat)])

    buildings = _query_index(
        corridor.building_tree, corridor.building_records, centroid_lon, centroid_lat, BUILDING_QUERY_BUFFER_M
    )
    nlcd_rows = _query_index(
        corridor.canopy_tree, corridor.canopy_rows, centroid_lon, centroid_lat, CANOPY_QUERY_BUFFER_M
    )
    osm_trees = _query_index(
        corridor.tree_tree, corridor.tree_rows, centroid_lon, centroid_lat, TREE_QUERY_BUFFER_M
    )
    if solar.is_daylight:
        canopy_result = compute_segment_canopy_shade(
            segment_line, centroid_lat, centroid_lon, dt, nlcd_rows, osm_trees, solar
        )
    else:
        # "Shade" means protection from direct sun — with no sun above the
        # horizon there's nothing to be shaded from, so canopy coverage isn't
        # meaningful comfort information at night. Building shade already
        # respects this (below); canopy previously didn't, so a route could
        # show non-trivial "shade" at 2am purely from static tree coverage
        # that has no bearing on nighttime comfort.
        canopy_result = {"canopy_shade_fraction": 0.0, "nlcd_tcc_avg": 0.0, "osm_tree_count": 0, "seasonal_factor": 0.0}

    building_shade_fraction = 0.0
    shadow_polygon_geojson = None
    if solar.is_daylight and buildings:
        building_shade_fraction = compute_segment_building_shade(
            segment_line,
            buildings,
            solar,
            seg_len_m,
        )

        shadow_polys = []
        for building in buildings[:50]:
            shadow = project_shadow(building, solar)
            if shadow is not None and not shadow.is_empty:
                shadow_polys.append(shadow)
        if shadow_polys:
            shadow_polygon_geojson = json.dumps(mapping(unary_union(shadow_polys)))

    building_confidence = 0.85 if buildings else 0.3
    canopy_confidence = (
        0.90
        if canopy_result["osm_tree_count"] > 0
        else 0.70
        if canopy_result["nlcd_tcc_avg"] > 0
        else 0.30
    )

    result = fuse_shade(
        building_shade_fraction=building_shade_fraction,
        canopy_shade_fraction=float(canopy_result["canopy_shade_fraction"]),
        building_data_confidence=building_confidence,
        canopy_data_confidence=canopy_confidence,
    )

    return RouteShadeSegment(
        index=index,
        start=start,
        end=end,
        shade_percent=result.total_shade_percent,
        shade_source=result.shade_source,
        confidence=result.confidence,
        building_shade_pct=round(result.building_shade_fraction * 100.0, 1),
        canopy_shade_pct=round(result.canopy_shade_fraction * 100.0, 1),
        shadow_polygon_geojson=shadow_polygon_geojson,
    )


def _segment_to_cache_dict(segment: RouteShadeSegment) -> dict[str, Any]:
    raw = asdict(segment)
    raw["start"] = {"lat": segment.start.lat, "lon": segment.start.lon}
    raw["end"] = {"lat": segment.end.lat, "lon": segment.end.lon}
    return raw


def _segment_from_cache_dict(raw: dict[str, Any]) -> RouteShadeSegment:
    return RouteShadeSegment(
        index=int(raw["index"]),
        start=Coordinate(**raw["start"]),
        end=Coordinate(**raw["end"]),
        shade_percent=float(raw["shade_percent"]),
        shade_source=str(raw["shade_source"]),
        confidence=float(raw["confidence"]),
        building_shade_pct=float(raw["building_shade_pct"]),
        canopy_shade_pct=float(raw["canopy_shade_pct"]),
        shadow_polygon_geojson=raw.get("shadow_polygon_geojson"),
    )


async def compute_route_shade(
    coordinates: list[Coordinate],
    dt: datetime,
    redis_client: Any,
    city_slug: str | None = None,
) -> list[RouteShadeSegment]:
    """Compute shade for all route segments with a 10-minute Redis cache.

    Fetches buildings/canopy/trees for the whole route corridor in three
    queries total, then computes every segment in-memory — previously each
    segment issued its own building/canopy/tree queries (up to ~90 PostGIS
    round trips for a 30-point route), which is what made Tier-1 fusion slow
    enough to routinely miss its budget and fall back without building shade.
    """
    if len(coordinates) < 2:
        return []

    coord_str = json.dumps([(c.lat, c.lon) for c in coordinates], separators=(",", ":"))
    dt_bucket = dt.replace(minute=(dt.minute // 10) * 10, second=0, microsecond=0)
    cache_key = f"shade:{hashlib.md5((coord_str + dt_bucket.isoformat()).encode()).hexdigest()}"

    cached = await redis_client.get(cache_key)
    if cached:
        log.debug("Shade cache hit: %s", cache_key)
        if isinstance(cached, bytes):
            cached = cached.decode("utf-8")
        return [_segment_from_cache_dict(item) for item in json.loads(cached)]

    db = get_city_db()
    if city_slug is None:
        mid = coordinates[len(coordinates) // 2]
        city_slug = db.city_for_coordinate(mid.lat, mid.lon)

    segments = list(zip(coordinates[:-1], coordinates[1:]))

    if city_slug is None:
        results = [
            RouteShadeSegment(
                index=i,
                start=start,
                end=end,
                shade_percent=0.0,
                shade_source="none",
                confidence=0.0,
                building_shade_pct=0.0,
                canopy_shade_pct=0.0,
                shadow_polygon_geojson=None,
            )
            for i, (start, end) in enumerate(segments)
        ]
    else:
        route_lonlat = [(c.lon, c.lat) for c in coordinates]
        corridor = await _fetch_corridor_index(city_slug, route_lonlat)
        results = [
            compute_segment_shade(i, start, end, dt, corridor)
            for i, (start, end) in enumerate(segments)
        ]

    await redis_client.setex(
        cache_key,
        600,
        json.dumps([_segment_to_cache_dict(segment) for segment in results]),
    )
    return list(results)
