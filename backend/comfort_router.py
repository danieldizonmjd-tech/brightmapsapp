"""
Weighted comfort routing graph for pedestrian/cyclist navigation.

Combines multiple environmental scorers (shade, safety, noise, AQI, green) into
composite route scoring and provides comfort-aware route alternatives.

All individual scores are normalized to 0.0 (worst) to 1.0 (best).
"""

from __future__ import annotations

import asyncio
import logging
import math
import uuid
from dataclasses import dataclass, field
from datetime import datetime
from typing import Any, Dict, List, Optional, Tuple

from backend.routing import get_routes, sample_points_along_route

logger = logging.getLogger("brightmaps.comfort_router")


# ── Conditional scorer imports ─────────────────────────────────────────────────
# These scorers may not exist yet; import conditionally with fallback stubs.

_SHADE_SCORER_AVAILABLE = False
_SAFETY_SCORER_AVAILABLE = False
_NOISE_SCORER_AVAILABLE = False
_AQI_SCORER_AVAILABLE = False
_GREEN_SCORER_AVAILABLE = False

try:
    from backend.shade_scorer import score_route_shade
    _SHADE_SCORER_AVAILABLE = True
except ImportError:
    logger.warning("shade_scorer not available; shade scoring disabled")

    def score_route_shade(polyline, shadow_geometry, sample_interval_m=6.0):
        return {"avg_shade_percent": 50.0, "shade_segments": []}

try:
    from backend.safety import score_path_safety
    _SAFETY_SCORER_AVAILABLE = True
except ImportError:
    logger.warning("safety scorer not available; safety scoring disabled")

    async def score_path_safety(polyline, safety_preference):
        return 0.75

try:
    # Expected module: backend.noise_scorer
    from backend.noise_scorer import NoiseScorer
    _NOISE_SCORER_AVAILABLE = True
except ImportError:
    logger.debug("noise_scorer not available; using neutral noise scores")

    class NoiseScorer:
        """Stub scorer when noise_scorer module is unavailable."""
        
        @dataclass
        class NoiseEstimate:
            score: float = 0.5
            est_db: float = 55.0
        
        def score_segment(self, data: dict) -> "NoiseScorer.NoiseEstimate":
            return self.NoiseEstimate()

try:
    # Expected module: backend.aqi_scorer
    from backend.aqi_scorer import AQIScorer
    _AQI_SCORER_AVAILABLE = True
except ImportError:
    logger.debug("aqi_scorer not available; using neutral AQI scores")

    class AQIScorer:
        """Stub scorer when aqi_scorer module is unavailable."""
        
        @dataclass
        class AQIEstimate:
            score: float = 0.5
            aqi_value: int = 50
            category: str = "Moderate"
        
        def score_location(self, lat: float, lng: float) -> "AQIScorer.AQIEstimate":
            return self.AQIEstimate()

try:
    # Expected module: backend.green_scorer
    from backend.green_scorer import GreenScorer
    _GREEN_SCORER_AVAILABLE = True
except ImportError:
    logger.debug("green_scorer not available; using neutral green scores")

    class GreenScorer:
        """Stub scorer when green_scorer module is unavailable."""
        
        @dataclass
        class GreenEstimate:
            score: float = 0.5
            tree_canopy_fraction: float = 0.3
            park_adjacent: bool = False
        
        def score_segment(self, data: dict) -> "GreenScorer.GreenEstimate":
            return self.GreenEstimate()


# ── Data Models ────────────────────────────────────────────────────────────────

@dataclass
class SegmentCompositeScore:
    """Composite score for a single route segment."""
    
    segment_id: str
    shade_score: float  # 0.0 (no shade) to 1.0 (full shade)
    safety_score: float  # 0.0 (dangerous) to 1.0 (safest)
    noise_score: float  # 0.0 (loudest) to 1.0 (quietest)
    aqi_score: float  # 0.0 (worst air) to 1.0 (best air)
    green_score: float  # 0.0 (no greenery) to 1.0 (lush)
    composite_score: float  # Weighted combination
    composite_label: str  # "Excellent", "Good", "Fair", "Poor"
    
    # Optional coordinate for the segment center
    lat: Optional[float] = None
    lng: Optional[float] = None


@dataclass
class RouteSummary:
    """Summary statistics for a complete route's comfort scores."""
    
    avg_comfort_score: float
    avg_shade_score: float
    avg_safety_score: float
    avg_noise_score: float
    avg_aqi_score: float
    avg_green_score: float
    shaded_percentage: float
    highlights: List[str] = field(default_factory=list)  # ["72% shaded", "Park-adjacent"]
    warnings: List[str] = field(default_factory=list)    # ["Crosses busy intersection"]


@dataclass
class ComfortRoute:
    """A route with full comfort scoring breakdown."""
    
    route_id: str
    geometry: List[List[float]]  # [[lng, lat], ...] GeoJSON format
    distance_m: float
    duration_s: float
    duration_min: float
    segments: List[SegmentCompositeScore]
    summary: RouteSummary
    is_recommended: bool
    recommendation_reason: str  # "Shadiest", "Safest", "Fastest", "Best Overall"
    
    # Original route data preserved
    name: str = ""
    source: str = ""
    directions_steps: List[dict] = field(default_factory=list)


# ── Default Weights ────────────────────────────────────────────────────────────

DEFAULT_WEIGHTS = {
    "shade": 0.30,
    "safety": 0.25,
    "noise": 0.15,
    "aqi": 0.15,
    "green": 0.15,
}


# ── Weather-Conditional Weight Adjustment ──────────────────────────────────────

def get_weather_adjusted_weights(weather: dict) -> dict:
    """
    Adjust comfort weights based on current weather conditions.
    
    Args:
        weather: Dict with optional keys:
            - temp_f: Temperature in Fahrenheit
            - cloud_cover: 0.0 (clear) to 1.0 (overcast)
            - is_night: Boolean
            - aqi: Air Quality Index value
            - is_raining: Boolean
            - humidity: 0.0 to 1.0
    
    Returns:
        Normalized weight dict summing to 1.0
    """
    base = dict(DEFAULT_WEIGHTS)
    
    temp = weather.get("temp_f", 70)
    cloud_cover = weather.get("cloud_cover", 0.5)
    is_night = weather.get("is_night", False)
    aqi = weather.get("aqi", 50)
    is_raining = weather.get("is_raining", False)
    humidity = weather.get("humidity", 0.5)
    
    # Hot and sunny → boost shade and green weights
    if temp > 85 and cloud_cover < 0.3:
        base["shade"] = 0.45
        base["green"] = 0.20  # Trees provide cooling
        base["noise"] = 0.10
        base["aqi"] = 0.10
    
    # Very hot (>95°F) → shade becomes critical
    if temp > 95:
        base["shade"] = 0.50
        base["green"] = 0.25
        base["safety"] = 0.15
        base["noise"] = 0.05
        base["aqi"] = 0.05
    
    # Night time → boost safety, shade irrelevant
    if is_night:
        base["safety"] = 0.45
        base["shade"] = 0.05  # Shade irrelevant at night
        base["noise"] = 0.20
        base["green"] = 0.15
        base["aqi"] = 0.15
    
    # High AQI day → boost AQI weight, prefer green areas (trees filter air)
    if aqi > 100:
        base["aqi"] = 0.30
        base["green"] = 0.20
        base["shade"] = 0.20
        base["safety"] = 0.20
        base["noise"] = 0.10
    
    # Very poor air quality (>150)
    if aqi > 150:
        base["aqi"] = 0.40
        base["green"] = 0.25
    
    # Cloudy day → reduce shade importance
    if cloud_cover > 0.7:
        base["shade"] = 0.15
        base["safety"] = 0.30
        base["green"] = 0.20
    
    # Rainy → prioritize safety and covered areas (implied by shade)
    if is_raining:
        base["safety"] = 0.35
        base["shade"] = 0.25  # Shade may indicate covered walkways
        base["noise"] = 0.15
        base["aqi"] = 0.10
        base["green"] = 0.15
    
    # High humidity (>80%) makes heat worse
    if humidity > 0.8 and temp > 80:
        base["shade"] = max(base["shade"], 0.40)
        base["green"] = max(base["green"], 0.20)
    
    # Normalize to sum to 1.0
    total = sum(base.values())
    if total > 0:
        return {k: v / total for k, v in base.items()}
    return dict(DEFAULT_WEIGHTS)


def _composite_label(score: float) -> str:
    """Convert a 0-1 composite score to a human-readable label."""
    if score >= 0.80:
        return "Excellent"
    elif score >= 0.60:
        return "Good"
    elif score >= 0.40:
        return "Fair"
    else:
        return "Poor"


# ── CompositeScorer ────────────────────────────────────────────────────────────

class CompositeScorer:
    """
    Combines all environmental scorers into weighted composite scores.
    
    Each scorer module returns values normalized to 0.0 (worst) to 1.0 (best).
    The composite score is a weighted average of all individual scores.
    """
    
    def __init__(self, preferences: dict = None):
        """
        Initialize with custom weight preferences.
        
        Args:
            preferences: Dict with keys "shade", "safety", "noise", "aqi", "green".
                         Values are relative weights (will be normalized).
        """
        self.weights = self._normalize_weights(preferences or DEFAULT_WEIGHTS)
        
        # Initialize scorer instances
        self._noise_scorer = NoiseScorer()
        self._aqi_scorer = AQIScorer()
        self._green_scorer = GreenScorer()
    
    def _normalize_weights(self, weights: dict) -> dict:
        """Ensure weights sum to 1.0."""
        base = dict(DEFAULT_WEIGHTS)
        base.update(weights)
        total = sum(base.values())
        if total > 0:
            return {k: v / total for k, v in base.items()}
        return DEFAULT_WEIGHTS
    
    def update_weights(self, preferences: dict):
        """Update weights dynamically (e.g., based on weather)."""
        self.weights = self._normalize_weights(preferences)
    
    async def score_segment(
        self,
        segment_coords: List[Tuple[float, float]],
        dt: datetime,
        shadow_geometry=None,
        incidents: List[dict] = None,
    ) -> SegmentCompositeScore:
        """
        Score a single route segment using all available scorers.
        
        Args:
            segment_coords: List of (lng, lat) tuples for the segment
            dt: Datetime for time-dependent calculations (shade, safety)
            shadow_geometry: Pre-computed shadow geometry (Shapely) or None
            incidents: Pre-fetched crime incidents for the area
        
        Returns:
            SegmentCompositeScore with all individual and composite scores
        """
        segment_id = str(uuid.uuid4())[:8]
        
        # Calculate center point for coordinate-based scorers
        if segment_coords:
            center_lng = sum(c[0] for c in segment_coords) / len(segment_coords)
            center_lat = sum(c[1] for c in segment_coords) / len(segment_coords)
        else:
            center_lng, center_lat = None, None
        
        # Prepare polyline in [[lng, lat], ...] format for existing scorers
        polyline = [[c[0], c[1]] for c in segment_coords] if segment_coords else []
        
        # ── Score: Shade ───────────────────────────────────────────────────────
        if _SHADE_SCORER_AVAILABLE and shadow_geometry is not None:
            shade_result = score_route_shade(polyline, shadow_geometry)
            shade_score = shade_result.get("avg_shade_percent", 0) / 100.0
        else:
            # Neutral score when shade data unavailable
            shade_score = 0.5
        
        # ── Score: Safety ──────────────────────────────────────────────────────
        if _SAFETY_SCORER_AVAILABLE:
            try:
                safety_score = await score_path_safety(polyline, safety_preference=1.0)
            except Exception as e:
                logger.warning("Safety scoring error: %s", e)
                safety_score = 0.75  # Conservative fallback
        else:
            safety_score = 0.75
        
        # ── Score: Noise ───────────────────────────────────────────────────────
        try:
            segment_data = {"coords": segment_coords, "polyline": polyline}
            noise_result = self._noise_scorer.score_segment(segment_data)
            # Handle both sync and async scorers
            if asyncio.iscoroutine(noise_result):
                noise_result = await noise_result
            noise_score = getattr(noise_result, "score", 0.5)
        except Exception as e:
            logger.debug("Noise scoring error: %s", e)
            noise_score = 0.5
        
        # ── Score: AQI ─────────────────────────────────────────────────────────
        if center_lat is not None and center_lng is not None:
            try:
                aqi_result = self._aqi_scorer.score_location(center_lat, center_lng)
                # Handle both sync and async scorers
                if asyncio.iscoroutine(aqi_result):
                    aqi_result = await aqi_result
                aqi_score = getattr(aqi_result, "score", 0.5)
            except Exception as e:
                logger.debug("AQI scoring error: %s", e)
                aqi_score = 0.5
        else:
            aqi_score = 0.5
        
        # ── Score: Green ───────────────────────────────────────────────────────
        try:
            green_result = self._green_scorer.score_segment({"coords": segment_coords})
            # Handle both sync and async scorers
            if asyncio.iscoroutine(green_result):
                green_result = await green_result
            green_score = getattr(green_result, "score", 0.5)
        except Exception as e:
            logger.debug("Green scoring error: %s", e)
            green_score = 0.5
        
        # ── Composite Score ────────────────────────────────────────────────────
        composite = (
            shade_score * self.weights["shade"]
            + safety_score * self.weights["safety"]
            + noise_score * self.weights["noise"]
            + aqi_score * self.weights["aqi"]
            + green_score * self.weights["green"]
        )
        
        return SegmentCompositeScore(
            segment_id=segment_id,
            shade_score=round(shade_score, 3),
            safety_score=round(safety_score, 3),
            noise_score=round(noise_score, 3),
            aqi_score=round(aqi_score, 3),
            green_score=round(green_score, 3),
            composite_score=round(composite, 3),
            composite_label=_composite_label(composite),
            lat=center_lat,
            lng=center_lng,
        )
    
    async def score_route(
        self,
        route_coords: List[List[float]],
        dt: datetime,
        segment_length_m: float = 50.0,
        shadow_geometry=None,
        incidents: List[dict] = None,
    ) -> List[SegmentCompositeScore]:
        """
        Score all segments of a route.
        
        Args:
            route_coords: [[lng, lat], ...] full route polyline
            dt: Datetime for time-dependent calculations
            segment_length_m: Target length for each segment
            shadow_geometry: Pre-computed shadow geometry for the route corridor
            incidents: Pre-fetched crime incidents for the area
        
        Returns:
            List of SegmentCompositeScore for each segment
        """
        if not route_coords or len(route_coords) < 2:
            return []
        
        # Split route into segments
        segments = self._split_into_segments(route_coords, segment_length_m)
        
        # Score each segment concurrently
        tasks = [
            self.score_segment(seg, dt, shadow_geometry, incidents)
            for seg in segments
        ]
        
        scored_segments = await asyncio.gather(*tasks, return_exceptions=True)
        
        # Filter out errors and return valid scores
        results = []
        for seg in scored_segments:
            if isinstance(seg, SegmentCompositeScore):
                results.append(seg)
            elif isinstance(seg, Exception):
                logger.warning("Segment scoring error: %s", seg)
        
        return results
    
    def _split_into_segments(
        self,
        coords: List[List[float]],
        target_length_m: float,
    ) -> List[List[Tuple[float, float]]]:
        """Split a route into segments of approximately target_length_m."""
        if len(coords) < 2:
            return [[(c[0], c[1]) for c in coords]] if coords else []
        
        segments = []
        current_segment = [(coords[0][0], coords[0][1])]
        current_length = 0.0
        
        for i in range(1, len(coords)):
            prev = coords[i - 1]
            curr = coords[i]
            
            # Calculate distance between consecutive points
            dist = self._haversine(prev[1], prev[0], curr[1], curr[0])
            current_length += dist
            current_segment.append((curr[0], curr[1]))
            
            # Start new segment if target length reached
            if current_length >= target_length_m:
                segments.append(current_segment)
                current_segment = [(curr[0], curr[1])]
                current_length = 0.0
        
        # Add remaining segment
        if len(current_segment) > 1:
            segments.append(current_segment)
        elif current_segment and segments:
            # Merge single-point remainder with last segment
            segments[-1].extend(current_segment)
        elif current_segment:
            segments.append(current_segment)
        
        return segments
    
    @staticmethod
    def _haversine(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
        """Calculate distance in meters between two lat/lng points."""
        R = 6371000  # Earth radius in meters
        phi1, phi2 = math.radians(lat1), math.radians(lat2)
        dphi = math.radians(lat2 - lat1)
        dlam = math.radians(lon2 - lon1)
        a = math.sin(dphi / 2) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(dlam / 2) ** 2
        return R * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))


# ── Route Summary Generation ───────────────────────────────────────────────────

def generate_route_summary(
    segments: List[SegmentCompositeScore],
    distance_m: float,
    duration_s: float,
) -> RouteSummary:
    """
    Generate a human-readable summary of a route's comfort scores.
    
    Args:
        segments: List of scored segments
        distance_m: Total route distance in meters
        duration_s: Total route duration in seconds
    
    Returns:
        RouteSummary with averages, highlights, and warnings
    """
    if not segments:
        return RouteSummary(
            avg_comfort_score=0.5,
            avg_shade_score=0.5,
            avg_safety_score=0.5,
            avg_noise_score=0.5,
            avg_aqi_score=0.5,
            avg_green_score=0.5,
            shaded_percentage=0.0,
            highlights=["No segment data available"],
            warnings=[],
        )
    
    n = len(segments)
    
    # Calculate averages
    avg_comfort = sum(s.composite_score for s in segments) / n
    avg_shade = sum(s.shade_score for s in segments) / n
    avg_safety = sum(s.safety_score for s in segments) / n
    avg_noise = sum(s.noise_score for s in segments) / n
    avg_aqi = sum(s.aqi_score for s in segments) / n
    avg_green = sum(s.green_score for s in segments) / n
    
    # Calculate shaded percentage (segments with shade_score > 0.5)
    shaded_count = sum(1 for s in segments if s.shade_score > 0.5)
    shaded_pct = (shaded_count / n) * 100
    
    highlights = []
    warnings = []
    
    # ── Highlights ─────────────────────────────────────────────────────────────
    if shaded_pct >= 70:
        highlights.append(f"{int(shaded_pct)}% shaded")
    elif shaded_pct >= 50:
        highlights.append(f"Mostly shaded ({int(shaded_pct)}%)")
    
    if avg_safety >= 0.85:
        highlights.append("Very safe route")
    elif avg_safety >= 0.75:
        highlights.append("Safe route")
    
    if avg_green >= 0.7:
        highlights.append("Park-adjacent")
    elif avg_green >= 0.5:
        highlights.append("Good greenery")
    
    if avg_noise >= 0.8:
        highlights.append("Very quiet")
    elif avg_noise >= 0.65:
        highlights.append("Low noise")
    
    if avg_aqi >= 0.8:
        highlights.append("Excellent air quality")
    
    if avg_comfort >= 0.8:
        highlights.insert(0, "Excellent comfort")
    elif avg_comfort >= 0.7:
        highlights.insert(0, "Good comfort")
    
    # Duration highlight
    duration_min = duration_s / 60
    if duration_min < 10:
        highlights.append(f"Quick walk ({int(duration_min)} min)")
    
    # ── Warnings ───────────────────────────────────────────────────────────────
    # Check for problematic segments
    low_safety_segments = [s for s in segments if s.safety_score < 0.5]
    if len(low_safety_segments) >= 2:
        warnings.append("Passes through area with safety concerns")
    elif low_safety_segments:
        warnings.append("Brief section with lower safety score")
    
    full_sun_segments = [s for s in segments if s.shade_score < 0.2]
    if len(full_sun_segments) >= 3:
        # Estimate distance in sun
        sun_pct = (len(full_sun_segments) / n) * 100
        warnings.append(f"Full sun for ~{int(sun_pct)}% of route")
    
    loud_segments = [s for s in segments if s.noise_score < 0.3]
    if len(loud_segments) >= 2:
        warnings.append("Noisy sections along route")
    
    poor_air_segments = [s for s in segments if s.aqi_score < 0.4]
    if len(poor_air_segments) >= 2:
        warnings.append("Air quality concerns in some sections")
    
    # Very poor overall scores
    if avg_comfort < 0.4:
        warnings.insert(0, "Limited comfortable alternatives")
    
    return RouteSummary(
        avg_comfort_score=round(avg_comfort, 3),
        avg_shade_score=round(avg_shade, 3),
        avg_safety_score=round(avg_safety, 3),
        avg_noise_score=round(avg_noise, 3),
        avg_aqi_score=round(avg_aqi, 3),
        avg_green_score=round(avg_green, 3),
        shaded_percentage=round(shaded_pct, 1),
        highlights=highlights,
        warnings=warnings,
    )


# ── Recommendation Classification ──────────────────────────────────────────────

def _classify_recommendation_reason(
    route: "ComfortRoute",
    all_routes: List["ComfortRoute"],
) -> Tuple[bool, str]:
    """
    Determine if a route should be recommended and why.
    
    Returns:
        Tuple of (is_recommended, reason)
    """
    if not all_routes:
        return True, "Only option"
    
    if len(all_routes) == 1:
        return True, "Best Overall"
    
    # Find best in each category
    best_comfort = max(all_routes, key=lambda r: r.summary.avg_comfort_score)
    best_shade = max(all_routes, key=lambda r: r.summary.avg_shade_score)
    best_safety = max(all_routes, key=lambda r: r.summary.avg_safety_score)
    fastest = min(all_routes, key=lambda r: r.duration_s)
    best_quiet = max(all_routes, key=lambda r: r.summary.avg_noise_score)
    best_green = max(all_routes, key=lambda r: r.summary.avg_green_score)
    
    # Determine reason
    if route.route_id == best_comfort.route_id:
        return True, "Best Overall"
    if route.route_id == best_shade.route_id:
        # Check if significantly shadier
        if route.summary.avg_shade_score > best_comfort.summary.avg_shade_score + 0.1:
            return True, "Shadiest"
    if route.route_id == best_safety.route_id:
        if route.summary.avg_safety_score > best_comfort.summary.avg_safety_score + 0.1:
            return True, "Safest"
    if route.route_id == fastest.route_id:
        # Only highlight if significantly faster
        if route.duration_s < best_comfort.duration_s * 0.85:
            return True, "Fastest"
    if route.route_id == best_quiet.route_id:
        if route.summary.avg_noise_score > best_comfort.summary.avg_noise_score + 0.15:
            return False, "Quietest"
    if route.route_id == best_green.route_id:
        if route.summary.avg_green_score > best_comfort.summary.avg_green_score + 0.15:
            return False, "Greenest"
    
    return False, "Alternative"


# ── ComfortRouter ──────────────────────────────────────────────────────────────

class ComfortRouter:
    """
    Main comfort routing interface.
    
    Fetches route alternatives from the existing routing infrastructure,
    scores each with CompositeScorer, and returns ranked results with
    full comfort breakdowns.
    """
    
    def __init__(self, preferences: dict = None, weather: dict = None):
        """
        Initialize the comfort router.
        
        Args:
            preferences: User preference weights for comfort dimensions
            weather: Current weather conditions for weight adjustment
        """
        # Apply weather adjustments if provided
        if weather:
            adjusted_weights = get_weather_adjusted_weights(weather)
            if preferences:
                # Blend user preferences with weather adjustments
                for key in adjusted_weights:
                    if key in preferences:
                        adjusted_weights[key] = (adjusted_weights[key] + preferences[key]) / 2
            self.scorer = CompositeScorer(adjusted_weights)
        elif preferences:
            self.scorer = CompositeScorer(preferences)
        else:
            self.scorer = CompositeScorer()
        
        self.weather = weather or {}
    
    async def get_comfort_routes(
        self,
        origin: Tuple[float, float],
        destination: Tuple[float, float],
        mode: str = "walk",
        preferences: dict = None,
        dt: datetime = None,
        max_alternatives: int = 3,
        shadow_geometry=None,
        incidents: List[dict] = None,
    ) -> List[ComfortRoute]:
        """
        Get comfort-scored route alternatives.
        
        Args:
            origin: (lat, lng) start point
            destination: (lat, lng) end point
            mode: "walk", "cycle", or "drive"
            preferences: Optional weight overrides
            dt: Datetime for scoring (defaults to now)
            max_alternatives: Maximum number of routes to return
            shadow_geometry: Pre-computed shadow geometry
            incidents: Pre-fetched crime incidents
        
        Returns:
            List of ComfortRoute objects, ranked by composite score
        """
        if dt is None:
            dt = datetime.now()
        
        # Update scorer weights if preferences provided
        if preferences:
            self.scorer.update_weights(preferences)
        
        # Map mode names to routing.py expected values
        mode_map = {"walk": "pedestrian", "cycle": "cyclist"}
        routing_mode = mode_map.get(mode, "pedestrian")
        
        # Get base routes from existing routing infrastructure
        base_routes = await get_routes(
            start_lat=origin[0],
            start_lng=origin[1],
            end_lat=destination[0],
            end_lng=destination[1],
            mode=routing_mode,
            alternatives=True,
        )
        
        if not base_routes:
            logger.warning("No routes found from %s to %s", origin, destination)
            return []
        
        # Limit to max_alternatives
        base_routes = base_routes[:max_alternatives]
        
        # Score each route concurrently
        comfort_routes = []
        scoring_tasks = []
        
        for i, route in enumerate(base_routes):
            task = self._score_route(route, dt, i, shadow_geometry, incidents)
            scoring_tasks.append(task)
        
        scored_routes = await asyncio.gather(*scoring_tasks, return_exceptions=True)
        
        for result in scored_routes:
            if isinstance(result, ComfortRoute):
                comfort_routes.append(result)
            elif isinstance(result, Exception):
                logger.warning("Route scoring failed: %s", result)
        
        # Rank by composite score (highest first)
        comfort_routes.sort(key=lambda r: r.summary.avg_comfort_score, reverse=True)
        
        # Assign recommendations
        for route in comfort_routes:
            is_rec, reason = _classify_recommendation_reason(route, comfort_routes)
            route.is_recommended = is_rec
            route.recommendation_reason = reason
        
        return comfort_routes
    
    async def _score_route(
        self,
        route: dict,
        dt: datetime,
        index: int,
        shadow_geometry=None,
        incidents: List[dict] = None,
    ) -> ComfortRoute:
        """Score a single route from the base routing response."""
        route_id = str(uuid.uuid4())[:12]
        polyline = route.get("polyline", [])
        
        # Score all segments
        segments = await self.scorer.score_route(
            route_coords=polyline,
            dt=dt,
            segment_length_m=50.0,
            shadow_geometry=shadow_geometry,
            incidents=incidents,
        )
        
        # Generate summary
        summary = generate_route_summary(
            segments=segments,
            distance_m=route.get("distance_m", 0),
            duration_s=route.get("duration_s", 0),
        )
        
        return ComfortRoute(
            route_id=route_id,
            geometry=polyline,
            distance_m=route.get("distance_m", 0),
            duration_s=route.get("duration_s", 0),
            duration_min=route.get("duration_min", 0),
            segments=segments,
            summary=summary,
            is_recommended=(index == 0),  # Will be recalculated after ranking
            recommendation_reason="",
            name=route.get("name", f"Route {index + 1}"),
            source=route.get("source", "unknown"),
            directions_steps=route.get("directions_steps", []),
        )


# ── Integration Helper ─────────────────────────────────────────────────────────

async def score_existing_route(
    route: dict,
    dt: datetime = None,
    preferences: dict = None,
    weather: dict = None,
    shadow_geometry=None,
    incidents: List[dict] = None,
) -> ComfortRoute:
    """
    Score an existing route from routing.py and add comfort scores.
    
    This function integrates with the existing routing infrastructure without
    replacing it. Use this to enhance routes that have already been fetched.
    
    Args:
        route: Route dict from get_routes() in routing.py
        dt: Datetime for time-dependent scoring
        preferences: User preference weights
        weather: Current weather for weight adjustment
        shadow_geometry: Pre-computed shadow geometry
        incidents: Pre-fetched crime incidents
    
    Returns:
        ComfortRoute with full scoring breakdown
    
    Example:
        from backend.routing import get_routes
        from backend.comfort_router import score_existing_route
        
        routes = await get_routes(start_lat, start_lng, end_lat, end_lng)
        for route in routes:
            comfort_route = await score_existing_route(route, datetime.now())
    """
    if dt is None:
        dt = datetime.now()
    
    # Create scorer with appropriate weights
    if weather:
        weights = get_weather_adjusted_weights(weather)
        if preferences:
            for key in weights:
                if key in preferences:
                    weights[key] = (weights[key] + preferences[key]) / 2
        scorer = CompositeScorer(weights)
    elif preferences:
        scorer = CompositeScorer(preferences)
    else:
        scorer = CompositeScorer()
    
    route_id = str(uuid.uuid4())[:12]
    polyline = route.get("polyline", [])
    
    # Score segments
    segments = await scorer.score_route(
        route_coords=polyline,
        dt=dt,
        segment_length_m=50.0,
        shadow_geometry=shadow_geometry,
        incidents=incidents,
    )
    
    # Generate summary
    summary = generate_route_summary(
        segments=segments,
        distance_m=route.get("distance_m", 0),
        duration_s=route.get("duration_s", 0),
    )
    
    return ComfortRoute(
        route_id=route_id,
        geometry=polyline,
        distance_m=route.get("distance_m", 0),
        duration_s=route.get("duration_s", 0),
        duration_min=route.get("duration_min", 0),
        segments=segments,
        summary=summary,
        is_recommended=True,  # Single route is always "recommended"
        recommendation_reason="Scored",
        name=route.get("name", "Route"),
        source=route.get("source", "unknown"),
        directions_steps=route.get("directions_steps", []),
    )


# ── Batch Scoring ──────────────────────────────────────────────────────────────

async def score_multiple_routes(
    routes: List[dict],
    dt: datetime = None,
    preferences: dict = None,
    weather: dict = None,
    shadow_geometry=None,
    incidents: List[dict] = None,
) -> List[ComfortRoute]:
    """
    Score multiple existing routes and rank them by comfort.
    
    Args:
        routes: List of route dicts from get_routes()
        dt: Datetime for scoring
        preferences: User preference weights
        weather: Current weather conditions
        shadow_geometry: Pre-computed shadow geometry
        incidents: Pre-fetched crime incidents
    
    Returns:
        List of ComfortRoute objects, ranked by composite score
    """
    if dt is None:
        dt = datetime.now()
    
    tasks = [
        score_existing_route(route, dt, preferences, weather, shadow_geometry, incidents)
        for route in routes
    ]
    
    scored = await asyncio.gather(*tasks, return_exceptions=True)
    
    # Filter out errors
    comfort_routes = [r for r in scored if isinstance(r, ComfortRoute)]
    
    # Sort by comfort score
    comfort_routes.sort(key=lambda r: r.summary.avg_comfort_score, reverse=True)
    
    # Assign recommendations
    for route in comfort_routes:
        is_rec, reason = _classify_recommendation_reason(route, comfort_routes)
        route.is_recommended = is_rec
        route.recommendation_reason = reason
    
    return comfort_routes
