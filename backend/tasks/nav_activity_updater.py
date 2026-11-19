from __future__ import annotations

import logging
from math import asin, cos, radians, sin, sqrt

from backend.nav_session_manager import nav_manager
from backend.redis_store import async_get_json, async_set_json
from backend.services.apns_live_activity import send_live_activity_update
from backend.services.activity_payload_builder import build_activity_update

logger = logging.getLogger("brightmaps.nav_activity")


async def update_live_activity_for_session(session_id: str) -> dict | None:
    session = await nav_manager.get_session(session_id)
    if not session or not session.is_active or not session.current_position:
        return None

    last = await async_get_json("nav_activity_last_position", session_id)
    if isinstance(last, dict):
        moved = _distance_m(
            float(last.get("lat", 0)),
            float(last.get("lng", 0)),
            session.current_position.lat,
            session.current_position.lng,
        )
        if moved <= 10:
            return None

    payload = await build_activity_update(session)
    token_record = await async_get_json("nav_activity_tokens", session.route_id or session.session_id)
    delivered = False
    if isinstance(token_record, dict) and token_record.get("push_token"):
        delivered = await send_live_activity_update(str(token_record["push_token"]), payload)

    await async_set_json(
        "nav_activity_last_position",
        session_id,
        {"lat": session.current_position.lat, "lng": session.current_position.lng},
        3600,
    )
    logger.debug("Built Live Activity update for %s (delivered=%s)", session_id, delivered)
    return payload


async def run_nav_activity_update_tick() -> int:
    sessions = list(getattr(nav_manager, "_sessions", {}).keys())
    updated = 0
    for session_id in sessions:
        payload = await update_live_activity_for_session(session_id)
        if payload is not None:
            updated += 1
    return updated


def _distance_m(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    radius = 6_371_000.0
    dlat = radians(lat2 - lat1)
    dlng = radians(lng2 - lng1)
    a = sin(dlat / 2) ** 2 + cos(radians(lat1)) * cos(radians(lat2)) * sin(dlng / 2) ** 2
    return 2 * radius * asin(sqrt(a))
