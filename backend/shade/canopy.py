"""Canopy-based route segment shade from NLCD samples and OSM tree nodes."""

from __future__ import annotations

from datetime import datetime
import math

import numpy as np
from shapely.geometry import LineString, Point

from .building_shadow import project_shadow_for_footprint
from .season import seasonal_canopy_factor
from .solar import SolarPosition, shadow_length_multiplier


# NLCD grid points are ingested at ~60m spacing in most launch cities (measured:
# LA, Miami, San Diego, Phoenix, Houston, NYC all cluster around 60m nearest-
# neighbor distance, with sparser pockets up to 130-300m) — only Atlanta's
# ingest happens to be much denser. A 30m buffer, tuned to Atlanta's density,
# missed the nearest grid cell entirely for most route segments in every other
# city, silently zeroing out canopy shade even where real tree cover exists.
CANOPY_QUERY_BUFFER_M = 150.0
TREE_HEIGHT_SHADE_DENSITY: dict[str | None, float] = {
    None: 0.70,
    "<5": 0.50,
    "5-10": 0.65,
    "10-20": 0.80,
    ">20": 0.90,
}

DEFAULT_TREE_HEIGHT_M = 10.0
NLCD_ELEVATION_BASELINE_DEG = 45.0
NLCD_ELEVATION_SCALE_CAP = 2.0


def _nlcd_elevation_scale(elevation_deg: float) -> float:
    """Scale factor for NLCD canopy %, reflecting that the same real canopy
    casts a wider ground shadow at low sun angles — bounded so it can't run
    away, since NLCD gives no discrete tree position/height to project
    geometrically the way discrete OSM trees or buildings can be. 1.0x at
    the ~45 degree baseline (where shadow_length_multiplier is exactly
    1.0), growing below that, capped at 2.0x."""
    current_mult = shadow_length_multiplier(elevation_deg)
    if current_mult is None:
        return 1.0
    baseline_mult = shadow_length_multiplier(NLCD_ELEVATION_BASELINE_DEG) or 1.0
    return min(NLCD_ELEVATION_SCALE_CAP, max(1.0, current_mult / baseline_mult))


def height_to_density_bucket(height_m: float | None) -> str | None:
    if height_m is None:
        return None
    if height_m < 5:
        return "<5"
    if height_m < 10:
        return "5-10"
    if height_m < 20:
        return "10-20"
    return ">20"


def _meters_to_lon_degrees(meters: float, lat: float) -> float:
    cos_lat = max(0.01, abs(math.cos(math.radians(lat))))
    return meters / (111320.0 * cos_lat)


def compute_segment_canopy_shade(
    segment_line: LineString,
    segment_centroid_lat: float,
    segment_centroid_lon: float,
    dt: datetime,
    nlcd_rows: list[dict],
    osm_trees: list[dict],
    solar: SolarPosition,
) -> dict[str, float | int]:
    """Return canopy shade metrics for one route segment.

    `nlcd_rows` and `osm_trees` are candidates already narrowed to this segment's
    buffer by the caller (see `pipeline._segment_candidates`) — this function no
    longer queries PostGIS itself so a route's canopy shade can be computed from
    a single corridor-wide fetch instead of one query per segment.
    """
    day_of_year = dt.timetuple().tm_yday

    nlcd_tcc_avg = float(np.mean([r["tcc_percent"] for r in nlcd_rows])) if nlcd_rows else 0.0

    osm_shade_fraction = 0.0
    if osm_trees:
        total_weighted_length = 0.0
        segment_length = segment_line.length
        if segment_length > 0:
            for tree in osm_trees:
                tree_lat = float(tree["lat"])
                tree_lon = float(tree["lon"])
                tree_point = Point(tree_lon, tree_lat)
                crown_radius = float(tree["crown_radius_m"] or 4.5)
                crown_deg = _meters_to_lon_degrees(crown_radius, tree_lat)
                crown_circle = tree_point.buffer(crown_deg)

                sf = seasonal_canopy_factor(
                    lat=tree_lat,
                    day_of_year=day_of_year,
                    is_deciduous=tree["is_deciduous"],
                )
                density_bucket = height_to_density_bucket(tree["height_m"])
                density = TREE_HEIGHT_SHADE_DENSITY.get(density_bucket, 0.70)
                effective_fraction = sf * density
                if effective_fraction <= 0.2:
                    continue

                tree_height_m = float(tree["height_m"]) if tree["height_m"] else DEFAULT_TREE_HEIGHT_M
                projected_shadow = project_shadow_for_footprint(crown_circle, tree_height_m, tree_lat, solar)
                shadow_shape = projected_shadow if projected_shadow is not None else crown_circle

                intersection = segment_line.intersection(shadow_shape)
                if not intersection.is_empty:
                    total_weighted_length += intersection.length * effective_fraction

            osm_shade_fraction = min(1.0, total_weighted_length / segment_length)

    nlcd_seasonal = seasonal_canopy_factor(
        lat=segment_centroid_lat,
        day_of_year=day_of_year,
        is_deciduous=None,
    )
    nlcd_shade_fraction = min(
        1.0,
        (nlcd_tcc_avg / 100.0) * nlcd_seasonal * _nlcd_elevation_scale(solar.elevation_deg),
    )

    if osm_trees:
        osm_completeness = min(1.0, len(osm_trees) / 5.0)
        blended = (
            osm_shade_fraction * osm_completeness
            + nlcd_shade_fraction * (1.0 - osm_completeness * 0.7)
        )
        # OSM's individual tree layer is sparse almost everywhere — most
        # street trees were never individually mapped. A handful of nearby
        # OSM tags that don't happen to overlap this exact segment line means
        # "we don't have good local tree data here," not "there is confirmed
        # no canopy" — that shouldn't be allowed to discount the NLCD
        # baseline below what it'd be with no OSM data at all. Only let OSM
        # raise the estimate (when it shows real, precise coverage NLCD's
        # coarser grid might undercount), never lower it.
        shade_fraction = max(blended, nlcd_shade_fraction)
    else:
        shade_fraction = nlcd_shade_fraction

    return {
        "canopy_shade_fraction": min(1.0, max(0.0, shade_fraction)),
        "nlcd_tcc_avg": nlcd_tcc_avg,
        "osm_tree_count": len(osm_trees),
        "seasonal_factor": nlcd_seasonal,
    }
