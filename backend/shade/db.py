"""PostGIS-backed city spatial database manager for BrightMaps shade data."""
from __future__ import annotations

import logging
import math
from pathlib import Path
from typing import Any

from sqlalchemy import text

from backend.config.cities import CITIES, city_for_coordinate
from backend.db import AsyncSessionLocal

log = logging.getLogger(__name__)


def _route_linestring_wkt(coordinates: list[tuple[float, float]]) -> str | None:
    """Build a WKT LINESTRING (or POINT for a single coordinate) from (lon, lat) pairs."""
    if not coordinates:
        return None
    if len(coordinates) == 1:
        lon, lat = coordinates[0]
        return f"POINT({lon} {lat})"
    return "LINESTRING(" + ", ".join(f"{lon} {lat}" for lon, lat in coordinates) + ")"


def _meters_to_degrees(meters: float, lat: float) -> float:
    """Rough meters-to-degrees conversion for sizing a planar buffer. Fine at
    the scale of shade query buffers (tens to low hundreds of meters) — not
    meant for precise geodesy."""
    cos_lat = max(0.01, abs(math.cos(math.radians(lat))))
    return meters / (111320.0 * cos_lat)


def _representative_latitude(coordinates: list[tuple[float, float]]) -> float:
    if not coordinates:
        return 0.0
    return sum(lat for _lon, lat in coordinates) / len(coordinates)


class CityDBManager:
    """Compatibility wrapper around the Phase 2 PostGIS spatial tables."""

    def __init__(self, city_db_dir: Path | None = None):
        self.city_db_dir = city_db_dir
        self.available_cities = set(CITIES.keys())
        log.info("PostGIS city spatial manager initialized for %d configured cities", len(self.available_cities))

    def city_for_coordinate(self, lat: float, lon: float) -> str | None:
        city = city_for_coordinate(lat, lon)
        return city.slug if city else None

    async def fetch_buildings_for_route(
        self,
        city_slug: str,
        coordinates: list[tuple[float, float]],
        buffer_m: float = 80.0,
    ) -> list[dict[str, Any]]:
        """Fetch every building within buffer_m of the whole route in a single query.

        Replaces the old per-segment fetch_buildings_near loop (up to ~30 round
        trips per route) with one corridor query; callers filter candidates
        per-segment in-memory afterwards.

        Uses a precomputed planar buffer polygon + ST_Intersects rather than
        ST_DWithin(geom::geography, ...). The geography-cast DWithin computes a
        geodesic distance per candidate row, and for a multi-vertex corridor
        line against a large table (measured: 3.16M rows for Los Angeles) that
        made the query take 60s+ (timed out) instead of completing. Buffering
        the line once and testing planar ST_Intersects against it measured at
        ~3s for the same LA corridor — negligible curvature error at these
        buffer distances (tens to low hundreds of meters).
        """
        line_wkt = _route_linestring_wkt(coordinates)
        if line_wkt is None:
            return []
        buffer_deg = _meters_to_degrees(buffer_m, _representative_latitude(coordinates))
        async with AsyncSessionLocal() as session:
            result = await session.execute(
                text(
                    """
                    WITH corridor AS (
                        SELECT ST_Buffer(ST_GeomFromText(:line_wkt, 4326), :buffer_deg) AS buf
                    )
                    SELECT
                        ST_AsGeoJSON(b.geom) AS geom_json,
                        COALESCE(b.height_m, 10.0) AS height_m,
                        ST_Y(ST_Centroid(b.geom)) AS centroid_lat
                    FROM buildings b, corridor c
                    WHERE b.city = :city
                      AND b.geom && c.buf
                      AND ST_Intersects(b.geom, c.buf)
                    LIMIT 20000
                    """
                ),
                {"city": city_slug, "line_wkt": line_wkt, "buffer_deg": buffer_deg},
            )
            return [dict(row) for row in result.mappings().all()]

    async def fetch_canopy_for_route(
        self,
        city_slug: str,
        coordinates: list[tuple[float, float]],
        buffer_m: float = 150.0,
    ) -> list[dict[str, Any]]:
        """Fetch every NLCD canopy grid cell within buffer_m of the whole route."""
        line_wkt = _route_linestring_wkt(coordinates)
        if line_wkt is None:
            return []
        buffer_deg = _meters_to_degrees(buffer_m, _representative_latitude(coordinates))
        async with AsyncSessionLocal() as session:
            result = await session.execute(
                text(
                    """
                    WITH corridor AS (
                        SELECT ST_Buffer(ST_GeomFromText(:line_wkt, 4326), :buffer_deg) AS buf
                    )
                    SELECT ST_X(t.geom) AS lon, ST_Y(t.geom) AS lat, tcc_percent
                    FROM canopy_grid t, corridor c
                    WHERE t.city = :city
                      AND t.geom && c.buf
                      AND ST_Intersects(t.geom, c.buf)
                    LIMIT 20000
                    """
                ),
                {"city": city_slug, "line_wkt": line_wkt, "buffer_deg": buffer_deg},
            )
            return [dict(row) for row in result.mappings().all()]

    async def fetch_trees_for_route(
        self,
        city_slug: str,
        coordinates: list[tuple[float, float]],
        buffer_m: float = 90.0,
    ) -> list[dict[str, Any]]:
        """Fetch every OSM tree within buffer_m of the whole route."""
        line_wkt = _route_linestring_wkt(coordinates)
        if line_wkt is None:
            return []
        buffer_deg = _meters_to_degrees(buffer_m, _representative_latitude(coordinates))
        async with AsyncSessionLocal() as session:
            result = await session.execute(
                text(
                    """
                    WITH corridor AS (
                        SELECT ST_Buffer(ST_GeomFromText(:line_wkt, 4326), :buffer_deg) AS buf
                    )
                    SELECT
                        ST_X(t.geom) AS lon,
                        ST_Y(t.geom) AS lat,
                        COALESCE(t.crown_radius_m, 4.5) AS crown_radius_m,
                        t.height_m,
                        t.leaf_type,
                        t.is_deciduous
                    FROM osm_trees t, corridor c
                    WHERE t.city = :city
                      AND t.geom && c.buf
                      AND ST_Intersects(t.geom, c.buf)
                    LIMIT 30000
                    """
                ),
                {"city": city_slug, "line_wkt": line_wkt, "buffer_deg": buffer_deg},
            )
            return [dict(row) for row in result.mappings().all()]

    def shutdown(self) -> None:
        log.info("PostGIS city spatial manager shutdown")


_manager: CityDBManager | None = None


def get_city_db() -> CityDBManager:
    global _manager
    if _manager is None:
        _manager = CityDBManager()
    return _manager


def initialize_city_db(city_db_dir: Path | None = None) -> CityDBManager:
    global _manager
    _manager = CityDBManager(city_db_dir)
    return _manager
