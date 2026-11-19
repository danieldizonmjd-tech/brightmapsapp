"""Active backend coverage endpoint."""
from fastapi import APIRouter, Request

from backend.city_coverage import (
    get_active_cities,
    active_city_for_point,
)
from backend.deps import limiter

router = APIRouter()


@router.get("/cities/coverage")
@limiter.limit("60/minute")
async def coverage(request: Request) -> dict:
    """Return runtime backend coverage: which cities are actually ACTIVE.

    `SUPPORTED_CITIES` (in city_coverage.py) is the marketing/metadata list of
    cities BrightMaps understands. This endpoint exposes the smaller list of
    cities for which the backend currently has working data — the only places
    where the graph router runs end-to-end.
    """
    return {
        "active_cities": [c.to_dict() for c in get_active_cities().values()],
    }


@router.get("/cities/coverage/at")
@limiter.limit("120/minute")
async def coverage_for_point(request: Request, lat: float, lng: float) -> dict:
    city = active_city_for_point(lat, lng)
    if city is None:
        return {"active": False, "city": None}
    return {"active": True, "city": city.to_dict()}
