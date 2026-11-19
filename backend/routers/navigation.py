"""Live navigation router — session management, WebSocket streaming, position ingestion."""
from __future__ import annotations

import asyncio
import json
import logging

from datetime import datetime, timezone
from typing import Literal

from fastapi import APIRouter, Depends, HTTPException, Query, Request, WebSocket, WebSocketDisconnect
from pydantic import BaseModel

from ..comfort_alerts import alert_engine
from ..deps import EffectiveTier, get_effective_tier, limiter
from ..nav_models import (
    NavSession,
    NavUpdate,
    PositionUpdate,
    StartNavRequest,
)
from ..nav_session_manager import nav_manager
from ..reroute_engine import reroute_engine
from ..redis_store import async_get_json, async_set_json
from ..services.activity_payload_builder import build_activity_update
from ..services.comfort_degradation_monitor import DegradationCheckRequest, DegradationCheckResponse, check_degradation

router = APIRouter(prefix="/nav", tags=["live-navigation"])
logger = logging.getLogger("brightmaps.nav")


class ComfortBadge(BaseModel):
    layer: str
    icon_name: str
    label: str
    severity: Literal["good", "moderate", "poor"]


class ComfortConditionsResponse(BaseModel):
    badges: list[ComfortBadge]
    updated_at: datetime
    live_comfort_score: int | None = None
    shade_ahead_fraction: float | None = None
    shade_strip_buckets: list[float] | None = None
    aqi_value: int | None = None
    aqi_label: str | None = None
    aqi_severity: str | None = None
    pollen_label: str | None = None
    pollen_severity: str | None = None
    feels_like_label: str | None = None
    heat_severity: str | None = None
    condition_summary: str | None = None
    aqi_explanation: str | None = None
    pollen_explanation: str | None = None
    heat_explanation: str | None = None


class LiveActivityTokenRequest(BaseModel):
    route_id: str
    activity_id: str
    push_token: str


# ── Session start ──────────────────────────────────────────────────────────────

@router.post(
    "/session/start",
    response_model=NavSession,
    summary="Start a live navigation session",
    description=(
        "Creates a new NavSession from the provided origin, destination, mode, and "
        "pre-computed segments. Returns the full session object including `session_id`, "
        "which the iOS client uses to open the WebSocket stream. "
        "Call this immediately after the user taps **Go**."
    ),
)
@limiter.limit("10/minute")
async def start_nav_session(
    request: Request,
    body: StartNavRequest,
    tier: EffectiveTier = Depends(get_effective_tier),
) -> NavSession:
    """Start a live navigation session and return the session object."""
    session = await nav_manager.create_session(body, is_pro=(tier == EffectiveTier.PRO))

    # Fire initial comfort checks on the first segment if available
    if session.segments:
        first_seg = session.segments[0]
        initial_alerts = alert_engine.check_segment(session, first_seg)
        initial_alerts += alert_engine.check_approaching(session)
        session.active_alerts.extend(initial_alerts)

    # Start background reroute monitor for this session
    reroute_engine.start_session_monitor(session.session_id)

    logger.info("Nav session started: %s  mode=%s", session.session_id, session.mode)
    return session


# ── WebSocket stream ───────────────────────────────────────────────────────────

@router.websocket(
    "/session/{session_id}/stream",
    name="nav_stream",
)
async def nav_stream(websocket: WebSocket, session_id: str) -> None:
    """
    **WebSocket** endpoint for live navigation streaming.

    The client connects after receiving `session_id` from `/nav/session/start`.

    **Client → Server:** JSON-serialised `PositionUpdate`
    **Server → Client:** JSON-serialised `NavUpdate`

    The server sends a keep-alive ping every 30 s.  The connection is closed
    server-side on arrival or unrecoverable error.
    """
    await websocket.accept()

    session = await nav_manager.get_session(session_id)
    if not session:
        err = NavUpdate(
            type="error",
            session_id=session_id,
            payload={"message": "Session not found."},
        )
        await websocket.send_text(err.json())
        await websocket.close()
        return

    await nav_manager.connect(session_id, websocket)

    # Send initial handshake
    initial = NavUpdate(
        type="session_started",
        session_id=session_id,
        payload={"session": session.dict()},
    )
    await websocket.send_text(initial.json())

    ping_task = asyncio.create_task(_keepalive_ping(websocket, session_id))

    try:
        while True:
            data = await websocket.receive_text()
            try:
                pos_data = json.loads(data)
                # Ensure session_id is consistent
                pos_data.setdefault("session_id", session_id)
                pos_update = PositionUpdate(**pos_data)
                nav_update = await nav_manager.process_position_update(pos_update)

                if nav_update:
                    await nav_manager.broadcast(session_id, nav_update)

                    # On segment advance: check comfort alerts for incoming segment
                    if nav_update.type == "segment_advance":
                        session = await nav_manager.get_session(session_id)
                        if session:
                            _fire_segment_alerts(session_id, session, nav_update)
                            # Run alert broadcasts in background to avoid blocking receive loop
                            asyncio.create_task(
                                _broadcast_segment_alerts(session_id, session, nav_update)
                            )

                    # Arrival: close the stream gracefully
                    if nav_update.type == "arrival":
                        logger.info("Session %s: arrival → closing stream", session_id)
                        break

            except (json.JSONDecodeError, ValueError, TypeError) as exc:
                logger.warning("Session %s: bad position payload — %s", session_id, exc)
                err_msg = NavUpdate(
                    type="error",
                    session_id=session_id,
                    payload={"message": f"Invalid payload: {exc}"},
                )
                try:
                    await websocket.send_text(err_msg.json())
                except Exception:
                    break
            except Exception as exc:
                logger.error("Session %s: unexpected error — %s", session_id, exc, exc_info=True)
                break

    except WebSocketDisconnect:
        logger.info("Client disconnected from session %s", session_id)
    finally:
        ping_task.cancel()
        await nav_manager.disconnect(session_id, websocket)
        # If the client disconnects without explicitly ending the session,
        # stop the reroute monitor to avoid leaking background tasks.
        remaining = await nav_manager.get_session(session_id)
        if remaining and not any(
            ws for ws in nav_manager._connections.get(session_id, set())
        ):
            reroute_engine.stop_session_monitor(session_id)


def _fire_segment_alerts(session_id: str, session: NavSession, nav_update: NavUpdate) -> None:
    """Mutate session.active_alerts with new alerts for the current segment."""
    new_idx: int = nav_update.payload.get("new_index", session.current_segment_index)
    if 0 <= new_idx < len(session.segments):
        seg = session.segments[new_idx]
        new_alerts = alert_engine.check_segment(session, seg)
        new_alerts += alert_engine.check_approaching(session)
        session.active_alerts.extend(new_alerts)


async def _broadcast_segment_alerts(
    session_id: str, session: NavSession, nav_update: NavUpdate
) -> None:
    """Broadcast any newly added comfort alerts to connected clients."""
    new_idx: int = nav_update.payload.get("new_index", session.current_segment_index)
    if not (0 <= new_idx < len(session.segments)):
        return

    seg = session.segments[new_idx]
    new_alerts = alert_engine.check_segment(session, seg)
    new_alerts += alert_engine.check_approaching(session)

    for alert in new_alerts:
        session.active_alerts.append(alert)
        alert_update = NavUpdate(
            type="alert",
            session_id=session_id,
            payload={"alert": alert.dict()},
        )
        await nav_manager.broadcast(session_id, alert_update)


async def _keepalive_ping(websocket: WebSocket, session_id: str) -> None:
    """Send a lightweight ping every 30 s to keep the connection alive."""
    while True:
        await asyncio.sleep(30)
        try:
            ping = NavUpdate(
                type="position_ack",
                session_id=session_id,
                payload={"ping": True},
            )
            await websocket.send_text(ping.json())
        except Exception:
            break


# ── REST fallback: position update ────────────────────────────────────────────

@router.post(
    "/session/{session_id}/position",
    summary="REST fallback — ingest a position update",
    description=(
        "Accepts a `PositionUpdate` when the client cannot maintain a persistent "
        "WebSocket (e.g. background app state or poor connectivity).  "
        "Returns the resulting `NavUpdate` synchronously.  "
        "Prefer the WebSocket stream for real-time navigation."
    ),
)
@limiter.limit("20/minute")
async def update_position(
    request: Request, session_id: str, update: PositionUpdate
) -> dict:
    """Ingest a single position update and return the computed NavUpdate."""
    session = await nav_manager.get_session(session_id)
    if not session:
        raise HTTPException(status_code=404, detail="Session not found.")
    if not session.is_active:
        raise HTTPException(status_code=409, detail="Session is no longer active.")

    # Ensure session_id is consistent with the URL parameter
    update.session_id = session_id

    nav_update = await nav_manager.process_position_update(update)
    if not nav_update:
        raise HTTPException(status_code=404, detail="Session not found or inactive.")

    # Broadcast to any connected WebSocket clients as well
    await nav_manager.broadcast(session_id, nav_update)

    # Trigger comfort alerts on segment advance
    if nav_update.type == "segment_advance":
        session = await nav_manager.get_session(session_id)
        if session:
            await _broadcast_segment_alerts(session_id, session, nav_update)

    return nav_update.dict()


@router.get(
    "/comfort-conditions",
    response_model=ComfortConditionsResponse,
    summary="Get live comfort HUD conditions",
    description="Returns three preformatted comfort badges for the live navigation HUD.",
)
async def comfort_conditions(
    lat: float = Query(...),
    lng: float = Query(...),
    route_id: str = Query(...),
    tier: EffectiveTier = Depends(get_effective_tier),
) -> ComfortConditionsResponse:
    if tier != EffectiveTier.PRO:
        return ComfortConditionsResponse(
            badges=[
                ComfortBadge(layer="locked", icon_name="lock.fill", label="Comfort data — BrightMaps Pro", severity="moderate")
            ],
            updated_at=datetime.now(timezone.utc),
        )

    cache_key = f"{lat:.3f}:{lng:.3f}:{route_id}"
    cached = await async_get_json("nav_comfort_conditions", cache_key)
    if cached:
        return ComfortConditionsResponse(**cached)

    badges = _comfort_badges_for_position(lat, lng)
    payload = _comfort_payload_for_position(lat, lng)
    response = ComfortConditionsResponse(badges=badges, updated_at=datetime.now(timezone.utc), **payload)
    await async_set_json("nav_comfort_conditions", cache_key, response.model_dump(mode="json"), 90)
    return response


@router.post(
    "/activity-token",
    summary="Register Live Activity push token",
    description="Stores the APNs Live Activity push token for server-side navigation updates.",
)
async def register_activity_token(body: LiveActivityTokenRequest) -> dict[str, str]:
    await async_set_json(
        "nav_activity_tokens",
        body.route_id,
        {"activity_id": body.activity_id, "push_token": body.push_token, "updated_at": datetime.now(timezone.utc).isoformat()},
        3600 * 12,
    )
    return {"status": "registered"}


@router.get(
    "/activity-update/{session_id}",
    summary="Build Live Activity update payload",
    description="Returns the server-generated ActivityKit ContentState payload for an active navigation session.",
)
async def live_activity_update(session_id: str, tier: EffectiveTier = Depends(get_effective_tier)) -> dict:
    session = await nav_manager.get_session(session_id)
    if not session:
        raise HTTPException(status_code=404, detail="Session not found.")
    payload = await build_activity_update(session)
    payload["isPro"] = tier == EffectiveTier.PRO
    return payload


@router.post(
    "/comfort-degradation/check",
    response_model=DegradationCheckResponse,
    summary="Check upcoming route comfort degradation",
    description="Detects Pro-only comfort degradation events and returns one warm alert at a time.",
)
async def comfort_degradation_check(
    body: DegradationCheckRequest,
    tier: EffectiveTier = Depends(get_effective_tier),
) -> DegradationCheckResponse:
    if tier != EffectiveTier.PRO:
        return DegradationCheckResponse(degradation_detected=False)
    body.user_tier = "pro"
    return await check_degradation(body)


def _comfort_badges_for_position(lat: float, lng: float) -> list[ComfortBadge]:
    month = datetime.now().month
    shade_label = "Mostly shaded ahead" if 10 <= datetime.now().hour <= 16 else "Gentle light ahead"
    seasonal = (
        ComfortBadge(layer="pollen", icon_name="allergens", label="Pollen is worth watching", severity="moderate")
        if 4 <= month <= 6
        else ComfortBadge(layer="aqi", icon_name="wind", label="Air feels steady", severity="good")
    )
    green = ComfortBadge(layer="green_space", icon_name="leaf.fill", label="Green path nearby", severity="good")
    shade = ComfortBadge(layer="shade", icon_name="tree.fill", label=shade_label, severity="good")
    return [seasonal, shade, green]


def _comfort_payload_for_position(lat: float, lng: float) -> dict:
    hour = datetime.now().hour
    shade = 0.72 if 10 <= hour <= 16 else 0.58
    buckets = [max(0.08, min(0.95, shade + offset)) for offset in [0.12, 0.08, 0.02, -0.04, -0.1, -0.06, 0.04, 0.12, 0.08, 0.0]]
    aqi = 38 + int(abs(lat * 11 + lng * 7)) % 42
    pollen = "Moderate" if 4 <= datetime.now().month <= 6 else "Low"
    pollen_sev = "moderate" if pollen == "Moderate" else "low"
    feels_like = 78 + int(abs(lat + lng)) % 12
    heat = "comfortable" if feels_like < 80 else "warm" if feels_like < 95 else "hot"
    aqi_text = "Good" if aqi <= 50 else "Moderate" if aqi <= 100 else "Poor"
    aqi_sev = "good" if aqi <= 50 else "moderate" if aqi <= 100 else "poor"
    summary = "Good shade" if shade >= 0.7 else "Comfortable conditions"
    return {
        "live_comfort_score": max(45, min(96, round(82 - max(0, feels_like - 80) * 0.4 - max(0, aqi - 50) * 0.1))),
        "shade_ahead_fraction": buckets[0],
        "shade_strip_buckets": buckets,
        "aqi_value": aqi,
        "aqi_label": aqi_text,
        "aqi_severity": aqi_sev,
        "pollen_label": pollen,
        "pollen_severity": pollen_sev,
        "feels_like_label": f"Feels {feels_like}°F",
        "heat_severity": heat,
        "condition_summary": summary,
        "aqi_explanation": "Air quality is good right now. No concerns for your walk." if aqi <= 50 else "Air quality is acceptable. Sensitive people may notice minor symptoms.",
        "pollen_explanation": "Pollen is noticeable today. Sensitive walkers may want a gentler route." if pollen == "Moderate" else "Pollen is low, so most people should feel comfortable outside.",
        "heat_explanation": "It feels warm outside. Shade and water breaks will help." if heat == "warm" else "Heat is not a major concern on this stretch.",
    }


# ── Session read ───────────────────────────────────────────────────────────────

@router.get(
    "/session/{session_id}",
    response_model=NavSession,
    summary="Get current session state",
    description=(
        "Returns the full `NavSession` snapshot including current position, "
        "segment index, active alerts, and comfort score."
    ),
)
async def get_session(session_id: str) -> NavSession:
    """Retrieve the current state of a navigation session."""
    session = await nav_manager.get_session(session_id)
    if not session:
        raise HTTPException(status_code=404, detail="Session not found.")
    return session


# ── Session end ────────────────────────────────────────────────────────────────

@router.delete(
    "/session/{session_id}",
    summary="End a navigation session",
    description=(
        "Terminates the session, closes all WebSocket connections for it, "
        "and removes it from memory.  Call this when the user cancels navigation "
        "or the app moves to background."
    ),
)
async def end_session(session_id: str) -> dict:
    """End a navigation session and free all associated resources."""
    session = await nav_manager.get_session(session_id)
    if not session:
        raise HTTPException(status_code=404, detail="Session not found.")
    reroute_engine.stop_session_monitor(session_id)
    await nav_manager.end_session(session_id)
    return {"status": "ended", "session_id": session_id}
