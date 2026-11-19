from __future__ import annotations

import logging

from fastapi import APIRouter, Depends, HTTPException, Request

from backend.deps import EffectiveTier, get_effective_tier, limiter
from backend.models.rest_stop import RestStopRequest, RestStopRouteResponse
from backend.services.rest_stop_service import build_rest_stop_route

logger = logging.getLogger("brightmaps.routers.rest_stops")

router = APIRouter()


@router.post("/routes/rest-stops", response_model=RestStopRouteResponse)
@limiter.limit("8/minute")
async def post_route_rest_stops(
    request: Request,
    body: RestStopRequest,
    tier: EffectiveTier = Depends(get_effective_tier),
) -> RestStopRouteResponse:
    effective = "pro" if tier == EffectiveTier.PRO else "free"
    if effective != "pro":
        raise HTTPException(status_code=403, detail={"error": "pro_required", "feature": "restStops"})
    try:
        return await build_rest_stop_route(body, tier=effective)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except Exception as exc:
        logger.exception("Rest-stop route failed")
        raise HTTPException(
            status_code=503,
            detail="We couldn't find rest stops right now. Try again shortly.",
        ) from exc
