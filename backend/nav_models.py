"""Pydantic models for live navigation sessions."""
from __future__ import annotations

import uuid
from datetime import datetime
from typing import Any, Dict, List, Literal, Optional

from pydantic import BaseModel, Field, validator

_MODE_ALIASES = {
    "walk": "walk",
    "walking": "walk",
    "drive": "drive",
    "driving": "drive",
    "cycle": "cycle",
    "cycling": "cycle",
    "bicycling": "cycle",
    "bike": "cycle",
    "transit": "transit",
}


def _normalize_mode(value: str) -> str:
    normalized = _MODE_ALIASES.get(str(value).strip().lower())
    if normalized is None:
        raise ValueError(f"Unsupported navigation mode: {value}")
    return normalized


class LatLng(BaseModel):
    lat: float
    lng: float


class RoutePreferences(BaseModel):
    shade_weight: float = 0.5
    aqi_weight: float = 0.3
    noise_weight: float = 0.2
    green_weight: float = 0.3
    stress_weight: float = 0.5
    thermal_weight: float = 0.3
    effort_weight: float = 0.4


class SegmentScore(BaseModel):
    segment_id: str
    distance_m: float
    duration_s: float
    scores: Dict[str, float]  # {"shade": 0.8, "noise": 0.4, ...}
    dominant_score: str       # e.g. "shade"
    geometry: Optional[List[LatLng]] = None
    instruction: str = ""     # real turn-by-turn text from the client's route steps


class RouteSummary(BaseModel):
    total_distance_m: float
    total_duration_s: float
    comfort_score: float      # 0–100
    highlights: List[str]


class RouteRequest(BaseModel):
    origin: LatLng
    destination: LatLng
    mode: Literal["walk", "drive", "cycle", "transit"]
    depart_at: Optional[datetime] = None
    preferences: RoutePreferences = Field(default_factory=RoutePreferences)

    @validator("mode", pre=True)
    def normalize_mode(cls, value: str) -> str:
        return _normalize_mode(value)


class ComfortAlert(BaseModel):
    alert_id: str = Field(default_factory=lambda: str(uuid.uuid4()))
    type: Literal[
        "aqi_spike",
        "heat_zone",
        "noise_zone",
        "shade_gap",
        "better_route",
        "approaching_comfort_drop",
        "surface_warning",
        "gradient_warning",
        "vehicle_delay",
    ]
    severity: Literal["info", "warning", "critical"]
    message: str
    segment_ids_affected: List[str] = []
    suggested_action: Optional[str] = None
    created_at: datetime = Field(default_factory=datetime.utcnow)


class NavSession(BaseModel):
    session_id: str = Field(default_factory=lambda: str(uuid.uuid4()))
    route_id: Optional[str] = None
    mode: Literal["walk", "drive", "cycle", "transit"]
    origin: LatLng
    destination: LatLng
    preferences: RoutePreferences
    segments: List[SegmentScore] = []
    current_segment_index: int = 0
    current_position: Optional[LatLng] = None
    current_comfort_score: float = 80.0
    active_alerts: List[ComfortAlert] = []
    last_updated: datetime = Field(default_factory=datetime.utcnow)
    is_active: bool = True
    completed: bool = False
    is_pro: bool = False

    @validator("mode", pre=True)
    def normalize_mode(cls, value: str) -> str:
        return _normalize_mode(value)


class PositionUpdate(BaseModel):
    session_id: str
    position: LatLng
    heading: float = 0.0
    speed_mps: float = 0.0
    timestamp: datetime = Field(default_factory=datetime.utcnow)
    # None on older clients or before CoreLocation has reported accuracy —
    # off-route/arrival decisions treat that as "no signal to distrust this
    # fix", not as "assume it's accurate".
    horizontal_accuracy: Optional[float] = None


class NavUpdate(BaseModel):
    """Message streamed to iOS client via WebSocket."""

    type: Literal[
        "position_ack",
        "segment_advance",
        "comfort_update",
        "alert",
        "reroute_available",
        "reroute_forced",
        "arrival",
        "session_started",
        "error",
    ]
    session_id: str
    payload: Dict[str, Any] = {}
    timestamp: datetime = Field(default_factory=datetime.utcnow)


class StartNavRequest(BaseModel):
    route_id: Optional[str] = None
    origin: LatLng
    destination: LatLng
    mode: Literal["walk", "drive", "cycle", "transit"]
    preferences: RoutePreferences = Field(default_factory=RoutePreferences)
    segments: List[SegmentScore] = []  # pre-computed segments from route endpoint

    @validator("mode", pre=True)
    def normalize_mode(cls, value: str) -> str:
        return _normalize_mode(value)
