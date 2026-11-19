"""API router aggregator — imports sub-routers and exposes a single router."""
from fastapi import APIRouter

from backend.routers.auth import router as auth_router
from backend.routers.routing import router as routing_router
from backend.routers.layers import router as layers_router
from backend.routers.places import router as places_router
from backend.routers.scooters import router as scooters_router
from backend.routers.neighborhood import router as neighborhood_router
from backend.routers.social import router as social_router
from backend.routers.navigation import router as nav_router
from backend.routers.comfort import router as comfort_router
from backend.routers.forecast import router as forecast_router
from backend.routers.favorites import router as favorites_router
from backend.routers.platform import router as platform_router
from backend.routers.feedback import router as feedback_router
from backend.routers.coverage import router as coverage_router
from backend.routers.pro_features import router as pro_features_router
from backend.routers.rest_stops import router as rest_stops_router
from backend.routers.journeys import router as journeys_router
from backend.routers.profile import router as profile_router
from backend.routers.time_optimizer import router as time_optimizer_router
from backend.routers.v1_features import router as v1_features_router
from backend.cache import cache
from backend.db import get_db_stats

router = APIRouter(prefix="/api")
router.include_router(auth_router)
router.include_router(routing_router)
router.include_router(layers_router)
router.include_router(places_router)
router.include_router(scooters_router)
router.include_router(neighborhood_router)
router.include_router(social_router)
router.include_router(nav_router)
router.include_router(comfort_router)
router.include_router(forecast_router)
router.include_router(favorites_router)
router.include_router(platform_router)
router.include_router(feedback_router)
router.include_router(coverage_router)
router.include_router(pro_features_router)
router.include_router(rest_stops_router)
router.include_router(journeys_router)
router.include_router(profile_router)
router.include_router(time_optimizer_router)
router.include_router(v1_features_router)


@router.get("/cache-stats")
async def cache_stats() -> dict:
    """
    Return cache and database statistics for monitoring.
    
    Returns:
        Dict with cache namespace stats and database table counts.
        
    Performance targets:
        - Shadow fetch: < 800ms (with cache: < 50ms)
        - Route scoring: < 2s first request (with cache: < 200ms)
        - OSM queries: < 500ms (with cache: < 20ms)
    """
    return {
        "cache": cache.get_stats(),
        "database": get_db_stats(),
    }


@router.post("/cache-clear/{namespace}")
async def cache_clear(namespace: str) -> dict:
    """
    Clear a specific cache namespace. For admin/debugging use.
    
    Args:
        namespace: Cache namespace to clear (e.g., 'shadows', 'buildings')
        
    Returns:
        Dict with number of entries cleared.
    """
    cleared = cache.clear_namespace(namespace)
    return {"namespace": namespace, "cleared": cleared}
