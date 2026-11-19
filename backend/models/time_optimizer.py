from __future__ import annotations

from datetime import date, time
from typing import Literal

from pydantic import BaseModel, Field


class LatLng(BaseModel):
    lat: float
    lng: float


class TimeOptimizerRequest(BaseModel):
    origin: LatLng
    destination: LatLng
    travel_mode: Literal["walk", "bike"]
    target_date: date
    window_start: time
    window_end: time
    interval_minutes: int = Field(default=30, ge=15, le=120)


class TimeSlot(BaseModel):
    departure_time_label: str
    forecast_comfort_score: int
    forecast_comfort_label: str
    conditions_label: str
    is_recommended: bool


class TimeOptimizerResponse(BaseModel):
    slots: list[TimeSlot]
    recommended_label: str
    reasoning_label: str
