"""PostGIS query adapters for BrightMaps spatial runtime layers."""
from __future__ import annotations

import hashlib
import json
import math
from typing import Any

from cachetools import TTLCache
from shapely.geometry import LineString
from shapely.ops import unary_union
from sqlalchemy import text

from backend.config.cities import CityConfig, city_for_bbox, city_for_coordinate, city_for_polyline
from backend.config.settings import postgis_enabled_for_city
from backend.db import AsyncSessionLocal

_METERS_PER_DEG_LAT = 111_320.0


def city_slug_for_bbox(south: float, west: float, north: float, east: float) -> str | None:
    city = city_for_bbox(south, west, north, east)
    return city.slug if city else None


def city_slug_for_point(lat: float, lon: float) -> str | None:
    city = city_for_coordinate(lat, lon)
    return city.slug if city else None


def city_slug_for_polylines(polylines: list[list[list[float]]]) -> str | None:
    city = city_for_polyline(polylines)
    return city.slug if city else None


def should_use_postgis_for_bbox(south: float, west: float, north: float, east: float) -> str | None:
    slug = city_slug_for_bbox(south, west, north, east)
    return slug if postgis_enabled_for_city(slug) else None


def should_use_postgis_for_point(lat: float, lon: float) -> str | None:
    slug = city_slug_for_point(lat, lon)
    return slug if postgis_enabled_for_city(slug) else None


def should_use_postgis_for_polylines(polylines: list[list[list[float]]]) -> str | None:
    slug = city_slug_for_polylines(polylines)
    return slug if postgis_enabled_for_city(slug) else None


def route_corridor_wkt(
    polylines: list[list[list[float]]],
    buffer_m: float = 120.0,
    max_vertices: int = 80,
) -> str | None:
    all_pts = [pt for polyline in polylines for pt in polyline if len(pt) >= 2]
    if not all_pts:
        return None
    center_lat = sum(pt[1] for pt in all_pts) / len(all_pts)
    lng_m = _METERS_PER_DEG_LAT * math.cos(math.radians(center_lat))
    lat_m = _METERS_PER_DEG_LAT
    lines = []
    for polyline in polylines:
        if len(polyline) >= 2:
            lines.append(LineString([(pt[0] * lng_m, pt[1] * lat_m) for pt in polyline]))
    if not lines:
        return None
    merged = unary_union(lines) if len(lines) > 1 else lines[0]
    buffered = merged.buffer(buffer_m, resolution=4)
    if buffered.is_empty:
        return None
    simplified = buffered.simplify(buffer_m * 0.2, preserve_topology=True)
    if hasattr(simplified, "geoms"):
        simplified = simplified.convex_hull
    coords = list(simplified.exterior.coords)
    if len(coords) > max_vertices:
        step = max(1, len(coords) // max_vertices)
        coords = coords[::step]
        if coords[0] != coords[-1]:
            coords.append(coords[0])
    lon_lat = [(x / lng_m, y / lat_m) for x, y in coords]
    return "POLYGON((" + ",".join(f"{lon} {lat}" for lon, lat in lon_lat) + "))"


def _json_geometry(value: Any) -> dict:
    if isinstance(value, str):
        return json.loads(value)
    return dict(value)


def _line_coords(geometry_json: Any) -> list[list[float]]:
    geom = _json_geometry(geometry_json)
    if geom.get("type") == "LineString":
        return geom.get("coordinates") or []
    if geom.get("type") == "MultiLineString":
        return [coord for line in geom.get("coordinates") or [] for coord in line]
    return []


def _polygon_coords(geometry_json: Any) -> list[list[float]]:
    geom = _json_geometry(geometry_json)
    if geom.get("type") == "Polygon":
        return (geom.get("coordinates") or [[]])[0]
    if geom.get("type") == "MultiPolygon":
        polygons = geom.get("coordinates") or []
        return polygons[0][0] if polygons and polygons[0] else []
    return []


def _tags_from_row(row: Any) -> dict[str, Any]:
    tags = row.osm_tags or {}
    if isinstance(tags, str):
        tags = json.loads(tags)
    tags = dict(tags)
    for key in (
        "highway", "surface", "bicycle", "footway", "access", "maxspeed",
        "traffic_calming", "width", "name", "lit", "smoothness", "segregated",
        "cycleway", "waterway", "natural", "water", "amenity", "tourism", "historic",
        "avg_canopy_pct",
    ):
        if hasattr(row, key):
            value = getattr(row, key)
            if value is not None:
                tags.setdefault(key, value)
    if hasattr(row, "lanes") and row.lanes is not None:
        tags.setdefault("lanes", str(row.lanes))
    return tags


async def fetch_buildings_bbox_postgis(city: str, south: float, west: float, north: float, east: float) -> list[dict]:
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """
                SELECT id, ST_AsGeoJSON(geom) AS geometry, height_m, osm_tags
                FROM buildings
                WHERE city = :city
                  AND ST_Intersects(geom, ST_MakeEnvelope(:west, :south, :east, :north, 4326))
                """
            ),
            {"city": city, "south": south, "west": west, "north": north, "east": east},
        )
        rows = result.mappings().all()
    return [
        {"footprint": _polygon_coords(row["geometry"]), "height": float(row["height_m"] or 10.0)}
        for row in rows
        if _polygon_coords(row["geometry"])
    ]


async def fetch_buildings_corridor_postgis(city: str, polylines: list[list], buffer_m: float = 120.0) -> list[dict]:
    corridor = route_corridor_wkt(polylines, buffer_m=buffer_m)
    if not corridor:
        return []
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """
                SELECT id, ST_AsGeoJSON(geom) AS geometry, height_m, osm_tags
                FROM buildings
                WHERE city = :city
                  AND ST_Intersects(geom, ST_GeomFromText(:corridor, 4326))
                """
            ),
            {"city": city, "corridor": corridor},
        )
        rows = result.mappings().all()
    return [
        {"footprint": _polygon_coords(row["geometry"]), "height": float(row["height_m"] or 10.0)}
        for row in rows
        if _polygon_coords(row["geometry"])
    ]


async def fetch_tree_canopy_bbox_postgis(city: str, south: float, west: float, north: float, east: float) -> list[dict]:
    async with AsyncSessionLocal() as session:
        trees = await session.execute(
            text(
                """
                SELECT id, ST_X(geom) AS lng, ST_Y(geom) AS lat, crown_radius_m
                FROM osm_trees
                WHERE city = :city
                  AND ST_Intersects(geom, ST_MakeEnvelope(:west, :south, :east, :north, 4326))
                """
            ),
            {"city": city, "south": south, "west": west, "north": north, "east": east},
        )
        parks = await session.execute(
            text(
                """
                SELECT id, ST_AsGeoJSON(geom) AS geometry
                FROM park_polygons
                WHERE city = :city
                  AND ST_Intersects(geom, ST_MakeEnvelope(:west, :south, :east, :north, 4326))
                """
            ),
            {"city": city, "south": south, "west": west, "north": north, "east": east},
        )
        tree_rows = trees.mappings().all()
        park_rows = parks.mappings().all()
    result = [
        {
            "type": "tree",
            "lat": float(row["lat"]),
            "lng": float(row["lng"]),
            "radius": float(row["crown_radius_m"] or 4.0),
        }
        for row in tree_rows
    ]
    for row in park_rows:
        coords = _polygon_coords(row["geometry"])
        if coords:
            result.append({"type": "canopy_polygon", "coords": coords})
    return result


async def fetch_tree_canopy_corridor_postgis(city: str, polylines: list[list], buffer_m: float = 120.0) -> list[dict]:
    corridor = route_corridor_wkt(polylines, buffer_m=buffer_m)
    if not corridor:
        return []
    async with AsyncSessionLocal() as session:
        trees = await session.execute(
            text(
                """
                SELECT id, ST_X(geom) AS lng, ST_Y(geom) AS lat, crown_radius_m
                FROM osm_trees
                WHERE city = :city
                  AND ST_Intersects(geom, ST_GeomFromText(:corridor, 4326))
                """
            ),
            {"city": city, "corridor": corridor},
        )
        parks = await session.execute(
            text(
                """
                SELECT id, ST_AsGeoJSON(geom) AS geometry
                FROM park_polygons
                WHERE city = :city
                  AND ST_Intersects(geom, ST_GeomFromText(:corridor, 4326))
                """
            ),
            {"city": city, "corridor": corridor},
        )
        tree_rows = trees.mappings().all()
        park_rows = parks.mappings().all()
    result = [
        {
            "type": "tree",
            "lat": float(row["lat"]),
            "lng": float(row["lng"]),
            "radius": float(row["crown_radius_m"] or 4.0),
        }
        for row in tree_rows
    ]
    for row in park_rows:
        coords = _polygon_coords(row["geometry"])
        if coords:
            result.append({"type": "canopy_polygon", "coords": coords})
    return result


async def fetch_osm_ways_bbox_postgis(city: str, south: float, west: float, north: float, east: float) -> list[dict]:
    """Fetch every walkable way in a city's full bbox.

    Uses a server-side cursor (`session.stream`) instead of `execute()+.all()`.
    A full-city bbox can match hundreds of thousands of rows (LA: 839k) each
    carrying a GeoJSON geometry string; `execute()+.all()` buffers the entire
    raw row set from the driver before conversion even starts, so the raw
    buffer and the converted Python list were both fully alive at once —
    that doubling was large enough to OOM-kill the container. Streaming
    converts and discards each row as it arrives, so only one representation
    is ever held at scale.
    """
    elements: list[dict] = []
    async with AsyncSessionLocal() as session:
        stream = await session.stream(
            text(
                """
                SELECT id, ST_AsGeoJSON(geom) AS geometry, highway, surface, bicycle, footway,
                       access, maxspeed, lanes, traffic_calming, width, name, lit, smoothness,
                       segregated, cycleway, avg_canopy_pct, osm_tags
                FROM osm_ways
                WHERE city = :city
                  AND ST_Intersects(geom, ST_MakeEnvelope(:west, :south, :east, :north, 4326))
                """
            ),
            {"city": city, "south": south, "west": west, "north": north, "east": east},
        )
        async for row in stream:
            elements.append(_way_element_from_row(row))
    return elements


# Request-scoped memo for corridor way fetches. The route-enrichment chain
# calls fetch_osm_ways_corridor_postgis four times per candidate with
# identical (city, polyline, buffer_m) args — surface, lighting, traffic
# speed, and PQS scorers all fetch the same corridor within milliseconds of
# each other, sequentially. This memo collapses those to one DB round-trip
# per candidate (CLAUDE.md §11 point 6: environment data consolidation)
# without touching any scorer's API. 30s TTL: purely an intra-request dedupe;
# staleness is irrelevant for static OSM ways. Concurrency: the scorer chain
# is sequential per candidate, and TTLCache get/set are synchronous (never
# awaited across), so there is no corrupting race — the worst case under true
# concurrency between different requests is a duplicate fetch, which is fine.
_corridor_ways_memo: TTLCache = TTLCache(maxsize=64, ttl=30)


def _corridor_memo_key(city: str, polylines: list[list], buffer_m: float) -> tuple:
    digest = hashlib.md5(
        json.dumps(
            [[round(c[0], 6), round(c[1], 6)] for pl in polylines for c in pl if len(c) >= 2]
        ).encode()
    ).hexdigest()
    return (city, buffer_m, digest)


async def fetch_osm_ways_corridor_postgis(city: str, polylines: list[list], buffer_m: float = 120.0) -> list[dict]:
    corridor = route_corridor_wkt(polylines, buffer_m=buffer_m)
    if not corridor:
        return []
    memo_key = _corridor_memo_key(city, polylines, buffer_m)
    cached = _corridor_ways_memo.get(memo_key)
    if cached is not None:
        return cached
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """
                SELECT id, ST_AsGeoJSON(geom) AS geometry, highway, surface, bicycle, footway,
                       access, maxspeed, lanes, traffic_calming, width, name, lit, smoothness,
                       segregated, cycleway, avg_canopy_pct, osm_tags
                FROM osm_ways
                WHERE city = :city
                  AND ST_Intersects(geom, ST_GeomFromText(:corridor, 4326))
                """
            ),
            {"city": city, "corridor": corridor},
        )
        rows = result.all()
    elements = [_way_element_from_row(row) for row in rows]
    _corridor_ways_memo[memo_key] = elements
    return elements


_corridor_crossings_memo: TTLCache = TTLCache(maxsize=64, ttl=30)


def _crossings_memo_key(city: str, polylines: list[list], buffer_m: float) -> tuple:
    digest = hashlib.md5(
        json.dumps(
            [[round(c[0], 6), round(c[1], 6)] for pl in polylines for c in pl if len(c) >= 2]
        ).encode()
    ).hexdigest()
    return ("crossings", city, buffer_m, digest)


async def fetch_crossings_corridor_postgis(city: str, polylines: list[list], buffer_m: float = 20.0) -> list[dict]:
    """Crossings near a route corridor, for the PQS severity-cap rule.
    Small buffer (20m default, vs. 120m for ways) — crossings are point
    features and the cap rule itself re-checks a tight 10m gate per-point
    (backend/pqs/corridor.py::CROSSING_MATCH_GATE_M), so this only needs to
    be wide enough not to miss anything the cap rule would have kept."""
    corridor = route_corridor_wkt(polylines, buffer_m=buffer_m)
    if not corridor:
        return []
    memo_key = _crossings_memo_key(city, polylines, buffer_m)
    cached = _corridor_crossings_memo.get(memo_key)
    if cached is not None:
        return cached
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """
                SELECT id, ST_Y(geom) AS lat, ST_X(geom) AS lon, crossing_type, parent_road_class,
                       (
                         SELECT w.name FROM osm_ways w
                         WHERE w.city = :city
                           AND ST_DWithin(w.geom::geography, crossings.geom::geography, 15)
                           AND w.highway = crossings.parent_road_class
                         LIMIT 1
                       ) AS parent_road_name
                FROM crossings
                WHERE city = :city
                  AND ST_Intersects(geom, ST_GeomFromText(:corridor, 4326))
                """
            ),
            {"city": city, "corridor": corridor},
        )
        rows = result.all()
    elements = [
        {"id": int(row.id), "lat": float(row.lat), "lon": float(row.lon),
         "crossing_type": row.crossing_type, "parent_road_class": row.parent_road_class,
         "parent_road_name": row.parent_road_name}
        for row in rows
    ]
    _corridor_crossings_memo[memo_key] = elements
    return elements


def _way_element_from_row(row: Any) -> dict:
    coords = _line_coords(row.geometry)
    return {
        "type": "way",
        "id": int(row.id),
        "tags": _tags_from_row(row),
        "geometry": [{"lat": coord[1], "lon": coord[0]} for coord in coords if len(coord) >= 2],
    }


def _feature_from_way(row: Any, *, properties: dict[str, Any]) -> dict | None:
    coords = _line_coords(row.geometry)
    if len(coords) < 2:
        return None
    return {
        "type": "Feature",
        "geometry": {"type": "LineString", "coordinates": coords},
        "properties": properties,
    }


def classify_bike_infra(tags: dict) -> str | None:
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
    if cycleway == "track" or cl == "track" or cr == "track" or cb == "track":
        return "protected_lane"
    if cycleway in ("lane", "buffered_lane") or cl in ("lane", "buffered_lane") or cr in ("lane", "buffered_lane"):
        return "bike_lane"
    if cycleway in ("shared_lane", "shared", "opposite_lane") or cl in ("shared_lane", "shared") or cr in ("shared_lane", "shared"):
        return "shared_lane"
    return None


def classify_pedestrian_infra(tags: dict) -> str | None:
    hw = tags.get("highway", "")
    if hw == "footway":
        return "footway"
    if hw == "pedestrian":
        return "pedestrian"
    if hw == "steps":
        return "steps"
    if hw == "living_street":
        return "living_street"
    if hw == "path" and tags.get("foot") not in ("no", "private"):
        return "path"
    sidewalk = str(tags.get("sidewalk") or "").lower()
    if sidewalk in {"yes", "separate", "raised", "both", "left", "right"}:
        return "sidewalk"
    for compound in ("sidewalk:left", "sidewalk:right", "sidewalk:both"):
        if str(tags.get(compound) or "").lower() in {"yes", "separate", "raised"}:
            return "sidewalk"
    if tags.get("footway") == "sidewalk":
        return "sidewalk"
    return None


async def fetch_bike_infrastructure_postgis(city: str, south: float, west: float, north: float, east: float) -> dict:
    rows = await fetch_osm_ways_bbox_postgis(city, south, west, north, east)
    features = []
    for element in rows:
        tags = element.get("tags") or {}
        infra_type = classify_bike_infra(tags)
        if not infra_type:
            continue
        coords = [[pt["lon"], pt["lat"]] for pt in element.get("geometry") or []]
        if len(coords) < 2:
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
    return {"type": "FeatureCollection", "features": features}


async def fetch_pedestrian_infrastructure_postgis(city: str, south: float, west: float, north: float, east: float) -> dict:
    rows = await fetch_osm_ways_bbox_postgis(city, south, west, north, east)
    features = []
    for element in rows:
        tags = element.get("tags") or {}
        infra_type = classify_pedestrian_infra(tags)
        if not infra_type:
            continue
        coords = [[pt["lon"], pt["lat"]] for pt in element.get("geometry") or []]
        if len(coords) < 2:
            continue
        features.append({
            "type": "Feature",
            "geometry": {"type": "LineString", "coordinates": coords},
            "properties": {
                "has_infra": True,
                "infra_type": infra_type,
                "surface": tags.get("surface", ""),
                "lit": tags.get("lit", ""),
                "name": tags.get("name", ""),
            },
        })
    return {"type": "FeatureCollection", "features": features}


async def fetch_pois_near_point_postgis(city: str, lat: float, lon: float, radius_m: float, *, limit: int = 80) -> list[dict]:
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """
                SELECT id, ST_X(geom) AS lng, ST_Y(geom) AS lat, name, amenity, tourism, historic, osm_tags,
                       ST_Distance(geom::geography, ST_SetSRID(ST_MakePoint(:lon, :lat), 4326)::geography) AS distance_m
                FROM pois
                WHERE city = :city
                  AND ST_DWithin(geom::geography, ST_SetSRID(ST_MakePoint(:lon, :lat), 4326)::geography, :radius_m)
                ORDER BY distance_m
                LIMIT :limit
                """
            ),
            {"city": city, "lat": lat, "lon": lon, "radius_m": radius_m, "limit": limit},
        )
        rows = result.mappings().all()
    return [dict(row) for row in rows]


async def fetch_pois_corridor_postgis(city: str, polylines: list[list], buffer_m: float = 90.0, *, limit: int = 80) -> list[dict]:
    corridor = route_corridor_wkt(polylines, buffer_m=buffer_m)
    if not corridor:
        return []
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """
                SELECT id, ST_X(geom) AS lng, ST_Y(geom) AS lat, name, amenity, tourism, historic, osm_tags
                FROM pois
                WHERE city = :city
                  AND ST_Intersects(geom, ST_GeomFromText(:corridor, 4326))
                LIMIT :limit
                """
            ),
            {"city": city, "corridor": corridor, "limit": limit},
        )
        rows = result.mappings().all()
    return [dict(row) for row in rows]


async def fetch_pois_bounds_postgis(
    city: str, south: float, west: float, north: float, east: float, *, limit: int = 200
) -> list[dict]:
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """
                SELECT id, ST_X(geom) AS lng, ST_Y(geom) AS lat, name, amenity, tourism, historic, osm_tags
                FROM pois
                WHERE city = :city
                  AND ST_Intersects(geom, ST_MakeEnvelope(:west, :south, :east, :north, 4326))
                LIMIT :limit
                """
            ),
            {"city": city, "south": south, "west": west, "north": north, "east": east, "limit": limit},
        )
        rows = result.mappings().all()
    return [dict(row) for row in rows]


async def count_pois_postgis(city: str, lat: float, lon: float, radius_m: float, tags: str) -> int:
    # The existing neighborhood module passes small Overpass tag snippets. Map
    # the common snippets to SQL filters and return a conservative 0 when the
    # tag pattern is outside the POI table's current ingest scope.
    clauses: list[str] = []
    params: dict[str, Any] = {"city": city, "lat": lat, "lon": lon, "radius_m": radius_m}
    if '"amenity"="restaurant"' in tags:
        clauses.append("amenity = 'restaurant'")
    elif '"amenity"="cafe"' in tags:
        clauses.append("amenity = 'cafe'")
    elif '"leisure"="park"' in tags:
        table = "park_polygons"
        sql = """
        SELECT COUNT(*) FROM park_polygons
        WHERE city = :city
          AND ST_DWithin(geom::geography, ST_SetSRID(ST_MakePoint(:lon, :lat), 4326)::geography, :radius_m)
        """
        async with AsyncSessionLocal() as session:
            result = await session.execute(text(sql), params)
            return int(result.scalar_one() or 0)
    elif '"amenity"="library"' in tags:
        clauses.append("amenity = 'library'")
    elif '"public_transport"' in tags or '"highway"="bus_stop"' in tags:
        clauses.append("(osm_tags ? 'public_transport' OR osm_tags->>'highway' = 'bus_stop' OR osm_tags ? 'railway')")
    elif '"shop"~"supermarket|greengrocer"' in tags:
        clauses.append("(osm_tags->>'shop' IN ('supermarket','greengrocer'))")
    elif '"amenity"="pharmacy"' in tags:
        clauses.append("amenity = 'pharmacy'")
    elif '"leisure"~"fitness_centre|sports_centre"' in tags:
        clauses.append("(osm_tags->>'leisure' IN ('fitness_centre','sports_centre'))")
    elif '"amenity"="school"' in tags:
        clauses.append("amenity = 'school'")
    elif '"amenity"="hospital"' in tags:
        clauses.append("amenity = 'hospital'")
    else:
        return 0
    sql = f"""
    SELECT COUNT(*) FROM pois
    WHERE city = :city
      AND ({' OR '.join(clauses)})
      AND ST_DWithin(geom::geography, ST_SetSRID(ST_MakePoint(:lon, :lat), 4326)::geography, :radius_m)
    """
    async with AsyncSessionLocal() as session:
        result = await session.execute(text(sql), params)
        return int(result.scalar_one() or 0)


async def fetch_noise_infrastructure_postgis(city: str, polylines: list[list], buffer_m: float = 200.0) -> dict:
    corridor = route_corridor_wkt(polylines, buffer_m=buffer_m)
    if not corridor:
        return {"highways": [], "railways": [], "landuse": [], "amenities": [], "leisure": []}
    async with AsyncSessionLocal() as session:
        ways = await session.execute(
            text(
                """
                SELECT id, ST_Y(ST_Centroid(geom)) AS lat, ST_X(ST_Centroid(geom)) AS lng,
                       highway, osm_tags
                FROM osm_ways
                WHERE city = :city
                  AND ST_Intersects(geom, ST_GeomFromText(:corridor, 4326))
                """
            ),
            {"city": city, "corridor": corridor},
        )
        parks = await session.execute(
            text(
                """
                SELECT id, ST_Y(ST_Centroid(geom)) AS lat, ST_X(ST_Centroid(geom)) AS lng,
                       leisure
                FROM park_polygons
                WHERE city = :city
                  AND ST_Intersects(geom, ST_GeomFromText(:corridor, 4326))
                """
            ),
            {"city": city, "corridor": corridor},
        )
        pois = await session.execute(
            text(
                """
                SELECT id, ST_Y(geom) AS lat, ST_X(geom) AS lng, amenity, osm_tags
                FROM pois
                WHERE city = :city
                  AND amenity = 'school'
                  AND ST_Intersects(geom, ST_GeomFromText(:corridor, 4326))
                """
            ),
            {"city": city, "corridor": corridor},
        )
    result = {"highways": [], "railways": [], "landuse": [], "amenities": [], "leisure": []}
    for row in ways.mappings().all():
        tags = row["osm_tags"] or {}
        if isinstance(tags, str):
            tags = json.loads(tags)
        item = {"lat": float(row["lat"]), "lng": float(row["lng"]), "tags": tags}
        if row["highway"]:
            result["highways"].append({**item, "highway": row["highway"]})
        if tags.get("railway"):
            result["railways"].append(item)
        if tags.get("landuse"):
            result["landuse"].append({**item, "landuse": tags.get("landuse")})
    for row in parks.mappings().all():
        result["leisure"].append({
            "lat": float(row["lat"]),
            "lng": float(row["lng"]),
            "tags": {"leisure": row["leisure"] or "park"},
            "leisure": row["leisure"] or "park",
        })
    for row in pois.mappings().all():
        result["amenities"].append({
            "lat": float(row["lat"]),
            "lng": float(row["lng"]),
            "tags": {"amenity": "school"},
            "amenity": "school",
        })
    return result


async def fetch_safety_osm_data_postgis(city: str, route_coords: list[list[float]], buffer_m: float = 50.0) -> dict:
    elements = await fetch_osm_ways_corridor_postgis(city, [route_coords], buffer_m=buffer_m)
    ways = []
    landuse = []
    for element in elements:
        tags = element.get("tags") or {}
        coords = [[pt["lon"], pt["lat"]] for pt in element.get("geometry") or []]
        if tags.get("highway"):
            ways.append({
                "coords": coords,
                "highway": tags.get("highway", ""),
                "sidewalk": tags.get("sidewalk", ""),
                "sidewalk_left": tags.get("sidewalk:left", ""),
                "sidewalk_right": tags.get("sidewalk:right", ""),
                "sidewalk_both": tags.get("sidewalk:both", ""),
                "lit": tags.get("lit", ""),
                "maxspeed": tags.get("maxspeed"),
                "name": tags.get("name", ""),
            })
        if tags.get("landuse") and coords:
            landuse.append({
                "type": tags["landuse"],
                "lat": sum(coord[1] for coord in coords) / len(coords),
                "lon": sum(coord[0] for coord in coords) / len(coords),
                "coords": coords,
            })
    pois = await fetch_pois_corridor_postgis(city, [route_coords], buffer_m=buffer_m, limit=100)
    crossings = []
    police = []
    for poi in pois:
        tags = poi.get("osm_tags") or {}
        if isinstance(tags, str):
            tags = json.loads(tags)
        if tags.get("highway") == "crossing" or "crossing" in tags:
            crossings.append({"lat": poi["lat"], "lon": poi["lng"], "type": tags.get("crossing", tags.get("crossing:markings", ""))})
        if poi.get("amenity") == "police" or tags.get("amenity") == "police":
            police.append({"lat": poi["lat"], "lon": poi["lng"]})
    return {"ways": ways, "crossings": crossings, "police": police, "landuse": landuse}


async def fetch_aqi_context_postgis(city: str, lat: float, lon: float, radius_m: float = 200.0) -> dict:
    async with AsyncSessionLocal() as session:
        roads = await session.execute(
            text(
                """
                SELECT COUNT(*) FROM osm_ways
                WHERE city = :city
                  AND highway IN ('motorway', 'trunk')
                  AND ST_DWithin(geom::geography, ST_SetSRID(ST_MakePoint(:lon, :lat), 4326)::geography, :radius_m)
                """
            ),
            {"city": city, "lat": lat, "lon": lon, "radius_m": radius_m},
        )
        industrial = await session.execute(
            text(
                """
                SELECT COUNT(*) FROM osm_ways
                WHERE city = :city
                  AND osm_tags->>'landuse' = 'industrial'
                  AND ST_DWithin(geom::geography, ST_SetSRID(ST_MakePoint(:lon, :lat), 4326)::geography, :radius_m)
                """
            ),
            {"city": city, "lat": lat, "lon": lon, "radius_m": radius_m},
        )
        parks = await session.execute(
            text(
                """
                SELECT COUNT(*) FROM park_polygons
                WHERE city = :city
                  AND ST_DWithin(geom::geography, ST_SetSRID(ST_MakePoint(:lon, :lat), 4326)::geography, :radius_m)
                """
            ),
            {"city": city, "lat": lat, "lon": lon, "radius_m": radius_m},
        )
    return {
        "near_motorway": int(roads.scalar_one() or 0) > 0,
        "near_industrial": int(industrial.scalar_one() or 0) > 0,
        "in_park_or_forest": int(parks.scalar_one() or 0) > 0,
    }


async def fetch_green_features_postgis(city: str, polylines: list[list], buffer_m: float = 200.0) -> dict:
    corridor = route_corridor_wkt(polylines, buffer_m=buffer_m)
    if not corridor:
        return {"parks": [], "grass_areas": [], "trees": [], "street_info": [], "penalties": []}
    async with AsyncSessionLocal() as session:
        parks = await session.execute(
            text(
                """
                SELECT id, ST_AsGeoJSON(geom) AS geometry, ST_Y(ST_Centroid(geom)) AS lat,
                       ST_X(ST_Centroid(geom)) AS lng, leisure, name
                FROM park_polygons
                WHERE city = :city
                  AND ST_Intersects(geom, ST_GeomFromText(:corridor, 4326))
                """
            ),
            {"city": city, "corridor": corridor},
        )
        trees = await session.execute(
            text(
                """
                SELECT id, ST_Y(geom) AS lat, ST_X(geom) AS lng, crown_radius_m
                FROM osm_trees
                WHERE city = :city
                  AND ST_Intersects(geom, ST_GeomFromText(:corridor, 4326))
                """
            ),
            {"city": city, "corridor": corridor},
        )
        ways = await session.execute(
            text(
                """
                SELECT id, ST_AsGeoJSON(geom) AS geometry, highway, osm_tags,
                       ST_Y(ST_Centroid(geom)) AS lat, ST_X(ST_Centroid(geom)) AS lng
                FROM osm_ways
                WHERE city = :city
                  AND ST_Intersects(geom, ST_GeomFromText(:corridor, 4326))
                """
            ),
            {"city": city, "corridor": corridor},
        )
    features = {"parks": [], "grass_areas": [], "trees": [], "street_info": [], "penalties": []}
    for row in parks.mappings().all():
        coords = _polygon_coords(row["geometry"])
        features["parks"].append({
            "type": row["leisure"] or "park",
            "center": {"lat": float(row["lat"]), "lng": float(row["lng"])},
            "coords": coords,
            "name": row["name"],
        })
    for row in trees.mappings().all():
        features["trees"].append({
            "lat": float(row["lat"]),
            "lng": float(row["lng"]),
            "radius": float(row["crown_radius_m"] or 4.0),
        })
    for row in ways.mappings().all():
        tags = row["osm_tags"] or {}
        if isinstance(tags, str):
            tags = json.loads(tags)
        coords = _line_coords(row["geometry"])
        center = {"lat": float(row["lat"]), "lng": float(row["lng"])}
        if tags.get("natural") in {"grassland", "wood"} or tags.get("landuse") in {"grass", "meadow", "forest"}:
            features["grass_areas"].append({"type": tags.get("natural") or tags.get("landuse"), "center": center, "coords": coords})
        if tags.get("tree_lined") or row["highway"] == "pedestrian":
            features["street_info"].append({"center": center, "coords": coords, "tags": tags})
        if tags.get("landuse") in {"industrial", "commercial"} or row["highway"] == "motorway":
            features["penalties"].append({"type": tags.get("landuse") or row["highway"], "center": center, "coords": coords})
    return features
