from __future__ import annotations

from datetime import datetime
from typing import Any

from pydantic import BaseModel, Field


class ComfortProfile(BaseModel):
    user_id: str
    overheats_easily: bool = False
    has_respiratory_sensitivity: bool = False
    has_pollen_allergy: bool = False
    walks_with_children: bool = False
    prefers_quiet: bool = False
    accessibility_needs: bool = False
    custom_weights: dict[str, float] = Field(default_factory=dict)
    updated_at: datetime | None = None


class ComfortProfileUpsert(BaseModel):
    overheats_easily: bool = False
    has_respiratory_sensitivity: bool = False
    has_pollen_allergy: bool = False
    walks_with_children: bool = False
    prefers_quiet: bool = False
    accessibility_needs: bool = False


class ComfortProfileResponse(BaseModel):
    profile: ComfortProfile
    weights: dict[str, float]
    status_label: str = "Your comfort score is tuned to you"


DEFAULT_COMFORT_WEIGHTS: dict[str, float] = {
    "shade": 0.25,
    "safety": 0.20,
    "noise": 0.15,
    "aqi": 0.15,
    "green_space": 0.10,
    "infrastructure": 0.10,
    "crowd_density": 0.05,
}


def profile_from_row(row: Any) -> ComfortProfile:
    data = dict(row)
    weights = data.get("custom_weights") or "{}"
    if isinstance(weights, str):
        import json

        data["custom_weights"] = json.loads(weights)
    return ComfortProfile(**data)
