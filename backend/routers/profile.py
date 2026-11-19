from __future__ import annotations

from fastapi import APIRouter, Header

from backend.deps import require_user
from backend.models.comfort_profile import ComfortProfileResponse, ComfortProfileUpsert
from backend.services.comfort_profile_service import (
    compute_weights_from_profile,
    get_profile,
    upsert_profile,
)

router = APIRouter(prefix="/profile", tags=["comfort-profile"])


@router.get(
    "/comfort",
    response_model=ComfortProfileResponse,
    summary="Get personalized comfort profile",
    description="Returns the Pro user's CPCS sensitivity profile and normalized comfort weights.",
)
async def get_comfort_profile(authorization: str | None = Header(default=None, alias="Authorization")) -> ComfortProfileResponse:
    user, _ = await require_user(authorization)
    profile = await get_profile(str(user["id"]))
    if profile is None:
        body = ComfortProfileUpsert()
        profile = await upsert_profile(str(user["id"]), body)
    return ComfortProfileResponse(profile=profile, weights=profile.custom_weights or compute_weights_from_profile(profile))


@router.post(
    "/comfort",
    response_model=ComfortProfileResponse,
    summary="Create personalized comfort profile",
    description="Stores a Pro comfort profile and returns the normalized CPCS weights.",
)
async def create_comfort_profile(
    body: ComfortProfileUpsert,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> ComfortProfileResponse:
    user, _ = await require_user(authorization)
    profile = await upsert_profile(str(user["id"]), body)
    return ComfortProfileResponse(profile=profile, weights=profile.custom_weights)


@router.put(
    "/comfort",
    response_model=ComfortProfileResponse,
    summary="Update personalized comfort profile",
    description="Updates the Pro comfort profile and refreshes the cached CPCS weights.",
)
async def update_comfort_profile(
    body: ComfortProfileUpsert,
    authorization: str | None = Header(default=None, alias="Authorization"),
) -> ComfortProfileResponse:
    user, _ = await require_user(authorization)
    profile = await upsert_profile(str(user["id"]), body)
    return ComfortProfileResponse(profile=profile, weights=profile.custom_weights)
