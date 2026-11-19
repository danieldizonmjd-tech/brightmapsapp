"""Adjacent Traffic Speed scorer for pedestrian routes.

Penalizes routes that hug high-speed arterials. Tier 1 safety feature per the
BrightMaps spec — pedestrian fatality risk rises sharply above ~50 km/h on
adjacent traffic. The scorer reads OSM `maxspeed` tags on highway ways inside
the route corridor; for ways without explicit speeds, it falls back to a
highway-class rank.

Score range: 0.0 (worst) to 1.0 (best). Pedestrian zones / no posted speed
score 1.0; freeways adjacent score ~0.05.
"""
from __future__ import annotations

import logging
import math
from collections import Counter
from dataclasses import dataclass
from typing import List, Optional

import httpx
from cachetools import TTLCache

from backend.config import OVERPASS_URL
from backend.geoutil import route_corridor_poly_str
from backend.spatial_queries import fetch_osm_ways_corridor_postgis, should_use_postgis_for_polylines
from backend.redis_store import RedisBackedTTLCache

logger = logging.getLogger("brightmaps.traffic_speed_scorer")

NEUTRAL_SCORE = 0.7

_TRAFFIC_CACHE_TTL = 3600
_traffic_cache: TTLCache = RedisBackedTTLCache(
    maxsize=80,
    ttl=_TRAFFIC_CACHE_TTL,
    namespace="traffic_speed_scorer",
)

OVERPASS_SERVERS = [
    OVERPASS_URL,
    "https://overpass.kumi.systems/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]

# OSM highway= classes ranked by typical pedestrian-adjacent risk (best at 1.0).
HIGHWAY_RANK: dict = {
    "motorway": 0.05, "motorway_link": 0.1,
    "trunk": 0.15, "trunk_link": 0.2,
    "primary": 0.35, "primary_link": 0.4,
    "secondary": 0.55, "secondary_link": 0.6,
    "tertiary": 0.7, "tertiary_link": 0.75,
    "unclassified": 0.8,
    "residential": 0.9,
    "living_street": 0.95,
    "service": 0.9,
    "pedestrian": 1.0, "footway": 1.0, "path": 1.0, "cycleway": 1.0, "track": 0.95,
}


@dataclass
class RouteTrafficSpeedScore:
    score: float
    dominant_class: str
    speed_breakdown: dict


def parse_maxspeed(value: Optional[str]) -> Optional[float]:
    """Parse OSM maxspeed string into km/h. Returns None for walk/none/empty/unknown."""
    if value is None:
        return None
    s = str(value).strip().lower()
    if not s or s in ("walk", "none", "signals", "variable"):
        return None
    if "mph" in s:
        try:
            n = float(s.replace("mph", "").strip())
            return n * 1.609344
        except ValueError:
            return None
    try:
        return float(s)
    except ValueError:
        return None


def score_maxspeed_kmh(speed_kmh: Optional[float]) -> float:
    """Convert a posted speed in km/h to a 0–1 pedestrian-adjacency comfort score.

    Curve mirrors WHO pedestrian-fatality vs. speed data:
      ≤20 km/h → 1.0    (pedestrian zone)
      30 km/h  → ~0.9
      50 km/h  → ~0.6
      70 km/h  → ~0.25
      ≥110 km/h → 0.05
    """
    if speed_kmh is None:
        return 1.0
    s = float(speed_kmh)
    if s <= 20:
        return 1.0
    if s >= 110:
        return 0.05
    if s <= 30:
        return 1.0 - (s - 20) * 0.01           # 1.0 → 0.9 over 20–30
    if s <= 50:
        return 0.9 - (s - 30) * 0.015          # 0.9 → 0.6 over 30–50
    if s <= 70:
        return 0.6 - (s - 50) * 0.0175         # 0.6 → 0.25 over 50–70
    if s <= 90:
        return 0.25 - (s - 70) * 0.0075        # 0.25 → 0.10 over 70–90
    return 0.10 - (s - 90) * 0.0025            # 0.10 → 0.05 over 90–110


def _haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371000.0
    p1 = math.radians(lat1)
    p2 = math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def _segment_length_m(geometry: list) -> float:
    total = 0.0
    for a, b in zip(geometry, geometry[1:]):
        total += _haversine_m(a["lat"], a["lon"], b["lat"], b["lon"])
    return total


class TrafficSpeedScorer:
    async def _fetch_speeds_overpass(self, corridor_poly: str) -> dict:
        cache_key = corridor_poly[:200]
        cached = _traffic_cache.get(cache_key)
        if cached is not None:
            return cached

        query = f"""
        [out:json][timeout:25];
        (
          way["highway"](poly:"{corridor_poly}");
        );
        out tags geom;
        """

        for url in OVERPASS_SERVERS:
            try:
                async with httpx.AsyncClient(timeout=30) as client:
                    r = await client.post(url, data={"data": query})
                    r.raise_for_status()
                    payload = r.json()
                _traffic_cache[cache_key] = payload
                return payload
            except Exception as e:
                logger.warning("Overpass speed fetch failed at %s: %s", url, e)
                continue
        return {"elements": []}

    async def score_route(self, polyline: List[List[float]]) -> RouteTrafficSpeedScore:
        """Score a single route polyline by adjacent traffic speed.

        Args:
          polyline: ordered list of [lng, lat] along the route.

        Returns: RouteTrafficSpeedScore with composite score, dominant highway
        class, and per-class length breakdown.
        """
        if not polyline or len(polyline) < 2:
            return RouteTrafficSpeedScore(score=NEUTRAL_SCORE, dominant_class="", speed_breakdown={})

        corridor_poly = route_corridor_poly_str([polyline])
        if not corridor_poly:
            return RouteTrafficSpeedScore(score=NEUTRAL_SCORE, dominant_class="", speed_breakdown={})

        city = should_use_postgis_for_polylines([polyline])
        payload = (
            {"elements": await fetch_osm_ways_corridor_postgis(city, [polyline], buffer_m=120.0)}
            if city
            else await self._fetch_speeds_overpass(corridor_poly)
        )
        elements = payload.get("elements", [])

        if not elements:
            return RouteTrafficSpeedScore(score=NEUTRAL_SCORE, dominant_class="", speed_breakdown={})

        length_by_class: Counter = Counter()
        weighted_score = 0.0
        total_len = 0.0

        for el in elements:
            if el.get("type") != "way":
                continue
            tags = el.get("tags") or {}
            highway = (tags.get("highway") or "").strip().lower()
            geom = el.get("geometry") or []
            if len(geom) < 2:
                continue
            seg_len = _segment_length_m(geom)
            if seg_len <= 0:
                continue

            speed = parse_maxspeed(tags.get("maxspeed"))
            if speed is not None:
                seg_score = score_maxspeed_kmh(speed)
            else:
                seg_score = HIGHWAY_RANK.get(highway, NEUTRAL_SCORE)

            length_by_class[highway or "unknown"] += seg_len
            weighted_score += seg_score * seg_len
            total_len += seg_len

        if total_len <= 0:
            return RouteTrafficSpeedScore(score=NEUTRAL_SCORE, dominant_class="", speed_breakdown={})

        breakdown = {k: round(v / total_len, 4) for k, v in length_by_class.items()}
        dominant = max(length_by_class.items(), key=lambda kv: kv[1])[0]

        return RouteTrafficSpeedScore(
            score=round(weighted_score / total_len, 4),
            dominant_class=dominant,
            speed_breakdown=breakdown,
        )


def get_traffic_speed_scorer() -> TrafficSpeedScorer:
    return TrafficSpeedScorer()
