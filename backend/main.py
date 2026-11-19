"""FastAPI application entry point."""
import logging
import os
from contextlib import asynccontextmanager

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from slowapi import _rate_limit_exceeded_handler
from slowapi.errors import RateLimitExceeded

from backend.api import router as api_router
from backend.admin_router import router as admin_usage_router
from backend.deps import limiter
from backend.routers.shade import router as shade_router
from backend.routers.rest_stops import router as rest_stops_router
from backend.routers.transit import router as transit_router
from backend.routers.journeys import router as journeys_router
from backend.routers.profile import router as profile_router
from backend.routers.forecast import router as forecast_router
from backend.routers.time_optimizer import router as time_optimizer_router
from backend.usage_tracking import router as usage_router

# ── Logging configuration ──────────────────────────────────
logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
    datefmt="%Y-%m-%d %H:%M:%S",
)
APP_NAME = "BrightMaps"
APP_VERSION = "v1.0.0"

logger = logging.getLogger("brightmaps")


@asynccontextmanager
async def lifespan(app: FastAPI):
    from backend.config import CITY_DB_DIR
    from backend.db import init_db
    from backend.http_clients import close_http_clients, init_http_clients
    from backend.shade.db import get_city_db, initialize_city_db

    await init_db()
    logger.info("[BrightMaps] Database initialized")
    await init_http_clients()
    try:
        initialize_city_db(CITY_DB_DIR)
    except RuntimeError as exc:
        if os.getenv("BRIGHTMAPS_REQUIRE_CITY_DB") == "1":
            raise
        logger.warning("City DB unavailable; shade city DB features disabled: %s", exc)

    # Start city coverage probe + (Phase 4) graph load in the background so
    # /health responds immediately even on cold boot.
    import asyncio
    from backend.city_coverage import run_startup_probe

    async def _bootstrap():
        # Warm the NLCD national raster handle — a cold open on a remote file
        # can take 2-3 seconds, so do it here instead of on the first request.
        # Runs isolated in the same worker process real sample calls use (see
        # nlcd_national.py): opening a remote COG does its own HTTP range
        # reads and can hit the same unreliable-host crash as sampling, so
        # this must not run in the main process (a thread doesn't help — a
        # SIGABRT kills the whole process regardless of which thread hit it).
        try:
            from backend.shade.nlcd_national import warm_nlcd_dataset_isolated

            await warm_nlcd_dataset_isolated()
        except Exception as e:
            logger.warning("NLCD national raster warmup failed: %s", e)
        try:
            await run_startup_probe()
        except Exception as e:
            logger.warning("Coverage probe failed at startup: %s", e)
        if os.getenv("BRIGHTMAPS_PRELOAD_GRAPHS") == "1":
            try:
                from backend.pedestrian_graph import (
                    load_all_active_graphs,
                    enrich_elevation,
                    enrich_crime_density,
                    get_loaded_slugs,
                )
                await load_all_active_graphs()
                for slug in get_loaded_slugs():
                    try:
                        await enrich_crime_density(slug)
                    except Exception as e:
                        logger.warning("Crime enrichment failed for %s: %s", slug, e)
                    # Elevation enrichment is rate-limited by Open-Elevation; skip it
                    # by default in production and rely on per-route Google
                    # Elevation calls on demand. Enable explicitly via env var.
                    if os.getenv("BRIGHTMAPS_ENRICH_GRAPH_ELEVATION") == "1":
                        try:
                            await enrich_elevation(slug)
                        except Exception as e:
                            logger.warning("Elevation enrichment failed for %s: %s", slug, e)
            except Exception as e:
                logger.warning("Graph bootstrap failed: %s", e)
        else:
            logger.info("Skipping eager pedestrian graph preload; set BRIGHTMAPS_PRELOAD_GRAPHS=1 to enable.")

    async def _nav_activity_loop():
        from backend.tasks.nav_activity_updater import run_nav_activity_update_tick

        while True:
            try:
                await run_nav_activity_update_tick()
            except asyncio.CancelledError:
                raise
            except Exception as e:
                logger.warning("Live Activity update tick failed: %s", e)
            await asyncio.sleep(60)

    from backend.pedestrian_graph import run_memory_watchdog

    bootstrap_task = asyncio.create_task(_bootstrap())
    nav_activity_task = asyncio.create_task(_nav_activity_loop())
    memory_watchdog_task = asyncio.create_task(run_memory_watchdog())
    try:
        yield
    finally:
        for task in (bootstrap_task, nav_activity_task, memory_watchdog_task):
            task.cancel()
        await asyncio.gather(
            bootstrap_task, nav_activity_task, memory_watchdog_task, return_exceptions=True
        )
    # Close shared httpx client on shutdown
    try:
        from backend.landmarks import _shared_client
        if _shared_client and not _shared_client.is_closed:
            await _shared_client.aclose()
    except Exception:
        pass
    try:
        await close_http_clients()
    except Exception:
        pass
    try:
        get_city_db().shutdown()
    except Exception:
        pass
    try:
        redis_client = getattr(app.state, "shade_redis", None)
        if redis_client is not None and hasattr(redis_client, "aclose"):
            await redis_client.aclose()
    except Exception:
        pass
    try:
        from backend.redis_store import close_redis_clients

        await close_redis_clients()
    except Exception:
        pass
    try:
        from backend.db import close_db

        await close_db()
    except Exception:
        pass


app = FastAPI(
    title="BrightMaps API",
    description="Pedestrian intelligence platform — routing, shade, terrain, surface quality, lighting, adjacent traffic speed, safety, and environment.",
    version="1.0.0",
    lifespan=lifespan,
)
app.state.limiter = limiter
app.add_exception_handler(RateLimitExceeded, _rate_limit_exceeded_handler)


@app.middleware("http")
async def _security_headers(request: Request, call_next):
    response = await call_next(request)
    response.headers["X-Content-Type-Options"] = "nosniff"
    response.headers["Referrer-Policy"] = "strict-origin-when-cross-origin"
    response.headers["Permissions-Policy"] = "camera=(), microphone=(), payment=()"
    if request.headers.get("x-forwarded-proto") == "https" or request.url.scheme == "https":
        response.headers["Strict-Transport-Security"] = "max-age=31536000; includeSubDomains"
    return response


# Catch-all handler for genuinely unhandled errors. FastAPI dispatches
# HTTPException and RequestValidationError to their own dedicated handlers, so
# this only fires for unexpected exceptions — never leak a stack trace.
@app.exception_handler(Exception)
async def _global_exception_handler(request: Request, exc: Exception):
    logger.error("Unhandled exception on %s: %s", request.url.path, exc, exc_info=True)
    return JSONResponse(
        status_code=500,
        content={"error": {"code": "INTERNAL_ERROR", "message": "An unexpected error occurred.", "detail": None}},
    )

# CORS — restrict to known origins
_CONFIGURED_CORS_ORIGINS = [
    o.strip()
    for o in os.getenv("CORS_ORIGINS", "http://localhost:8000,http://127.0.0.1:8000").split(",")
    if o.strip()
]
_NATIVE_CORS_ORIGINS = ["capacitor://localhost"]
_ALLOWED_ORIGINS = list(dict.fromkeys([*_CONFIGURED_CORS_ORIGINS, *_NATIVE_CORS_ORIGINS]))
app.add_middleware(
    CORSMiddleware,
    allow_origins=_ALLOWED_ORIGINS,
    allow_credentials=True,
    allow_methods=["GET", "POST", "PUT", "DELETE", "OPTIONS"],
    allow_headers=["Authorization", "Content-Type", "X-Device-ID", "X-App-Store-Transaction", "X-Admin-Key"],
)

# Include API router
app.include_router(api_router)
app.include_router(shade_router)
app.include_router(rest_stops_router)
app.include_router(transit_router, prefix="/transit")
app.include_router(journeys_router)
app.include_router(profile_router)
app.include_router(forecast_router)
app.include_router(time_optimizer_router)
app.include_router(admin_usage_router)
app.include_router(admin_usage_router, prefix="/api")
app.include_router(usage_router)
app.include_router(usage_router, prefix="/api")

logger.info("%s %s — CORS origins: %s", APP_NAME, APP_VERSION, _ALLOWED_ORIGINS)

# The legacy web dashboard (frontend/) and its static mounts/serving routes
# were disabled 2026-07-10: it was a leftover from an earlier iteration,
# confirmed unused by the shipping iOS app, and a pre-submission security
# audit flagged its email/password + Firebase OAuth login flow (see
# backend/routers/auth.py's disabled register/login/firebase_exchange) as
# unnecessary reachable attack surface. The files themselves are left on
# disk (not deleted) — only the FastAPI routes/mounts that made them
# internet-reachable were removed, so this is fully reversible.
_FRONTEND_DISABLED_MESSAGE = {
    "status": "ok",
    "app": "BrightMaps API",
    "message": "The legacy web dashboard has been disabled. API routes are available.",
    "health": "/health",
    "usage": "/admin/usage/today",
}


@app.get("/")
async def serve_index():
    return JSONResponse(content=_FRONTEND_DISABLED_MESSAGE)


@app.get("/health")
async def health():
    from backend.config.cities import CITIES

    tiers = ["full_fusion"]
    if os.getenv("NLCD_RASTER_PATH"):
        tiers.append("nlcd_national")
    return {
        "status": "ok",
        "app": "BrightMaps",
        "shade_tiers_available": tiers,
        "cities_ingested": len(CITIES),
    }


@app.get("/api/health/perf")
async def health_perf():
    """Rolling per-phase latency snapshot — p50/p95/p99 for each instrumented phase."""
    from backend.perf_metrics import snapshot
    return {"phases": snapshot()}


@app.get("/api/health/graph-memory")
async def health_graph_memory():
    """Diagnostic snapshot of the pedestrian-graph cache: current process RSS
    against the eviction budget, whether new cold loads are currently being
    load-shed (falling back to the NLCD canopy tier), and which cities are
    resident (LRU order, least-recently-used first). Added 2026-07-09 to
    make memory-budget/eviction/load-shedding behavior directly observable
    instead of only inferable from log lines."""
    from backend.pedestrian_graph import (
        MEMORY_BUDGET_BYTES,
        LOAD_SHED_RSS_THRESHOLD_BYTES,
        _current_rss_bytes,
        get_loaded_slugs,
        should_load_shed,
    )
    rss = _current_rss_bytes()
    return {
        "rss_bytes": rss,
        "rss_mb": round(rss / 1024 / 1024, 1) if rss is not None else None,
        "budget_bytes": MEMORY_BUDGET_BYTES,
        "budget_mb": round(MEMORY_BUDGET_BYTES / 1024 / 1024, 1),
        "load_shed_threshold_mb": round(LOAD_SHED_RSS_THRESHOLD_BYTES / 1024 / 1024, 1),
        "load_shedding_active": should_load_shed(),
        "loaded_cities_lru_order": get_loaded_slugs(),
    }
