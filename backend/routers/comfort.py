"""
Comfort route endpoints — scored routing for pedestrian/cyclist comfort.

Provides routes ranked by shade, safety, noise, AQI, and greenery.
Scorers are imported lazily and failures are handled gracefully.
"""
import asyncio
import logging
import uuid
from datetime import datetime, timezone
from typing import List, Literal, Optional

from fastapi import APIRouter, HTTPException, Query, Request
from pydantic import BaseModel, Field

from backend.deps import limiter
from backend.google_environment import fetch_google_air_quality

logger = logging.getLogger("brightmaps.comfort")

router = APIRouter(prefix="/v1", tags=["Comfort Routing"])


# ── Request/Response Models ────────────────────────────────────────


class ComfortRouteRequest(BaseModel):
    """Request body for comfort-scored route calculation."""

    origin_lat: float = Field(..., description="Origin latitude")
    origin_lng: float = Field(..., description="Origin longitude")
    dest_lat: float = Field(..., description="Destination latitude")
    dest_lng: float = Field(..., description="Destination longitude")
    mode: Literal["walk", "cycle", "drive"] = Field(
        default="walk", description="Travel mode"
    )
    depart_at: Optional[datetime] = Field(
        default=None, description="Departure time (ISO8601); defaults to now"
    )

    # User preferences (all 0.0-1.0, default weights)
    shade_weight: float = Field(default=0.30, ge=0.0, le=1.0)
    safety_weight: float = Field(default=0.25, ge=0.0, le=1.0)
    noise_weight: float = Field(default=0.15, ge=0.0, le=1.0)
    aqi_weight: float = Field(default=0.15, ge=0.0, le=1.0)
    green_weight: float = Field(default=0.15, ge=0.0, le=1.0)

    max_detour_pct: float = Field(
        default=0.25,
        ge=0.0,
        le=1.0,
        description="Accept up to N% longer route for better comfort",
    )


class RouteScoreRequest(BaseModel):
    """Request body for scoring a route or single point."""

    coordinates: List[List[float]] = Field(
        ..., description="Route coordinates as [[lng, lat], ...]"
    )
    depart_at: Optional[datetime] = Field(default=None)


class PointScoreRequest(BaseModel):
    """Request body for scoring a single point."""

    lat: float
    lng: float
    depart_at: Optional[datetime] = Field(default=None)


class BestTimeRequest(BaseModel):
    """Request body for best time to walk analysis."""

    origin_lat: float
    origin_lng: float
    dest_lat: float
    dest_lng: float
    mode: Literal["walk", "cycle"] = "walk"
    date: Optional[str] = Field(
        default=None, description="Date to analyze (YYYY-MM-DD); defaults to today"
    )
    start_hour: int = Field(default=6, ge=0, le=23)
    end_hour: int = Field(default=20, ge=0, le=23)


class SegmentScoreResponse(BaseModel):
    """Per-segment comfort scores."""

    segment_index: int
    shade: float = Field(ge=0.0, le=1.0)
    safety: float = Field(ge=0.0, le=1.0)
    noise: float = Field(ge=0.0, le=1.0)
    aqi: float = Field(ge=0.0, le=1.0)
    green: float = Field(ge=0.0, le=1.0)
    composite: float = Field(ge=0.0, le=1.0)


class RouteAnalyticsResponse(BaseModel):
    """Route-level analytics and highlights."""

    distance_m: float
    duration_minutes: float
    shaded_percentage: float
    avg_comfort_score: float
    grade: str = Field(description="A-F grade for overall comfort")
    highlights: List[str] = Field(default_factory=list)
    warnings: List[str] = Field(default_factory=list)
    shade_timeline: List[dict] = Field(default_factory=list)


class ComfortRouteResponse(BaseModel):
    """Single route with comfort scores."""

    route_id: str
    geometry: dict = Field(description="GeoJSON LineString")
    segments: List[SegmentScoreResponse]
    analytics: RouteAnalyticsResponse
    is_recommended: bool
    recommendation_reason: Optional[str] = None


class ComfortRoutesResponse(BaseModel):
    """Response containing multiple route alternatives."""

    routes: List[ComfortRouteResponse]
    recommended_route_id: str
    comparison_summary: str
    warnings: List[str] = Field(
        default_factory=list,
        description="Warnings about missing data or degraded scores",
    )


class HourlyComfortResponse(BaseModel):
    """Comfort prediction for a single hour."""

    hour: int
    comfort_score: float
    shade_score: float
    safety_score: float
    aqi_score: float
    is_recommended: bool = False


class BestTimeResponse(BaseModel):
    """Best time to walk analysis."""

    recommended_hour: int
    recommended_reason: str
    hourly_predictions: List[HourlyComfortResponse]
    warnings: List[str] = Field(default_factory=list)


class SegmentDetailResponse(BaseModel):
    """Detailed breakdown for a specific segment."""

    segment_id: str
    shade: dict
    safety: dict
    noise: dict
    aqi: dict
    green: dict
    composite_score: float
    location: dict


class ScoreResponse(BaseModel):
    """Generic score response for individual score endpoints."""

    score: float = Field(ge=0.0, le=1.0)
    details: dict = Field(default_factory=dict)
    warnings: List[str] = Field(default_factory=list)


# ── Helper Functions ───────────────────────────────────────────────


def _grade_from_score(score: float) -> str:
    """Convert a 0-1 comfort score to an A-F letter grade."""
    if score >= 0.9:
        return "A+"
    if score >= 0.8:
        return "A"
    if score >= 0.7:
        return "B"
    if score >= 0.6:
        return "C"
    if score >= 0.5:
        return "D"
    return "F"


def _generate_highlights(
    shade_pct: float,
    safety_score: float,
    noise_score: float,
    aqi_score: float,
    green_score: float,
) -> List[str]:
    """Generate human-readable highlights for a route."""
    highlights = []

    if shade_pct >= 70:
        highlights.append("🌳 Mostly shaded route")
    elif shade_pct >= 40:
        highlights.append("☀️ Partially shaded")

    if safety_score >= 0.8:
        highlights.append("🛡️ Very safe area")
    elif safety_score >= 0.6:
        highlights.append("✓ Safe route")

    if noise_score >= 0.8:
        highlights.append("🔇 Quiet streets")

    if aqi_score >= 0.8:
        highlights.append("🌬️ Good air quality")

    if green_score >= 0.7:
        highlights.append("🌿 Green corridor")

    return highlights


def _generate_warnings(
    shade_pct: float,
    safety_score: float,
    noise_score: float,
    aqi_score: float,
) -> List[str]:
    """Generate warnings for route hazards."""
    warnings = []

    if shade_pct < 20:
        warnings.append("⚠️ Limited shade — bring water and sun protection")

    if safety_score < 0.5:
        warnings.append("⚠️ Higher crime area — stay aware of surroundings")

    if noise_score < 0.4:
        warnings.append("🔊 Noisy route — consider headphones")

    if aqi_score < 0.5:
        warnings.append("😷 Poor air quality — limit exposure if sensitive")

    return warnings


def _polyline_to_geojson(polyline: List[List[float]]) -> dict:
    """Convert [[lng, lat], ...] to GeoJSON LineString."""
    return {
        "type": "LineString",
        "coordinates": polyline,
    }


def _now_utc() -> datetime:
    return datetime.now(timezone.utc)


# ── Lazy Scorer Loading ────────────────────────────────────────────


async def _get_shade_score(
    polyline: List[List[float]], depart_at: Optional[datetime]
) -> tuple[float, dict, List[str]]:
    """
    Get shade score for a route. Returns (score, details, warnings).
    Gracefully handles missing scorer modules.
    """
    warnings = []
    try:
        from backend.shade_scorer import score_route_shade
        from backend.buildings import fetch_buildings_corridor
        from backend.shadow import get_shadow_union_geometry
        from backend.solar import get_sun_position

        dt = depart_at or _now_utc()

        # Get sun position
        if len(polyline) > 0:
            mid_idx = len(polyline) // 2
            lat, lng = polyline[mid_idx][1], polyline[mid_idx][0]
        else:
            lat, lng = 33.749, -84.388

        sun_pos = get_sun_position(lat, lng, dt)
        # Use 'elevation' key (not 'altitude')
        if sun_pos.get("elevation", 0) <= 0:
            # Night time — full shade
            return 1.0, {"shade_pct": 100, "sun_elevation": sun_pos.get("elevation", 0)}, []

        # Fetch buildings and compute shadows.
        # fetch_buildings_corridor expects a LIST of polylines (even for one
        # route) — passing the bare polyline made its internal flattening
        # iterate individual floats instead of [lng, lat] pairs, which is the
        # actual source of "'float' object is not subscriptable" (confirmed
        # via traceback: geoutil.py's route_corridor_poly_str).
        buildings = await fetch_buildings_corridor([polyline])
        # get_shadow_union_geometry's real signature is (buildings, lat, lng, dt, ...)
        # — it computes sun position internally, so sun_pos was never a valid
        # argument here. Passing it shifted every positional arg one slot
        # (a dict landing in `lat`, `lat` in `lng`, `lng` in `dt`), which is
        # what produced "'float' object is not subscriptable" deep inside.
        shadow_geom = get_shadow_union_geometry(buildings, lat, lng, dt)
        result = score_route_shade(polyline, shadow_geom)

        shade_pct = result.get("avg_shade_percent", 0)
        score = shade_pct / 100.0

        return score, {"shade_pct": shade_pct, "segments": result.get("shade_segments", [])}, []

    except ImportError as e:
        warnings.append(f"Shade scorer unavailable: {e}")
        return 0.5, {}, warnings
    except Exception as e:
        logger.warning("Shade scoring error: %s", e, exc_info=True)
        warnings.append("Shade data temporarily unavailable")
        return 0.5, {}, warnings


async def _get_safety_score(
    polyline: List[List[float]],
) -> tuple[float, dict, List[str]]:
    """Get safety score for a route."""
    warnings = []
    try:
        from backend.safety import score_path_safety

        score = await score_path_safety(polyline, safety_preference=1.0)
        return score, {"raw_score": score}, []

    except ImportError as e:
        warnings.append(f"Safety scorer unavailable: {e}")
        return 0.5, {}, warnings
    except Exception as e:
        logger.warning("Safety scoring error: %s", e)
        warnings.append("Safety data temporarily unavailable")
        return 0.5, {}, warnings


async def _get_noise_score(
    polyline: List[List[float]],
) -> tuple[float, dict, List[str]]:
    """
    Get noise score for a route.
    Higher score = quieter route.
    """
    warnings = []
    try:
        # Try to use noise_scorer's segment-based path if available
        from backend.noise_scorer import NoiseScorer, build_segments_from_steps

        # Build simple steps from polyline
        steps = [
            {"lat": pt[1], "lng": pt[0], "distance_m": 50, "instruction": ""}
            for pt in polyline[::5]  # Sample every 5th point
        ]
        if not steps:
            return 0.7, {}, []

        segments = build_segments_from_steps(steps, [])
        scorer = NoiseScorer()
        result = scorer.score_route(segments)

        # Invert: noise scorer returns penalty (high = noisy), we want high = quiet
        score = 1.0 - result.composite_score
        return score, {"composite": result.composite_score, "tags": result.tags}, []

    except ImportError:
        # Fallback: estimate noise from road proximity (simplified)
        warnings.append("Using simplified noise estimation")
        return 0.6, {}, warnings
    except Exception as e:
        logger.warning("Noise scoring error: %s", e)
        warnings.append("Noise data temporarily unavailable")
        return 0.6, {}, warnings


async def _get_aqi_score(lat: float, lng: float) -> tuple[float, dict, List[str]]:
    """
    Get air quality score for a location.
    Returns normalized 0-1 score (higher = better air).
    """
    warnings = []
    try:
        google_aqi = await fetch_google_air_quality(lat, lng)
        if google_aqi:
            return google_aqi["aqi_score"], google_aqi, []
        return 0.0, {"source": "pending"}, ["Google AQI data temporarily unavailable"]

    except Exception as e:
        logger.warning("AQI scoring error: %s", e)
        warnings.append("Google AQI data temporarily unavailable")
        return 0.0, {"source": "pending"}, warnings


async def _get_green_score(
    polyline: List[List[float]],
) -> tuple[float, dict, List[str]]:
    """Get greenery/tree canopy score for a route."""
    warnings = []
    try:
        from backend.trees import fetch_tree_canopy_corridor

        # fetch_tree_canopy_corridor expects a list of polylines
        trees = await fetch_tree_canopy_corridor([polyline])
        tree_count = len(trees) if trees else 0

        # Estimate route length more accurately using coordinate spacing
        route_len_km = 0.0
        if len(polyline) >= 2:
            for i in range(1, len(polyline)):
                # Simple Euclidean approximation in degrees, ~111km per degree
                dlng = polyline[i][0] - polyline[i - 1][0]
                dlat = polyline[i][1] - polyline[i - 1][1]
                route_len_km += ((dlng * 85) ** 2 + (dlat * 111) ** 2) ** 0.5

        if route_len_km > 0.01:
            trees_per_km = tree_count / route_len_km
            score = min(1.0, trees_per_km / 50.0)
        else:
            # Very short route — use tree count directly
            score = min(1.0, tree_count / 10.0)
            trees_per_km = 0

        return score, {"tree_count": tree_count, "trees_per_km": round(trees_per_km, 1)}, []

    except ImportError as e:
        warnings.append(f"Green scorer unavailable: {e}")
        return 0.5, {}, warnings
    except Exception as e:
        logger.warning("Green scoring error: %s", e)
        warnings.append("Greenery data temporarily unavailable")
        return 0.5, {}, warnings


async def _score_route(
    polyline: List[List[float]],
    depart_at: Optional[datetime],
    weights: dict,
) -> tuple[dict, List[str]]:
    """
    Score a route across all comfort dimensions.
    Returns (scores_dict, warnings).
    """
    all_warnings = []

    # Get center point for AQI
    if polyline:
        mid_idx = len(polyline) // 2
        center_lat, center_lng = polyline[mid_idx][1], polyline[mid_idx][0]
    else:
        center_lat, center_lng = 33.749, -84.388

    # Run all scorers in parallel
    shade_task = _get_shade_score(polyline, depart_at)
    safety_task = _get_safety_score(polyline)
    noise_task = _get_noise_score(polyline)
    aqi_task = _get_aqi_score(center_lat, center_lng)
    green_task = _get_green_score(polyline)

    results = await asyncio.gather(
        shade_task, safety_task, noise_task, aqi_task, green_task,
        return_exceptions=True,
    )

    # Process results
    scores = {}
    details = {}

    def process_result(name: str, result, default: float = 0.5):
        if isinstance(result, Exception):
            all_warnings.append(f"{name} scorer failed: {result}")
            return default, {}
        score, detail, warns = result
        all_warnings.extend(warns)
        details[name] = detail
        return score, detail

    scores["shade"], details["shade"] = process_result("shade", results[0])
    scores["safety"], details["safety"] = process_result("safety", results[1])
    scores["noise"], details["noise"] = process_result("noise", results[2])
    scores["aqi"], details["aqi"] = process_result("aqi", results[3])
    scores["green"], details["green"] = process_result("green", results[4])

    # Compute weighted composite
    w = weights
    total_weight = w["shade"] + w["safety"] + w["noise"] + w["aqi"] + w["green"]
    if total_weight > 0:
        composite = (
            scores["shade"] * w["shade"]
            + scores["safety"] * w["safety"]
            + scores["noise"] * w["noise"]
            + scores["aqi"] * w["aqi"]
            + scores["green"] * w["green"]
        ) / total_weight
    else:
        composite = 0.5

    scores["composite"] = composite
    scores["details"] = details

    return scores, all_warnings


# ── Endpoints ──────────────────────────────────────────────────────


@router.post(
    "/route",
    response_model=ComfortRoutesResponse,
    summary="Get comfort-scored routes",
    description="""
    Get comfort-scored routes between two points.

    Returns multiple route alternatives ranked by comfort score.
    Each route includes:
    - Full geometry (GeoJSON)
    - Per-segment comfort scores
    - Route analytics and highlights
    - Shade timeline for the journey

    Weights can be adjusted to prioritize different comfort factors.
    """,
)
@limiter.limit("30/minute")
async def get_comfort_routes(request: Request, body: ComfortRouteRequest):
    """Get comfort-scored routes between two points."""
    all_warnings = []

    # Build weights dict
    weights = {
        "shade": body.shade_weight,
        "safety": body.safety_weight,
        "noise": body.noise_weight,
        "aqi": body.aqi_weight,
        "green": body.green_weight,
    }

    # Get base routes
    try:
        from backend.routing import get_routes
        from backend.deps import ShadedRouteRequest

        # Map mode to backend mode
        mode_map = {"walk": "pedestrian", "cycle": "cyclist", "drive": "driving"}
        backend_mode = mode_map.get(body.mode, "pedestrian")

        req = ShadedRouteRequest(
            start_lat=body.origin_lat,
            start_lng=body.origin_lng,
            end_lat=body.dest_lat,
            end_lng=body.dest_lng,
            mode=backend_mode,
        )

        routes = await get_routes(
            req.start_lat,
            req.start_lng,
            req.end_lat,
            req.end_lng,
            mode=backend_mode,
        )

    except Exception as e:
        logger.error("Failed to get base routes: %s", e)
        raise HTTPException(502, f"Routing service unavailable: {e}")

    if not routes:
        raise HTTPException(404, "No routes found between these points")

    # Score each route
    scored_routes: List[ComfortRouteResponse] = []

    for idx, route in enumerate(routes[:4]):  # Limit to 4 alternatives
        polyline = route.get("polyline", [])
        if not polyline:
            continue

        route_id = f"route-{uuid.uuid4().hex[:8]}"

        # Score the route
        scores, warnings = await _score_route(polyline, body.depart_at, weights)
        all_warnings.extend(warnings)

        # Extract shade percentage
        shade_pct = scores.get("details", {}).get("shade", {}).get("shade_pct", 0)
        if not shade_pct and scores.get("shade"):
            shade_pct = scores["shade"] * 100

        # Generate analytics
        highlights = _generate_highlights(
            shade_pct,
            scores["safety"],
            scores["noise"],
            scores["aqi"],
            scores["green"],
        )
        route_warnings = _generate_warnings(
            shade_pct,
            scores["safety"],
            scores["noise"],
            scores["aqi"],
        )

        analytics = RouteAnalyticsResponse(
            distance_m=route.get("distance_m", 0),
            duration_minutes=route.get("duration_min", 0),
            shaded_percentage=shade_pct,
            avg_comfort_score=scores["composite"],
            grade=_grade_from_score(scores["composite"]),
            highlights=highlights,
            warnings=route_warnings,
            shade_timeline=scores.get("details", {}).get("shade", {}).get("segments", []),
        )

        # Build segment scores (simplified — one score for whole route for now)
        segment_scores = [
            SegmentScoreResponse(
                segment_index=0,
                shade=scores["shade"],
                safety=scores["safety"],
                noise=scores["noise"],
                aqi=scores["aqi"],
                green=scores["green"],
                composite=scores["composite"],
            )
        ]

        scored_routes.append(
            ComfortRouteResponse(
                route_id=route_id,
                geometry=_polyline_to_geojson(polyline),
                segments=segment_scores,
                analytics=analytics,
                is_recommended=(idx == 0),  # Will be re-sorted
                recommendation_reason=None,
            )
        )

    if not scored_routes:
        raise HTTPException(404, "No scoreable routes found")

    # Sort by composite score (descending)
    scored_routes.sort(key=lambda r: r.analytics.avg_comfort_score, reverse=True)

    # Mark recommended
    best = scored_routes[0]
    best.is_recommended = True
    best.recommendation_reason = f"Best overall comfort (Grade {best.analytics.grade})"

    for route in scored_routes[1:]:
        route.is_recommended = False

    # Build comparison summary
    if len(scored_routes) > 1:
        best_score = best.analytics.avg_comfort_score
        alt_score = scored_routes[1].analytics.avg_comfort_score
        diff_pct = int((best_score - alt_score) * 100)
        comparison = f"Recommended route is {diff_pct}% more comfortable than alternatives"
    else:
        comparison = "Single route available"

    return ComfortRoutesResponse(
        routes=scored_routes,
        recommended_route_id=best.route_id,
        comparison_summary=comparison,
        warnings=list(set(all_warnings)),  # Dedupe
    )


@router.post(
    "/shade-score",
    response_model=ScoreResponse,
    summary="Get shade score for a route",
    description="Calculate shade coverage score for a given route polyline.",
    tags=["Scores"],
)
@limiter.limit("60/minute")
async def get_shade_score(request: Request, body: RouteScoreRequest):
    """Get shade score for a route."""
    score, details, warnings = await _get_shade_score(body.coordinates, body.depart_at)
    return ScoreResponse(score=score, details=details, warnings=warnings)


@router.post(
    "/safety-score",
    response_model=ScoreResponse,
    summary="Get safety score for a route",
    description="Calculate safety score based on crime data along the route.",
    tags=["Scores"],
)
@limiter.limit("60/minute")
async def get_safety_score(request: Request, body: RouteScoreRequest):
    """Get safety score for a route."""
    score, details, warnings = await _get_safety_score(body.coordinates)
    return ScoreResponse(score=score, details=details, warnings=warnings)


@router.post(
    "/noise-score",
    response_model=ScoreResponse,
    summary="Get noise score for a route",
    description="Estimate noise levels along the route (higher score = quieter).",
    tags=["Scores"],
)
@limiter.limit("60/minute")
async def get_noise_score(request: Request, body: RouteScoreRequest):
    """Get noise estimate for a route."""
    score, details, warnings = await _get_noise_score(body.coordinates)
    return ScoreResponse(score=score, details=details, warnings=warnings)


@router.post(
    "/aqi",
    response_model=ScoreResponse,
    summary="Get air quality for a location",
    description="Get current air quality index for a specific location.",
    tags=["Scores"],
)
@limiter.limit("120/minute")
async def get_aqi(request: Request, body: PointScoreRequest):
    """Get current air quality for a location."""
    score, details, warnings = await _get_aqi_score(body.lat, body.lng)
    return ScoreResponse(score=score, details=details, warnings=warnings)


@router.post(
    "/green-score",
    response_model=ScoreResponse,
    summary="Get greenery score for a route",
    description="Calculate tree canopy and greenery coverage along the route.",
    tags=["Scores"],
)
@limiter.limit("60/minute")
async def get_green_score(request: Request, body: RouteScoreRequest):
    """Get greenery score for a route."""
    score, details, warnings = await _get_green_score(body.coordinates)
    return ScoreResponse(score=score, details=details, warnings=warnings)


@router.post(
    "/best-time",
    response_model=BestTimeResponse,
    summary="Get optimal departure time",
    description="""
    Analyze comfort scores across different hours to find the best
    departure time for maximum comfort (shade, safety, air quality).
    """,
    tags=["Planning"],
)
@limiter.limit("20/minute")
async def get_best_time_to_walk(request: Request, body: BestTimeRequest):
    """Get the optimal departure time for maximum comfort."""
    from datetime import timedelta

    all_warnings = []

    # Parse date
    if body.date:
        try:
            base_date = datetime.strptime(body.date, "%Y-%m-%d").replace(tzinfo=timezone.utc)
        except ValueError:
            raise HTTPException(400, "Invalid date format. Use YYYY-MM-DD")
    else:
        base_date = _now_utc().replace(hour=0, minute=0, second=0, microsecond=0)

    # Get a sample route
    try:
        from backend.routing import get_routes

        routes = await get_routes(
            body.origin_lat,
            body.origin_lng,
            body.dest_lat,
            body.dest_lng,
            mode="pedestrian" if body.mode == "walk" else "cyclist",
        )
        if not routes:
            raise HTTPException(404, "No route found between these points")

        polyline = routes[0].get("polyline", [])

    except HTTPException:
        raise
    except Exception as e:
        logger.error("Route fetch failed: %s", e)
        raise HTTPException(502, "Routing service unavailable")

    # Score each hour
    hourly_predictions: List[HourlyComfortResponse] = []
    weights = {"shade": 0.4, "safety": 0.3, "noise": 0.1, "aqi": 0.15, "green": 0.05}

    for hour in range(body.start_hour, body.end_hour + 1):
        depart_time = base_date + timedelta(hours=hour)

        scores, warnings = await _score_route(polyline, depart_time, weights)
        all_warnings.extend(warnings)

        hourly_predictions.append(
            HourlyComfortResponse(
                hour=hour,
                comfort_score=round(scores["composite"], 2),
                shade_score=round(scores["shade"], 2),
                safety_score=round(scores["safety"], 2),
                aqi_score=round(scores["aqi"], 2),
                is_recommended=False,
            )
        )

    # Find best hour
    if hourly_predictions:
        best = max(hourly_predictions, key=lambda h: h.comfort_score)
        best.is_recommended = True
        recommended_hour = best.hour

        # Generate reason
        if best.shade_score >= 0.7:
            reason = f"Best shade coverage at {recommended_hour}:00"
        elif best.safety_score >= 0.8:
            reason = f"Safest time to travel at {recommended_hour}:00"
        else:
            reason = f"Optimal overall comfort at {recommended_hour}:00"
    else:
        recommended_hour = 9
        reason = "Default recommendation"

    return BestTimeResponse(
        recommended_hour=recommended_hour,
        recommended_reason=reason,
        hourly_predictions=hourly_predictions,
        warnings=list(set(all_warnings)),
    )


@router.get(
    "/segment/{segment_id}",
    response_model=SegmentDetailResponse,
    summary="Get segment detail",
    description="Get detailed breakdown for a specific route segment.",
    tags=["Scores"],
)
@limiter.limit("60/minute")
async def get_segment_detail(
    request: Request,
    segment_id: str,
    route_id: Optional[str] = None,
    lat: Optional[float] = None,
    lng: Optional[float] = None,
):
    """Return real per-segment intelligence for a tapped segment.

    Resolution order (whichever is available):
      1. `route_id` from a previous /api/routes/shaded response → look up the
         cached comfort_v2 envelope and use its edge weights directly.
      2. `lat`+`lng` → project onto the active city's graph and read the
         nearest edge's baked weights.
      3. Neither → 404. We no longer return a mock placeholder.
    """
    from backend.routers.routing import _route_envelope_cache
    from backend.city_coverage import active_city_for_point, ActiveCityStatus
    from backend.pedestrian_graph import get_city_graph, nearest_node

    edge_data: dict | None = None
    resolved_lat = lat
    resolved_lng = lng
    coverage_city: str | None = None

    # 1) Route + segment-index path
    if route_id and route_id in _route_envelope_cache:
        env = _route_envelope_cache[route_id]
        geom = (env.get("entry") or {}).get("geometry") or []
        try:
            idx = int(segment_id)
        except (TypeError, ValueError):
            idx = -1
        if geom and 0 <= idx < len(geom) - 1:
            (a_lat, a_lng), (b_lat, b_lng) = geom[idx], geom[idx + 1]
            resolved_lat = (a_lat + b_lat) / 2
            resolved_lng = (a_lng + b_lng) / 2

    # 2) Lat/Lng path
    if edge_data is None and resolved_lat is not None and resolved_lng is not None:
        city = active_city_for_point(resolved_lat, resolved_lng)
        if city is not None and city.status == ActiveCityStatus.ACTIVE:
            cg = get_city_graph(city.slug)
            if cg is not None:
                n = nearest_node(city.slug, resolved_lat, resolved_lng)
                if n is not None:
                    # Pick the first outgoing edge as the local context.
                    for _, _, _, data in cg.graph.out_edges(n, keys=True, data=True):
                        edge_data = data
                        coverage_city = city.name
                        break

    if edge_data is None:
        raise HTTPException(404, "No graph data for segment; pass route_id or coordinates inside an ACTIVE city")

    import datetime as _dt
    hour = _dt.datetime.utcnow().hour
    canopy_pct = edge_data.get("avg_canopy_pct")
    shade_now = float(canopy_pct) / 100.0 if canopy_pct is not None else 0.5

    return SegmentDetailResponse(
        segment_id=segment_id,
        shade={
            "score": round(shade_now, 3),
            "building_shadow": shade_now >= 0.5,
            "tree_canopy": None,
            "hour_of_day": hour,
        },
        safety={
            "score": round(float(edge_data.get("crime_density_score") or 1.0), 3),
            "well_lit": float(edge_data.get("lighting_score") or 0.6) >= 0.7,
            "lighting_score": round(float(edge_data.get("lighting_score") or 0.6), 3),
        },
        noise={
            "score": round(float(edge_data.get("traffic_adjacency_score") or 0.7), 3),
            "traffic_adjacency": float(edge_data.get("traffic_adjacency_score") or 0.7),
        },
        aqi={
            "score": None,
            "note": "Per-segment AQI not modeled; route-level AQI in /api/routes/shaded",
        },
        green={
            "score": None,
            "note": "Tree canopy is aggregated at the route level, not per-edge",
        },
        composite_score=round(
            0.25 * shade_now
            + 0.20 * float(edge_data.get("crime_density_score") or 1.0)
            + 0.20 * float(edge_data.get("surface_score") or 1.0)
            + 0.15 * float(edge_data.get("lighting_score") or 0.6)
            + 0.10 * float(edge_data.get("sidewalk_score") or 0.7)
            + 0.10 * float(edge_data.get("traffic_adjacency_score") or 0.7),
            3,
        ),
        location={
            "lat": resolved_lat if resolved_lat is not None else 0.0,
            "lng": resolved_lng if resolved_lng is not None else 0.0,
            "street_name": None,
            "coverage_city": coverage_city,
            "has_steps": bool(edge_data.get("has_steps")),
            "elevation_gain_m": round(float(edge_data.get("elevation_gain_m") or 0.0), 1),
            "length_m": round(float(edge_data.get("length_m") or 0.0), 1),
        },
    )


# ── Health Check ───────────────────────────────────────────────────


@router.get("/health", tags=["System"])
async def health_check():
    """Check comfort API health and scorer availability."""
    scorers = {}

    # Test each scorer import
    try:
        from backend.shade_scorer import score_route_shade

        scorers["shade"] = "available"
    except ImportError:
        scorers["shade"] = "unavailable"

    try:
        from backend.safety import score_path_safety

        scorers["safety"] = "available"
    except ImportError:
        scorers["safety"] = "unavailable"

    try:
        from backend.noise_scorer import NoiseScorer

        scorers["noise"] = "available"
    except ImportError:
        scorers["noise"] = "unavailable"

    try:
        from backend.trees import fetch_tree_canopy_corridor

        scorers["green"] = "available"
    except ImportError:
        scorers["green"] = "unavailable"

    scorers["aqi"] = "stub"  # Always returns default for now

    return {
        "status": "healthy",
        "scorers": scorers,
        "version": "1.0.0",
    }
