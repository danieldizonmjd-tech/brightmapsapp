"""Street Lighting scorer for pedestrian routes.

Scores how well-lit a route is at night by looking at OSM `lit=*` tags on
highway/footway/cycleway ways within the route corridor. Tier 1 safety
feature per the BrightMaps spec.

Time-of-day aware: daytime routes return a neutral score (0.85) without
querying Overpass — lighting only matters when the sun is below ~6° (civil
twilight). Score range: 0.0 (worst) to 1.0 (best).
"""
from __future__ import annotations

import logging
import math
from collections import Counter
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import List, Optional

import httpx
from cachetools import TTLCache

from backend.config import OVERPASS_URL
from backend.geoutil import route_corridor_poly_str
from backend.spatial_queries import fetch_osm_ways_corridor_postgis, should_use_postgis_for_polylines
from backend.redis_store import RedisBackedTTLCache
from backend.solar import get_sun_position

logger = logging.getLogger("brightmaps.lighting_scorer")

# OSM lit=* tag → score
LIT_SCORES: dict = {
    "yes": 1.0,
    "24/7": 1.0,
    "automatic": 0.9,
    "sunset-sunrise": 0.85,
    "limited": 0.5,
    "disused": 0.4,
    "no": 0.0,
}

NIGHT_NEUTRAL = 0.5      # Night with no OSM lit data.
DAYTIME_NEUTRAL = 0.85   # Daytime — daylight provides natural lighting.
DARK_ELEVATION_DEG = 6.0  # Civil twilight threshold.

_LIGHTING_CACHE_TTL = 3600
_lighting_cache: TTLCache = RedisBackedTTLCache(
    maxsize=80,
    ttl=_LIGHTING_CACHE_TTL,
    namespace="lighting_scorer",
)

OVERPASS_SERVERS = [
    OVERPASS_URL,
    "https://overpass.kumi.systems/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]


@dataclass
class RouteLightingScore:
    score: float
    is_dark: bool
    lit_breakdown: dict


def score_lit_tag(tag: Optional[str]) -> float:
    """Map an OSM lit tag to a 0–1 score. Unknown returns NIGHT_NEUTRAL."""
    if not tag:
        return NIGHT_NEUTRAL
    return LIT_SCORES.get(tag.strip().lower(), NIGHT_NEUTRAL)


def is_dark_hour(when: datetime, lat: float, lng: float = 0.0) -> bool:
    """Return True if the sun is below civil twilight (~6°) at this time/place."""
    try:
        sun = get_sun_position(lat, lng, when)
        elevation = float(sun.get("elevation", 0.0))
    except Exception:
        # If solar lookup fails, default to "not dark" (conservative — avoids
        # spurious Overpass calls during the day when solar would normally work).
        return False
    return elevation < DARK_ELEVATION_DEG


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


class LightingScorer:
    async def _fetch_lighting_overpass(self, corridor_poly: str) -> dict:
        cache_key = corridor_poly[:200]
        cached = _lighting_cache.get(cache_key)
        if cached is not None:
            return cached

        query = f"""
        [out:json][timeout:25];
        (
          way["highway"]["lit"](poly:"{corridor_poly}");
        );
        out tags geom;
        """

        for url in OVERPASS_SERVERS:
            try:
                async with httpx.AsyncClient(timeout=30) as client:
                    r = await client.post(url, data={"data": query})
                    r.raise_for_status()
                    payload = r.json()
                _lighting_cache[cache_key] = payload
                return payload
            except Exception as e:
                logger.warning("Overpass lit fetch failed at %s: %s", url, e)
                continue
        return {"elements": []}

    async def score_route(
        self,
        polyline: List[List[float]],
        when: Optional[datetime] = None,
    ) -> RouteLightingScore:
        """Score a single route polyline by lighting quality.

        Args:
          polyline: ordered list of [lng, lat] along the route.
          when: time of departure (UTC). Defaults to now.

        Returns: RouteLightingScore. Daytime → DAYTIME_NEUTRAL without Overpass.
        """
        if not polyline or len(polyline) < 2:
            return RouteLightingScore(score=NIGHT_NEUTRAL, is_dark=False, lit_breakdown={})

        when = when or datetime.now(timezone.utc)
        # Use the route midpoint for the darkness check.
        mid = polyline[len(polyline) // 2]
        mid_lng, mid_lat = mid[0], mid[1]
        dark = is_dark_hour(when, mid_lat, mid_lng)

        if not dark:
            return RouteLightingScore(score=DAYTIME_NEUTRAL, is_dark=False, lit_breakdown={})

        corridor_poly = route_corridor_poly_str([polyline])
        if not corridor_poly:
            return RouteLightingScore(score=NIGHT_NEUTRAL, is_dark=True, lit_breakdown={})

        city = should_use_postgis_for_polylines([polyline])
        payload = (
            {"elements": await fetch_osm_ways_corridor_postgis(city, [polyline], buffer_m=120.0)}
            if city
            else await self._fetch_lighting_overpass(corridor_poly)
        )
        elements = payload.get("elements", [])

        if not elements:
            return RouteLightingScore(score=NIGHT_NEUTRAL, is_dark=True, lit_breakdown={})

        length_by_lit: Counter = Counter()
        for el in elements:
            if el.get("type") != "way":
                continue
            tags = el.get("tags") or {}
            lit = (tags.get("lit") or "").strip().lower()
            geom = el.get("geometry") or []
            if len(geom) < 2:
                continue
            seg_len = _segment_length_m(geom)
            if seg_len <= 0:
                continue
            length_by_lit[lit] += seg_len

        total_len = sum(length_by_lit.values())
        if total_len <= 0:
            return RouteLightingScore(score=NIGHT_NEUTRAL, is_dark=True, lit_breakdown={})

        weighted_score = 0.0
        breakdown: dict = {}
        for lit_value, length in length_by_lit.items():
            frac = length / total_len
            breakdown[lit_value or "unknown"] = round(frac, 4)
            weighted_score += score_lit_tag(lit_value) * frac

        return RouteLightingScore(
            score=round(weighted_score, 4),
            is_dark=True,
            lit_breakdown=breakdown,
        )


def get_lighting_scorer() -> LightingScorer:
    return LightingScorer()
