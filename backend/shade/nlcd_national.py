"""
NLCD national tree canopy raster sampler.

Used for Tier 2 shade scoring outside the 25 PostGIS metro cities.
The raster is opened once and cached for the process lifetime.
rasterio handles streaming reads from remote URLs efficiently —
it does not download the entire file, only the requested pixels.
"""
from __future__ import annotations

import asyncio
import logging
import os
import threading
from concurrent.futures import BrokenExecutor, ProcessPoolExecutor
from urllib.parse import urlparse
from functools import lru_cache

import numpy as np

log = logging.getLogger("brightmaps.nlcd_national")


def _rasterio_path(path: str) -> str:
    """Normalize local, HTTPS, and R2/S3-style paths into GDAL VSI paths."""
    raw = path.strip()
    if raw.startswith(("/vsicurl/", "/vsis3/")):
        return raw

    parsed = urlparse(raw)
    if parsed.scheme in {"http", "https"}:
        return f"/vsicurl/{raw}"
    if parsed.scheme in {"s3", "r2"}:
        return f"/vsis3/{parsed.netloc}{parsed.path}"
    return raw


def _gdal_env_options() -> dict[str, str]:
    """GDAL options needed for efficient Cloudflare R2 / remote GeoTIFF reads."""
    options = {
        "GDAL_DISABLE_READDIR_ON_OPEN": "EMPTY_DIR",
        "CPL_VSIL_CURL_ALLOWED_EXTENSIONS": os.getenv("NLCD_ALLOWED_EXTENSIONS", ".tif,.tiff,.ovr"),
        "CPL_VSIL_CURL_USE_HEAD": os.getenv("NLCD_USE_HEAD", "YES"),
        "GDAL_HTTP_MULTIRANGE": "YES",
        "VSI_CACHE": "TRUE",
        "VSI_CACHE_SIZE": os.getenv("NLCD_VSI_CACHE_SIZE", "50000000"),
        "GDAL_HTTP_CONNECTTIMEOUT": os.getenv("NLCD_HTTP_CONNECTTIMEOUT", "5"),
        "GDAL_HTTP_TIMEOUT": os.getenv("NLCD_HTTP_TIMEOUT", "20"),
    }

    endpoint = (
        os.getenv("AWS_S3_ENDPOINT")
        or os.getenv("AWS_ENDPOINT_URL")
        or os.getenv("CLOUDFLARE_R2_ENDPOINT")
        or os.getenv("R2_ENDPOINT_URL")
    )
    if endpoint:
        options["AWS_S3_ENDPOINT"] = endpoint.replace("https://", "").replace("http://", "").rstrip("/")
        options["AWS_HTTPS"] = "YES" if endpoint.startswith("https://") else "NO"
        options.setdefault("AWS_VIRTUAL_HOSTING", os.getenv("AWS_VIRTUAL_HOSTING", "FALSE"))

    for key in ("AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY", "AWS_SESSION_TOKEN", "AWS_REGION"):
        if os.getenv(key):
            options[key] = os.environ[key]

    return options


@lru_cache(maxsize=1)
def _open_nlcd_dataset():
    """
    Open the NLCD raster once and cache the file handle for the process lifetime.

    Returns None if NLCD_RASTER_PATH is not set or the file cannot be opened.
    rasterio supports remote URLs (https://) via GDAL's VSI layer — no local copy needed.
    """
    path = os.environ.get("NLCD_RASTER_PATH")
    if not path:
        log.warning("NLCD_RASTER_PATH not set — national raster fallback disabled")
        return None
    try:
        import rasterio

        normalized_path = _rasterio_path(path)
        options = _gdal_env_options()
        for key, value in options.items():
            os.environ.setdefault(key, value)
        with rasterio.Env(**options):
            src = rasterio.open(normalized_path)
        log.info(
            "NLCD national raster opened: path=%s crs=%s size=%dx%d",
            normalized_path,
            src.crs,
            src.width,
            src.height,
        )
        return src
    except Exception as e:
        log.error("Failed to open NLCD raster at %s: %s", path, e)
        return None


def sample_canopy_along_route(
    coords: list[tuple[float, float]],   # list of (lon, lat) pairs
    sample_interval_m: float = 30.0,     # kept for API symmetry; NLCD is ~30m resolution
) -> dict:
    """
    Sample NLCD tree canopy coverage along a route.

    Transforms WGS84 coordinates to the raster's native CRS (Albers EPSG:5070),
    reads pixel values, and returns a shade result dict in the same shape as
    the fusion pipeline output.

    Operational kill switch, checked here rather than in each caller: the
    remote raster host doesn't reliably honor HTTP Range requests, and a
    failed/corrupted read can trip a libtiff C-level assertion (SIGABRT) —
    not a catchable Python exception, so it takes down the whole process,
    not just this request. This function is the single choke point every
    Tier-2 code path funnels through; gating it here (instead of relying on
    every caller to remember its own NLCD_TIER2_ENABLED check) is what
    actually makes the switch authoritative — a second, ungated call site
    in routing.py's _national_nlcd_route_shade() crashed production twice
    in a row even after the first kill-switch check was added elsewhere.
    Set NLCD_TIER2_ENABLED=0 to skip this path entirely.
    """
    del sample_interval_m
    if os.getenv("NLCD_TIER2_ENABLED", "1").strip() == "0":
        return _empty_result()
    src = _open_nlcd_dataset()
    if src is None or not coords:
        return _empty_result()

    try:
        import rasterio
        from rasterio.crs import CRS
        from rasterio.warp import transform as warp_transform

        wgs84 = CRS.from_epsg(4326)
        lons = [c[0] for c in coords]
        lats = [c[1] for c in coords]

        # Reads must run under the same GDAL options used to open the dataset, or
        # /vsicurl range reads can fail/return nodata when the handle is used
        # outside the open-time Env context.
        with rasterio.Env(**_gdal_env_options()):
            # Transform WGS84 → raster native CRS in one vectorized call
            xs, ys = warp_transform(wgs84, src.crs, lons, lats)
            # Sample raster at all points in one call (efficient for remote files)
            raw_values = list(src.sample(zip(xs, ys), indexes=1))

        # NLCD TCC values: 0–100 are valid canopy %, 255 = nodata (treat as 0)
        values: list[float] = []
        for v in raw_values:
            val = int(np.asarray(v).flat[0])
            values.append(float(val) if 0 <= val <= 100 else 0.0)

        avg = float(np.mean(values)) if values else 0.0

        # Build shade_segments — one per consecutive coord pair
        segments = []
        for i in range(len(coords) - 1):
            seg_shade = (values[i] + values[i + 1]) / 2.0
            segments.append(
                {
                    "index": i,
                    "coordinates": [list(coords[i]), list(coords[i + 1])],
                    "shade_percent": round(seg_shade, 1),
                    "shade_source": "nlcd_national",
                    "confidence": 0.7,
                    "building_shade_pct": 0.0,
                    "canopy_shade_pct": round(seg_shade, 1),
                }
            )

        return {
            "avg_shade_percent": round(avg, 1),
            "shade_segments": segments,
            "shade_available": bool(segments) or avg > 0,
            "tree_shade_pct": round(avg, 1),
            "building_shade_pct": 0.0,
            "combined_shade_pct": 0.0,
            "exposed_pct": round(max(0.0, 100.0 - avg), 1),
            "shade_source": "nlcd_national",
            "shade_tier": "nlcd_national",
            "building_shadows_included": False,
            "shade_data_year": "2023",
        }
    except Exception as e:
        log.warning("NLCD national raster sampling failed: %s", e)
        return _empty_result()


_pool_lock = threading.Lock()
_process_pool: ProcessPoolExecutor | None = None


def _get_process_pool() -> ProcessPoolExecutor:
    """Single persistent worker process that owns the raster handle.

    A failed /vsicurl range read can trip a libtiff C-level assertion
    (SIGABRT) inside rasterio/GDAL — not a catchable Python exception, so it
    takes down whatever OS process it runs in. Running the sampling call in
    a thread (the old approach) does not help: a thread crash from a SIGABRT
    still aborts the entire process, killing every other in-flight request.
    Running it in a real subprocess means a crash only takes down that one
    worker — the main API process, and every other request it's serving,
    keeps running. reset_process_pool() below replaces the dead worker so
    the *next* call gets a fresh process instead of failing forever.
    """
    global _process_pool
    with _pool_lock:
        if _process_pool is None:
            _process_pool = ProcessPoolExecutor(max_workers=1)
        return _process_pool


def _reset_process_pool() -> None:
    global _process_pool
    with _pool_lock:
        pool, _process_pool = _process_pool, None
    if pool is not None:
        pool.shutdown(wait=False, cancel_futures=True)


async def sample_canopy_along_route_isolated(coords: list[tuple[float, float]]) -> dict:
    """Process-isolated wrapper around sample_canopy_along_route().

    Call this instead of calling sample_canopy_along_route() directly (via a
    thread or otherwise) from request-handling code — see the crash-safety
    note on _get_process_pool() above.
    """
    loop = asyncio.get_event_loop()
    try:
        return await loop.run_in_executor(_get_process_pool(), sample_canopy_along_route, coords)
    except BrokenExecutor as exc:
        log.error("NLCD worker process died (isolated — server unaffected), replacing it: %s", exc)
        _reset_process_pool()
        return _empty_result()


def _warm_dataset() -> bool:
    """Runs inside the worker process — opens (and lru_caches) the raster
    there so the worker's first real sample call isn't a cold ~2-3s open."""
    return _open_nlcd_dataset() is not None


async def warm_nlcd_dataset_isolated() -> bool:
    """Startup warm-up, isolated the same way as real sampling calls.

    A cold /vsicurl open involves its own range reads and can hit the same
    unreliable-host failure as a sample read, so this must not run in the
    main process either — opening it here, in the worker, both keeps the
    crash risk contained AND actually warms the cache that later sample
    calls will use (they run in this same persistent worker).
    """
    loop = asyncio.get_event_loop()
    try:
        return await loop.run_in_executor(_get_process_pool(), _warm_dataset)
    except BrokenExecutor as exc:
        log.warning("NLCD warm-up worker died (isolated — server unaffected): %s", exc)
        _reset_process_pool()
        return False


async def raster_diagnostics_isolated() -> dict:
    """Process-isolated wrapper around raster_diagnostics().

    This backs a public, unauthenticated diagnostics endpoint
    (GET /v1/shade/raster-status) that does its own raw rasterio open +
    sample calls — the same crash-prone operations as real sampling — so it
    must run isolated too, not just the route-shade call sites.
    """
    loop = asyncio.get_event_loop()
    try:
        return await loop.run_in_executor(_get_process_pool(), raster_diagnostics)
    except BrokenExecutor as exc:
        log.error("NLCD diagnostics worker died (isolated — server unaffected): %s", exc)
        _reset_process_pool()
        return {"status": "worker_crashed", "error": str(exc)}


def _empty_result() -> dict:
    return {
        "avg_shade_percent": 0.0,
        "shade_segments": [],
        "shade_available": False,
        "tree_shade_pct": 0.0,
        "building_shade_pct": 0.0,
        "combined_shade_pct": 0.0,
        "exposed_pct": 100.0,
        "shade_source": "none",
        "shade_tier": "none",
        "building_shadows_included": False,
        "shade_data_year": "2023",
    }


def raster_diagnostics() -> dict:
    """Secret-safe diagnostics for the NLCD national raster on a remote host.

    Surfaces *why* the raster won't open/sample (path scheme, GDAL error, env
    presence) without leaking the path value or credentials. Bypasses the
    lru_cache so it re-attempts the open and captures the real exception.
    """
    import sys

    path = os.environ.get("NLCD_RASTER_PATH")
    out: dict[str, Any] = {
        "nlcd_raster_path_set": bool(path),
        "path_scheme": (urlparse(path.strip()).scheme or "local") if path else None,
        "path_ext": (os.path.splitext(urlparse(path.strip()).path)[1] if path else None),
        "python": sys.version.split()[0],
        "env_present": {
            "R2/S3_endpoint": bool(
                os.getenv("AWS_S3_ENDPOINT") or os.getenv("AWS_ENDPOINT_URL")
                or os.getenv("CLOUDFLARE_R2_ENDPOINT") or os.getenv("R2_ENDPOINT_URL")
            ),
            "AWS_ACCESS_KEY_ID": bool(os.getenv("AWS_ACCESS_KEY_ID")),
            "AWS_SECRET_ACCESS_KEY": bool(os.getenv("AWS_SECRET_ACCESS_KEY")),
            "AWS_REGION": bool(os.getenv("AWS_REGION")),
        },
    }
    if not path:
        out["status"] = "NLCD_RASTER_PATH not set"
        return out

    try:
        import rasterio
        out["rasterio"] = rasterio.__version__
        try:
            out["gdal"] = rasterio.__gdal_version__
        except Exception:
            pass
        normalized = _rasterio_path(path)
        out["vsi_prefix"] = normalized.split("/")[1] if normalized.startswith("/vsi") else "(none)"
        options = _gdal_env_options()
        try:
            with rasterio.Env(**options):
                with rasterio.open(normalized) as src:
                    out["opened"] = True
                    out["crs"] = str(src.crs)
                    out["size"] = [src.width, src.height]
                    out["dtype"] = str(src.dtypes[0]) if src.dtypes else None
                    out["overviews"] = src.overviews(1)
                    # Sample named points incl. a dense forest — confirms reads
                    # return REAL canopy (a forest reading ~0 would mean a wrong
                    # product / transform / nodata bug, not just sparse coverage).
                    from rasterio.crs import CRS
                    from rasterio.warp import transform as warp_transform
                    probes = {
                        "denver_downtown": (-104.99, 39.74),
                        "great_smoky_mtns": (-83.50, 35.65),   # expect high TCC
                        "central_park_nyc": (-73.965, 40.782),  # expect mid/high TCC
                        "phoenix_desert": (-112.07, 33.45),     # expect ~0 TCC
                    }
                    lons = [p[0] for p in probes.values()]
                    lats = [p[1] for p in probes.values()]
                    xs, ys = warp_transform(CRS.from_epsg(4326), src.crs, lons, lats)
                    raw = [int(np.asarray(v).flat[0]) for v in src.sample(zip(xs, ys), indexes=1)]
                    out["samples"] = dict(zip(probes.keys(), raw))
                    out["sample_denver"] = out["samples"]["denver_downtown"]
                    out["reads_look_valid"] = out["samples"]["great_smoky_mtns"] > 20
                    out["status"] = "ok"
        except Exception as e:
            out["opened"] = False
            out["status"] = "open_or_sample_failed"
            out["error_type"] = type(e).__name__
            out["error"] = str(e)[:500]
    except Exception as e:
        out["status"] = "rasterio_unavailable"
        out["error_type"] = type(e).__name__
        out["error"] = str(e)[:500]
    return out
