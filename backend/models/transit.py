"""Transit navigation request and response models."""
from __future__ import annotations

from datetime import datetime
from enum import Enum
from typing import Literal

from pydantic import BaseModel, Field, model_validator


class LatLng(BaseModel):
    latitude: float
    longitude: float


class TransitMode(str, Enum):
    BUS = "BUS"
    SUBWAY = "SUBWAY"
    TRAIN = "TRAIN"
    LIGHT_RAIL = "LIGHT_RAIL"
    RAIL = "RAIL"
    TRAM = "TRAM"
    MONORAIL = "MONORAIL"
    FERRY = "FERRY"
    CABLE_CAR = "CABLE_CAR"
    GONDOLA_LIFT = "GONDOLA_LIFT"
    FUNICULAR = "FUNICULAR"
    OTHER = "OTHER"


class TransitPreferences(BaseModel):
    preferred_modes: list[TransitMode] = Field(default_factory=list)
    routing_preference: Literal[
        "LESS_WALKING",
        "FEWER_TRANSFERS",
        "TRANSIT_ROUTING_PREFERENCE_UNSPECIFIED",
    ] = "TRANSIT_ROUTING_PREFERENCE_UNSPECIFIED"
    avoid_modes: list[TransitMode] = Field(default_factory=list)


class TransitRouteRequest(BaseModel):
    origin: LatLng
    destination: LatLng
    departure_time: datetime | None = None
    arrival_time: datetime | None = None
    first_last_mile_mode: Literal["walk", "bike"] = "walk"
    transit_preferences: TransitPreferences = Field(default_factory=TransitPreferences)
    user_tier: Literal["free", "pro"] = "free"

    @model_validator(mode="after")
    def _times_are_mutually_exclusive(self) -> "TransitRouteRequest":
        if self.departure_time is not None and self.arrival_time is not None:
            raise ValueError("departure_time and arrival_time are mutually exclusive")
        return self


class WalkBikeStep(BaseModel):
    instruction: str
    distance_label: str
    encoded_polyline: str


class TransitLegDetail(BaseModel):
    line_name: str
    line_short_name: str
    line_color: str
    line_text_color: str
    vehicle_type: str
    vehicle_icon_label: str
    agency_name: str
    headsign: str
    departure_stop_name: str
    arrival_stop_name: str
    departure_time_label: str
    arrival_time_label: str
    stop_count: int
    stop_count_label: str
    headway_label: str | None = None
    intermediate_stops: list[str] = Field(default_factory=list)


class TransitLeg(BaseModel):
    leg_type: Literal["walk", "bike", "transit"]
    duration_label: str
    distance_label: str
    encoded_polyline: str
    comfort_score: float | None = None
    comfort_label: str | None = None
    navigation_steps: list[WalkBikeStep] | None = None
    transit_detail: TransitLegDetail | None = None


class TransitRoute(BaseModel):
    option_index: int
    summary_label: str
    total_duration_label: str
    total_distance_label: str
    arrives_at_label: str
    # Machine-readable UTC arrival instant. arrives_at_label is formatted with
    # strftime on a UTC datetime with no timezone conversion — it's only
    # correct for a user physically in UTC. The client formats the real
    # display label from this field using its own local timezone instead.
    arrival_time_utc: datetime
    comfort_nudge: str | None = None
    is_recommended: bool
    legs: list[TransitLeg]
    encoded_overview_polyline: str
    transfer_count: int
    first_last_mile_mode: Literal["walk", "bike"]


class TransitRouteResponse(BaseModel):
    route_id: str
    alternatives: list[TransitRoute]
    generated_at: datetime


class TransitRouteError(str, Enum):
    NO_ROUTE = "no_route"
    GOOGLE_UNAVAILABLE = "google_unavailable"
    INVALID_REQUEST = "invalid_request"

    @property
    def user_message(self) -> str:
        if self == TransitRouteError.NO_ROUTE:
            return "We couldn't find a transit route right now — try a nearby stop or a slightly different destination."
        if self == TransitRouteError.GOOGLE_UNAVAILABLE:
            return "Transit routing is taking a break right now — try again in a moment."
        return "That trip needs a small adjustment before we can route it."
