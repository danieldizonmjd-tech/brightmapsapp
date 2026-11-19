from __future__ import annotations

from datetime import datetime
from typing import Literal

from pydantic import BaseModel

from backend.models.time_optimizer import LatLng
from backend.redis_store import async_get_text_key, async_set_text_key


class RouteCPCSSnapshot(BaseModel):
    aqi_score: float | None = None
    shade_score: float | None = None
    pollen_level: str | None = None
    heat_index_f: float | None = None


class DegradationCheckRequest(BaseModel):
    route_id: str
    current_position: LatLng
    remaining_encoded_polyline: str
    current_cpcs_snapshot: RouteCPCSSnapshot
    user_tier: Literal["free", "pro"] = "free"


class ComfortAlert(BaseModel):
    trigger_layer: str
    alert_label: str
    detail_label: str
    severity: Literal["mild", "moderate", "significant"]
    new_route_available: bool
    time_cost_label: str | None = None


class DegradationCheckResponse(BaseModel):
    degradation_detected: bool
    alert: ComfortAlert | None = None
    updated_route: dict | None = None


async def check_degradation(body: DegradationCheckRequest) -> DegradationCheckResponse:
    if body.user_tier != "pro":
        return DegradationCheckResponse(degradation_detected=False)

    trigger = _select_trigger(body.current_cpcs_snapshot)
    if not trigger:
        return DegradationCheckResponse(degradation_detected=False)

    suppress_key = f"nav:degradation_suppress:{body.route_id}:{trigger}"
    if await async_get_text_key(suppress_key):
        return DegradationCheckResponse(degradation_detected=False)
    await async_set_text_key(suppress_key, "1", 600)

    labels = {
        "aqi": ("Air quality is rising ahead", "A gentler route may be available nearby"),
        "shade": ("Sun exposure increases ahead", "There may be a shadier way through"),
        "pollen": ("Pollen is elevated ahead", "A cleaner corridor may feel better"),
        "heat": ("Heat is building ahead", "A cooler route may be worth a few minutes"),
    }
    title, detail = labels[trigger]
    return DegradationCheckResponse(
        degradation_detected=True,
        alert=ComfortAlert(
            trigger_layer=trigger,
            alert_label=title,
            detail_label=detail,
            severity="moderate",
            new_route_available=False,
            time_cost_label=None,
        ),
        updated_route=None,
    )


def _select_trigger(snapshot: RouteCPCSSnapshot) -> str | None:
    now = datetime.now().hour
    if snapshot.aqi_score is not None and snapshot.aqi_score < 45:
        return "aqi"
    if snapshot.shade_score is not None and snapshot.shade_score < 30 and 10 <= now <= 16:
        return "shade"
    if (snapshot.pollen_level or "").lower() in {"high", "very high"}:
        return "pollen"
    if snapshot.heat_index_f is not None and snapshot.heat_index_f >= 95:
        return "heat"
    return None
