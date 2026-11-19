"""Individual route badge classifiers.

Each classifier is intentionally fail-closed: errors are logged and converted to
non-qualifying scores so route responses never fail because a badge query fails.
"""
from __future__ import annotations

import logging
import re
from datetime import datetime
from typing import Optional

from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession

from backend.models.classification_models import CanopyWalkTier

log = logging.getLogger(__name__)

PEDESTRIAN = "pedestrian"
CYCLIST = "cyclist"

QUALIFYING_SURFACES = {"asphalt", "concrete", "paving_stones", "compacted", "paved"}
UNKNOWN_HIGHWAY_TYPES = {"footway", "cycleway", "residential", "secondary", "primary", "tertiary", "trunk"}


def _value(row, key: str, default=None):
    if row is None:
        return default
    mapping = getattr(row, "_mapping", None)
    if mapping is not None and key in mapping:
        return mapping[key]
    return getattr(row, key, default)


def _float(value, default: float = 0.0) -> float:
    try:
        if value is None:
            return default
        return float(value)
    except (TypeError, ValueError):
        return default


def _int(value, default: int = 0) -> int:
    try:
        if value is None:
            return default
        return int(float(str(value).strip()))
    except (TypeError, ValueError):
        return default


def _parse_numeric(value) -> float | None:
    if value is None:
        return None
    match = re.search(r"-?\d+(?:\.\d+)?", str(value))
    return float(match.group(0)) if match else None


async def _route_canopy_metrics(
    route_geometry: str,
    city_slug: str,
    db: AsyncSession,
    *,
    buffer_m: float,
    qualifying_threshold_pct: float = 40.0,
) -> tuple[float, float, int]:
    sql = text(
        """
        WITH route AS (
            SELECT ST_GeomFromText(:wkt, 4326) AS geom
        ),
        nearby AS (
            SELECT
                w.avg_canopy_pct,
                GREATEST(ST_Length(w.geom::geography), 1.0) AS weight_m
            FROM osm_ways w, route r
            WHERE w.city = :city
              AND w.highway IS NOT NULL
              AND w.avg_canopy_pct IS NOT NULL
              AND ST_DWithin(w.geom::geography, r.geom::geography, :buffer_m)
        )
        SELECT
            COALESCE(
                SUM(avg_canopy_pct * weight_m) / NULLIF(SUM(weight_m), 0),
                AVG(avg_canopy_pct),
                0
            ) AS avg_canopy,
            COALESCE(
                SUM(weight_m) FILTER (WHERE avg_canopy_pct >= :qualifying_threshold_pct)
                    / NULLIF(SUM(weight_m), 0),
                0
            ) AS qualifying_ratio,
            COUNT(*) AS total_segments
        FROM nearby
        """
    )
    row = (
        await db.execute(
            sql,
            {
                "wkt": route_geometry,
                "city": city_slug,
                "buffer_m": buffer_m,
                "qualifying_threshold_pct": qualifying_threshold_pct,
            },
        )
    ).fetchone()
    return (
        _float(_value(row, "avg_canopy")),
        max(0.0, min(_float(_value(row, "qualifying_ratio")), 1.0)),
        _int(_value(row, "total_segments")),
    )


async def classify_most_direct(
    route_distance_m: float,
    straight_line_distance_m: float,
    estimated_time_s: float,
    min_time_in_set_s: float,
    turn_count: int,
) -> float:
    try:
        detour_ratio = route_distance_m / max(straight_line_distance_m, 1)
        time_delta_pct = (estimated_time_s - min_time_in_set_s) / max(min_time_in_set_s, 1)
        if detour_ratio <= 1.15 and time_delta_pct <= 0.10:
            return 1.0
        return 0.0
    except Exception:
        log.exception("Most Direct classifier failed")
        return 0.0


async def classify_greenest(
    route_geometry: str,
    city_slug: str,
    db: AsyncSession,
) -> tuple[float, float]:
    try:
        avg_canopy_pct, _, _ = await _route_canopy_metrics(
            route_geometry,
            city_slug,
            db,
            buffer_m=20.0,
        )
        sql = text(
            """
            WITH route AS (
                SELECT ST_GeomFromText(:wkt, 4326) AS geom
            ),
            route_len AS (
                SELECT ST_Length(geom::geography) AS length_m
                FROM route
            ),
            parks AS (
                SELECT
                    COALESCE(SUM(ST_Length(ST_Intersection(r.geom, pp.geom)::geography)), 0) AS park_m
                FROM park_polygons pp, route r
                WHERE pp.city = :city
                  AND pp.access IS DISTINCT FROM 'private'
                  AND ST_Intersects(pp.geom, r.geom)
            )
            SELECT
                COALESCE(
                    (SELECT park_m FROM parks) / NULLIF((SELECT length_m FROM route_len), 0),
                    0
                ) AS park_ratio
            """
        )
        row = (await db.execute(sql, {"wkt": route_geometry, "city": city_slug})).fetchone()
        if not row:
            return 0.0, 0.0
        avg_canopy = avg_canopy_pct / 100.0
        park_ratio = min(_float(_value(row, "park_ratio")), 1.0)
        score = (0.55 * avg_canopy) + (0.45 * park_ratio)
        return max(0.0, min(score, 1.0)), avg_canopy_pct
    except Exception:
        log.exception("Greenest classifier failed")
        return 0.0, 0.0


async def classify_designated_trail(
    route_geometry: str,
    city_slug: str,
    mode: str,
    route_length_m: float,
    db: AsyncSession,
) -> float:
    try:
        if mode == PEDESTRIAN:
            where_clause = """
              AND w.highway IN ('footway','path','track','bridleway')
              AND (w.footway IS NULL OR w.footway != 'sidewalk')
            """
        else:
            where_clause = """
              AND (
                w.highway = 'cycleway'
                OR (w.highway IN ('path','track') AND w.bicycle IN ('designated','yes'))
              )
            """
        sql = text(
            f"""
            SELECT COALESCE(SUM(
                ST_Length(ST_Intersection(
                    w.geom,
                    ST_Buffer(ST_GeomFromText(:wkt, 4326)::geography, 10)::geometry
                )::geography)
            ), 0) AS trail_length_m
            FROM osm_ways w
            WHERE w.city = :city
              {where_clause}
              AND ST_DWithin(w.geom::geography, ST_GeomFromText(:wkt, 4326)::geography, 10)
            """
        )
        row = (await db.execute(sql, {"wkt": route_geometry, "city": city_slug})).fetchone()
        trail_length = _float(_value(row, "trail_length_m"))
        threshold = 0.65 if mode == PEDESTRIAN else 0.70
        confidence = trail_length / max(route_length_m, 1)
        return min(confidence, 1.0) if confidence >= threshold else confidence * 0.5
    except Exception:
        log.exception("Designated Trail classifier failed")
        return 0.0


async def classify_low_traffic(
    route_geometry: str,
    city_slug: str,
    mode: str,
    departure_hour: Optional[int],
    db: AsyncSession,
) -> float:
    try:
        sql = text(
            """
            SELECT
                w.highway,
                w.maxspeed,
                w.lanes,
                w.traffic_calming,
                ST_Length(ST_Intersection(
                    w.geom,
                    ST_Buffer(ST_GeomFromText(:wkt, 4326)::geography, 8)::geometry
                )::geography) AS segment_length_m
            FROM osm_ways w
            WHERE w.city = :city
              AND ST_DWithin(w.geom::geography, ST_GeomFromText(:wkt, 4326)::geography, 8)
              AND w.highway IS NOT NULL
            """
        )
        rows = (await db.execute(sql, {"wkt": route_geometry, "city": city_slug})).fetchall()
        if not rows:
            return 0.5

        total_length = 0.0
        weighted_stress = 0.0
        penalty = 0.0
        for row in rows:
            length = _float(_value(row, "segment_length_m"))
            if length <= 0:
                continue
            highway = (_value(row, "highway") or "").lower()
            stress = _compute_stress_score(
                highway,
                _value(row, "maxspeed"),
                _value(row, "lanes"),
                _value(row, "traffic_calming"),
            )
            if departure_hour is not None and highway in {"primary", "secondary", "trunk"}:
                if 7 <= departure_hour <= 9 or 16 <= departure_hour <= 19:
                    stress = min(stress * 1.3, 4.0)
                elif departure_hour >= 22 or departure_hour <= 5:
                    stress *= 0.8
            if stress >= 4.0 and length >= 100:
                penalty += 0.4
            weighted_stress += stress * length
            total_length += length

        avg_stress = (weighted_stress / max(total_length, 1)) + min(penalty, 1.0)
        threshold = 2.0 if mode == PEDESTRIAN else 1.6
        if avg_stress <= threshold:
            return max(0.0, min(1.0, 1.0 - (avg_stress / (threshold * 2))))
        return max(0.0, 0.3 - (avg_stress - threshold) * 0.1)
    except Exception:
        log.exception("Low Traffic classifier failed")
        return 0.0


def _compute_stress_score(highway, maxspeed, lanes, traffic_calming) -> float:
    highway = (highway or "").lower()
    if traffic_calming or highway in {"path", "footway", "cycleway", "living_street"}:
        return 1.0
    if highway == "residential":
        speed = _parse_numeric(maxspeed)
        if speed is None:
            return 2.0
        return 1.5 if speed <= 30 else 2.5
    lane_count = _parse_numeric(lanes)
    if lane_count is not None and lane_count >= 3:
        return 4.0
    if highway in {"tertiary", "secondary"}:
        return 3.0
    if highway in {"primary", "trunk", "motorway"}:
        return 4.0
    return 2.5


async def classify_passes_through_park(
    route_geometry: str,
    city_slug: str,
    route_length_m: float,
    db: AsyncSession,
) -> tuple[float, Optional[str], Optional[str]]:
    try:
        sql = text(
            """
            SELECT
                pp.name,
                pp.leisure,
                pp.boundary,
                ST_Length(ST_Intersection(
                    ST_GeomFromText(:wkt, 4326),
                    pp.geom
                )::geography) AS in_park_m
            FROM park_polygons pp
            WHERE pp.city = :city
              AND pp.access IS DISTINCT FROM 'private'
              AND ST_Intersects(ST_GeomFromText(:wkt, 4326), pp.geom)
            ORDER BY in_park_m DESC
            LIMIT 1
            """
        )
        row = (await db.execute(sql, {"wkt": route_geometry, "city": city_slug})).fetchone()
        in_park_m = _float(_value(row, "in_park_m"))
        park_name = (_value(row, "name") or "").strip() if row else ""
        if not row or in_park_m < 200 or not park_name:
            return 0.0, None, None
        park_ratio = in_park_m / max(route_length_m, 1)
        if park_ratio < 0.10:
            return 0.0, None, None
        confidence = min(park_ratio * 2.5, 1.0)
        return confidence, park_name, _value(row, "leisure")
    except Exception:
        log.exception("Passes Through Park classifier failed")
        return 0.0, None, None


async def classify_canopy_walk(
    route_geometry: str,
    city_slug: str,
    mode: str,
    db: AsyncSession,
    buffer_m: float = 15.0,
) -> tuple[float, float, str]:
    try:
        avg_canopy, qualifying_ratio, total_segments = await _route_canopy_metrics(
            route_geometry,
            city_slug,
            db,
            buffer_m=buffer_m,
            qualifying_threshold_pct=40.0,
        )
        if total_segments == 0:
            return 0.0, 0.0, "none"
        return min(max(qualifying_ratio, 0.0), 1.0), avg_canopy, "tree"
    except Exception:
        log.exception("Canopy Walk classifier failed")
        return 0.0, 0.0, "none"


def get_canopy_tier(avg_canopy_pct: float) -> Optional[CanopyWalkTier]:
    if avg_canopy_pct >= 80:
        return CanopyWalkTier.GOLD
    if avg_canopy_pct >= 60:
        return CanopyWalkTier.SILVER
    if avg_canopy_pct >= 40:
        return CanopyWalkTier.BRONZE
    return None


async def classify_shade_optimized(
    route_geometry: str,
    city_slug: str,
    mode: str,
    departure_dt: Optional[datetime],
    db: AsyncSession,
    existing_shade_pct: float | None = None,
) -> tuple[float, float, str]:
    try:
        if not departure_dt:
            return 0.0, 0.0, "none"
        avg_canopy_pct, _, _ = await _route_canopy_metrics(
            route_geometry,
            city_slug,
            db,
            buffer_m=15.0,
        )
        avg_canopy = avg_canopy_pct / 100.0
        building_shade = max(0.0, min(1.0, _float(existing_shade_pct) / 100.0))
        combined_shade = min(1.0, avg_canopy * 0.6 + building_shade * 0.7)
        if avg_canopy >= 0.4 and building_shade >= 0.3:
            shade_type = "combined"
        elif building_shade >= avg_canopy:
            shade_type = "building"
        else:
            shade_type = "tree"
        return combined_shade, combined_shade * 100, shade_type
    except Exception:
        log.exception("Shade Optimized classifier failed")
        return 0.0, 0.0, "none"


async def classify_mostly_flat(
    elevation_gain_m: float,
    max_grade_pct: float,
    route_length_m: float,
    mode: str,
) -> float:
    try:
        if mode == PEDESTRIAN:
            gain_ok = elevation_gain_m <= 20
            grade_ok = max_grade_pct <= 6.0
        else:
            gain_ok = elevation_gain_m <= 10
            grade_ok = max_grade_pct <= 4.0
        if gain_ok and grade_ok:
            return 1.0
        if gain_ok or grade_ok:
            return 0.4
        return 0.0
    except Exception:
        log.exception("Mostly Flat classifier failed")
        return 0.0


async def classify_paved_all_the_way(
    route_geometry: str,
    city_slug: str,
    route_length_m: float,
    db: AsyncSession,
) -> float:
    try:
        sql = text(
            """
            SELECT
                w.surface,
                w.highway,
                ST_Length(ST_Intersection(
                    w.geom,
                    ST_Buffer(ST_GeomFromText(:wkt, 4326)::geography, 8)::geometry
                )::geography) AS segment_length_m
            FROM osm_ways w
            WHERE w.city = :city
              AND ST_DWithin(w.geom::geography, ST_GeomFromText(:wkt, 4326)::geography, 8)
            """
        )
        rows = (await db.execute(sql, {"wkt": route_geometry, "city": city_slug})).fetchall()
        if not rows:
            return 0.0
        unpaved_length = 0.0
        unknown_length = 0.0
        total_length = 0.0
        for row in rows:
            surface = (_value(row, "surface") or "").lower()
            highway = (_value(row, "highway") or "").lower()
            length = _float(_value(row, "segment_length_m"))
            total_length += length
            if surface in QUALIFYING_SURFACES:
                continue
            if surface in {"gravel", "dirt", "grass", "mud", "ground", "sand", "unpaved"}:
                unpaved_length += length
            elif not surface and highway not in UNKNOWN_HIGHWAY_TYPES:
                unknown_length += length
        if unpaved_length > 0:
            return 0.0
        if unknown_length / max(total_length, 1) > 0.15:
            return 0.0
        return 1.0
    except Exception:
        log.exception("Paved All the Way classifier failed")
        return 0.0


async def classify_protected_from_traffic(
    route_geometry: str,
    city_slug: str,
    mode: str,
    route_length_m: float,
    db: AsyncSession,
) -> float:
    try:
        sql = text(
            """
            SELECT
                w.highway,
                w.cycleway,
                w.segregated,
                w.footway,
                ST_Length(ST_Intersection(
                    w.geom,
                    ST_Buffer(ST_GeomFromText(:wkt, 4326)::geography, 8)::geometry
                )::geography) AS segment_length_m
            FROM osm_ways w
            WHERE w.city = :city
              AND ST_DWithin(w.geom::geography, ST_GeomFromText(:wkt, 4326)::geography, 8)
            """
        )
        rows = (await db.execute(sql, {"wkt": route_geometry, "city": city_slug})).fetchall()
        if not rows:
            return 0.0
        protected_length = 0.0
        total_length = 0.0
        for row in rows:
            length = _float(_value(row, "segment_length_m"))
            total_length += length
            highway = (_value(row, "highway") or "").lower()
            cycleway = (_value(row, "cycleway") or "").lower()
            segregated = (_value(row, "segregated") or "").lower()
            footway = (_value(row, "footway") or "").lower()
            is_protected = (
                highway == "cycleway"
                or (highway in {"footway", "path"} and footway != "sidewalk")
                or cycleway == "track"
                or segregated == "yes"
            )
            if is_protected:
                protected_length += length
        ratio = protected_length / max(total_length, 1)
        threshold = 0.70 if mode == PEDESTRIAN else 0.80
        return ratio if ratio >= threshold else ratio * 0.4
    except Exception:
        log.exception("Protected from Traffic classifier failed")
        return 0.0


async def classify_waterfront(
    route_geometry: str,
    city_slug: str,
    route_length_m: float,
    db: AsyncSession,
) -> tuple[float, Optional[str]]:
    try:
        sql = text(
            """
            WITH route AS (
                SELECT ST_GeomFromText(:wkt, 4326) AS geom
            ),
            water AS (
                SELECT *
                FROM waterways w
                WHERE w.city = :city
                  AND (w.area_m2 IS NULL OR w.area_m2 >= 10000 OR w.waterway IN ('river', 'canal'))
                  AND ST_DWithin(w.geom::geography, (SELECT geom::geography FROM route), 200)
            ),
            coverage AS (
                SELECT COALESCE(
                    SUM(ST_Length(ST_Intersection(
                        (SELECT geom FROM route),
                        ST_Buffer(w.geom::geography, 150)::geometry
                    )::geography)) / NULLIF(ST_Length((SELECT geom::geography FROM route)), 0),
                    0
                ) AS water_coverage_ratio
                FROM water w
            )
            SELECT
                (SELECT water_coverage_ratio FROM coverage) AS water_coverage_ratio,
                w.name
            FROM water w
            ORDER BY
                CASE WHEN w.waterway IN ('river','canal') THEN 0 ELSE 1 END,
                COALESCE(w.area_m2, 0) DESC
            LIMIT 1
            """
        )
        row = (await db.execute(sql, {"wkt": route_geometry, "city": city_slug})).fetchone()
        if not row:
            return 0.0, None
        coverage = _float(_value(row, "water_coverage_ratio"))
        if coverage < 0.30:
            return 0.0, None
        return min(coverage * 1.5, 1.0), _value(row, "name")
    except Exception:
        log.exception("Waterfront classifier failed")
        return 0.0, None


async def classify_heritage_culture(
    route_geometry: str,
    city_slug: str,
    mode: str,
    db: AsyncSession,
) -> tuple[float, int]:
    try:
        sql = text(
            """
            SELECT COUNT(DISTINCT h.id) AS poi_count
            FROM heritage_pois h
            WHERE h.city = :city
              AND ST_DWithin(h.geom::geography, ST_GeomFromText(:wkt, 4326)::geography, 200)
            """
        )
        row = (await db.execute(sql, {"wkt": route_geometry, "city": city_slug})).fetchone()
        poi_count = _int(_value(row, "poi_count"))
        threshold = 3 if mode == PEDESTRIAN else 4
        if poi_count >= threshold:
            return min(poi_count / (threshold * 2), 1.0), poi_count
        return 0.0, poi_count
    except Exception:
        log.exception("Heritage & Culture classifier failed")
        return 0.0, 0


async def check_ada_accessible(
    route_geometry: str,
    city_slug: str,
    elevation_gain_m: float,
    max_grade_pct: float,
    db: AsyncSession,
) -> tuple[bool, bool]:
    try:
        surface_sql = text(
            """
            SELECT
                COUNT(*) FILTER (
                    WHERE surface NOT IN ('asphalt','concrete','paving_stones')
                      AND surface IS NOT NULL
                ) AS bad_surface_count,
                COUNT(*) FILTER (WHERE surface IS NULL AND highway IN ('path','track')) AS unknown_count,
                COUNT(*) AS total_count
            FROM osm_ways w
            WHERE w.city = :city
              AND ST_DWithin(w.geom::geography, ST_GeomFromText(:wkt, 4326)::geography, 8)
            """
        )
        row = (await db.execute(surface_sql, {"wkt": route_geometry, "city": city_slug})).fetchone()
        total_count = _int(_value(row, "total_count"))
        if not row or total_count == 0:
            return False, False
        unknown_ratio = _int(_value(row, "unknown_count")) / max(total_count, 1)
        bad_surface_count = _int(_value(row, "bad_surface_count"))
        if unknown_ratio > 0.20 or bad_surface_count > 0:
            return False, unknown_ratio <= 0.20
        if elevation_gain_m > 0 and max_grade_pct > 5.0:
            return False, True
        return True, True
    except Exception:
        log.exception("ADA accessibility check failed")
        return False, False
