from __future__ import annotations

from datetime import datetime
from typing import Literal

from pydantic import BaseModel, Field


class LatLng(BaseModel):
    lat: float = Field(..., ge=-90, le=90)
    lng: float = Field(..., ge=-180, le=180)


class RestStopCandidate(BaseModel):
    source: Literal["google", "osm"]
    place_id: str | None = None
    osm_id: int | None = None
    name: str | None = None
    location: LatLng
    primary_type: str | None = None
    is_open_now: bool | None = None
    opening_hours_label: str | None = None
    is_wheelchair_accessible: bool | None = None
    has_fee: bool | None = None
    rating: float | None = None
    rating_count: int | None = None
    distance_from_target_m: float


class RestStop(BaseModel):
    stop_index: int
    target_elapsed_label: str
    name: str
    place_type_label: str
    location: LatLng
    walking_detour_label: str
    is_open_now: bool | None = None
    opening_hours_label: str | None = None
    is_wheelchair_accessible: bool | None = None
    accessibility_label: str | None = None
    has_fee: bool | None = None
    fee_label: str | None = None
    source: Literal["google", "osm"]
    place_id: str | None = None
    osm_id: int | None = None
    no_stop_found: bool = False
    no_stop_label: str | None = None


class RestStopRouteResponse(BaseModel):
    base_route_id: str
    rest_stops: list[RestStop]
    updated_encoded_polyline: str
    updated_total_duration_label: str
    updated_total_distance_label: str
    stop_added_time_label: str


class RestStopRequest(BaseModel):
    encoded_polyline: str = Field(..., min_length=2)
    origin: LatLng
    destination: LatLng
    travel_mode: Literal["walk", "bike"]
    interval_minutes: Literal[20, 30, 45, 60]
    user_tier: Literal["free", "pro"] = "free"
    departure_time: datetime | None = None
    excluded_place_ids: list[str] = Field(default_factory=list)
    excluded_osm_ids: list[int] = Field(default_factory=list)

