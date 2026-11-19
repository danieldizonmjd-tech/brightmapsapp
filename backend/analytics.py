"""Route analytics pipeline — aggregates segment scores into meaningful analytics.

This module computes comprehensive route analytics including:
- Distance, duration, and composite scores
- Shade-specific analytics (percentage, timeline, longest unshaded stretch)
- Safety analytics (risk segments, crossings)
- Comparative metrics (vs fastest route)
- Human-readable highlights and warnings
- Letter grades based on comfort
- Route comparison and best departure time recommendations
"""
import logging
import math
from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from typing import Optional

from backend.config import DEFAULT_LAT, DEFAULT_LNG
from backend.solar import SolarPositionCalculator

logger = logging.getLogger("brightmaps.analytics")


# ── Data Classes ────────────────────────────────────────────────────


@dataclass
class RouteAnalytics:
    """Full analytics for a single route."""

    # Basic metrics
    total_distance_m: float
    estimated_duration_minutes: float

    # Composite scores (averages, 0.0-1.0 scale)
    avg_comfort_score: float
    avg_shade_score: float
    avg_safety_score: float
    avg_noise_score: float
    avg_aqi_score: float
    avg_green_score: float

    # Shade-specific analytics
    shaded_percentage: float  # % of route in shade
    shaded_distance_m: float
    longest_unshaded_stretch_m: float
    shade_timeline: list[dict] = field(default_factory=list)  # [{"minute": 0, "shade": 0.8}, ...]

    # Safety analytics
    high_risk_segments: int = 0
    protected_crossings: int = 0
    unprotected_crossings: int = 0

    # Comparative metrics (vs fastest route)
    time_vs_fastest_pct: float = 0.0  # +10% means 10% slower than fastest
    comfort_vs_fastest_delta: float = 0.0  # How much better on comfort

    # Human-readable highlights
    highlights: list[str] = field(default_factory=list)
    warnings: list[str] = field(default_factory=list)
    grade: str = "C"  # "A", "B", "C", "D", "F"


@dataclass
class RouteComparison:
    """Comparison results for multiple routes."""

    routes: list[RouteAnalytics]
    recommended_index: int
    recommendation_reason: str
    comparison_summary: str  # "Route 2 is 12% slower but stays 40% more shaded"


# ── Route Analyzer ──────────────────────────────────────────────────


class RouteAnalyzer:
    """Computes full analytics for routes based on segment scores."""

    # Walking speed assumption for duration estimation (m/s)
    WALKING_SPEED_MS = 1.4  # ~5 km/h

    async def analyze(
        self,
        route_coords: list[list[float]],
        segment_scores: list[dict],
        fastest_route_duration: float | None = None,
    ) -> RouteAnalytics:
        """
        Compute full analytics for a route.

        Args:
            route_coords: [[lng, lat], ...] coordinates
            segment_scores: List of dicts with keys like:
                - shade_level (0.0-1.0)
                - safety_score (0.0-1.0)
                - noise_score (0.0-1.0)
                - aqi_score (0.0-1.0)
                - green_score (0.0-1.0)
                - distance_m (optional, per segment)
                - is_crossing (optional, bool)
                - crossing_type (optional, "protected" | "unprotected")
            fastest_route_duration: Duration of the fastest route in minutes (for comparison)

        Returns:
            RouteAnalytics with all computed metrics
        """
        # Calculate total distance
        total_distance_m = self._calculate_total_distance(route_coords)
        estimated_duration_minutes = (total_distance_m / self.WALKING_SPEED_MS) / 60

        # Extract and aggregate scores
        shade_scores = [s.get("shade_level", 0.5) for s in segment_scores]
        safety_scores = [s.get("safety_score", 0.85) for s in segment_scores]
        noise_scores = [s.get("noise_score", 0.7) for s in segment_scores]
        aqi_scores = [s.get("aqi_score", 0.8) for s in segment_scores]
        green_scores = [s.get("green_score", 0.5) for s in segment_scores]

        avg_shade = self._safe_average(shade_scores)
        avg_safety = self._safe_average(safety_scores)
        avg_noise = self._safe_average(noise_scores)
        avg_aqi = self._safe_average(aqi_scores)
        avg_green = self._safe_average(green_scores)

        # Comfort is a weighted blend of all factors
        avg_comfort = self._compute_comfort_score(
            avg_shade, avg_safety, avg_noise, avg_aqi, avg_green
        )

        # Shade-specific analytics
        shaded_percentage = avg_shade * 100
        shaded_distance_m = total_distance_m * avg_shade
        longest_unshaded_stretch_m = self._find_longest_unshaded_stretch(
            segment_scores, total_distance_m
        )

        # Generate shade timeline
        shade_timeline = compute_shade_timeline(
            route_coords, segment_scores, estimated_duration_minutes
        )

        # Safety analytics
        high_risk_segments = sum(1 for s in segment_scores if s.get("safety_score", 1.0) < 0.4)
        protected_crossings = sum(
            1 for s in segment_scores
            if s.get("is_crossing") and s.get("crossing_type") == "protected"
        )
        unprotected_crossings = sum(
            1 for s in segment_scores
            if s.get("is_crossing") and s.get("crossing_type") == "unprotected"
        )

        # Comparative metrics
        time_vs_fastest_pct = 0.0
        comfort_vs_fastest_delta = 0.0
        if fastest_route_duration and fastest_route_duration > 0:
            time_vs_fastest_pct = (
                (estimated_duration_minutes - fastest_route_duration)
                / fastest_route_duration
            ) * 100

        # Build initial analytics (without highlights/warnings/grade)
        analytics = RouteAnalytics(
            total_distance_m=round(total_distance_m, 1),
            estimated_duration_minutes=round(estimated_duration_minutes, 1),
            avg_comfort_score=round(avg_comfort, 3),
            avg_shade_score=round(avg_shade, 3),
            avg_safety_score=round(avg_safety, 3),
            avg_noise_score=round(avg_noise, 3),
            avg_aqi_score=round(avg_aqi, 3),
            avg_green_score=round(avg_green, 3),
            shaded_percentage=round(shaded_percentage, 1),
            shaded_distance_m=round(shaded_distance_m, 1),
            longest_unshaded_stretch_m=round(longest_unshaded_stretch_m, 1),
            shade_timeline=shade_timeline,
            high_risk_segments=high_risk_segments,
            protected_crossings=protected_crossings,
            unprotected_crossings=unprotected_crossings,
            time_vs_fastest_pct=round(time_vs_fastest_pct, 1),
            comfort_vs_fastest_delta=round(comfort_vs_fastest_delta, 2),
        )

        # Generate highlights, warnings, and grade
        analytics.highlights = generate_highlights(analytics)
        analytics.warnings = generate_warnings(analytics)
        analytics.grade = compute_grade(analytics.avg_comfort_score)

        return analytics

    def _calculate_total_distance(self, coords: list[list[float]]) -> float:
        """Calculate total distance along route in meters."""
        if len(coords) < 2:
            return 0.0

        total = 0.0
        for i in range(1, len(coords)):
            p1 = coords[i - 1]
            p2 = coords[i]
            total += self._haversine(p1[1], p1[0], p2[1], p2[0])
        return total

    def _haversine(self, lat1: float, lon1: float, lat2: float, lon2: float) -> float:
        """Haversine distance in meters."""
        R = 6371000
        phi1, phi2 = math.radians(lat1), math.radians(lat2)
        dphi = math.radians(lat2 - lat1)
        dlam = math.radians(lon2 - lon1)
        a = math.sin(dphi / 2) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(dlam / 2) ** 2
        return R * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))

    def _safe_average(self, values: list[float]) -> float:
        """Compute average, returning 0.5 for empty lists."""
        if not values:
            return 0.5
        return sum(values) / len(values)

    def _compute_comfort_score(
        self,
        shade: float,
        safety: float,
        noise: float,
        aqi: float,
        green: float,
    ) -> float:
        """
        Compute composite comfort score from component scores.

        Weights:
        - Shade: 25%
        - Safety: 30%
        - Noise: 15%
        - AQI: 15%
        - Green: 15%
        """
        return (
            shade * 0.25
            + safety * 0.30
            + noise * 0.15
            + aqi * 0.15
            + green * 0.15
        )

    def _find_longest_unshaded_stretch(
        self,
        segment_scores: list[dict],
        total_distance_m: float,
    ) -> float:
        """
        Find the longest continuous stretch without shade.

        A segment is considered unshaded if shade_level < 0.3.
        """
        if not segment_scores:
            return 0.0

        # Approximate segment length
        segment_length = total_distance_m / len(segment_scores) if segment_scores else 0

        longest = 0.0
        current_stretch = 0.0
        shade_threshold = 0.3

        for seg in segment_scores:
            shade_level = seg.get("shade_level", 0.5)
            seg_dist = seg.get("distance_m", segment_length)

            if shade_level < shade_threshold:
                current_stretch += seg_dist
            else:
                longest = max(longest, current_stretch)
                current_stretch = 0.0

        # Check final stretch
        longest = max(longest, current_stretch)
        return longest


# ── Shade Timeline ──────────────────────────────────────────────────


def compute_shade_timeline(
    route_coords: list,
    segment_scores: list,
    total_duration_minutes: float,
) -> list[dict]:
    """
    Create minute-by-minute shade prediction along route.
    Used for the frontend shade sparkline chart.

    Args:
        route_coords: [[lng, lat], ...] route coordinates
        segment_scores: List of segment score dicts with "shade_level"
        total_duration_minutes: Total route duration in minutes

    Returns:
        [{"minute": 0, "shade": 0.85}, {"minute": 1, "shade": 0.82}, ...]
    """
    if not segment_scores or total_duration_minutes <= 0:
        return []

    timeline = []
    num_segments = len(segment_scores)

    # Generate one entry per minute
    minutes = max(1, int(total_duration_minutes) + 1)

    for minute in range(minutes):
        # Progress through route (0.0 to 1.0)
        progress = minute / total_duration_minutes if total_duration_minutes > 0 else 0

        # Find corresponding segment
        segment_index = min(int(progress * num_segments), num_segments - 1)
        segment_index = max(0, segment_index)

        shade_level = segment_scores[segment_index].get("shade_level", 0.5)

        # Smooth by averaging with adjacent segments
        if segment_index > 0 and segment_index < num_segments - 1:
            prev_shade = segment_scores[segment_index - 1].get("shade_level", 0.5)
            next_shade = segment_scores[segment_index + 1].get("shade_level", 0.5)
            shade_level = (prev_shade + shade_level + next_shade) / 3

        timeline.append({
            "minute": minute,
            "shade": round(shade_level, 2),
        })

    return timeline


# ── Highlights and Warnings ─────────────────────────────────────────


def generate_highlights(analytics: RouteAnalytics) -> list[str]:
    """
    Generate positive highlights for a route.

    Examples: '72% shaded', 'Park-adjacent', 'Very safe route'
    """
    highlights = []

    # Shade highlights
    if analytics.shaded_percentage >= 80:
        highlights.append(f"🌳 {int(analytics.shaded_percentage)}% shaded — excellent coverage")
    elif analytics.shaded_percentage >= 70:
        highlights.append(f"🌳 {int(analytics.shaded_percentage)}% shaded")
    elif analytics.shaded_percentage >= 50:
        highlights.append(f"🌥️ {int(analytics.shaded_percentage)}% shaded")

    # Safety highlights
    if analytics.avg_safety_score >= 0.9:
        highlights.append("🛡️ Very safe route")
    elif analytics.avg_safety_score >= 0.8:
        highlights.append("🛡️ Safe route")

    # Green/nature highlights
    if analytics.avg_green_score >= 0.8:
        highlights.append("🌿 Park-adjacent")
    elif analytics.avg_green_score >= 0.7:
        highlights.append("🌿 Tree-lined path")

    # Noise highlights
    if analytics.avg_noise_score >= 0.85:
        highlights.append("🔇 Very quiet streets")
    elif analytics.avg_noise_score >= 0.75:
        highlights.append("🔇 Quiet route")

    # Air quality highlights
    if analytics.avg_aqi_score >= 0.9:
        highlights.append("💨 Excellent air quality")
    elif analytics.avg_aqi_score >= 0.8:
        highlights.append("💨 Good air quality")

    # Comfort grade highlight
    if analytics.grade == "A":
        highlights.append("⭐ Premium comfort route")

    # Protected crossings
    if analytics.protected_crossings >= 2 and analytics.unprotected_crossings == 0:
        highlights.append("🚦 All crossings protected")

    # Time efficiency
    if analytics.time_vs_fastest_pct <= 5 and analytics.avg_comfort_score >= 0.7:
        highlights.append("⚡ Fast & comfortable")

    return highlights


def generate_warnings(analytics: RouteAnalytics) -> list[str]:
    """
    Generate warnings for a route.

    Examples: 'Full sun for 200m', 'Crosses busy intersection'
    """
    warnings = []

    # Sun exposure warnings
    if analytics.longest_unshaded_stretch_m > 300:
        warnings.append(f"☀️ Full sun for {int(analytics.longest_unshaded_stretch_m)}m")
    elif analytics.longest_unshaded_stretch_m > 200:
        warnings.append(f"☀️ Unshaded stretch: {int(analytics.longest_unshaded_stretch_m)}m")
    elif analytics.longest_unshaded_stretch_m > 100:
        warnings.append(f"⛅ Partial sun for {int(analytics.longest_unshaded_stretch_m)}m")

    # Low shade overall
    if analytics.shaded_percentage < 30:
        warnings.append("☀️ Limited shade coverage")

    # Crossing warnings
    if analytics.unprotected_crossings >= 3:
        warnings.append(f"⚠️ {analytics.unprotected_crossings} unprotected crossings")
    elif analytics.unprotected_crossings > 0:
        warnings.append(f"⚠️ {analytics.unprotected_crossings} unprotected crossing(s)")

    # Safety warnings
    if analytics.high_risk_segments >= 3:
        warnings.append(f"🚨 {analytics.high_risk_segments} high-risk segments")
    elif analytics.high_risk_segments > 0:
        warnings.append("⚠️ Route includes risk area")

    if analytics.avg_safety_score < 0.5:
        warnings.append("🚨 Low safety score")
    elif analytics.avg_safety_score < 0.65:
        warnings.append("⚠️ Moderate safety concerns")

    # Air quality warnings
    if analytics.avg_aqi_score < 0.4:
        warnings.append("😷 Poor air quality")
    elif analytics.avg_aqi_score < 0.5:
        warnings.append("😷 Elevated air pollution")

    # Noise warnings
    if analytics.avg_noise_score < 0.4:
        warnings.append("🔊 Very noisy route")
    elif analytics.avg_noise_score < 0.5:
        warnings.append("🔊 High noise levels")

    # Time warning
    if analytics.time_vs_fastest_pct > 25:
        warnings.append(f"🕒 {int(analytics.time_vs_fastest_pct)}% slower than fastest")

    return warnings


# ── Grade Calculation ───────────────────────────────────────────────


def compute_grade(comfort_score: float) -> str:
    """
    Convert composite comfort score to letter grade.

    Args:
        comfort_score: 0.0-1.0 comfort score

    Returns:
        Letter grade: "A", "B", "C", "D", or "F"
    """
    if comfort_score >= 0.85:
        return "A"
    elif comfort_score >= 0.70:
        return "B"
    elif comfort_score >= 0.55:
        return "C"
    elif comfort_score >= 0.40:
        return "D"
    else:
        return "F"


# ── Route Comparison ────────────────────────────────────────────────


def compare_routes(routes: list[RouteAnalytics]) -> RouteComparison:
    """
    Compare multiple routes and determine recommendation.

    Args:
        routes: List of RouteAnalytics to compare

    Returns:
        RouteComparison with recommended route and reasoning
    """
    if not routes:
        raise ValueError("No routes to compare")

    if len(routes) == 1:
        return RouteComparison(
            routes=routes,
            recommended_index=0,
            recommendation_reason="Only route available",
            comparison_summary="Single route option",
        )

    # Find fastest route
    fastest_idx = min(range(len(routes)), key=lambda i: routes[i].estimated_duration_minutes)
    fastest = routes[fastest_idx]

    # Score routes: balance comfort and time
    def route_score(r: RouteAnalytics) -> float:
        # Penalize for being slower (up to 20% penalty for being 50% slower)
        time_penalty = min(0.2, r.time_vs_fastest_pct / 250)
        return r.avg_comfort_score - time_penalty

    scores = [route_score(r) for r in routes]
    recommended_idx = max(range(len(routes)), key=lambda i: scores[i])
    recommended = routes[recommended_idx]

    # Generate recommendation reason
    if recommended_idx == fastest_idx:
        reason = "Fastest route with good comfort"
    elif recommended.avg_comfort_score > fastest.avg_comfort_score + 0.1:
        comfort_gain = int((recommended.avg_comfort_score - fastest.avg_comfort_score) * 100)
        reason = f"{comfort_gain}% more comfortable with acceptable time"
    elif recommended.avg_shade_score > fastest.avg_shade_score + 0.15:
        shade_gain = int((recommended.avg_shade_score - fastest.avg_shade_score) * 100)
        reason = f"{shade_gain}% more shaded"
    else:
        reason = "Best balance of comfort and speed"

    # Generate comparison summary
    if recommended_idx != fastest_idx:
        time_diff = int(recommended.time_vs_fastest_pct)
        shade_diff = int((recommended.shaded_percentage - fastest.shaded_percentage))
        comfort_diff = int((recommended.avg_comfort_score - fastest.avg_comfort_score) * 100)

        parts = []
        if time_diff > 0:
            parts.append(f"{time_diff}% slower")
        if shade_diff > 0:
            parts.append(f"{shade_diff}% more shaded")
        if comfort_diff > 0:
            parts.append(f"{comfort_diff}% more comfortable")

        if parts:
            summary = f"Route {recommended_idx + 1} is " + " but ".join(parts[:2])
        else:
            summary = f"Route {recommended_idx + 1} offers the best balance"
    else:
        summary = f"Route {recommended_idx + 1} is fastest and comfortable"

    return RouteComparison(
        routes=routes,
        recommended_index=recommended_idx,
        recommendation_reason=reason,
        comparison_summary=summary,
    )


# ── Best Time to Walk ───────────────────────────────────────────────


async def compute_best_departure_time(
    route_coords: list,
    date: str,  # "2026-04-16"
    lat: float | None = None,
    lng: float | None = None,
) -> dict:
    """
    Compute optimal departure time based on shade coverage.

    Analyzes shade coverage throughout the day and recommends the best
    time to start walking for maximum shade.

    Args:
        route_coords: [[lng, lat], ...] route coordinates
        date: Date string in ISO format (e.g., "2026-04-16")
        lat: Latitude for solar calculations (defaults to route centroid)
        lng: Longitude for solar calculations (defaults to route centroid)

    Returns:
        {
            "best_time": "07:30",
            "best_shade_pct": 91,
            "hourly": [{"hour": 6, "shade_pct": 85}, {"hour": 7, "shade_pct": 91}, ...]
        }
    """
    # Use route centroid if lat/lng not provided
    if lat is None or lng is None:
        if route_coords:
            lat = sum(c[1] for c in route_coords) / len(route_coords)
            lng = sum(c[0] for c in route_coords) / len(route_coords)
        else:
            lat = DEFAULT_LAT
            lng = DEFAULT_LNG

    try:
        dt = datetime.fromisoformat(date)
    except ValueError:
        dt = datetime.now(timezone.utc)

    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)

    calc = SolarPositionCalculator(lat, lng)
    
    try:
        sunrise, sunset = calc.get_sunrise_sunset(dt)
    except Exception:
        sunrise, sunset = None, None

    # Default to 6 AM - 8 PM if we can't determine sunrise/sunset
    start_hour = 6
    end_hour = 20

    if sunrise is not None:
        start_hour = max(5, sunrise.hour)
    if sunset is not None:
        end_hour = min(21, sunset.hour + 1)
    
    # Ensure we always have a valid range
    if end_hour <= start_hour:
        start_hour = 6
        end_hour = 20

    hourly = []
    best_hour = start_hour
    best_shade_pct = 0

    for hour in range(start_hour, end_hour + 1):
        check_time = dt.replace(hour=hour, minute=0, second=0, tzinfo=timezone.utc)
        pos = calc.get_position(check_time)

        # Estimate shade percentage based on sun position
        # Lower sun = more shade from buildings
        # High sun = less shade
        if not pos.is_daylight:
            shade_pct = 100  # Night time = no sun exposure
        else:
            elevation = pos.elevation
            intensity = pos.intensity

            # Shade model: low sun angle = more shade from buildings
            # At elevation < 15°, buildings provide ~90% shade
            # At elevation > 60°, buildings provide minimal shade (~20%)
            if elevation <= 15:
                shade_pct = 90 - (elevation / 15) * 20  # 90% → 70%
            elif elevation <= 30:
                shade_pct = 70 - ((elevation - 15) / 15) * 25  # 70% → 45%
            elif elevation <= 60:
                shade_pct = 45 - ((elevation - 30) / 30) * 20  # 45% → 25%
            else:
                shade_pct = 25 - ((elevation - 60) / 30) * 10  # 25% → 15%

            # Adjust for intensity (overcast = more effective shade)
            shade_pct = shade_pct + (1 - intensity) * 15

            shade_pct = max(10, min(95, shade_pct))

        hourly.append({
            "hour": hour,
            "shade_pct": round(shade_pct),
            "sun_elevation": round(pos.elevation, 1) if pos.is_daylight else 0,
            "sun_intensity": round(pos.intensity, 2),
        })

        if shade_pct > best_shade_pct:
            best_shade_pct = shade_pct
            best_hour = hour

    # Find best 30-minute slot
    best_minute = 0
    if best_hour < end_hour:
        # Check if :30 is better than :00
        check_half = dt.replace(hour=best_hour, minute=30, second=0, tzinfo=timezone.utc)
        pos_half = calc.get_position(check_half)

        if pos_half.is_daylight:
            elevation = pos_half.elevation
            if elevation <= 15:
                shade_half = 90 - (elevation / 15) * 20
            elif elevation <= 30:
                shade_half = 70 - ((elevation - 15) / 15) * 25
            else:
                shade_half = 45

            if shade_half > best_shade_pct:
                best_minute = 30
                best_shade_pct = shade_half

    best_time = f"{best_hour:02d}:{best_minute:02d}"

    return {
        "best_time": best_time,
        "best_shade_pct": round(best_shade_pct),
        "hourly": hourly,
        "date": date,
        "location": {"lat": round(lat, 4), "lng": round(lng, 4)},
    }


# ── Quick Analytics (lightweight) ───────────────────────────────────


def quick_route_stats(
    distance_m: float,
    duration_min: float,
    shade_percent: float,
    safety_score: float,
) -> dict:
    """
    Generate quick stats for route preview cards.

    Args:
        distance_m: Total distance in meters
        duration_min: Duration in minutes
        shade_percent: Shade coverage percentage (0-100)
        safety_score: Safety score (0.0-1.0)

    Returns:
        dict with formatted stats for display
    """
    # Format distance
    if distance_m < 1000:
        dist_str = f"{int(distance_m)} m"
    else:
        dist_str = f"{distance_m / 1000:.1f} km"

    # Format duration
    if duration_min < 60:
        dur_str = f"{int(duration_min)} min"
    else:
        hours = int(duration_min // 60)
        mins = int(duration_min % 60)
        dur_str = f"{hours}h {mins}m"

    # Shade emoji
    if shade_percent >= 70:
        shade_emoji = "🌳"
    elif shade_percent >= 40:
        shade_emoji = "🌥️"
    else:
        shade_emoji = "☀️"

    # Safety emoji
    if safety_score >= 0.8:
        safety_emoji = "🛡️"
    elif safety_score >= 0.6:
        safety_emoji = "⚠️"
    else:
        safety_emoji = "🚨"

    # Compute quick grade
    comfort = (shade_percent / 100) * 0.4 + safety_score * 0.6
    grade = compute_grade(comfort)

    return {
        "distance": dist_str,
        "duration": dur_str,
        "shade": f"{shade_emoji} {int(shade_percent)}%",
        "safety": f"{safety_emoji} {int(safety_score * 100)}%",
        "grade": grade,
        "grade_color": _grade_color(grade),
    }


def _grade_color(grade: str) -> str:
    """Return color for grade display."""
    colors = {
        "A": "#10B981",  # green
        "B": "#34D399",  # light green
        "C": "#FBBF24",  # yellow
        "D": "#F97316",  # orange
        "F": "#EF4444",  # red
    }
    return colors.get(grade, "#6B7280")
