"""Shadow projection engine — projects building shadows as polygons.

This module provides:
- Building shadow projection as accurate polygons
- Tree canopy shade areas
- Per-segment shade scoring for routes
- Daily shade forecasts for route planning
- Caching at multiple levels for performance

The core ShadowGeometryEngine class computes shade coverage for route segments,
identifying whether shade comes from buildings, trees, or both.
"""
import logging
import math
import time as _time
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from enum import Enum
from functools import lru_cache
from typing import List, Tuple, Optional, Dict, Any

logger = logging.getLogger("brightmaps.shadow")

import numpy as np
from shapely.geometry import Point, Polygon, MultiPolygon, LineString, mapping
from shapely.ops import unary_union, transform as _transform
from shapely.prepared import prep

from backend.solar import (
    get_sun_position, get_shadow_length, get_shadow_direction,
    SolarPositionCalculator, SunPosition
)

# Meters per degree (latitude is constant; longitude varies with latitude)
METERS_PER_DEG_LAT = 111_320.0


def _meters_per_deg_lng(lat: float) -> float:
    return 111_320.0 * math.cos(math.radians(lat))


class ShadeSource(Enum):
    """Source of shade for a segment."""
    NONE = "none"
    BUILDING = "building"
    TREE = "tree"
    BOTH = "both"


@dataclass
class SegmentShadeResult:
    """Shade analysis result for a single route segment."""
    lat: float
    lng: float
    shade_score: float      # 0.0 (full sun) to 1.0 (full shade)
    shade_source: ShadeSource
    sun_intensity: float    # 0.0-1.0, how strong the sun is
    
    def to_dict(self) -> dict:
        return {
            "lat": round(self.lat, 6),
            "lng": round(self.lng, 6),
            "shade_score": round(self.shade_score, 3),
            "shade_source": self.shade_source.value,
            "sun_intensity": round(self.sun_intensity, 3),
        }


@dataclass
class RouteShadeResult:
    """Shade analysis result for an entire route."""
    avg_shade: float                    # 0.0-1.0
    avg_sun_intensity: float            # 0.0-1.0
    total_distance_m: float
    shaded_distance_m: float
    segments: List[SegmentShadeResult]
    shade_by_source: Dict[str, float]   # {"building": 0.4, "tree": 0.2, ...}
    
    def to_dict(self) -> dict:
        return {
            "avg_shade": round(self.avg_shade, 3),
            "avg_sun_intensity": round(self.avg_sun_intensity, 3),
            "total_distance_m": round(self.total_distance_m, 1),
            "shaded_distance_m": round(self.shaded_distance_m, 1),
            "shade_by_source": {k: round(v, 3) for k, v in self.shade_by_source.items()},
            "segments": [s.to_dict() for s in self.segments],
        }


def _meters_to_deg_offset(distance_m: float, bearing_deg: float, lat: float) -> Tuple[float, float]:
    """Convert a distance + bearing into (delta_lng, delta_lat) in degrees."""
    bearing_rad = math.radians(bearing_deg)
    dy = distance_m * math.cos(bearing_rad)  # north component
    dx = distance_m * math.sin(bearing_rad)  # east component
    return (dx / _meters_per_deg_lng(lat), dy / METERS_PER_DEG_LAT)


def project_building_shadow(
    footprint_coords: List[Tuple[float, float]],
    height: float,
    sun_azimuth: float,
    sun_elevation: float,
    center_lat: float = 33.749,
) -> Polygon | MultiPolygon | None:
    """
    Project a single building's shadow as a polygon.

    Args:
        footprint_coords: list of (lng, lat) tuples forming the building footprint
        height: building height in meters
        sun_azimuth: geographic azimuth of sun (0=N, 90=E)
        sun_elevation: sun elevation in degrees
        center_lat: latitude for accurate degree-to-meter conversion

    Returns:
        GeoJSON-compatible dict of the shadow polygon, or None if no shadow.
    """
    if sun_elevation <= 1 or sun_elevation >= 89:
        return None

    shadow_len = get_shadow_length(height, sun_elevation)
    if shadow_len <= 0.5:
        return None

    shadow_dir = get_shadow_direction(sun_azimuth)
    offset = _meters_to_deg_offset(shadow_len, shadow_dir, center_lat)

    # Shadow polygon = union of the building footprint and
    # the footprint translated by the shadow offset, connected edge-by-edge
    try:
        building_poly = Polygon(footprint_coords)
        if not building_poly.is_valid:
            building_poly = building_poly.buffer(0)
        if building_poly.is_empty:
            return None

        shadow_coords = [(x + offset[0], y + offset[1]) for x, y in footprint_coords]
        shadow_poly = Polygon(shadow_coords)
        if not shadow_poly.is_valid:
            shadow_poly = shadow_poly.buffer(0)

        # Build a proper swept shadow by connecting each building edge
        # to its projected shadow edge, forming individual quadrilateral strips
        swept_quads = []
        n = len(footprint_coords)
        for i in range(n):
            j = (i + 1) % n
            quad = Polygon([
                footprint_coords[i],
                footprint_coords[j],
                shadow_coords[j],
                shadow_coords[i],
            ])
            if quad.is_valid and not quad.is_empty:
                swept_quads.append(quad)

        # Union: building + shadow tip + all swept connecting quads
        parts = [building_poly, shadow_poly] + swept_quads
        full_shadow = unary_union(parts)
        if not full_shadow.is_valid:
            full_shadow = full_shadow.buffer(0)
        return full_shadow
    except Exception:
        return None


# ── Shadow result cache ──────────────────────────────────────────
from cachetools import TTLCache
from backend.config import SHADOW_CACHE_TTL
from backend.redis_store import RedisBackedTTLCache

_shadow_cache: TTLCache = RedisBackedTTLCache(
    maxsize=50,
    ttl=SHADOW_CACHE_TTL,
    namespace="shadow_geometry",
)
_NO_SHADOW = object()


def _cache_key(south: float, west: float, north: float, east: float, dt: datetime) -> str:
    """Round coordinates and time to create a cache key."""
    # Round coords to ~100m grid, time to 15-min buckets
    s = round(south, 3)
    w = round(west, 3)
    n = round(north, 3)
    e = round(east, 3)
    t = dt.strftime("%Y%m%d%H") + str(dt.minute // 15)
    return f"{s},{w},{n},{e},{t}"


def compute_shadow_map(
    buildings: List[dict],
    lat: float,
    lng: float,
    dt: datetime,
    trees: Optional[List[dict]] = None,
    bbox: Optional[Tuple[float, float, float, float]] = None,
) -> dict:
    """
    Compute merged shadow GeoJSON for a set of buildings at a given time.

    Args:
        buildings: list of dicts with 'footprint' (list of [lng, lat]) and 'height'
        lat, lng: center point for sun position calculation
        dt: datetime for sun position

    Returns:
        GeoJSON FeatureCollection with shadow polygons.
    """
    sun = get_sun_position(lat, lng, dt)

    if sun["elevation"] <= 0:
        return {
            "type": "FeatureCollection",
            "features": [],
            "sun_position": sun,
        }

    _t0 = _time.time()

    # Reuse cached unary_union results when bbox is provided (common for map overlay
    # refreshes on pan/zoom). This makes /shadow-map dramatically cheaper.
    merged = get_shadow_union_geometry(
        buildings, lat, lng, dt, trees=trees, bbox=bbox
    )

    if isinstance(merged, (Polygon, MultiPolygon)):
        features = [{
            "type": "Feature",
            "geometry": mapping(merged),
            "properties": {"type": "shadow"},
        }]
    else:
        features = []

    elapsed = _time.time() - _t0
    logger.info(
        "Shadow map: %d buildings, sun_elev=%.1f° in %.2fs",
        len(buildings), sun["elevation"], elapsed,
    )
    return {
        "type": "FeatureCollection",
        "features": features,
        "sun_position": sun,
    }


def get_shadow_union_geometry(
    buildings: List[dict],
    lat: float,
    lng: float,
    dt: datetime,
    trees: Optional[List[dict]] = None,
    bbox: Optional[Tuple[float, float, float, float]] = None,
):
    """Get the merged shadow as a Shapely geometry for route scoring.
    
    Optionally includes tree canopy circles as shade sources.
    """
    cache_key = None
    if bbox is not None:
        south, west, north, east = bbox
        cache_key = _cache_key(south, west, north, east, dt)
        cached = _shadow_cache.get(cache_key)
        if cached is not None:
            return None if cached is _NO_SHADOW else cached

    sun = get_sun_position(lat, lng, dt)
    if sun["elevation"] <= 0:
        if cache_key is not None:
            _shadow_cache[cache_key] = _NO_SHADOW
        return None

    shadow_geoms = []
    for bldg in buildings:
        coords = [tuple(c) for c in bldg.get("footprint", [])]
        if len(coords) < 3:
            continue
        shadow = project_building_shadow(
            coords, bldg.get("height", 0.0), sun["azimuth"], sun["elevation"], center_lat=lat
        )
        if shadow is None:
            continue
        if not shadow.is_valid:
            shadow = shadow.buffer(0)
        if shadow.is_empty:
            continue
        shadow_geoms.append(shadow)

    if trees:
        shadow_geoms.extend(_tree_canopy_polygons(trees, lat))

    merged = None
    if shadow_geoms:
        merged = unary_union(shadow_geoms)
        if merged is not None and (not merged.is_valid):
            merged = merged.buffer(0)
        if merged is not None and merged.is_empty:
            merged = None

    if cache_key is not None:
        _shadow_cache[cache_key] = _NO_SHADOW if merged is None else merged

    return merged


def _tree_canopy_polygons(trees: List[dict], center_lat: float) -> List[Polygon]:
    """Convert tree data into canopy polygons using a local metres-based transform."""
    polys = []

    lng_m = _meters_per_deg_lng(center_lat)
    lat_m = METERS_PER_DEG_LAT

    def _to_m(x, y, z=None):
        return (x * lng_m, y * lat_m)

    def _to_deg(x, y, z=None):
        return (x / lng_m, y / lat_m)

    for t in trees:
        t_type = t.get("type")
        if t_type == "tree":
            try:
                radius_m = float(t.get("radius", 0.0) or 0.0)
                if radius_m <= 0:
                    continue
                pt_m = _transform(_to_m, Point(float(t["lng"]), float(t["lat"])))
                canopy_m = pt_m.buffer(radius_m, resolution=12)
                canopy = _transform(_to_deg, canopy_m)
                if canopy.is_valid and not canopy.is_empty:
                    polys.append(canopy)
            except Exception:
                continue
        elif t_type == "tree_row":
            try:
                from shapely.geometry import LineString
                coords = [(c[0], c[1]) for c in t.get("coords", [])]
                if len(coords) < 2:
                    continue
                width_m = float(t.get("width", 0.0) or 0.0)
                if width_m <= 0:
                    continue
                line_m = _transform(_to_m, LineString(coords))
                buffered_m = line_m.buffer(width_m / 2.0, cap_style=1)
                buffered = _transform(_to_deg, buffered_m)
                if buffered.is_valid and not buffered.is_empty:
                    polys.append(buffered)
            except Exception:
                continue
        elif t_type == "canopy_polygon":
            try:
                coords = [(c[0], c[1]) for c in t.get("coords", [])]
                if len(coords) < 3:
                    continue
                if coords[0] != coords[-1]:
                    coords.append(coords[0])
                canopy = Polygon(coords)
                if not canopy.is_valid:
                    canopy = canopy.buffer(0)
                if canopy.is_valid and not canopy.is_empty:
                    polys.append(canopy)
            except Exception:
                continue

    return polys


# ── Shadow Geometry Engine ─────────────────────────────────────────────────────

# Additional caches for the engine
_daily_forecast_cache: TTLCache = RedisBackedTTLCache(
    maxsize=100,
    ttl=3600,
    namespace="shadow_daily_forecast",
)  # 1 hour


class ShadowGeometryEngine:
    """
    Engine for computing shade coverage along route segments.
    
    This class provides detailed shade analysis for routes, including:
    - Per-segment shade scores (0.0 = full sun, 1.0 = full shade)
    - Shade source identification (building, tree, both, none)
    - Future time shade prediction for route planning
    - Daily shade forecasts at configurable intervals
    
    Example:
        engine = ShadowGeometryEngine(buildings, trees, center_lat=33.749)
        results = engine.compute_segment_shades(route_coords, dt)
        for seg in results:
            print(f"{seg.shade_score:.0%} shade from {seg.shade_source.value}")
    """
    
    def __init__(
        self,
        buildings: List[dict],
        trees: Optional[List[dict]] = None,
        center_lat: float = 33.749,
        center_lng: float = -84.388,
    ):
        """
        Initialize the shadow engine with building and tree data.
        
        Args:
            buildings: List of building dicts with 'footprint' and 'height'
            trees: Optional list of tree dicts
            center_lat: Center latitude for coordinate conversions
            center_lng: Center longitude for sun position calculations
        """
        self.buildings = buildings or []
        self.trees = trees or []
        self.center_lat = center_lat
        self.center_lng = center_lng
        self._solar_calc = SolarPositionCalculator(center_lat, center_lng)
        
        # Pre-compute tree polygons (they don't change with time)
        self._tree_polygons = _tree_canopy_polygons(self.trees, center_lat) if trees else []
        self._prepared_trees = prep(unary_union(self._tree_polygons)) if self._tree_polygons else None
    
    def _compute_building_shadows(self, dt: datetime) -> Tuple[Optional[Any], SunPosition]:
        """Compute merged building shadow geometry for a specific time."""
        sun_pos = self._solar_calc.get_position(dt)
        
        if not sun_pos.is_daylight or sun_pos.elevation <= 1:
            return None, sun_pos
        
        shadow_geoms = []
        for bldg in self.buildings:
            coords = [tuple(c) for c in bldg.get("footprint", [])]
            if len(coords) < 3:
                continue
            shadow = project_building_shadow(
                coords,
                bldg.get("height", 0.0),
                sun_pos.azimuth,
                sun_pos.elevation,
                center_lat=self.center_lat,
            )
            if shadow is not None and shadow.is_valid and not shadow.is_empty:
                shadow_geoms.append(shadow)
        
        if not shadow_geoms:
            return None, sun_pos
        
        merged = unary_union(shadow_geoms)
        if merged is not None and not merged.is_valid:
            merged = merged.buffer(0)
        if merged is not None and merged.is_empty:
            merged = None
        
        return merged, sun_pos
    
    def compute_segment_shades(
        self,
        segment_coords: List[Tuple[float, float]],
        dt: Optional[datetime] = None,
    ) -> List[SegmentShadeResult]:
        """
        Compute shade scores for each coordinate in a list.
        
        Args:
            segment_coords: List of (lng, lat) tuples
            dt: Datetime for shade calculation. Defaults to now.
            
        Returns:
            List of SegmentShadeResult, one per input coordinate.
        """
        if dt is None:
            dt = datetime.now(timezone.utc)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        
        building_shadows, sun_pos = self._compute_building_shadows(dt)
        prepared_buildings = prep(building_shadows) if building_shadows else None
        
        results = []
        for lng, lat in segment_coords:
            point = Point(lng, lat)
            
            in_building_shade = (
                prepared_buildings is not None and prepared_buildings.covers(point)
            )
            in_tree_shade = (
                self._prepared_trees is not None and self._prepared_trees.covers(point)
            )
            
            # Determine shade source
            if in_building_shade and in_tree_shade:
                shade_source = ShadeSource.BOTH
                shade_score = 1.0
            elif in_building_shade:
                shade_source = ShadeSource.BUILDING
                shade_score = 1.0
            elif in_tree_shade:
                shade_source = ShadeSource.TREE
                # Trees provide slightly less shade than buildings
                shade_score = 0.85
            else:
                shade_source = ShadeSource.NONE
                shade_score = 0.0
            
            results.append(SegmentShadeResult(
                lat=lat,
                lng=lng,
                shade_score=shade_score,
                shade_source=shade_source,
                sun_intensity=sun_pos.intensity,
            ))
        
        return results
    
    def compute_route_shade(
        self,
        route_coords: List[Tuple[float, float]],
        dt: Optional[datetime] = None,
        sample_interval_m: float = 6.0,
    ) -> RouteShadeResult:
        """
        Compute comprehensive shade analysis for a route.
        
        Args:
            route_coords: List of (lng, lat) tuples forming the route
            dt: Datetime for shade calculation. Defaults to now.
            sample_interval_m: Distance between sample points in meters
            
        Returns:
            RouteShadeResult with aggregate statistics and per-segment data
        """
        from backend.routing import sample_points_along_route
        
        if dt is None:
            dt = datetime.now(timezone.utc)
        
        # Sample points along the route
        polyline = [[c[0], c[1]] for c in route_coords]
        samples = sample_points_along_route(polyline, sample_interval_m)
        
        if not samples:
            return RouteShadeResult(
                avg_shade=0.0,
                avg_sun_intensity=0.0,
                total_distance_m=0.0,
                shaded_distance_m=0.0,
                segments=[],
                shade_by_source={},
            )
        
        # Compute shade for each sample point
        segment_results = self.compute_segment_shades(samples, dt)
        
        # Calculate aggregates
        total_shade = sum(s.shade_score for s in segment_results)
        total_intensity = sum(s.sun_intensity for s in segment_results)
        n = len(segment_results)
        
        avg_shade = total_shade / n if n > 0 else 0.0
        avg_intensity = total_intensity / n if n > 0 else 0.0
        
        total_distance_m = len(samples) * sample_interval_m
        shaded_distance_m = sum(
            sample_interval_m for s in segment_results if s.shade_score > 0.5
        )
        
        # Count shade by source
        source_counts = {
            "building": 0,
            "tree": 0,
            "both": 0,
            "none": 0,
        }
        for s in segment_results:
            source_counts[s.shade_source.value] += 1
        
        shade_by_source = {k: v / n for k, v in source_counts.items()} if n > 0 else {}
        
        return RouteShadeResult(
            avg_shade=avg_shade,
            avg_sun_intensity=avg_intensity,
            total_distance_m=total_distance_m,
            shaded_distance_m=shaded_distance_m,
            segments=segment_results,
            shade_by_source=shade_by_source,
        )


def compute_daily_shade_forecast(
    segment_coords: List[Tuple[float, float]],
    date: datetime,
    lat: float,
    lng: float,
    buildings: Optional[List[dict]] = None,
    trees: Optional[List[dict]] = None,
    interval_minutes: int = 15,
) -> Dict[str, float]:
    """
    Compute shade forecast for a route throughout a day.
    
    Calculates shade coverage at regular intervals from sunrise to sunset,
    providing a timeline of when the route will be shadiest.
    
    Args:
        segment_coords: List of (lng, lat) tuples to analyze
        date: Date for the forecast (time portion is ignored)
        lat, lng: Center location for sun position
        buildings: Building data (optional, will skip building shadows if None)
        trees: Tree data (optional)
        interval_minutes: Time between samples (default 15 minutes)
        
    Returns:
        Dict mapping ISO time strings to shade fractions (0.0-1.0)
        Example: {"2024-04-16T08:00:00+00:00": 0.85, ...}
    """
    # Generate cache key
    coord_hash = hash(tuple(segment_coords[:10]))  # First 10 points for key
    cache_key = f"forecast:{lat:.3f},{lng:.3f}:{date.date()}:{coord_hash}"
    
    cached = _daily_forecast_cache.get(cache_key)
    if cached is not None:
        return cached
    
    # Get sunrise/sunset times
    solar_calc = SolarPositionCalculator(lat, lng)
    if date.tzinfo is None:
        date = date.replace(tzinfo=timezone.utc)
    
    sunrise, sunset = solar_calc.get_sunrise_sunset(date)
    
    if sunrise is None and sunset is None:
        # Polar day/night — check if there's daylight
        if solar_calc.is_polar_night(date):
            logger.info("Polar night at %.2f, %.2f — no shade forecast", lat, lng)
            return {}
        elif solar_calc.is_polar_day(date):
            # Sample throughout the day
            sunrise = date.replace(hour=0, minute=0, second=0)
            sunset = date.replace(hour=23, minute=59, second=59)
    
    # Handle case where either sunrise or sunset is missing (shouldn't happen for normal days)
    if sunrise is None:
        sunrise = date.replace(hour=6, minute=0, second=0)
    if sunset is None:
        sunset = date.replace(hour=20, minute=0, second=0)
    
    # Handle case where sunset is before sunrise in UTC (e.g., Atlanta in summer)
    # sunset from previous evening, sunrise in morning
    if sunset < sunrise:
        # Adjust sunset to be after sunrise by adding a day
        sunset = sunset + timedelta(days=1)
    
    # Create engine with provided data
    engine = ShadowGeometryEngine(
        buildings=buildings or [],
        trees=trees,
        center_lat=lat,
        center_lng=lng,
    )
    
    forecast: Dict[str, float] = {}
    current_time = sunrise
    
    while current_time <= sunset:
        result = engine.compute_route_shade(segment_coords, current_time)
        iso_time = current_time.isoformat()
        forecast[iso_time] = result.avg_shade
        current_time += timedelta(minutes=interval_minutes)
    
    _daily_forecast_cache[cache_key] = forecast
    logger.info(
        "Daily shade forecast: %d time points from %s to %s",
        len(forecast),
        sunrise.strftime("%H:%M") if sunrise else "?",
        sunset.strftime("%H:%M") if sunset else "?",
    )
    
    return forecast


def get_hourly_shade_forecast(
    route_coords: List[Tuple[float, float]],
    date: datetime,
    lat: float,
    lng: float,
    buildings: Optional[List[dict]] = None,
    trees: Optional[List[dict]] = None,
) -> List[dict]:
    """
    Get shade forecast in hourly buckets.
    
    A simpler interface for the API endpoint that returns
    hourly shade percentages.
    
    Args:
        route_coords: Route to analyze
        date: Date for forecast
        lat, lng: Center location
        buildings, trees: Shade data sources
        
    Returns:
        List of {"hour": int, "shade_pct": float, "intensity": float}
    """
    # Get 15-minute forecast
    detailed = compute_daily_shade_forecast(
        route_coords, date, lat, lng, buildings, trees,
        interval_minutes=15,
    )
    
    if not detailed:
        return []
    
    # Aggregate to hourly
    hourly_data: Dict[int, List[float]] = {}
    solar_calc = SolarPositionCalculator(lat, lng)
    
    for iso_time, shade in detailed.items():
        try:
            dt = datetime.fromisoformat(iso_time)
            hour = dt.hour
            if hour not in hourly_data:
                hourly_data[hour] = []
            hourly_data[hour].append(shade)
        except Exception:
            continue
    
    result = []
    for hour in sorted(hourly_data.keys()):
        shades = hourly_data[hour]
        avg_shade = sum(shades) / len(shades) if shades else 0.0
        
        # Get sun intensity for this hour
        hour_dt = date.replace(hour=hour, minute=30, second=0, tzinfo=timezone.utc)
        sun_pos = solar_calc.get_position(hour_dt)
        
        result.append({
            "hour": hour,
            "shade_pct": round(avg_shade * 100, 1),
            "intensity": round(sun_pos.intensity * 100, 1),
            "elevation": round(sun_pos.elevation, 1),
        })
    
    return result
