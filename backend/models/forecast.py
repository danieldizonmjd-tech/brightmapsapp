from __future__ import annotations

from datetime import datetime

from pydantic import BaseModel


class DepartureForecastResponse(BaseModel):
    route_id: str
    departure_time_label: str
    forecast_comfort_score: int
    forecast_comfort_label: str
    conditions_summary: str
    best_window_label: str | None = None
    worst_condition_label: str | None = None
    widget_headline: str
    widget_subline: str
    notification_body: str


class SavedRouteForecastRequest(BaseModel):
    departure_time: datetime | None = None
