"""
Comprehensive multi-factor pedestrian safety scoring.

Scores routes on four dimensions:
- Infrastructure: sidewalks, crosswalks, pedestrian signals
- Crime: from existing COBRA data (Atlanta) + landuse proxy (non-Atlanta)
- Traffic danger: high-speed roads, unprotected crossings
- Lighting: street lighting quality (time-aware)

All scores: 0.0 = worst (most dangerous), 1.0 = best (safest).
"""
import asyncio
import hashlib
import logging
import math
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import List, Optional, Tuple

import httpx
from cachetools import TTLCache

from backend.config import OVERPASS_URL
from backend.geoutil import route_corridor_poly_str
from backend.spatial_queries import fetch_safety_osm_data_postgis, should_use_postgis_for_polylines
from backend.redis_store import RedisBackedTTLCache
from backend.safety import (
    fetch_crime_incidents,
    is_in_atlanta_metro,
    score_path_safety_from_incidents,
    _haversine,
)
from backend.solar import get_sun_position

logger = logging.getLogger("brightmaps.safety_scorer")

# ── Cache ────────────────────────────────────────────────────────────
# OSM data changes infrequently; cache for 1 hour
_osm_safety_cache: TTLCache = RedisBackedTTLCache(
    maxsize=100,
    ttl=3600,
    namespace="safety_osm",
)

OVERPASS_SERVERS = [
    OVERPASS_URL,
    "https://overpass.kumi.systems/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]

# ── Default Scores ───────────────────────────────────────────────────
# Used when data is unavailable
DEFAULT_SCORE = 0.7
DEFAULT_DAYTIME_LIGHTING = 1.0


@dataclass
class SafetyFactors:
    """Safety scores for a route segment or entire route."""
    infrastructure_score: float  # Sidewalks, crosswalks, pedestrian signals
    crime_score: float           # From existing crime data
    traffic_danger_score: float  # High-speed roads, unprotected crossings
    lighting_score: float        # Street lighting quality (for evening walks)
    composite: float             # Weighted average
    warnings: List[str] = field(default_factory=list)

    def to_dict(self) -> dict:
        return {
            "infrastructure_score": round(self.infrastructure_score, 3),
            "crime_score": round(self.crime_score, 3),
            "traffic_danger_score": round(self.traffic_danger_score, 3),
            "lighting_score": round(self.lighting_score, 3),
            "composite": round(self.composite, 3),
            "warnings": self.warnings,
        }


@dataclass
class SegmentSafetyData:
    """Raw OSM data for a route segment used in scoring."""
    coords: List[List[float]]  # [[lng, lat], ...]
    sidewalk_present: bool = False
    sidewalk_type: str = ""  # "both", "left", "right", "yes", "separate"
    highway_type: str = ""
    crossing_type: str = ""  # "traffic_signals", "marked", "uncontrolled", ""
    lit: str = ""  # "yes", "no", ""
    maxspeed: Optional[int] = None
    nearby_police: bool = False
    landuse: str = ""  # "residential", "commercial", "industrial", etc.
    distance_m: float = 100.0


class SafetyScorer:
    """
    Multi-factor safety scorer for pedestrian routes.
    
    Queries OSM Overpass API for infrastructure data, combines with
    existing crime data from safety.py, and produces composite scores.
    """

    # Weights for composite score calculation
    WEIGHTS = {
        "infrastructure": 0.30,
        "crime": 0.35,
        "traffic": 0.20,
        "lighting": 0.15,
    }

    def __init__(self):
        pass

    async def score_segment(
        self,
        segment_data: SegmentSafetyData,
        dt: Optional[datetime] = None,
        incidents: Optional[List[dict]] = None,
    ) -> SafetyFactors:
        """
        Score a single segment on all safety dimensions.
        
        Args:
            segment_data: Parsed OSM data for this segment
            dt: Time for lighting calculation (defaults to now)
            incidents: Pre-fetched crime incidents (optional optimization)
        
        Returns:
            SafetyFactors with individual scores and composite
        """
        warnings = []

        # 1. Infrastructure score
        infra_score = self._score_infrastructure(segment_data)

        # 2. Traffic danger score (inverted: returns safety, not danger)
        traffic_score = self._score_traffic_safety(segment_data)

        # 3. Lighting score
        lighting_score = self._score_lighting(segment_data, dt)
        if lighting_score < 0.5 and segment_data.lit != "yes":
            warnings.append("Poor lighting on this segment")

        # 4. Crime score from landuse proxy (segment-level approximation)
        # Full crime scoring happens at route level with actual incident data
        crime_score = self._score_crime_proxy(segment_data)
        if segment_data.nearby_police:
            crime_score = min(1.0, crime_score + 0.1)

        # Calculate composite
        composite = (
            self.WEIGHTS["infrastructure"] * infra_score
            + self.WEIGHTS["crime"] * crime_score
            + self.WEIGHTS["traffic"] * traffic_score
            + self.WEIGHTS["lighting"] * lighting_score
        )

        return SafetyFactors(
            infrastructure_score=infra_score,
            crime_score=crime_score,
            traffic_danger_score=traffic_score,
            lighting_score=lighting_score,
            composite=max(0.0, min(1.0, composite)),
            warnings=warnings,
        )

    async def score_route(
        self,
        route_coords: List[List[float]],
        dt: Optional[datetime] = None,
        safety_preference: float = 0.5,
    ) -> dict:
        """
        Score entire route, return avg and per-segment breakdown.
        
        Args:
            route_coords: List of [lng, lat] coordinate pairs
            dt: Time for lighting/crime scoring (defaults to now)
            safety_preference: 0-1 weight for safety (affects crime scoring)
        
        Returns:
            dict with:
            - safety_score: Overall 0-1 safety score
            - factors: SafetyFactors as dict
            - segment_scores: List of per-segment scores
            - warnings: Aggregated warnings
        """
        if not route_coords or len(route_coords) < 2:
            return {
                "safety_score": DEFAULT_SCORE,
                "factors": SafetyFactors(
                    DEFAULT_SCORE, DEFAULT_SCORE, DEFAULT_SCORE, 1.0, DEFAULT_SCORE
                ).to_dict(),
                "segment_scores": [],
                "warnings": ["No route data to score"],
            }

        if dt is None:
            dt = datetime.now(timezone.utc)

        # Fetch OSM data for the route corridor
        try:
            osm_data = await self._fetch_route_osm_data(route_coords)
        except Exception as e:
            logger.warning("OSM safety data fetch failed: %s", e)
            osm_data = {"ways": [], "crossings": [], "police": [], "landuse": []}

        # Fetch crime incidents for the route area
        lngs = [c[0] for c in route_coords]
        lats = [c[1] for c in route_coords]
        PAD = 0.003
        south, north = min(lats) - PAD, max(lats) + PAD
        west, east = min(lngs) - PAD, max(lngs) + PAD

        in_atlanta = is_in_atlanta_metro(south, west, north, east)
        incidents = []
        if in_atlanta:
            try:
                incidents = await fetch_crime_incidents(south, west, north, east)
            except Exception as e:
                logger.warning("Crime fetch failed: %s", e)

        # Build segments and score each
        segments = self._build_segments(route_coords, osm_data)
        segment_scores = []
        all_warnings = []
        total_distance = 0.0

        weighted_sums = {
            "infrastructure": 0.0,
            "crime": 0.0,
            "traffic": 0.0,
            "lighting": 0.0,
        }

        for seg in segments:
            factors = await self.score_segment(seg, dt, incidents)
            segment_scores.append({
                "coords": seg.coords[:2] if len(seg.coords) >= 2 else seg.coords,
                "factors": factors.to_dict(),
                "distance_m": seg.distance_m,
            })
            all_warnings.extend(factors.warnings)

            weighted_sums["infrastructure"] += factors.infrastructure_score * seg.distance_m
            weighted_sums["traffic"] += factors.traffic_danger_score * seg.distance_m
            weighted_sums["lighting"] += factors.lighting_score * seg.distance_m
            total_distance += seg.distance_m

        # Get route-level crime score using existing function
        if in_atlanta and incidents:
            route_crime_score = score_path_safety_from_incidents(
                route_coords, safety_preference, incidents
            )
        else:
            # Use landuse-based proxy average
            route_crime_score = sum(
                seg["factors"]["crime_score"] * seg["distance_m"]
                for seg in segment_scores
            ) / max(total_distance, 1.0)

        # Calculate weighted averages
        if total_distance > 0:
            avg_infra = weighted_sums["infrastructure"] / total_distance
            avg_traffic = weighted_sums["traffic"] / total_distance
            avg_lighting = weighted_sums["lighting"] / total_distance
        else:
            avg_infra = DEFAULT_SCORE
            avg_traffic = DEFAULT_SCORE
            avg_lighting = 1.0

        # Composite safety score
        composite = (
            self.WEIGHTS["infrastructure"] * avg_infra
            + self.WEIGHTS["crime"] * route_crime_score
            + self.WEIGHTS["traffic"] * avg_traffic
            + self.WEIGHTS["lighting"] * avg_lighting
        )
        composite = max(0.0, min(1.0, composite))

        # Generate route-level warnings
        if avg_infra < 0.4:
            all_warnings.append("Limited pedestrian infrastructure on this route")
        if route_crime_score < 0.5:
            all_warnings.append("Higher crime area - consider alternative routes")
        if avg_traffic < 0.4:
            all_warnings.append("Route includes high-traffic roads")
        if avg_lighting < 0.5 and self._is_dark(dt, (south + north) / 2, (west + east) / 2):
            all_warnings.append("Poorly lit areas at this time of day")

        # Deduplicate warnings
        unique_warnings = list(dict.fromkeys(all_warnings))

        factors = SafetyFactors(
            infrastructure_score=avg_infra,
            crime_score=route_crime_score,
            traffic_danger_score=avg_traffic,
            lighting_score=avg_lighting,
            composite=composite,
            warnings=unique_warnings,
        )

        return {
            "safety_score": composite,
            "factors": factors.to_dict(),
            "segment_scores": segment_scores,
            "warnings": unique_warnings,
        }

    # ── Infrastructure Scoring ───────────────────────────────────────

    def _score_infrastructure(self, seg: SegmentSafetyData) -> float:
        """
        Score infrastructure quality (0-1, higher = safer).
        
        Based on:
        - Dedicated pedestrian ways (footway, path, pedestrian) → high score
        - Sidewalk presence and type → bonus
        - Crossings with signals/markings → bonus
        - Primary/trunk roads without sidewalks → low score
        """
        score = 0.5  # Neutral baseline

        hw = seg.highway_type.lower()

        # Dedicated pedestrian infrastructure → high base score
        if hw in ("footway", "pedestrian", "path", "steps", "living_street"):
            score = 0.95
        elif hw in ("cycleway",):
            score = 0.85
        elif hw in ("residential", "service", "unclassified"):
            score = 0.65
        elif hw in ("tertiary", "tertiary_link"):
            score = 0.55
        elif hw in ("secondary", "secondary_link"):
            score = 0.45
        elif hw in ("primary", "primary_link"):
            score = 0.30
        elif hw in ("trunk", "trunk_link", "motorway", "motorway_link"):
            score = 0.10

        # Sidewalk bonus
        if seg.sidewalk_present:
            sw = seg.sidewalk_type.lower()
            if sw in ("both", "separate"):
                score = min(1.0, score + 0.25)
            elif sw in ("yes", "left", "right"):
                score = min(1.0, score + 0.15)

        # Crossing bonus
        if seg.crossing_type:
            ct = seg.crossing_type.lower()
            if ct in ("traffic_signals", "signal"):
                score = min(1.0, score + 0.15)
            elif ct in ("marked", "zebra", "controlled"):
                score = min(1.0, score + 0.10)
            elif ct in ("uncontrolled", "unmarked"):
                score = min(1.0, score + 0.02)

        # Penalty for high-capacity roads without sidewalks
        if hw in ("primary", "trunk", "secondary") and not seg.sidewalk_present:
            score = max(0.0, score - 0.20)

        return max(0.0, min(1.0, score))

    # ── Traffic Danger Scoring ───────────────────────────────────────

    def _score_traffic_safety(self, seg: SegmentSafetyData) -> float:
        """
        Score traffic safety (0-1, higher = safer).
        
        Factors:
        - High maxspeed (>35 mph / 56 km/h) → penalty
        - Highway types with heavy traffic → penalty
        - Unprotected crossings → penalty
        """
        score = 0.8  # Start optimistic

        hw = seg.highway_type.lower()

        # Highway type penalties
        danger_highways = {
            "motorway": 0.0,
            "motorway_link": 0.1,
            "trunk": 0.15,
            "trunk_link": 0.20,
            "primary": 0.30,
            "primary_link": 0.35,
            "secondary": 0.50,
            "secondary_link": 0.55,
        }

        safe_highways = {
            "footway": 1.0,
            "pedestrian": 1.0,
            "path": 0.95,
            "steps": 0.95,
            "living_street": 0.95,
            "cycleway": 0.90,
            "service": 0.85,
            "residential": 0.80,
        }

        if hw in danger_highways:
            score = danger_highways[hw]
        elif hw in safe_highways:
            score = safe_highways[hw]
        else:
            score = 0.70  # Unknown highway type

        # Speed penalty
        if seg.maxspeed is not None:
            # Convert to mph for consistent comparison
            speed_mph = seg.maxspeed * 0.621371 if seg.maxspeed > 50 else seg.maxspeed

            if speed_mph > 45:
                score = max(0.0, score - 0.35)
            elif speed_mph > 35:
                score = max(0.0, score - 0.20)
            elif speed_mph > 25:
                score = max(0.0, score - 0.05)

        # Unprotected crossing penalty
        if seg.crossing_type == "uncontrolled" or (
            hw in ("primary", "secondary", "trunk") and not seg.crossing_type
        ):
            score = max(0.0, score - 0.15)

        return max(0.0, min(1.0, score))

    # ── Lighting Scoring ─────────────────────────────────────────────

    def _score_lighting(
        self,
        seg: SegmentSafetyData,
        dt: Optional[datetime],
    ) -> float:
        """
        Score street lighting quality (0-1, higher = better lit).
        
        Time-aware: returns 1.0 during daylight hours.
        """
        if dt is None:
            dt = datetime.now(timezone.utc)

        # Get representative point for sun position
        if seg.coords:
            lat = seg.coords[0][1]
            lng = seg.coords[0][0]
        else:
            # Fallback to Atlanta default
            lat, lng = 33.749, -84.388

        # Check if it's daytime
        if not self._is_dark(dt, lat, lng):
            return DEFAULT_DAYTIME_LIGHTING

        # Nighttime scoring based on lit tag
        lit = seg.lit.lower()

        if lit == "yes":
            return 0.90
        elif lit == "no":
            return 0.25
        elif lit in ("limited", "partial"):
            return 0.55
        else:
            # No data - assign moderate score
            # Better lit areas (residential, commercial) get slight bonus
            hw = seg.highway_type.lower()
            if hw in ("footway", "pedestrian", "residential"):
                return 0.60
            elif hw in ("primary", "secondary", "tertiary"):
                return 0.55  # Main roads often have lights
            else:
                return 0.45  # Unknown

    def _is_dark(self, dt: datetime, lat: float, lng: float) -> bool:
        """Check if sun is below horizon at given time and location."""
        try:
            sun = get_sun_position(lat, lng, dt)
            return sun["elevation"] < 0
        except Exception as e:
            logger.warning("Sun position error: %s", e)
            # Fallback: assume dark between 7pm and 6am
            hour = dt.hour
            return hour >= 19 or hour < 6

    # ── Crime Proxy Scoring ──────────────────────────────────────────

    def _score_crime_proxy(self, seg: SegmentSafetyData) -> float:
        """
        Estimate crime safety from landuse when real crime data unavailable.
        
        This is a rough proxy based on urban planning patterns:
        - Residential/retail areas tend to have more "eyes on street"
        - Industrial/commercial areas at night can be isolated
        - Parks/recreation areas vary
        """
        landuse = seg.landuse.lower()

        landuse_scores = {
            "residential": 0.75,
            "retail": 0.70,
            "commercial": 0.55,  # Depends on time
            "industrial": 0.40,
            "construction": 0.45,
            "railway": 0.40,
            "farmland": 0.60,
            "forest": 0.50,
            "park": 0.60,
            "recreation_ground": 0.65,
            "grass": 0.60,
            "cemetery": 0.50,
        }

        base_score = landuse_scores.get(landuse, DEFAULT_SCORE)

        # Police station nearby bonus
        if seg.nearby_police:
            base_score = min(1.0, base_score + 0.15)

        return base_score

    # ── OSM Data Fetching ────────────────────────────────────────────

    async def _fetch_route_osm_data(
        self,
        route_coords: List[List[float]],
    ) -> dict:
        """
        Fetch OSM way data for the route corridor.
        
        Returns dict with:
        - ways: list of way data (tags, geometry)
        - crossings: list of crossing nodes
        - police: list of police station locations
        - landuse: list of landuse areas
        """
        poly_str = route_corridor_poly_str([route_coords], buffer_m=50.0)
        if not poly_str:
            logger.warning("Empty corridor polygon for route")
            return {"ways": [], "crossings": [], "police": [], "landuse": []}

        cache_key = "safety:" + hashlib.md5(poly_str.encode()).hexdigest()[:16]
        if cache_key in _osm_safety_cache:
            return _osm_safety_cache[cache_key]

        city = should_use_postgis_for_polylines([route_coords])
        if city:
            result = await fetch_safety_osm_data_postgis(city, route_coords, buffer_m=50.0)
            _osm_safety_cache[cache_key] = result
            return result

        # Query for ways, crossings, police stations, and landuse
        query = f"""
        [out:json][timeout:30];
        (
          // Ways in corridor
          way["highway"](poly:"{poly_str}");
          // Crossings
          node["highway"="crossing"](poly:"{poly_str}");
          node["crossing"](poly:"{poly_str}");
          // Police stations
          node["amenity"="police"](poly:"{poly_str}");
          way["amenity"="police"](poly:"{poly_str}");
          // Landuse
          way["landuse"](poly:"{poly_str}");
          relation["landuse"](poly:"{poly_str}");
        );
        out body;
        >;
        out skel qt;
        """

        data = await self._run_overpass_query(query)
        if data is None:
            logger.warning("Overpass query failed for safety data")
            return {"ways": [], "crossings": [], "police": [], "landuse": []}

        result = self._parse_safety_osm_data(data)
        _osm_safety_cache[cache_key] = result
        logger.info(
            "Safety OSM data: %d ways, %d crossings, %d police, %d landuse areas",
            len(result["ways"]),
            len(result["crossings"]),
            len(result["police"]),
            len(result["landuse"]),
        )
        return result

    async def _run_overpass_query(self, query: str) -> Optional[dict]:
        """Execute Overpass query against all mirrors."""
        async def _fetch_one(server_url: str, client: httpx.AsyncClient):
            resp = await client.post(server_url, data={"data": query}, timeout=30)
            resp.raise_for_status()
            return resp.json()

        data = None
        async with httpx.AsyncClient() as client:
            tasks = [asyncio.create_task(_fetch_one(url, client)) for url in OVERPASS_SERVERS]
            try:
                for fut in asyncio.as_completed(tasks, timeout=32):
                    try:
                        data = await fut
                        break
                    except Exception as e:
                        logger.warning("Overpass safety error: %s", e)
                        continue
            except Exception:
                data = None
            finally:
                for t in tasks:
                    if not t.done():
                        t.cancel()

        return data

    def _parse_safety_osm_data(self, data: dict) -> dict:
        """Parse Overpass response into structured safety data."""
        nodes = {}
        for el in data.get("elements", []):
            if el["type"] == "node":
                nodes[el["id"]] = {
                    "lat": el["lat"],
                    "lon": el["lon"],
                    "tags": el.get("tags", {}),
                }

        ways = []
        crossings = []
        police = []
        landuse = []

        for el in data.get("elements", []):
            tags = el.get("tags", {})

            if el["type"] == "node":
                # Crossings
                if tags.get("highway") == "crossing" or "crossing" in tags:
                    crossings.append({
                        "lat": el["lat"],
                        "lon": el["lon"],
                        "type": tags.get("crossing", tags.get("crossing:markings", "")),
                    })
                # Police
                if tags.get("amenity") == "police":
                    police.append({"lat": el["lat"], "lon": el["lon"]})

            elif el["type"] == "way":
                coords = []
                for nid in el.get("nodes", []):
                    if nid in nodes:
                        coords.append([nodes[nid]["lon"], nodes[nid]["lat"]])

                if "highway" in tags:
                    ways.append({
                        "coords": coords,
                        "highway": tags.get("highway", ""),
                        "sidewalk": tags.get("sidewalk", ""),
                        "sidewalk_left": tags.get("sidewalk:left", ""),
                        "sidewalk_right": tags.get("sidewalk:right", ""),
                        "sidewalk_both": tags.get("sidewalk:both", ""),
                        "lit": tags.get("lit", ""),
                        "maxspeed": self._parse_maxspeed(tags.get("maxspeed", "")),
                        "name": tags.get("name", ""),
                    })

                if "landuse" in tags:
                    # Compute center for landuse area
                    if coords:
                        center_lat = sum(c[1] for c in coords) / len(coords)
                        center_lon = sum(c[0] for c in coords) / len(coords)
                        landuse.append({
                            "type": tags["landuse"],
                            "lat": center_lat,
                            "lon": center_lon,
                            "coords": coords,
                        })

                if tags.get("amenity") == "police":
                    if coords:
                        center_lat = sum(c[1] for c in coords) / len(coords)
                        center_lon = sum(c[0] for c in coords) / len(coords)
                        police.append({"lat": center_lat, "lon": center_lon})

        return {
            "ways": ways,
            "crossings": crossings,
            "police": police,
            "landuse": landuse,
        }

    def _parse_maxspeed(self, value: str) -> Optional[int]:
        """Parse maxspeed tag to integer km/h."""
        if not value:
            return None
        try:
            # Handle "30 mph", "50", "50 km/h"
            value = value.lower().strip()
            if "mph" in value:
                return int(float(value.replace("mph", "").strip()) * 1.60934)
            return int(value.replace("km/h", "").strip())
        except (ValueError, TypeError):
            return None

    # ── Segment Building ─────────────────────────────────────────────

    def _build_segments(
        self,
        route_coords: List[List[float]],
        osm_data: dict,
    ) -> List[SegmentSafetyData]:
        """
        Build segment data by matching route points to OSM ways.
        
        Groups route coordinates into segments based on nearby OSM way data.
        """
        if not route_coords:
            return []

        segments = []
        # Sample route at ~50m intervals
        sample_step = max(1, len(route_coords) // 20)
        sample_points = route_coords[::sample_step]
        if route_coords[-1] not in sample_points:
            sample_points.append(route_coords[-1])

        for i, pt in enumerate(sample_points[:-1]):
            next_pt = sample_points[i + 1]
            mid_lat = (pt[1] + next_pt[1]) / 2
            mid_lng = (pt[0] + next_pt[0]) / 2

            # Find nearest OSM way
            best_way = None
            best_dist = float("inf")
            for way in osm_data.get("ways", []):
                if not way.get("coords"):
                    continue
                for wc in way["coords"]:
                    dist = _haversine(mid_lat, mid_lng, wc[1], wc[0])
                    if dist < best_dist:
                        best_dist = dist
                        best_way = way

            # Check for crossings nearby
            crossing_type = ""
            for cross in osm_data.get("crossings", []):
                dist = _haversine(mid_lat, mid_lng, cross["lat"], cross["lon"])
                if dist < 30:  # Within 30m
                    crossing_type = cross.get("type", "marked")
                    break

            # Check for police nearby
            nearby_police = False
            for pol in osm_data.get("police", []):
                if _haversine(mid_lat, mid_lng, pol["lat"], pol["lon"]) < 200:
                    nearby_police = True
                    break

            # Find landuse
            landuse = ""
            for lu in osm_data.get("landuse", []):
                if _haversine(mid_lat, mid_lng, lu["lat"], lu["lon"]) < 100:
                    landuse = lu.get("type", "")
                    break

            # Calculate segment distance
            distance_m = _haversine(pt[1], pt[0], next_pt[1], next_pt[0])

            # Build segment data
            if best_way and best_dist < 50:
                sidewalk_present = bool(
                    best_way.get("sidewalk") not in ("", "no", "none")
                    or best_way.get("sidewalk_left") not in ("", "no", "none")
                    or best_way.get("sidewalk_right") not in ("", "no", "none")
                    or best_way.get("sidewalk_both") not in ("", "no", "none")
                )
                sidewalk_type = (
                    best_way.get("sidewalk_both")
                    or best_way.get("sidewalk")
                    or best_way.get("sidewalk_left")
                    or best_way.get("sidewalk_right")
                    or ""
                )

                segments.append(SegmentSafetyData(
                    coords=[pt, next_pt],
                    sidewalk_present=sidewalk_present,
                    sidewalk_type=sidewalk_type,
                    highway_type=best_way.get("highway", ""),
                    crossing_type=crossing_type,
                    lit=best_way.get("lit", ""),
                    maxspeed=best_way.get("maxspeed"),
                    nearby_police=nearby_police,
                    landuse=landuse,
                    distance_m=distance_m,
                ))
            else:
                # No matching OSM data - use defaults
                segments.append(SegmentSafetyData(
                    coords=[pt, next_pt],
                    highway_type="unknown",
                    landuse=landuse,
                    nearby_police=nearby_police,
                    crossing_type=crossing_type,
                    distance_m=distance_m,
                ))

        return segments


# ── Module-level convenience function ────────────────────────────────

_scorer = SafetyScorer()


async def score_route_safety(
    route_coords: List[List[float]],
    dt: Optional[datetime] = None,
    safety_preference: float = 0.5,
) -> dict:
    """
    Convenience function to score a route's safety.
    
    Args:
        route_coords: List of [lng, lat] coordinate pairs
        dt: Time for lighting/crime scoring (ISO string or datetime)
        safety_preference: 0-1 weight for safety (affects crime scoring)
    
    Returns:
        dict with safety_score, factors, segment_scores, warnings
    """
    return await _scorer.score_route(route_coords, dt, safety_preference)
