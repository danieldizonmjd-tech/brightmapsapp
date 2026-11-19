"""Open-Elevation — terrain-aware shadow accuracy (free, no API key needed)."""
import asyncio
import logging
import hashlib
import httpx
from typing import List, Tuple
from cachetools import TTLCache

from backend.redis_store import async_get_json, async_set_json

logger = logging.getLogger("brightmaps.elevation")

_elevation_cache: TTLCache = TTLCache(maxsize=5_000, ttl=86400)
_ELEVATION_PROVIDER_TIMEOUT_S = 4.0

# Free elevation APIs — tried in order
_OPEN_METEO_ELEVATION_URL = "https://api.open-meteo.com/v1/elevation"
_OPEN_ELEVATION_URL = "https://api.open-elevation.com/api/v1/lookup"


def smooth_elevation_series(elevations: List[float], window: int = 5) -> List[float]:
    """Centered moving-average smoothing.

    Satellite/DEM elevation samples are noisy — often several meters of jitter
    per sample in dense high-rise areas, where building reflections degrade
    the underlying radar/photogrammetry data (Manhattan is a textbook case).
    Summing raw per-sample deltas turns that noise into physically implausible
    gain/loss totals on perfectly flat routes. Smoothing first preserves real
    elevation trends while suppressing the per-sample noise.
    """
    if len(elevations) < 3:
        return list(elevations)
    half = window // 2
    n = len(elevations)
    return [
        sum(elevations[max(0, i - half):min(n, i + half + 1)])
        / (min(n, i + half + 1) - max(0, i - half))
        for i in range(n)
    ]


def compute_gain_loss(elevations: List[float]) -> Tuple[float, float]:
    """Total ascent/descent (same units as `elevations`), computed from a
    smoothed series so DEM/sensor noise doesn't inflate the totals."""
    smoothed = smooth_elevation_series(elevations)
    gain = 0.0
    loss = 0.0
    for prev, current in zip(smoothed, smoothed[1:]):
        diff = current - prev
        if diff > 0:
            gain += diff
        else:
            loss += abs(diff)
    return gain, loss


async def _fetch_open_meteo_elevations(points: List[Tuple[float, float]]) -> List[float]:
    """Fetch elevations via Open-Meteo (fast, free, no key)."""
    lats = ",".join(f"{p[0]:.5f}" for p in points)
    lngs = ",".join(f"{p[1]:.5f}" for p in points)
    async with httpx.AsyncClient() as client:
        resp = await client.get(
            _OPEN_METEO_ELEVATION_URL,
            params={"latitude": lats, "longitude": lngs},
            timeout=_ELEVATION_PROVIDER_TIMEOUT_S,
        )
        resp.raise_for_status()
        data = resp.json()
    elevations = data.get("elevation", [])
    if isinstance(elevations, (int, float)):
        elevations = [elevations]
    return [float(e) if e is not None else 0.0 for e in elevations]


async def _fetch_open_elevation(points: List[Tuple[float, float]]) -> List[float]:
    """Fetch elevations via Open-Elevation (POST, free, no key)."""
    locations = [{"latitude": lat, "longitude": lng} for lat, lng in points]
    async with httpx.AsyncClient() as client:
        resp = await client.post(
            _OPEN_ELEVATION_URL,
            json={"locations": locations},
            timeout=_ELEVATION_PROVIDER_TIMEOUT_S,
        )
        resp.raise_for_status()
        data = resp.json()
    results = data.get("results", [])
    return [float(r.get("elevation", 0.0)) for r in results]


def _valid_elevation_series(elevations: List[float] | None, expected_count: int) -> bool:
    return bool(elevations) and len(elevations) == expected_count


async def _fetch_free_elevations(points: List[Tuple[float, float]]) -> List[float] | None:
    """Race Open-Meteo and Open-Elevation concurrently, returning whichever
    valid result lands first.

    Previously these were tried one after another, each retried once with a
    backoff sleep — a full miss on the first provider cost ~10s before even
    starting the second, up to ~22s worst case. Racing them caps the wait at
    roughly one provider's timeout instead of the sum of both.
    """
    tasks = {
        asyncio.create_task(_fetch_open_meteo_elevations(points)): "Open-Meteo",
        asyncio.create_task(_fetch_open_elevation(points)): "Open-Elevation",
    }
    result: List[float] | None = None
    try:
        for coro in asyncio.as_completed(tasks.keys()):
            try:
                elevations = await coro
            except Exception as e:
                logger.warning("Elevation provider failed: %s", e)
                continue
            if _valid_elevation_series(elevations, len(points)):
                result = elevations
                break
    finally:
        for task in tasks:
            if not task.done():
                task.cancel()
    return result


async def get_elevations(points: List[Tuple[float, float]], max_points: int = 100) -> List[float]:
    """
    Fetch elevations for a list of (lat, lng) points via free elevation APIs.
    Returns list of elevation values in meters (same order as input).
    Falls back to 0.0 if APIs unavailable.
    """
    if not points:
        return []

    # Limit to max_points (sample evenly if more)
    if len(points) > max_points:
        step = len(points) / max_points
        sampled_indices = [int(i * step) for i in range(max_points)]
        sampled = [points[i] for i in sampled_indices]
    else:
        sampled = points
        sampled_indices = list(range(len(points)))

    loc_str = "|".join(f"{lat:.5f},{lng:.5f}" for lat, lng in sampled)
    cache_key = hashlib.sha1(loc_str.encode("utf-8")).hexdigest()
    if cache_key in _elevation_cache:
        cached = _elevation_cache[cache_key]
        return _interpolate_elevations(cached, sampled_indices, len(points))
    redis_cached = await async_get_json("open_elevation", cache_key)
    if isinstance(redis_cached, list):
        _elevation_cache[cache_key] = redis_cached
        return _interpolate_elevations(redis_cached, sampled_indices, len(points))

    elevations = await _fetch_free_elevations(sampled)

    if elevations is None:
        # Total failure (all providers down) — don't cache the degenerate
        # all-zero fallback for a full day. It used to be cached identically
        # to a real result, so one bad window (e.g. a provider outage) kept
        # serving fake flat-zero elevations for every route on that segment
        # for 24h afterward, long after the providers recovered.
        logger.warning("All elevation providers failed for %d sampled points", len(sampled))
        return [0.0] * len(points)

    _elevation_cache[cache_key] = elevations
    await async_set_json("open_elevation", cache_key, elevations, 86400)
    return _interpolate_elevations(elevations, sampled_indices, len(points))


def _interpolate_elevations(
    sampled_elevations: List[float],
    sampled_indices: List[int],
    total_count: int,
) -> List[float]:
    """Linearly interpolate elevations back to the full point count."""
    if len(sampled_elevations) == total_count:
        return sampled_elevations

    result = [0.0] * total_count
    for i, idx in enumerate(sampled_indices):
        result[idx] = sampled_elevations[i] if i < len(sampled_elevations) else 0.0

    # Fill gaps with linear interpolation
    last_known_idx = 0
    for i in range(total_count):
        if result[i] != 0.0 or i in sampled_indices:
            last_known_idx = i
            continue
        # Find next known value
        next_known_idx = i
        for j in range(i + 1, total_count):
            if j in sampled_indices or result[j] != 0.0:
                next_known_idx = j
                break
        if next_known_idx > i and last_known_idx < i:
            frac = (i - last_known_idx) / (next_known_idx - last_known_idx)
            result[i] = result[last_known_idx] + frac * (result[next_known_idx] - result[last_known_idx])

    return result


async def get_terrain_elevation(lat: float, lng: float) -> float:
    """Get single-point terrain elevation."""
    elevations = await get_elevations([(lat, lng)])
    return elevations[0] if elevations else 0.0


async def get_route_elevation_profile(
    polyline: List[List[float]], sample_count: int = 50, prefer_google: bool = True
) -> dict:
    """
    Compute elevation profile along a route polyline.

    Returns a dict compatible with older and newer frontends:
      - canonical keys: elevations, min, max, gain, loss
      - compatibility keys: min_elevation/max_elevation + elevation_gain/elevation_loss
    """
    if not polyline:
        return {
            "source": "unavailable",
            "elevations": [],
            "min": 0,
            "max": 0,
            "gain": 0,
            "loss": 0,
            "min_elevation": 0,
            "max_elevation": 0,
            "elevation_gain": 0,
            "elevation_loss": 0,
        }

    if prefer_google:
        try:
            from backend.google_environment import fetch_google_elevation_profile

            google_profile = await fetch_google_elevation_profile(polyline, sample_count=sample_count)
            if google_profile:
                return google_profile
        except Exception as e:
            logger.warning("Google elevation profile fallback triggered: %s", e)

    # Sample points along the polyline.  Use ceil-style stepping so the profile
    # never oversamples beyond the requested count but still includes endpoints.
    step = max(1, (len(polyline) + sample_count - 1) // sample_count)
    sample_points = [(polyline[i][1], polyline[i][0]) for i in range(0, len(polyline), step)]
    if sample_points[-1] != (polyline[-1][1], polyline[-1][0]):
        sample_points.append((polyline[-1][1], polyline[-1][0]))

    elevations = await get_elevations(sample_points)
    if len(elevations) != len(sample_points):
        logger.warning(
            "Elevation profile length mismatch: got %d values for %d points",
            len(elevations),
            len(sample_points),
        )
        elevations = (elevations + [0.0] * len(sample_points))[: len(sample_points)]

    total_gain, total_loss = compute_gain_loss(elevations) if elevations else (0.0, 0.0)

    min_e = round(min(elevations), 1) if elevations else 0
    max_e = round(max(elevations), 1) if elevations else 0
    gain = round(total_gain, 1)
    loss = round(total_loss, 1)

    return {
        "source": "open_elevation_fallback",
        "elevations": [round(e, 1) for e in elevations],
        "min": min_e,
        "max": max_e,
        "gain": gain,
        "loss": loss,
        # Back-compat keys used by some frontend codepaths.
        "min_elevation": min_e,
        "max_elevation": max_e,
        "elevation_gain": gain,
        "elevation_loss": loss,
    }
