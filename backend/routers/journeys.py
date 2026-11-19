from __future__ import annotations

from fastapi import APIRouter, BackgroundTasks, Header, Query

from backend.deps import require_user
from backend.models.journey import JourneyCompleteRequest, JourneyListResponse, JourneySummaryResponse
from backend.services.journey_history_service import journey_list, journey_summary, write_completed_journey

router = APIRouter(prefix="/journeys", tags=["journey-history"])


@router.post(
    "/complete",
    summary="Record completed journey",
    description="Queues a non-blocking journey history write after navigation arrival.",
)
async def complete_journey(
    body: JourneyCompleteRequest,
    background_tasks: BackgroundTasks,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> dict:
    user, _ = await require_user(authorization)
    background_tasks.add_task(write_completed_journey, str(user["id"]), body)
    return {"status": "queued", "message": "Journey saved for your history"}


@router.get(
    "/summary",
    response_model=JourneySummaryResponse,
    summary="Get journey history summary",
    description="Returns warm narrative comfort analytics for a Pro user's completed journeys.",
)
async def summary(
    period: str = Query(default="month", pattern="^(week|month|all_time)$"),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> JourneySummaryResponse:
    user, _ = await require_user(authorization)
    return await journey_summary(str(user["id"]), period)


@router.get(
    "",
    response_model=JourneyListResponse,
    summary="List completed journeys",
    description="Returns paginated journey previews sorted by most recent first.",
)
async def list_journeys(
    page: int = Query(default=0, ge=0),
    page_size: int = Query(default=20, ge=1, le=50),
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> JourneyListResponse:
    user, _ = await require_user(authorization)
    return await journey_list(str(user["id"]), page, page_size)
