from __future__ import annotations

from datetime import datetime

from fastapi import APIRouter, Depends, HTTPException, Query

from backend.deps import EffectiveTier, get_effective_tier
from backend.models.forecast import DepartureForecastResponse
from backend.models.time_optimizer import TimeOptimizerRequest, TimeOptimizerResponse
from backend.services.forecast_service import saved_route_forecast
from backend.services.time_optimizer_service import compute_time_optimizer

router = APIRouter(tags=["time-optimizer"])


@router.post(
    "/routes/time-optimizer",
    response_model=TimeOptimizerResponse,
    summary="Optimize route departure time",
    description="Computes warm comfort labels across candidate departure windows for Pro users.",
)
async def time_optimizer(
    body: TimeOptimizerRequest,
    tier: EffectiveTier = Depends(get_effective_tier),
) -> TimeOptimizerResponse:
    if tier != EffectiveTier.PRO:
        raise HTTPException(status_code=402, detail="BrightMaps Pro unlocks best-time planning.")
    return await compute_time_optimizer(body)


@router.get(
    "/routes/saved/{route_id}/forecast",
    response_model=DepartureForecastResponse,
    summary="Get saved route comfort forecast",
    description="Returns a pre-departure comfort forecast for a saved commute or route.",
)
async def saved_route_forecast_endpoint(
    route_id: str,
    departure_time: datetime | None = Query(default=None),
    tier: EffectiveTier = Depends(get_effective_tier),
) -> DepartureForecastResponse:
    if tier != EffectiveTier.PRO:
        raise HTTPException(status_code=402, detail="BrightMaps Pro unlocks saved-route forecasts.")
    return await saved_route_forecast(route_id, departure_time)
