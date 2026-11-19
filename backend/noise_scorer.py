"""
Noise scoring for pedestrian routes — estimate ambient dB and score segments.

Uses OSM data (highway types, landuse, railways, etc.) plus time-of-day
adjustments to estimate noise levels. The scorer queries nearby infrastructure
and computes a dB estimate that translates to a 0–1 score (1 = quiet).
"""

from __future__ import annotations

import asyncio
import hashlib
import logging
import math
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Tuple

import httpx
from cachetools import TTLCache

from backend.config import OVERPASS_URL
from backend.geoutil import route_corridor_poly_str
from backend.spatial_queries import fetch_noise_infrastructure_postgis, should_use_postgis_for_polylines
from backend.redis_store import RedisBackedTTLCache
from backend.routing import sample_points_along_route

logger = logging.getLogger("brightmaps.noise_scorer")

# ── Overpass servers (with fallbacks) ─────────────────────────────────────────
OVERPASS_SERVERS = [
    OVERPASS_URL,
    "https://overpass.kumi.systems/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]

# ── Caches ────────────────────────────────────────────────────────────────────
# OSM infrastructure cache: 1 hour TTL
_osm_noise_cache: TTLCache = RedisBackedTTLCache(
    maxsize=200,
    ttl=3600,
    namespace="noise_osm",
)
# Segment noise estimates: 15 min buckets (900 seconds)
_segment_noise_cache: TTLCache = RedisBackedTTLCache(
    maxsize=500,
    ttl=900,
    namespace="noise_segments",
)


# ── Data Classes ──────────────────────────────────────────────────────────────

@dataclass
class NoiseEstimate:
    """Noise estimate for a route segment."""
    estimated_db: float          # Estimated decibels (40-100 range typically)
    noise_score: float           # 0.0 = very loud, 1.0 = quiet
    noise_label: str             # "Quiet", "Moderate", "Noisy", "Very Loud"
    noise_sources: List[str]     # e.g. ["highway traffic", "railway"]
    confidence: float            # How confident is this estimate (0-1)


@dataclass
class SegmentNoiseData:
    """Internal noise data for a segment."""
    coords: Tuple[float, float]  # (lng, lat)
    highway_type: str
    base_db: float
    proximity_bonus: float       # dB added from nearby loud roads
    infra_modifiers: float       # dB from railways, industrial, etc.
    time_modifier: float         # time-of-day adjustment
    final_db: float
    noise_sources: List[str] = field(default_factory=list)


# ── Constants ─────────────────────────────────────────────────────────────────

# Highway type to baseline dB mapping
HIGHWAY_BASELINE_DB: dict[str, float] = {
    "motorway": 85.0,
    "motorway_link": 80.0,
    "trunk": 75.0,
    "trunk_link": 72.0,
    "primary": 75.0,
    "primary_link": 72.0,
    "secondary": 65.0,
    "secondary_link": 62.0,
    "tertiary": 55.0,
    "tertiary_link": 53.0,
    "residential": 55.0,
    "living_street": 40.0,
    "pedestrian": 45.0,
    "footway": 45.0,
    "path": 45.0,
    "cycleway": 45.0,
    "track": 45.0,
    "service": 50.0,
    "unclassified": 50.0,
}

DEFAULT_BASELINE_DB = 50.0  # For unknown highway types

# Infrastructure noise modifiers (dB adjustments)
INFRA_NOISE_MODIFIERS: dict[str, float] = {
    "railway": 10.0,
    "industrial": 10.0,
    "commercial": 5.0,  # Daytime only
    "school": 10.0,     # School hours only
    "park": -5.0,       # Quieter
    "forest": -5.0,
    "meadow": -3.0,
    "cemetery": -5.0,
    "nature_reserve": -8.0,
}

# Proximity adjustments for loud roads
PROXIMITY_NOISE_BONUS: dict[str, float] = {
    # Distance in metres → dB bonus
    "50m": 15.0,
    "100m": 10.0,
    "200m": 5.0,
}


# ── Utility Functions ─────────────────────────────────────────────────────────

def db_to_score(estimated_db: float) -> float:
    """
    Convert estimated dB to a noise score.
    
    40 dB (quiet library) → 1.0
    70 dB (busy street) → 0.5
    100 dB (jackhammer) → 0.0
    """
    return max(0.0, min(1.0, (100.0 - estimated_db) / 60.0))


def db_to_label(estimated_db: float) -> str:
    """Convert dB to human-readable label."""
    if estimated_db < 50:
        return "Quiet"
    elif estimated_db < 65:
        return "Moderate"
    elif estimated_db < 80:
        return "Noisy"
    else:
        return "Very Loud"


def _haversine_distance(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    """Calculate distance in metres between two coordinates."""
    R = 6371000  # Earth radius in metres
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    delta_phi = math.radians(lat2 - lat1)
    delta_lambda = math.radians(lng2 - lng1)
    
    a = (math.sin(delta_phi / 2) ** 2 +
         math.cos(phi1) * math.cos(phi2) * math.sin(delta_lambda / 2) ** 2)
    c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))
    
    return R * c


def _get_time_bucket(dt: datetime) -> str:
    """Get 15-minute time bucket for caching."""
    bucket_min = (dt.minute // 15) * 15
    return f"{dt.year}{dt.month:02d}{dt.day:02d}{dt.hour:02d}{bucket_min:02d}"


def _is_rush_hour(dt: datetime) -> bool:
    """Check if the time is during rush hour (weekday 7-9am or 5-7pm)."""
    if dt.weekday() >= 5:  # Saturday or Sunday
        return False
    hour = dt.hour
    return (7 <= hour < 9) or (17 <= hour < 19)


def _is_late_night(dt: datetime) -> bool:
    """Check if the time is late night (11pm - 6am)."""
    hour = dt.hour
    return hour >= 23 or hour < 6


def _is_school_hours(dt: datetime) -> bool:
    """Check if the time is during school hours (weekday 8am - 3pm)."""
    if dt.weekday() >= 5:  # Weekend
        return False
    hour = dt.hour
    return 8 <= hour < 15


def _is_weekend_daytime(dt: datetime) -> bool:
    """Check if it's weekend daytime."""
    if dt.weekday() < 5:  # Weekday
        return False
    hour = dt.hour
    return 8 <= hour < 20


def _get_time_modifier(dt: datetime, highway_type: str) -> float:
    """
    Get time-of-day dB modifier for roads.
    
    - Rush hours (7-9am, 5-7pm weekdays) → +5 dB on roads
    - Late night (11pm-6am) → -10 dB on roads
    - Weekend daytime → -5 dB on commercial roads
    """
    if highway_type in ("footway", "path", "pedestrian", "cycleway"):
        return 0.0  # Pedestrian paths don't vary much with traffic
    
    if _is_late_night(dt):
        return -10.0
    elif _is_rush_hour(dt):
        return 5.0
    elif _is_weekend_daytime(dt) and highway_type in ("secondary", "tertiary"):
        return -5.0
    
    return 0.0


# ── Overpass Query Helpers ────────────────────────────────────────────────────

async def _run_overpass_query(query: str) -> dict | None:
    """Execute an Overpass query against mirrors; return the first success."""
    async def _fetch_one(server_url: str, client: httpx.AsyncClient):
        resp = await client.post(server_url, data={"data": query}, timeout=30)
        resp.raise_for_status()
        return resp.json()
    
    async with httpx.AsyncClient() as client:
        tasks = [asyncio.create_task(_fetch_one(url, client)) for url in OVERPASS_SERVERS]
        try:
            for fut in asyncio.as_completed(tasks, timeout=32):
                try:
                    data = await fut
                    return data
                except Exception as e:
                    logger.warning("Overpass API error: %s", e)
                    continue
        except Exception:
            pass
        finally:
            for t in tasks:
                if not t.done():
                    t.cancel()
    
    return None


async def _fetch_noise_infrastructure(
    polylines: List[List],
    buffer_m: float = 200.0,
) -> dict:
    """
    Fetch noise-relevant infrastructure near a route.
    
    Returns dict with keys:
    - highways: list of highway elements with type and coords
    - railways: list of railway elements
    - landuse: list of landuse polygons
    - amenities: list of relevant amenities (schools, etc.)
    - leisure: list of leisure areas (parks, etc.)
    """
    poly_str = route_corridor_poly_str(polylines, buffer_m=buffer_m)
    if not poly_str:
        return {"highways": [], "railways": [], "landuse": [], "amenities": [], "leisure": []}
    
    cache_key = "noise:" + hashlib.md5(poly_str.encode()).hexdigest()[:16]
    if cache_key in _osm_noise_cache:
        return _osm_noise_cache[cache_key]

    city = should_use_postgis_for_polylines(polylines)
    if city:
        result = await fetch_noise_infrastructure_postgis(city, polylines, buffer_m=buffer_m)
        _osm_noise_cache[cache_key] = result
        return result

    # Query for noise-relevant infrastructure
    query = f"""
    [out:json][timeout:30];
    (
      way["highway"~"motorway|trunk|primary|secondary|tertiary"](poly:"{poly_str}");
      way["railway"](poly:"{poly_str}");
      way["landuse"~"industrial|commercial|residential|forest|meadow|cemetery"](poly:"{poly_str}");
      node["amenity"="school"](poly:"{poly_str}");
      way["leisure"~"park|nature_reserve"](poly:"{poly_str}");
    );
    out center;
    """
    
    data = await _run_overpass_query(query)
    if data is None:
        logger.error("Overpass failed for noise infrastructure query")
        return {"highways": [], "railways": [], "landuse": [], "amenities": [], "leisure": []}
    
    result = {
        "highways": [],
        "railways": [],
        "landuse": [],
        "amenities": [],
        "leisure": [],
    }
    
    for el in data.get("elements", []):
        tags = el.get("tags", {})
        
        # Get center coordinates
        center = el.get("center", {})
        lat = center.get("lat") or el.get("lat")
        lng = center.get("lon") or el.get("lon")
        
        if lat is None or lng is None:
            continue
        
        item = {"lat": lat, "lng": lng, "tags": tags}
        
        if "highway" in tags:
            result["highways"].append({**item, "highway": tags["highway"]})
        if "railway" in tags:
            result["railways"].append(item)
        if "landuse" in tags:
            result["landuse"].append({**item, "landuse": tags["landuse"]})
        if tags.get("amenity") == "school":
            result["amenities"].append({**item, "amenity": "school"})
        if "leisure" in tags:
            result["leisure"].append({**item, "leisure": tags["leisure"]})
    
    _osm_noise_cache[cache_key] = result
    logger.info(
        "Noise infra: %d highways, %d railways, %d landuse, %d amenities, %d leisure",
        len(result["highways"]),
        len(result["railways"]),
        len(result["landuse"]),
        len(result["amenities"]),
        len(result["leisure"]),
    )
    return result


# ── Noise Scorer Class ────────────────────────────────────────────────────────

class NoiseScorer:
    """
    Score route segments by estimated noise level.
    
    Uses OSM data (highway types, railways, landuse) plus time-of-day
    adjustments to estimate ambient dB levels.
    """
    
    def __init__(self):
        self.sample_interval_m = 20.0  # Sample every 20 metres
    
    async def score_segment(
        self,
        segment_data: dict,
        dt: datetime | None = None,
    ) -> NoiseEstimate:
        """
        Estimate noise level for a segment.
        
        segment_data should contain:
        - coords: (lng, lat) or [[lng, lat], ...]
        - highway: OSM highway type (optional)
        - nearby_highways: list of nearby highway elements (optional)
        - nearby_railways: list of nearby railways (optional)
        - nearby_landuse: list of nearby landuse areas (optional)
        - nearby_amenities: list of nearby amenities (optional)
        - nearby_leisure: list of nearby leisure areas (optional)
        """
        if dt is None:
            dt = datetime.now(timezone.utc)
        
        # Get highway type
        highway_type = segment_data.get("highway", "residential")
        
        # Base dB from highway type
        base_db = HIGHWAY_BASELINE_DB.get(highway_type, DEFAULT_BASELINE_DB)
        
        # Get segment coordinates
        coords = segment_data.get("coords", (0, 0))
        if isinstance(coords, list) and len(coords) > 0:
            if isinstance(coords[0], list):
                # [[lng, lat], ...] format - use midpoint
                mid_idx = len(coords) // 2
                seg_lng, seg_lat = coords[mid_idx]
            else:
                seg_lng, seg_lat = coords[0], coords[1]
        else:
            seg_lng, seg_lat = coords
        
        # Calculate proximity bonus from nearby loud roads
        proximity_bonus = 0.0
        noise_sources: List[str] = []
        
        nearby_highways = segment_data.get("nearby_highways", [])
        for hw in nearby_highways:
            hw_lat = hw.get("lat", 0)
            hw_lng = hw.get("lng", 0)
            hw_type = hw.get("highway", "")
            
            if hw_type not in ("motorway", "trunk", "primary"):
                continue
            
            dist = _haversine_distance(seg_lat, seg_lng, hw_lat, hw_lng)
            
            if dist <= 50:
                proximity_bonus = max(proximity_bonus, PROXIMITY_NOISE_BONUS["50m"])
                noise_sources.append(f"{hw_type} traffic (adjacent)")
            elif dist <= 100:
                proximity_bonus = max(proximity_bonus, PROXIMITY_NOISE_BONUS["100m"])
                noise_sources.append(f"{hw_type} traffic (nearby)")
            elif dist <= 200:
                proximity_bonus = max(proximity_bonus, PROXIMITY_NOISE_BONUS["200m"])
                noise_sources.append(f"{hw_type} traffic")
        
        # Infrastructure modifiers
        infra_modifier = 0.0
        
        # Railways
        nearby_railways = segment_data.get("nearby_railways", [])
        for rw in nearby_railways:
            rw_lat = rw.get("lat", 0)
            rw_lng = rw.get("lng", 0)
            dist = _haversine_distance(seg_lat, seg_lng, rw_lat, rw_lng)
            if dist <= 100:
                infra_modifier += INFRA_NOISE_MODIFIERS["railway"]
                if "railway" not in [s for s in noise_sources if "railway" in s.lower()]:
                    noise_sources.append("railway")
                break
        
        # Landuse
        nearby_landuse = segment_data.get("nearby_landuse", [])
        for lu in nearby_landuse:
            lu_type = lu.get("landuse", "")
            if lu_type in INFRA_NOISE_MODIFIERS:
                modifier = INFRA_NOISE_MODIFIERS[lu_type]
                infra_modifier += modifier
                if modifier > 0 and lu_type not in noise_sources:
                    noise_sources.append(f"{lu_type} zone")
        
        # Schools (only during school hours)
        if _is_school_hours(dt):
            nearby_amenities = segment_data.get("nearby_amenities", [])
            for am in nearby_amenities:
                if am.get("amenity") == "school":
                    am_lat = am.get("lat", 0)
                    am_lng = am.get("lng", 0)
                    dist = _haversine_distance(seg_lat, seg_lng, am_lat, am_lng)
                    if dist <= 150:
                        infra_modifier += INFRA_NOISE_MODIFIERS["school"]
                        noise_sources.append("school (in session)")
                        break
        
        # Parks/nature (quieter)
        nearby_leisure = segment_data.get("nearby_leisure", [])
        for le in nearby_leisure:
            le_type = le.get("leisure", "")
            if le_type == "park":
                infra_modifier += INFRA_NOISE_MODIFIERS["park"]
            elif le_type == "nature_reserve":
                infra_modifier += INFRA_NOISE_MODIFIERS["nature_reserve"]
        
        # Time-of-day modifier
        time_modifier = _get_time_modifier(dt, highway_type)
        
        # Calculate final dB
        final_db = base_db + proximity_bonus + infra_modifier + time_modifier
        final_db = max(35.0, min(100.0, final_db))  # Clamp to realistic range
        
        # Add time-based noise source labels
        if time_modifier > 0:
            noise_sources.append("rush hour traffic")
        
        # If no specific noise sources, add generic one
        if not noise_sources:
            if highway_type in ("motorway", "trunk", "primary"):
                noise_sources.append("highway traffic")
            elif highway_type in ("secondary", "tertiary", "residential"):
                noise_sources.append("street traffic")
            else:
                noise_sources.append("ambient")
        
        # Calculate score and label
        noise_score = db_to_score(final_db)
        noise_label = db_to_label(final_db)
        
        # Confidence based on data availability
        confidence = 0.5  # Base confidence
        if nearby_highways:
            confidence += 0.15
        if nearby_landuse:
            confidence += 0.15
        if nearby_railways:
            confidence += 0.1
        if segment_data.get("highway"):
            confidence += 0.1
        confidence = min(1.0, confidence)
        
        return NoiseEstimate(
            estimated_db=round(final_db, 1),
            noise_score=round(noise_score, 3),
            noise_label=noise_label,
            noise_sources=noise_sources,
            confidence=round(confidence, 2),
        )
    
    async def score_route(
        self,
        route_coords: List[List[float]],
        dt: datetime | None = None,
    ) -> dict:
        """
        Score entire route, return avg dB and per-segment breakdown.
        
        Args:
            route_coords: [[lng, lat], ...] polyline coordinates
            dt: datetime for time-of-day adjustments (defaults to now)
        
        Returns:
            dict with:
            - avg_noise_db: weighted average dB
            - noise_score: 0-1 score (1 = quiet)
            - noise_label: human-readable label
            - segments: per-segment breakdown
            - noise_sources: aggregated noise sources
            - confidence: overall confidence
        """
        if dt is None:
            dt = datetime.now(timezone.utc)
        
        if len(route_coords) < 2:
            return {
                "avg_noise_db": 45.0,
                "noise_score": db_to_score(45.0),
                "noise_label": "Quiet",
                "segments": [],
                "noise_sources": [],
                "confidence": 0.3,
            }
        
        # Check segment-level cache
        time_bucket = _get_time_bucket(dt)
        route_hash = hashlib.md5(str(route_coords).encode()).hexdigest()[:12]
        cache_key = f"route:{route_hash}:{time_bucket}"
        
        if cache_key in _segment_noise_cache:
            return _segment_noise_cache[cache_key]
        
        # Fetch infrastructure data for the route corridor
        infra = await _fetch_noise_infrastructure([route_coords], buffer_m=200.0)
        
        # Sample points along route
        samples = sample_points_along_route(route_coords, self.sample_interval_m)
        
        if not samples:
            return {
                "avg_noise_db": 45.0,
                "noise_score": db_to_score(45.0),
                "noise_label": "Quiet",
                "segments": [],
                "noise_sources": [],
                "confidence": 0.3,
            }
        
        # Score each sample point
        segments = []
        total_db = 0.0
        all_noise_sources: set[str] = set()
        total_confidence = 0.0
        
        for lng, lat in samples:
            # Build segment data with nearby infrastructure
            segment_data = {
                "coords": (lng, lat),
                "highway": self._get_highway_at_point(lat, lng, infra["highways"]),
                "nearby_highways": self._filter_nearby(lat, lng, infra["highways"], 200),
                "nearby_railways": self._filter_nearby(lat, lng, infra["railways"], 100),
                "nearby_landuse": self._filter_nearby(lat, lng, infra["landuse"], 100),
                "nearby_amenities": self._filter_nearby(lat, lng, infra["amenities"], 150),
                "nearby_leisure": self._filter_nearby(lat, lng, infra["leisure"], 100),
            }
            
            estimate = await self.score_segment(segment_data, dt)
            
            segments.append({
                "lng": round(lng, 6),
                "lat": round(lat, 6),
                "estimated_db": estimate.estimated_db,
                "noise_score": estimate.noise_score,
                "noise_label": estimate.noise_label,
                "noise_sources": estimate.noise_sources,
            })
            
            total_db += estimate.estimated_db
            total_confidence += estimate.confidence
            all_noise_sources.update(estimate.noise_sources)
        
        # Calculate averages
        avg_db = total_db / len(samples)
        avg_confidence = total_confidence / len(samples)
        
        result = {
            "avg_noise_db": round(avg_db, 1),
            "noise_score": round(db_to_score(avg_db), 3),
            "noise_label": db_to_label(avg_db),
            "segments": segments,
            "noise_sources": sorted(list(all_noise_sources)),
            "confidence": round(avg_confidence, 2),
        }
        
        _segment_noise_cache[cache_key] = result
        return result
    
    def _get_highway_at_point(
        self,
        lat: float,
        lng: float,
        highways: List[dict],
    ) -> str:
        """Find the closest highway type at a point."""
        if not highways:
            return "residential"
        
        closest_hw = None
        closest_dist = float("inf")
        
        for hw in highways:
            hw_lat = hw.get("lat", 0)
            hw_lng = hw.get("lng", 0)
            dist = _haversine_distance(lat, lng, hw_lat, hw_lng)
            if dist < closest_dist:
                closest_dist = dist
                closest_hw = hw.get("highway", "residential")
        
        return closest_hw or "residential"
    
    def _filter_nearby(
        self,
        lat: float,
        lng: float,
        items: List[dict],
        max_dist_m: float,
    ) -> List[dict]:
        """Filter items to those within max_dist_m of the point."""
        nearby = []
        for item in items:
            item_lat = item.get("lat", 0)
            item_lng = item.get("lng", 0)
            dist = _haversine_distance(lat, lng, item_lat, item_lng)
            if dist <= max_dist_m:
                nearby.append(item)
        return nearby


# ── Module-level scorer instance ──────────────────────────────────────────────
_scorer: NoiseScorer | None = None


def get_noise_scorer() -> NoiseScorer:
    """Get or create the global NoiseScorer instance."""
    global _scorer
    if _scorer is None:
        _scorer = NoiseScorer()
    return _scorer


async def score_route_noise(
    route_coords: List[List[float]],
    dt: datetime | None = None,
) -> dict:
    """
    Convenience function to score a route's noise levels.

    Args:
        route_coords: [[lng, lat], ...] polyline coordinates
        dt: datetime for time-of-day adjustments

    Returns:
        dict with avg_noise_db, noise_score, segments, etc.
    """
    scorer = get_noise_scorer()
    return await scorer.score_route(route_coords, dt)


# ── Segment-based noise scoring (moved from car_scorers.py) ───────────────────
# These dataclasses, helpers, and the build_segments_from_steps function were
# moved here verbatim from backend/car_scorers.py during Phase A car-routing
# removal (Phase 1 car-free refocus). They support the segment-list noise
# scoring path used by routers/comfort.py.

#: Noise levels by highway type (0=quiet, 1=very loud) — segment-based scoring
_HIGHWAY_NOISE: Dict[str, float] = {
    "motorway":        1.00,
    "motorway_link":   0.90,
    "trunk":           0.80,
    "trunk_link":      0.75,
    "primary":         0.60,
    "primary_link":    0.55,
    "secondary":       0.45,
    "secondary_link":  0.40,
    "tertiary":        0.30,
    "tertiary_link":   0.25,
    "unclassified":    0.20,
    "residential":     0.15,
    "living_street":   0.05,
    "service":         0.10,
}


@dataclass
class SegmentData:
    """Represents one road segment with its OSM attributes and geometry."""

    coords: List[Tuple[float, float]]         # [(lat, lng), ...]
    highway: str = "unclassified"             # OSM highway tag value
    lanes: int = 2                            # number of lanes
    maxspeed: int = 0                         # posted speed limit (km/h); 0=unknown
    surface: str = "asphalt"                  # OSM surface tag
    name: str = ""                            # street name
    ref: str = ""                             # route ref (e.g. "US-19")
    distance_m: float = 0.0                   # segment length in metres
    # OSM tags for adjacent features
    adjacent_landuse: List[str] = field(default_factory=list)
    adjacent_natural: List[str] = field(default_factory=list)
    adjacent_leisure: List[str] = field(default_factory=list)
    adjacent_railway: bool = False
    # Real-time
    traffic_ratio: float = 1.0                # duration_in_traffic / free_flow; 1=no delay
    canopy_fraction: float = 0.0              # 0–1 fraction covered by tree canopy


@dataclass
class RouteScore:
    """Aggregated score summary for a complete route."""

    route_index: int
    composite_score: float
    segment_scores: List[Dict[str, Any]] = field(default_factory=list)
    tags: List[str] = field(default_factory=list)


def _noise_tags(score: float) -> List[str]:
    if score < 0.25:
        return ["very quiet", "park-adjacent", "residential streets"]
    if score < 0.50:
        return ["moderate noise", "mixed urban"]
    if score < 0.75:
        return ["busy roads", "some highway sections"]
    return ["very loud", "motorway-heavy", "rail/industrial adjacent"]


def _score_segment_noise_proxy(seg: SegmentData) -> float:
    """
    Score a single SegmentData by OSM proxies (highway class, railway, landuse,
    traffic). Returns 0.0 (silent) → 1.0 (very loud).
    """
    W_HIGHWAY = 0.40
    W_RAILWAY = 0.30
    W_LANDUSE = 0.20
    W_TRAFFIC = 0.10

    INDUSTRIAL_LANDUSE = {"industrial", "port", "quarry", "landfill", "construction"}
    QUIET_LANDUSE = {"forest", "meadow", "grass", "residential", "recreation_ground"}

    hw_noise = _HIGHWAY_NOISE.get(seg.highway, 0.25)
    railway_noise = 0.7 if seg.adjacent_railway else 0.0

    lu_noise = 0.3
    if seg.adjacent_landuse:
        loud_count = sum(1 for lu in seg.adjacent_landuse if lu in INDUSTRIAL_LANDUSE)
        quiet_count = sum(1 for lu in seg.adjacent_landuse if lu in QUIET_LANDUSE)
        total = len(seg.adjacent_landuse)
        lu_noise = (loud_count * 0.8 - quiet_count * 0.3) / total
        lu_noise = max(0.0, min(1.0, lu_noise + 0.3))

    traffic_noise = min(1.0, max(0.0, (seg.traffic_ratio - 1.0) / 0.5))

    noise = (
        W_HIGHWAY * hw_noise
        + W_RAILWAY * railway_noise
        + W_LANDUSE * lu_noise
        + W_TRAFFIC * traffic_noise
    )
    return round(max(0.0, min(1.0, noise)), 4)


def score_segments_noise(segments: List[SegmentData]) -> RouteScore:
    """
    Score a list of SegmentData and return a RouteScore.

    Higher composite_score = louder. Used by routers/comfort.py noise path.
    """
    if not segments:
        return RouteScore(route_index=0, composite_score=0.5)

    total_dist = sum(s.distance_m for s in segments) or 1.0
    weighted_sum = 0.0
    breakdown: List[Dict[str, Any]] = []

    for seg in segments:
        sc = _score_segment_noise_proxy(seg)
        weight = seg.distance_m / total_dist
        weighted_sum += sc * weight
        if seg.coords:
            mid = seg.coords[len(seg.coords) // 2]
            est_db = round(40 + sc * 30, 1)
            breakdown.append({
                "lat": round(mid[0], 6),
                "lng": round(mid[1], 6),
                "score": sc,
                "est_db": est_db,
                "distance_m": round(seg.distance_m, 1),
            })

    composite = round(max(0.0, min(1.0, weighted_sum)), 4)
    return RouteScore(
        route_index=0,
        composite_score=composite,
        segment_scores=breakdown,
        tags=_noise_tags(composite),
    )


# Attach a sync method to NoiseScorer so callers can do
#   scorer = NoiseScorer(); result = scorer.score_route(segments)
# when `segments` is a List[SegmentData]. The original async
# score_route(route_coords, dt) is kept for the layer/coords code path; this
# wrapper dispatches based on the first arg.
_orig_NoiseScorer_score_route = NoiseScorer.score_route


def _noise_scorer_score_route_dispatch(self, *args, **kwargs):
    """
    Dispatch score_route by first-arg shape.

    - If first arg looks like List[SegmentData] (i.e., items have .distance_m),
      score synchronously via score_segments_noise().
    - Otherwise, fall back to the original async coroutine on route_coords.
    """
    first = args[0] if args else kwargs.get("segments") or kwargs.get("route_coords")
    if isinstance(first, list) and first and isinstance(first[0], SegmentData):
        return score_segments_noise(first)
    # Fall back to original async route_coords path
    return _orig_NoiseScorer_score_route(self, *args, **kwargs)


NoiseScorer.score_route = _noise_scorer_score_route_dispatch


def build_segments_from_steps(
    steps: List[dict],
    osm_elements: List[dict],
    tree_canopy_fraction: float = 0.0,
    traffic_ratios: Optional[List[float]] = None,
) -> List[SegmentData]:
    """
    Convert Google Directions steps into scored SegmentData objects by matching
    step coords against nearby OSM way tags.

    Parameters
    ----------
    steps           : direction steps with lat/lng, distance_m, maneuver
    osm_elements    : raw OSM elements from fetch_osm_road_features()
    tree_canopy_fraction : route-level canopy fraction (applied uniformly as a baseline)
    traffic_ratios  : per-step traffic_ratio (1=free flow); None=use 1.0
    """
    if not steps:
        return []

    # Index OSM elements spatially: bucket by rounded lat/lng for quick lookup
    # Each element has a center (from `out tags center`)
    osm_lookup: Dict[str, List[dict]] = {}
    for el in osm_elements:
        center = el.get("center") or {}
        clat = round(center.get("lat", 0), 2)
        clng = round(center.get("lon", 0), 2)
        key = f"{clat},{clng}"
        osm_lookup.setdefault(key, []).append(el)

    segments: List[SegmentData] = []

    for i, step in enumerate(steps):
        step_lat = step.get("lat", 0.0)
        step_lng = step.get("lng", 0.0)
        dist_m   = float(step.get("distance_m", 0))
        tr       = (traffic_ratios[i] if traffic_ratios and i < len(traffic_ratios) else 1.0)

        # Find nearby OSM elements within ~0.01° (~1 km)
        nearby: List[dict] = []
        for dlat in [-0.01, 0.0, 0.01]:
            for dlng in [-0.01, 0.0, 0.01]:
                k = f"{round(step_lat + dlat, 2)},{round(step_lng + dlng, 2)}"
                nearby.extend(osm_lookup.get(k, []))

        # Extract tags from nearest highway element
        highway = "unclassified"
        lanes   = 2
        maxspeed = 0
        surface  = "asphalt"
        adjacent_landuse: List[str] = []
        adjacent_natural: List[str] = []
        adjacent_leisure: List[str] = []
        adjacent_railway = False

        for el in nearby:
            tags = el.get("tags", {})
            hw = tags.get("highway", "")
            if hw and hw != "unclassified":
                highway = hw
                lanes_str = tags.get("lanes", "")
                try:
                    lanes = int(lanes_str)
                except (ValueError, TypeError):
                    lanes = 2
                ms = tags.get("maxspeed", "")
                try:
                    maxspeed = int(str(ms).replace(" mph", "").replace(" km/h", "").split(";")[0])
                except (ValueError, TypeError):
                    maxspeed = 0
                surface = tags.get("surface", "asphalt")

            if tags.get("landuse"):
                lu = tags["landuse"]
                if lu not in adjacent_landuse:
                    adjacent_landuse.append(lu)

            if tags.get("natural"):
                nat = tags["natural"]
                if nat not in adjacent_natural:
                    adjacent_natural.append(nat)

            if tags.get("leisure"):
                lei = tags["leisure"]
                if lei not in adjacent_leisure:
                    adjacent_leisure.append(lei)

            if tags.get("railway"):
                adjacent_railway = True

        segments.append(SegmentData(
            coords=[(step_lat, step_lng)],
            highway=highway,
            lanes=lanes,
            maxspeed=maxspeed,
            surface=surface,
            name=step.get("instruction", ""),
            distance_m=dist_m,
            adjacent_landuse=adjacent_landuse,
            adjacent_natural=adjacent_natural,
            adjacent_leisure=adjacent_leisure,
            adjacent_railway=adjacent_railway,
            traffic_ratio=tr,
            canopy_fraction=tree_canopy_fraction,
        ))

    return segments
