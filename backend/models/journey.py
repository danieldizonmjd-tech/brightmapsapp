from __future__ import annotations

from datetime import datetime
from typing import Literal

from pydantic import BaseModel, Field


class JourneyCompleteRequest(BaseModel):
    route_id: str = Field(min_length=1)
    actual_duration_seconds: int = Field(ge=0)
    actual_distance_meters: float = Field(ge=0)
    completed_at: datetime


class JourneyPreview(BaseModel):
    id: str | None = None
    completed_at_label: str
    destination_label: str
    origin_label: str | None = None
    comfort_score: int
    comfort_label: str
    duration_label: str
    travel_mode_icon: str = "figure.walk"


class JourneySummaryResponse(BaseModel):
    period_label: str
    trip_count: int
    trip_count_label: str
    total_distance_label: str
    total_duration_label: str
    avg_comfort_score: int
    avg_comfort_label: str
    shaded_distance_label: str
    shaded_pct_label: str
    green_space_label: str
    aqi_avoided_count: int
    aqi_avoided_label: str
    best_comfort_journey: JourneyPreview | None = None
    narrative: str
    streak_label: str | None = None


class JourneyListResponse(BaseModel):
    journeys: list[JourneyPreview]
    page: int
    page_size: int
    has_more: bool


Period = Literal["week", "month", "all_time"]
