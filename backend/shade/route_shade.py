"""Three-tier route shade computation.

Promotes the existing solar + building + canopy fusion pipeline
(backend/shade/pipeline.py) into the main route response:

    Tier 1 — full fusion inside any of the 25 metro bboxes
    Tier 2 — NLCD national raster anywhere else in the contiguous US
    Tier 3 — the caller-supplied canopy fallback (never errors)

The entry point `compute_fused_route_shade` always returns a valid shade
dict in the route-response shape and never raises.
"""
from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import math
import os
from datetime import datetime, timezone
from typing import Any

from backend.config.cities import CityConfig, city_for_polyline
from backend.redis_store import get_async_redis
from backend.shade.nlcd_national import sample_canopy_along_route_isolated
from backend.shade.pipeline import (
    Coordinate,
    compute_route_shade,
    segment_length_meters,
)
from backend.shade.solar import compute_solar_position

log = logging.getLogger("brightmaps.route_shade")

NIGHT_SHADE_PERCENT = 100.0


def night_shade_result(coords: list[tuple[float, float]], tier: str) -> dict:
    """Canonical nighttime shade result. No sun above the horizon means no
    shade-relevant sun exposure risk at all, so shade is a guaranteed 100%
    everywhere it's consumed: CPCS scoring, the shade widget, badges, and
    route-line coloring. Builds real per-segment payloads (not an empty
    list) so the client has data to color the whole route line, not just a
    route-level average with nothing to render underneath it. Used by every
    tier's nighttime branch so behavior can't drift between call sites the
    way it previously did (Tier 1 showed a static canopy fallback, Tier 2
    showed an honest 0%, and routing.py's parallel Tier 2 implementation
    also showed 0% — three different numbers for the same condition).
    `coords` is `[(lon, lat), ...]`, matching this module's existing
    convention (see `_flatten_coords`, `_route_geohash`).
    """
    segments = []
    for index, (start, end) in enumerate(zip(coords, coords[1:])):
        segments.append({
            "index": index,
            "coordinates": [[start[0], start[1]], [end[0], end[1]]],
            "length_m": round(
                segment_length_meters(
                    Coordinate(lat=start[1], lon=start[0]),
                    Coordinate(lat=end[1], lon=end[0]),
                ),
                1,
            ),
            "shade_percent": NIGHT_SHADE_PERCENT,
            "shade_source": "night",
            "confidence": 1.0,
            "building_shade_pct": 0.0,
            "canopy_shade_pct": 0.0,
        })
    return {
        "avg_shade_percent": NIGHT_SHADE_PERCENT,
        "shade_segments": segments,
        "shade_available": True,
        "canopy_available": True,
        "shade_tier": tier,
        "shade_source": "night",
        "tree_shade_pct": 0.0,
        "building_shade_pct": 0.0,
        "combined_shade_pct": 100.0,
        "exposed_pct": 0.0,
    }


# 12s (was 5s, was 2.5s): the single-corridor query in pipeline.py fixed the
# old ~30-PostGIS-round-trips problem, but per-building Shapely shadow
# projection + unary_union still scales with how many buildings a corridor
# crosses, and dense cities (NYC, LA — both multi-million-row buildings
# tables) can exceed the old 5s budget on real routes. Measured directly: a
# modest NYC corridor (~1,150 buildings) took 3.4s end-to-end on a dev
# machine, which is presumably faster per-core than the Railway Hobby
# container — leaving too little margin for longer/denser real routes,
# causing a silent fallback to canopy-only (no building shadow). Shade is
# delivered off the route-display critical path (enrichment poller /
# background merge, iOS polling window already sized for this), so the
# extra budget is not user-blocking.
TIER1_TIMEOUT_S = float(os.getenv("SHADE_TIER1_TIMEOUT_S", "12.0"))
# 6s (was 1.5s): the first Tier-2 call triggers a cold remote /vsicurl open of a
# 154k×97k COG, which exceeds 1.5s and was silently falling back to canopy_fallback.
# Kept under the iOS client's 8s polyline-shade timeout. Warm calls are ~sub-second.
TIER2_TIMEOUT_S = float(os.getenv("SHADE_TIER2_TIMEOUT_S", "15.0"))
_MAX_FUSION_POINTS = 30
_MAX_NATIONAL_POINTS = 400


class _InMemoryRedis:
    def __init__(self) -> None:
        self._store: dict[str, str] = {}

    async def get(self, key: str):
        return self._store.get(key)

    async def setex(self, key: str, seconds: int, value: str):
        del seconds
        self._store[key] = value


_memory_redis = _InMemoryRedis()


async def _redis():
    client = await get_async_redis()
    return client if client is not None else _memory_redis


def _flatten_coords(polylines: list[list[list[float]]]) -> list[tuple[float, float]]:
    """Flatten route polylines into (lon, lat) tuples."""
    return [
        (float(coord[0]), float(coord[1]))
        for polyline in polylines or []
        for coord in polyline or []
        if isinstance(coord, (list, tuple)) and len(coord) >= 2
    ]


def _downsample(coords: list[tuple[float, float]], max_points: int) -> list[tuple[float, float]]:
    if len(coords) <= max_points:
        return coords
    step = (len(coords) - 1) / (max_points - 1)
    sampled = [coords[min(len(coords) - 1, int(round(i * step)))] for i in range(max_points)]
    if sampled[-1] != coords[-1]:
        sampled[-1] = coords[-1]
    return sampled


def _national_sample_count(coords: list[tuple[float, float]]) -> int:
    """Sample long routes at about 75 m while keeping raster work bounded."""
    if len(coords) < 2:
        return len(coords)
    distance_m = sum(
        segment_length_meters(
            Coordinate(lat=start[1], lon=start[0]),
            Coordinate(lat=end[1], lon=end[0]),
        )
        for start, end in zip(coords, coords[1:])
    )
    return min(_MAX_NATIONAL_POINTS, max(60, int(math.ceil(distance_m / 75.0)) + 1))


def _route_geohash(coords: list[tuple[float, float]]) -> str:
    raw = json.dumps([[round(lon, 5), round(lat, 5)] for lon, lat in coords], separators=(",", ":"))
    return hashlib.md5(raw.encode("utf-8")).hexdigest()[:16]


def _with_fallback_tier(fallback_canopy_shade: dict, tier: str = "canopy_fallback") -> dict:
    result = dict(fallback_canopy_shade or {"avg_shade_percent": 0.0, "shade_segments": []})
    result.setdefault("avg_shade_percent", 0.0)
    result.setdefault("shade_segments", [])
    result["shade_tier"] = tier
    result.setdefault("shade_source", tier)
    result["building_shadows_included"] = False
    result.setdefault("shade_data_year", "2023")
    return _finalize_shade_result(result)


def _shade_breakdown_from_segments(segments: list[dict[str, Any]]) -> dict[str, float]:
    totals = {"tree": 0.0, "building": 0.0, "combined": 0.0, "exposed": 0.0}
    total_weight = 0.0
    for segment in segments:
        weight = max(1.0, float(segment.get("length_m") or 0.0))
        shade_pct = max(0.0, min(100.0, float(segment.get("shade_percent") or segment.get("shade_pct") or 0.0)))
        source = str(segment.get("shade_source") or segment.get("shade_type") or "").lower()
        if source in {"mixed", "combined"}:
            bucket = "combined"
        elif source == "building":
            bucket = "building"
        elif source in {"canopy", "tree", "nlcd_national", "nlcd_canopy_precomputed", "postgis_route_shade_segments"}:
            # 30% matches the canopy-walk badge system's Bronze tier and
            # routing.py's _shade_type_for_percent — kept consistent so the
            # route-level tree/exposed breakdown agrees with the per-segment
            # map line coloring instead of using a separate, more permissive
            # bar.
            bucket = "tree" if shade_pct >= 30 else "exposed"
        else:
            bucket = "tree" if shade_pct >= 30 else "exposed"
        totals[bucket] += weight
        total_weight += weight

    if total_weight <= 0:
        return {
            "tree_shade_pct": 0.0,
            "building_shade_pct": 0.0,
            "combined_shade_pct": 0.0,
            "exposed_pct": 100.0,
        }

    return {
        "tree_shade_pct": round(totals["tree"] / total_weight * 100.0, 1),
        "building_shade_pct": round(totals["building"] / total_weight * 100.0, 1),
        "combined_shade_pct": round(totals["combined"] / total_weight * 100.0, 1),
        "exposed_pct": round(totals["exposed"] / total_weight * 100.0, 1),
    }


def _finalize_shade_result(result: dict[str, Any]) -> dict[str, Any]:
    segments = result.get("shade_segments") or []
    avg = float(result.get("avg_shade_percent") or 0.0)
    breakdown = _shade_breakdown_from_segments(segments)
    result["shade_available"] = bool(result.get("shade_available") or segments or avg > 0)
    for key, value in breakdown.items():
        if result.get(key) is None:
            result[key] = value
    return result


async def compute_fused_route_shade(
    polylines: list[list[list[float]]],
    departure_time: datetime,
    city: CityConfig | None,
    fallback_canopy_shade: dict,
) -> dict:
    """
    Three-tier shade computation for a route.

    Tier 1 (city is not None): full building + canopy fusion pipeline
    Tier 2 (city is None, contiguous US): NLCD national raster
    Tier 3 (raster unavailable / errors): returns fallback_canopy_shade

    Always returns a valid dict. Never raises.
    """
    try:
        coords = _flatten_coords(polylines)
        if not coords:
            return _with_fallback_tier(fallback_canopy_shade)

        if departure_time.tzinfo is None:
            departure_time = departure_time.replace(tzinfo=timezone.utc)

        if city is None:
            city = city_for_polyline(polylines)

        if city is not None:
            return await _compute_tier1_fusion(coords, departure_time, city, fallback_canopy_shade)
        return await _compute_tier2_nlcd_national(coords, departure_time, fallback_canopy_shade)
    except Exception as exc:  # absolute backstop — never propagate to the route response
        log.warning("Fused route shade failed entirely: %s", exc)
        return _with_fallback_tier(fallback_canopy_shade)


def _tier1_produced_no_usable_shade(segments: list) -> bool:
    """True only when Tier 1 found genuinely zero shade everywhere.

    Checks the fused shade_percent, not shade_source — fuse_shade() only
    labels a segment "building"/"canopy" when that component individually
    clears a 15% threshold, so two moderate sub-threshold contributions
    (e.g. building=7%, canopy=10%) get tagged shade_source="none" even
    though the fused total (~16-17%, via the union formula) is a perfectly
    good result. Treating that as "no usable shade" needlessly routed valid
    Tier 1 results to the Tier 2 NLCD national raster path, which has a
    serious, unrelated problem: the remote host doesn't reliably honor HTTP
    Range requests, and a failed range read can corrupt the process heap
    badly enough to abort the whole server (observed directly in production:
    "Out of memory situation in VSICachedFile::LoadBlocks()" ->
    "malloc(): invalid size (unsorted)" -> Aborted -> container restart).
    """
    return not segments or all(seg.shade_percent <= 0.0 for seg in segments)


async def _compute_tier1_fusion(
    coords: list[tuple[float, float]],
    departure_time: datetime,
    city: CityConfig,
    fallback_canopy_shade: dict,
) -> dict:
    """Tier 1: full solar + building + canopy fusion via the existing pipeline."""
    if not getattr(city, "has_buildings", True):
        # No building footprints for this city — nationwide NLCD canopy still applies.
        return await _tier1_fallback(coords, departure_time, fallback_canopy_shade)

    center_lon = sum(c[0] for c in coords) / len(coords)
    center_lat = sum(c[1] for c in coords) / len(coords)
    solar = compute_solar_position(center_lat, center_lon, departure_time)
    if not solar.is_daylight or solar.elevation_deg <= 0:
        # Nighttime — no sun means no shade-relevant exposure risk at all,
        # regardless of tree/building coverage.
        return night_shade_result(coords, tier="tier1_night")

    sampled = _downsample(coords, _MAX_FUSION_POINTS)
    hour_bucket = departure_time.astimezone(timezone.utc).strftime("%Y%m%d%H")
    cache_key = f"fused:{city.slug}:{_route_geohash(sampled)}:{hour_bucket}"
    redis = await _redis()

    try:
        cached = await redis.get(cache_key)
        if cached:
            if isinstance(cached, bytes):
                cached = cached.decode("utf-8")
            return _finalize_shade_result(json.loads(cached))
    except Exception as exc:
        log.debug("Fused shade cache read failed: %s", exc)

    try:
        pipeline_coords = [Coordinate(lat=lat, lon=lon) for lon, lat in sampled]
        segments = await asyncio.wait_for(
            compute_route_shade(pipeline_coords, departure_time, redis, city_slug=city.slug),
            timeout=TIER1_TIMEOUT_S,
        )
    except asyncio.TimeoutError:
        log.info("Tier 1 fusion timed out for %s — falling back to NLCD national", city.slug)
        return await _tier1_fallback(coords, departure_time, fallback_canopy_shade)
    except Exception as exc:
        log.warning("Tier 1 fusion failed for %s: %s — falling back to NLCD national", city.slug, exc)
        return await _tier1_fallback(coords, departure_time, fallback_canopy_shade)

    if _tier1_produced_no_usable_shade(segments):
        # City fusion produced no usable shade at all (no buildings/canopy in
        # the city tables for this corridor, e.g. Decatur). Use nationwide
        # NLCD instead of the often-empty caller canopy fallback so shade
        # still loads. See _tier1_produced_no_usable_shade for why this check
        # matters more than it looks.
        return await _tier1_fallback(coords, departure_time, fallback_canopy_shade)

    segment_payloads: list[dict[str, Any]] = []
    weighted = 0.0
    total_length = 0.0
    building_shadows = False
    for seg in segments:
        length_m = max(1.0, segment_length_meters(seg.start, seg.end))
        weighted += seg.shade_percent * length_m
        total_length += length_m
        if seg.building_shade_pct > 0:
            building_shadows = True
        segment_payloads.append(
            {
                "index": seg.index,
                "coordinates": [[seg.start.lon, seg.start.lat], [seg.end.lon, seg.end.lat]],
                "length_m": round(length_m, 1),
                "shade_percent": seg.shade_percent,
                # Preserve the fusion source values verbatim: building|canopy|mixed|none
                "shade_source": seg.shade_source,
                "confidence": seg.confidence,
                "building_shade_pct": seg.building_shade_pct,
                "canopy_shade_pct": seg.canopy_shade_pct,
            }
        )

    result = {
        "avg_shade_percent": round(weighted / max(total_length, 1.0), 1),
        "shade_segments": segment_payloads,
        "shade_source": "fusion",
        "shade_tier": "full_fusion",
        "building_shadows_included": building_shadows,
        "shade_data_year": "2023",
    }
    result = _finalize_shade_result(result)
    try:
        await redis.setex(cache_key, 600, json.dumps(result))
    except Exception as exc:
        log.debug("Fused shade cache write failed: %s", exc)
    return result


async def _tier1_fallback(
    coords: list[tuple[float, float]],
    departure_time: datetime,
    fallback_canopy_shade: dict,
) -> dict:
    """
    Fallback when Tier-1 city fusion yields nothing usable.

    Tries the nationwide NLCD raster (Tier 2) first — it has canopy coverage for
    the entire contiguous US, so any in-bbox route whose city tables come back
    empty still gets shade. Only if the raster is unavailable do we drop to the
    caller-supplied canopy fallback (Tier 3).
    """
    try:
        tier2 = await _compute_tier2_nlcd_national(coords, departure_time, fallback_canopy_shade)
        if tier2.get("shade_segments") or float(tier2.get("avg_shade_percent") or 0.0) > 0:
            return tier2
    except Exception as exc:
        log.warning("Tier 1 -> Tier 2 fallback failed: %s", exc)
    return _with_fallback_tier(fallback_canopy_shade)


async def _compute_tier2_nlcd_national(
    coords: list[tuple[float, float]],
    departure_time: datetime,
    fallback_canopy_shade: dict,
) -> dict:
    """
    Tier 2: sample the NLCD national raster for routes outside the 25-city set.

    Falls back to fallback_canopy_shade on error or if the raster is unavailable.

    The remote raster host has been observed not reliably honoring HTTP Range
    requests; a failed range read can corrupt state badly enough to trip a
    libtiff SIGABRT, which isn't a catchable Python exception. Real crash
    safety comes from sample_canopy_along_route_isolated() running the read
    in its own worker process (see nlcd_national.py) — a SIGABRT there only
    kills that worker, not this API process. NLCD_TIER2_ENABLED=0 remains
    available as a manual override to skip this path entirely if needed.
    """
    if os.getenv("NLCD_TIER2_ENABLED", "1").strip() == "0":
        return _with_fallback_tier(fallback_canopy_shade)

    # sample_canopy_along_route() is a pure raster lookup with no concept of
    # time of day, unlike Tier 1's compute_segment_shade() which explicitly
    # zeroes canopy shade after dark (no sun above the horizon means nothing
    # to be shaded from). Without this check, Tier 2 routes kept reporting
    # full daytime canopy % at 3am while Tier 1 correctly zeroed out — on the
    # same request, different route alternatives could resolve to different
    # tiers and show wildly inconsistent day/night shade.
    lons = [c[0] for c in coords]
    lats = [c[1] for c in coords]
    centroid_lat = (min(lats) + max(lats)) / 2
    centroid_lon = (min(lons) + max(lons)) / 2
    if not compute_solar_position(centroid_lat, centroid_lon, departure_time).is_daylight:
        return night_shade_result(coords, tier="nlcd_national")

    try:
        sampled = _downsample(coords, _national_sample_count(coords))
        hour_bucket = departure_time.astimezone(timezone.utc).strftime("%Y%m%d%H")
        cache_key = f"shade:nlcd_national:{_route_geohash(sampled)}:{hour_bucket}"
        redis = await _redis()
        try:
            cached = await redis.get(cache_key)
            if cached:
                if isinstance(cached, bytes):
                    cached = cached.decode("utf-8")
                return _finalize_shade_result(json.loads(cached))
        except Exception as exc:
            log.debug("NLCD national cache read failed: %s", exc)

        result = await asyncio.wait_for(
            sample_canopy_along_route_isolated(sampled),
            timeout=TIER2_TIMEOUT_S,
        )
        if result.get("shade_source") == "none" and not result.get("shade_segments"):
            # Raster unavailable (Tier 3) — return whatever canopy data we have.
            return _with_fallback_tier(fallback_canopy_shade)

        try:
            await redis.setex(cache_key, 600, json.dumps(result))
        except Exception as exc:
            log.debug("NLCD national cache write failed: %s", exc)
        return _finalize_shade_result(result)
    except Exception as exc:
        log.warning("Tier 2 NLCD national fallback failed: %s", exc)
        return _with_fallback_tier(fallback_canopy_shade)
