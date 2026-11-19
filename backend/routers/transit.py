"""Transit Navigation Mode routes."""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Request

from backend.deps import EffectiveTier, get_effective_tier
from backend.models.transit import TransitRouteRequest, TransitRouteResponse
from backend.services.transit_service import TransitServiceException, plan_transit_routes

router = APIRouter(tags=["transit"])


@router.post("/routes", response_model=TransitRouteResponse)
async def transit_routes(
    request: Request,
    body: TransitRouteRequest,
    tier: EffectiveTier = Depends(get_effective_tier),
) -> TransitRouteResponse:
    redis_client = getattr(request.app.state, "shade_redis", None)
    try:
        return await plan_transit_routes(body, tier=tier, redis_client=redis_client)
    except TransitServiceException as exc:
        raise HTTPException(
            status_code=exc.status_code,
            detail={
                "error": exc.error.value,
                "message": exc.error.user_message,
            },
        ) from exc
