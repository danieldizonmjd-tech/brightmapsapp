"""Score and rank routes by shade coverage and bike infrastructure.

This module provides:
- ShadeScorer: Standard interface for async shade scoring
- score_route_shade: Legacy synchronous route scoring
- rank_routes: Multi-factor route ranking with composite scores

All scores follow the convention: 0.0 = worst for pedestrians, 1.0 = best
(i.e., higher shade_score = more shade = better for walkers in sun)
"""
import logging
from datetime import datetime, timezone
from typing import List, Optional, Dict, Any

from shapely.geometry import Point
from shapely.prepared import prep

logger = logging.getLogger("brightmaps.shade_scorer")

from backend.routing import sample_points_along_route
from backend.config import SHADOW_SAMPLE_INTERVAL
from backend.shadow import (
    ShadowGeometryEngine,
    RouteShadeResult,
    SegmentShadeResult,
    ShadeSource,
    get_hourly_shade_forecast,
)
from backend.solar import SolarPositionCalculator


class ShadeScorer:
    """
    Standard interface for route shade scoring.
    
    This class provides an async API for scoring individual segments
    and entire routes. It wraps the ShadowGeometryEngine for production
    use and handles edge cases gracefully.
    
    Example:
        scorer = ShadeScorer(buildings, trees, lat=33.749, lng=-84.388)
        
        # Score a single segment
        score = await scorer.score_segment({
            "lng": -84.388,
            "lat": 33.749,
            "dt": datetime.now(timezone.utc),
        })
        
        # Score an entire route
        result = await scorer.score_route(route_coords, dt)
        print(f"Route is {result['avg_shade']:.0%} shaded")
    """
    
    def __init__(
        self,
        buildings: Optional[List[dict]] = None,
        trees: Optional[List[dict]] = None,
        lat: float = 33.749,
        lng: float = -84.388,
    ):
        """
        Initialize the shade scorer.
        
        Args:
            buildings: Building footprint data with heights
            trees: Tree canopy data
            lat, lng: Center location for sun calculations
        """
        self.buildings = buildings or []
        self.trees = trees or []
        self.center_lat = lat
        self.center_lng = lng
        self._engine: Optional[ShadowGeometryEngine] = None
        self._solar_calc = SolarPositionCalculator(lat, lng)
    
    def _get_engine(self) -> ShadowGeometryEngine:
        """Lazily initialize the shadow engine."""
        if self._engine is None:
            self._engine = ShadowGeometryEngine(
                buildings=self.buildings,
                trees=self.trees,
                center_lat=self.center_lat,
                center_lng=self.center_lng,
            )
        return self._engine
    
    async def score_segment(self, segment_data: dict) -> float:
        """
        Score a single segment for shade coverage.
        
        Args:
            segment_data: Dict with keys:
                - lng: Longitude
                - lat: Latitude
                - dt: Optional datetime (defaults to now)
                
        Returns:
            Shade score from 0.0 (full sun) to 1.0 (full shade)
        """
        try:
            lng = segment_data.get("lng", 0.0)
            lat = segment_data.get("lat", 0.0)
            dt = segment_data.get("dt") or datetime.now(timezone.utc)
            
            if isinstance(dt, str):
                dt = datetime.fromisoformat(dt.replace("Z", "+00:00"))
            if dt.tzinfo is None:
                dt = dt.replace(tzinfo=timezone.utc)
            
            # Check if it's night
            sun_pos = self._solar_calc.get_position(dt)
            if not sun_pos.is_daylight:
                # At night, shade is irrelevant — return 1.0 (best for pedestrian)
                return 1.0
            
            engine = self._get_engine()
            results = engine.compute_segment_shades([(lng, lat)], dt)
            
            if results:
                return results[0].shade_score
            return 0.0
            
        except Exception as e:
            logger.warning("Error scoring segment: %s", e)
            return 0.5  # Neutral score on error
    
    async def score_route(
        self,
        route_coords: list,
        dt: Optional[datetime] = None,
    ) -> dict:
        """
        Score an entire route for shade coverage.
        
        Args:
            route_coords: List of [lng, lat] or (lng, lat) coordinates
            dt: Optional datetime for scoring. Defaults to now.
            
        Returns:
            Dict with:
                - avg_shade: Average shade score (0.0-1.0)
                - shade_timeline: List of per-segment results
                - shaded_segments: List of coordinates in shade
                - shaded_distance_m: Distance in shade (meters)
                - total_distance_m: Total route distance (meters)
                - sun_intensity: Current sun intensity (0.0-1.0)
                - shade_by_source: Breakdown by shade source
        """
        try:
            if dt is None:
                dt = datetime.now(timezone.utc)
            if isinstance(dt, str):
                dt = datetime.fromisoformat(dt.replace("Z", "+00:00"))
            if dt.tzinfo is None:
                dt = dt.replace(tzinfo=timezone.utc)
            
            # Check if it's night
            sun_pos = self._solar_calc.get_position(dt)
            if not sun_pos.is_daylight:
                # At night, the route is "fully shaded" (no sun)
                return {
                    "avg_shade": 1.0,
                    "shade_timeline": [],
                    "shaded_segments": [],
                    "shaded_distance_m": 0.0,
                    "total_distance_m": 0.0,
                    "sun_intensity": 0.0,
                    "shade_by_source": {"none": 1.0},
                    "is_night": True,
                }
            
            # Convert coords to tuples
            coords = [(c[0], c[1]) for c in route_coords]
            
            engine = self._get_engine()
            result = engine.compute_route_shade(coords, dt, SHADOW_SAMPLE_INTERVAL)
            
            # Build timeline
            timeline = [
                {
                    "lng": s.lng,
                    "lat": s.lat,
                    "shade": s.shade_score,
                    "source": s.shade_source.value,
                }
                for s in result.segments
            ]
            
            # Get shaded segments
            shaded = [
                [s.lng, s.lat]
                for s in result.segments
                if s.shade_score > 0.5
            ]
            
            return {
                "avg_shade": result.avg_shade,
                "shade_timeline": timeline,
                "shaded_segments": shaded,
                "shaded_distance_m": result.shaded_distance_m,
                "total_distance_m": result.total_distance_m,
                "sun_intensity": result.avg_sun_intensity,
                "shade_by_source": result.shade_by_source,
                "is_night": False,
            }
            
        except Exception as e:
            logger.error("Error scoring route: %s", e, exc_info=True)
            return {
                "avg_shade": 0.5,
                "shade_timeline": [],
                "shaded_segments": [],
                "shaded_distance_m": 0.0,
                "total_distance_m": 0.0,
                "sun_intensity": 0.5,
                "shade_by_source": {},
                "error": str(e),
            }
    
    async def get_shade_forecast(
        self,
        route_coords: list,
        date: datetime,
    ) -> List[dict]:
        """
        Get hourly shade forecast for a route on a given date.
        
        Args:
            route_coords: Route coordinates
            date: Date for forecast
            
        Returns:
            List of {"hour": int, "shade_pct": float, "intensity": float}
        """
        try:
            coords = [(c[0], c[1]) for c in route_coords]
            
            return get_hourly_shade_forecast(
                coords,
                date,
                self.center_lat,
                self.center_lng,
                self.buildings,
                self.trees,
            )
        except Exception as e:
            logger.error("Error getting shade forecast: %s", e)
            return []


# ── Legacy API ─────────────────────────────────────────────────────────────────


def score_route_shade(
    polyline: List[List[float]],
    shadow_geometry,
    sample_interval_m: float = SHADOW_SAMPLE_INTERVAL,
) -> dict:
    """
    Score a route by shade coverage.

    Args:
        polyline: [[lng, lat], ...] route coordinates
        shadow_geometry: Shapely geometry of merged shadows (or None)
        sample_interval_m: distance between sample points

    Returns:
        dict with 'avg_shade_percent', 'shade_segments' (per-sample shade data)
    """
    samples = sample_points_along_route(polyline, sample_interval_m)

    if not samples:
        return {"avg_shade_percent": 0, "shade_segments": []}

    if shadow_geometry is None:
        segments = [
            {"lng": s[0], "lat": s[1], "shade_level": 0}
            for s in samples
        ]
        return {"avg_shade_percent": 0, "shade_segments": segments}

    # Use prepared geometry for faster point-in-polygon checks
    prepared_shadow = prep(shadow_geometry)
    shaded_count = 0
    segments = []

    for lng, lat in samples:
        point = Point(lng, lat)
        in_shade = prepared_shadow.covers(point)
        shade_level = 1.0 if in_shade else 0.0
        if in_shade:
            shaded_count += 1
        segments.append({
            "lng": round(lng, 6),
            "lat": round(lat, 6),
            "shade_level": shade_level,
        })

    avg_shade = (shaded_count / len(samples)) * 100 if samples else 0

    return {
        "avg_shade_percent": round(avg_shade, 1),
        "shade_segments": segments,
    }


def rank_routes(
    routes: List[dict],
    shade_preference: float = 0.5,
    safety_preference: float = 0.5,
    infra_preference: float = 0.0,
    effort_preference: float = 0.0,
    lighting_preference: float = 0.0,
    traffic_preference: float = 0.0,
    microclimate_preference: float = 0.0,
) -> List[dict]:
    """
    Rank routes by composite score combining speed, shade, safety, infra, and effort.

    Args:
        routes: list of route dicts (must have 'duration_min', 'shade_score', 'safety_score')
        shade_preference: 0-1, where 1 = fully prioritize shade
        safety_preference: 0-1, where 1 = fully prioritize safety
        infra_preference: 0-1, weight given to confirmed OSM infra coverage
        effort_preference: 0-1, weight given to low elevation gain (flat routes)

    Returns:
        Sorted list with added 'composite_score', 'name', and 'route_type' fields.
    """
    if not routes:
        return []

    # Normalize duration (lower is better → invert)
    max_dur = max(r["duration_min"] for r in routes) or 1
    min_dur = min(r["duration_min"] for r in routes) or 0

    for route in routes:
        dur = route["duration_min"]
        if max_dur > min_dur:
            speed_score = (1 - (dur - min_dur) / (max_dur - min_dur)) * 100
        else:
            speed_score = 100

        shade_score = route.get("shade_score", {}).get("avg_shade_percent", 0)
        safety_score = route.get("safety_score", 1.0) * 100
        infra_score = route.get("infra_coverage", 0.0) * 100
        surface_score = route.get("surface_score", 0.7) * 100
        facility_score = (infra_score * 0.65) + (surface_score * 0.35)
        lighting_score = route.get("lighting_score", 0.85) * 100
        traffic_score = route.get("traffic_speed_score", 0.7) * 100
        microclimate_score = route.get("microclimate", {}).get("score", 55.0)

        # Effort score: 100 = flat, 0 = very hilly
        elev = route.get("elevation", {})
        gain = elev.get("gain", 0) or elev.get("elevation_gain", 0) or 0
        loss = elev.get("loss", 0) or elev.get("elevation_loss", 0) or 0
        dist_km = max(route.get("distance_m", 1) / 1000, 0.1)
        vert_per_km = (gain + loss) / dist_km
        effort_score = max(0, min(100, 100 - vert_per_km * 2.5))
        route["effort_score"] = round(effort_score, 1)

        sp = shade_preference
        safp = safety_preference
        infp = infra_preference
        effp = effort_preference
        litp = lighting_preference
        trafp = traffic_preference
        microp = microclimate_preference

        total_pref = sp + safp + infp + effp + litp + trafp + microp
        if total_pref > 1.0:
            sp /= total_pref
            safp /= total_pref
            infp /= total_pref
            effp /= total_pref
            litp /= total_pref
            trafp /= total_pref
            microp /= total_pref
            speed_weight = 0.0
        else:
            speed_weight = 1.0 - total_pref

        composite = (
            (shade_score * sp)
            + (safety_score * safp)
            + (facility_score * infp)
            + (effort_score * effp)
            + (lighting_score * litp)
            + (traffic_score * trafp)
            + (microclimate_score * microp)
            + (speed_score * speed_weight)
            + route.get("bike_route_priority_bonus", 0)
            - route.get("preference_penalty", 0)
        )
        route["composite_score"] = round(composite, 1)

    routes.sort(key=lambda r: r["composite_score"], reverse=True)

    labels = ["Recommended", "Alternative 1", "Alternative 2", "Alternative 3"]
    for i, route in enumerate(routes):
        classified_type = _classify_route_type(route, routes)
        route["route_type"] = classified_type
        if classified_type == "car_free_trail":
            route["name"] = "Car-free trail"
            route["bike_route_badge"] = route.get("bike_route_badge") or "Car-free designated trail"
        else:
            route["name"] = labels[i] if i < len(labels) else f"Route {i+1}"

    return routes


def _classify_route_type(route: dict, all_routes: List[dict]) -> str:
    """Classify a route by its strongest attribute relative to the set."""
    if len(all_routes) <= 1:
        return "balanced"

    dur = route["duration_min"]
    shade = route.get("shade_score", {}).get("avg_shade_percent", 0)
    safety = route.get("safety_score", 1.0) * 100
    infra = route.get("infra_coverage", 0.0) * 100
    car_free = route.get("car_free_bike_coverage", 0.0) * 100
    effort = route.get("effort_score", 50)

    min_dur = min(r["duration_min"] for r in all_routes)
    max_shade = max(r.get("shade_score", {}).get("avg_shade_percent", 0) for r in all_routes)
    max_safety = max(r.get("safety_score", 1.0) * 100 for r in all_routes)
    max_infra = max(r.get("infra_coverage", 0.0) * 100 for r in all_routes)
    max_effort = max(r.get("effort_score", 50) for r in all_routes)

    # Assign type by strongest distinguishing attribute
    if car_free >= 70:
        return "car_free_trail"
    if dur == min_dur:
        return "fastest"
    if effort == max_effort and effort > 60:
        return "easiest"
    if safety == max_safety and safety > 70:
        return "safest"
    if shade == max_shade and shade > 20:
        return "scenic"
    if infra == max_infra and infra > 40:
        return "accessible"
    return "balanced"
