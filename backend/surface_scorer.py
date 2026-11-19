"""Surface Quality scorer for pedestrian routes.

Scores how comfortable a walking/cycling surface is along a route by inspecting
OpenStreetMap `surface=*` tags on highway/footway/cycleway elements within the
route corridor.

Tier 1 feature per the BrightMaps spec: distinguishes paved/unpaved/cobblestone
surfaces. Score range: 0.0 (worst) to 1.0 (best). Unknown / no data is reported
as 0.7 (neutral — lack of data is not punitive).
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

logger = logging.getLogger("brightmaps.surface_scorer")

# OSM surface tag → comfort score (0.0–1.0). Higher = smoother.
SURFACE_SCORES: dict[str, float] = {
    # Best — fully paved
    "paved": 1.0,
    "asphalt": 1.0,
    "concrete": 1.0,
    "concrete:plates": 0.95,
    "paving_stones": 0.85,
    # Decent
    "compacted": 0.75,
    "fine_gravel": 0.65,
    "wood": 0.7,
    "metal": 0.7,
    # Mid
    "gravel": 0.55,
    "pebblestone": 0.5,
    "ground": 0.5,
    "dirt": 0.45,
    # Poor
    "grass": 0.4,
    "sand": 0.35,
    "mud": 0.2,
    # Brutal — cobblestone destroys strollers/wheelchairs
    "cobblestone": 0.3,
    "sett": 0.3,
    "unhewn_cobblestone": 0.2,
}

NEUTRAL_SCORE = 0.7

_SURFACE_CACHE_TTL = 3600
_surface_cache: TTLCache = RedisBackedTTLCache(
    maxsize=80,
    ttl=_SURFACE_CACHE_TTL,
    namespace="surface_scorer",
)

OVERPASS_SERVERS = [
    OVERPASS_URL,
    "https://overpass.kumi.systems/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]


@dataclass
class RouteSurfaceScore:
    """Result of scoring a route's surface quality."""
    score: float
    dominant_surface: str
    surface_breakdown: dict


def score_surface_tag(tag: Optional[str]) -> float:
    """Map an OSM surface tag to a 0–1 comfort score.

    Unknown / missing tags return NEUTRAL_SCORE (0.7).
    """
    if not tag:
        return NEUTRAL_SCORE
    return SURFACE_SCORES.get(tag.strip().lower(), NEUTRAL_SCORE)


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


class SurfaceScorer:
    """Async scorer that fetches OSM surface data and aggregates per route."""

    async def _fetch_surface_overpass(self, corridor_poly: str) -> dict:
        """Query Overpass for highway ways inside the corridor."""
        cache_key = corridor_poly[:200]
        cached = _surface_cache.get(cache_key)
        if cached is not None:
            return cached

        query = f"""
        [out:json][timeout:25];
        (
          way["highway"~"footway|path|cycleway|pedestrian|residential|service|track|living_street|steps"]
            (poly:"{corridor_poly}");
        );
        out tags geom;
        """

        for url in OVERPASS_SERVERS:
            try:
                async with httpx.AsyncClient(timeout=30) as client:
                    r = await client.post(url, data={"data": query})
                    r.raise_for_status()
                    payload = r.json()
                _surface_cache[cache_key] = payload
                return payload
            except Exception as e:
                logger.warning("Overpass surface fetch failed at %s: %s", url, e)
                continue
        return {"elements": []}

    async def score_route(self, polyline: List[List[float]]) -> RouteSurfaceScore:
        """Score a single route polyline by surface quality.

        Args:
          polyline: ordered list of [lng, lat] along the route (GeoJSON order).

        Returns: RouteSurfaceScore with composite score, dominant surface,
        and per-tag breakdown.
        """
        if not polyline or len(polyline) < 2:
            return RouteSurfaceScore(score=NEUTRAL_SCORE, dominant_surface="", surface_breakdown={})

        corridor_poly = route_corridor_poly_str([polyline])
        if not corridor_poly:
            return RouteSurfaceScore(score=NEUTRAL_SCORE, dominant_surface="", surface_breakdown={})

        city = should_use_postgis_for_polylines([polyline])
        payload = (
            {"elements": await fetch_osm_ways_corridor_postgis(city, [polyline], buffer_m=120.0)}
            if city
            else await self._fetch_surface_overpass(corridor_poly)
        )
        elements = payload.get("elements", [])

        if not elements:
            return RouteSurfaceScore(score=NEUTRAL_SCORE, dominant_surface="", surface_breakdown={})

        # Aggregate length per surface tag.
        length_by_surface: Counter = Counter()
        for el in elements:
            if el.get("type") != "way":
                continue
            tags = el.get("tags", {}) or {}
            surface = (tags.get("surface") or "").strip().lower()
            geom = el.get("geometry") or []
            if len(geom) < 2:
                continue
            seg_len = _segment_length_m(geom)
            if seg_len <= 0:
                continue
            length_by_surface[surface] += seg_len

        total_len = sum(length_by_surface.values())
        if total_len <= 0:
            return RouteSurfaceScore(score=NEUTRAL_SCORE, dominant_surface="", surface_breakdown={})

        weighted_score = 0.0
        breakdown: dict = {}
        for surface, length in length_by_surface.items():
            frac = length / total_len
            breakdown[surface or "unknown"] = round(frac, 4)
            weighted_score += score_surface_tag(surface) * frac

        dominant = max(length_by_surface.items(), key=lambda kv: kv[1])[0] or "unknown"

        return RouteSurfaceScore(
            score=round(weighted_score, 4),
            dominant_surface=dominant,
            surface_breakdown=breakdown,
        )


def get_surface_scorer() -> SurfaceScorer:
    """Module-level accessor (mirrors noise_scorer.get_noise_scorer)."""
    return SurfaceScorer()
