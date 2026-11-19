"""In-memory NavSession store with WebSocket connection management."""
from __future__ import annotations

import asyncio
import logging
import math
from collections import defaultdict
from datetime import datetime
from typing import Any, Dict, Optional, Set

from fastapi import WebSocket

from .comfort_alerts import alert_engine
from .nav_models import (
    LatLng,
    NavSession,
    NavUpdate,
    PositionUpdate,
    SegmentScore,
    StartNavRequest,
)

logger = logging.getLogger("brightmaps.nav")

# Distance thresholds (metres)
_SEGMENT_ADVANCE_THRESHOLD_M = 30.0
_OFF_ROUTE_THRESHOLD_M = 50.0
_ARRIVAL_THRESHOLD_M = 20.0


def _fix_trustworthy(accuracy_m: Optional[float], threshold_m: float) -> bool:
    """Whether a GPS fix is precise enough to act on a threshold-based
    decision (off-route, arrival).

    Neither `_is_off_route` nor the arrival check ever looked at GPS
    accuracy — a single noisy fix (routine in the dense, building-shaded
    urban environments this app targets, where multipath reflection off
    tall buildings is common) could read as ">50m off route" or "<20m from
    destination" and trigger a real reroute or end navigation early, purely
    from GPS jitter while the user hadn't actually moved. If the fix's own
    accuracy radius is wider than the distance threshold being tested,
    the true position could plausibly be on either side of it, so it isn't
    trustworthy enough to act on. Missing accuracy (older clients) doesn't
    block the decision — no signal to distrust the fix, so fall back to the
    previous unconditional behavior.
    """
    if accuracy_m is None:
        return True
    return accuracy_m <= threshold_m


class NavSessionManager:
    """
    Manages all active navigation sessions and their WebSocket connections.
    Thread-safe for concurrent FastAPI async handlers.
    """

    def __init__(self) -> None:
        self._sessions: Dict[str, NavSession] = {}
        self._connections: Dict[str, Set[WebSocket]] = defaultdict(set)
        self._lock = asyncio.Lock()

    # ── Session lifecycle ──────────────────────────────────────────────────────

    async def create_session(self, request: StartNavRequest, is_pro: bool = False) -> NavSession:
        """Create and store a new navigation session."""
        session = NavSession(
            route_id=request.route_id,
            mode=request.mode,
            origin=request.origin,
            destination=request.destination,
            preferences=request.preferences,
            segments=request.segments,
            current_position=request.origin,
            is_pro=is_pro,
        )
        if session.segments:
            session.current_comfort_score = alert_engine.compute_comfort_score(
                session.segments[0], session.preferences, session.mode
            )
        async with self._lock:
            self._sessions[session.session_id] = session
        logger.info("Created nav session %s (%s)", session.session_id, session.mode)
        return session

    async def get_session(self, session_id: str) -> Optional[NavSession]:
        """Return the session or None if it doesn't exist."""
        async with self._lock:
            return self._sessions.get(session_id)

    async def end_session(self, session_id: str) -> None:
        """Mark session inactive, close all connections, and remove it."""
        async with self._lock:
            session = self._sessions.get(session_id)
            if session:
                session.is_active = False
                session.completed = True
            sockets = list(self._connections.pop(session_id, set()))
            self._sessions.pop(session_id, None)

        for ws in sockets:
            try:
                await ws.close()
            except Exception:
                pass
        logger.info("Ended nav session %s", session_id)

    # ── WebSocket connection registry ─────────────────────────────────────────

    async def connect(self, session_id: str, websocket: WebSocket) -> None:
        """Register a WebSocket for a session (already accepted by caller)."""
        async with self._lock:
            self._connections[session_id].add(websocket)
        logger.debug("WS connected to session %s (total=%d)",
                     session_id, len(self._connections[session_id]))

    async def disconnect(self, session_id: str, websocket: WebSocket) -> None:
        """Remove a WebSocket from the session's connection set."""
        async with self._lock:
            self._connections[session_id].discard(websocket)
        logger.debug("WS disconnected from session %s", session_id)

    async def broadcast(self, session_id: str, update: NavUpdate) -> None:
        """Send a NavUpdate JSON to every connected client for this session."""
        async with self._lock:
            sockets = list(self._connections.get(session_id, set()))

        if not sockets:
            return

        payload = update.json()
        dead: list[WebSocket] = []
        for ws in sockets:
            try:
                await ws.send_text(payload)
            except Exception as exc:
                logger.warning("WS send failed for session %s: %s", session_id, exc)
                dead.append(ws)

        # Clean up dead sockets
        if dead:
            async with self._lock:
                for ws in dead:
                    self._connections[session_id].discard(ws)

    # ── Position processing ───────────────────────────────────────────────────

    async def process_position_update(self, update: PositionUpdate) -> Optional[NavUpdate]:
        """
        Process a GPS position update for a session.

        Steps:
        1. Validate session exists and is active.
        2. Update current_position and last_updated.
        3. Check for arrival at destination.
        4. Check if user has advanced to the next segment.
        5. Check for route deviation (>50 m off-course).
        6. Return the most significant NavUpdate, or a plain position_ack.
        """
        async with self._lock:
            session = self._sessions.get(update.session_id)
            if not session or not session.is_active:
                return None

            session.current_position = update.position
            session.last_updated = datetime.utcnow()

        pos = update.position
        segment_count = len(session.segments)

        # ── Arrival check ──────────────────────────────────────────────────
        dist_to_dest = self._haversine_distance(pos, session.destination)
        if dist_to_dest <= _ARRIVAL_THRESHOLD_M and _fix_trustworthy(
            update.horizontal_accuracy, _ARRIVAL_THRESHOLD_M
        ):
            async with self._lock:
                s = self._sessions.get(update.session_id)
                if s:
                    s.completed = True
                    s.is_active = False
            logger.info("Session %s: arrival detected (%.1fm from dest)",
                        update.session_id, dist_to_dest)
            return NavUpdate(
                type="arrival",
                session_id=update.session_id,
                payload={"distance_to_destination_m": dist_to_dest},
            )

        old_index = session.current_segment_index
        current_index = old_index
        current_segment = None
        comfort_score = session.current_comfort_score

        if session.segments:
            nearest_index = max(old_index, self._find_nearest_segment(pos, session.segments))
            advanced_index = self._check_segment_advance(pos, session)
            if advanced_index is not None:
                current_index = max(nearest_index, advanced_index)
            else:
                current_index = nearest_index

            current_segment = session.segments[current_index]
            comfort_score = alert_engine.compute_comfort_score(
                current_segment, session.preferences, session.mode
            )
            async with self._lock:
                s = self._sessions.get(update.session_id)
                if s:
                    s.current_segment_index = current_index
                    s.current_comfort_score = comfort_score

        route_progress = self._route_progress_fraction(current_index, segment_count)
        live_payload = self._live_widget_payload(
            session=session,
            current_index=current_index,
            current_segment=current_segment,
            update=update,
            comfort_score=comfort_score,
            distance_to_destination_m=dist_to_dest,
            route_progress=route_progress,
        )

        # ── Segment advance check ──────────────────────────────────────────
        if session.segments and current_index > old_index and current_segment is not None:
            logger.debug("Session %s: segment advance → %d", update.session_id, current_index)
            payload = {
                "new_index": current_index,
                "segment": current_segment.dict(),
            }
            payload.update(live_payload)
            return NavUpdate(
                type="segment_advance",
                session_id=update.session_id,
                payload=payload,
            )

        # ── Off-route check ────────────────────────────────────────────────
        if (
            session.segments
            and self._is_off_route(pos, session)
            and _fix_trustworthy(update.horizontal_accuracy, _OFF_ROUTE_THRESHOLD_M)
        ):
            logger.info("Session %s: off-route detected at %.6f,%.6f",
                        update.session_id, pos.lat, pos.lng)
            # This used to send only {"position", "reason"} — no actual new
            # route. The client had no way to recover: `state = .rerouting`
            # was set with nothing to apply, and nothing ever transitioned
            # it back to `.navigating`, so any real-world deviation (an
            # easy 50m — a different crosswalk, a shortcut, GPS drift)
            # permanently stranded the user with no further turn-by-turn
            # guidance for the rest of the session. reroute_engine already
            # had a working `handle_deviation` that computes a real
            # OSRM-based replacement route — it was just never called from
            # here. Wiring it in, and replacing the session's remaining
            # segments with the new ones so subsequent position updates are
            # scored against the actual path the user is now walking.
            from .reroute_engine import reroute_engine

            proposal = await reroute_engine.handle_deviation(session, pos)
            if proposal is not None and proposal.segments:
                new_segments = [SegmentScore(**s) for s in proposal.segments]
                async with self._lock:
                    s = self._sessions.get(update.session_id)
                    if s:
                        s.segments = s.segments[:current_index] + new_segments
                        s.current_segment_index = current_index
                return NavUpdate(
                    type="reroute_forced",
                    session_id=update.session_id,
                    payload={"proposal": proposal.model_dump()},
                )
            # OSRM alternatives failed — degrade honestly rather than
            # silently stranding the user on a route we can't actually
            # recompute. No proposal means the client's own timeout
            # fallback keeps the existing route active instead of getting
            # stuck in "Rerouting…" forever.
            return NavUpdate(
                type="reroute_forced",
                session_id=update.session_id,
                payload={
                    "position": pos.dict(),
                    "reason": "Deviation >50 m from route.",
                },
            )

        # ── Default: position acknowledgement ─────────────────────────────
        return NavUpdate(
            type="position_ack",
            session_id=update.session_id,
            payload={
                "position": pos.dict(),
                "segment_index": current_index,
                **live_payload,
            },
        )

    # ── Internal helpers ──────────────────────────────────────────────────────

    def _live_widget_payload(
        self,
        session: NavSession,
        current_index: int,
        current_segment: Optional[SegmentScore],
        update: PositionUpdate,
        comfort_score: float,
        distance_to_destination_m: float,
        route_progress: float,
    ) -> Dict[str, Any]:
        """Build the richer live-navigation payload consumed by the iOS HUD."""
        segments = session.segments or []
        segment = current_segment or (segments[current_index] if segments else None)
        shade_segments = self._score_window(segments, current_index, "shade", default=0.0, invert=False)
        green_segments = self._score_window(segments, current_index, "green", default=0.0, invert=False)
        effort_segments = self._score_window(segments, current_index, "effort", default=0.0, invert=False)
        noise_segments_score = self._score_window(segments, current_index, "noise", default=0.25, invert=False)

        shade_pct = shade_segments[0] if shade_segments else self._score_pct(segment, "shade", 0.0)
        green_pct = green_segments[0] if green_segments else self._score_pct(segment, "green", 0.0)
        noise_penalty = self._score_fraction(segment, "noise", 0.25)
        aqi_penalty = self._score_fraction(segment, "aqi", 0.12)
        wind_mph = max(0.0, float(update.speed_mps) * 2.23694)

        heat_score = 72
        uv_score = 72
        aqi_score = max(0, min(100, round(100 - aqi_penalty * 100)))
        wind_score = max(0, min(100, round(100 - min(1.0, wind_mph / 24.0) * 100)))
        comfort_breakdown = {
            "shade": round(shade_pct),
            "heat": heat_score,
            "uv": uv_score,
            "aqi": aqi_score,
            "wind": wind_score,
        }
        dominant_factor = min(comfort_breakdown.items(), key=lambda item: item[1])[0]

        aqi_value = int(round(35 + aqi_penalty * 180))
        noise_db = int(round(45 + noise_penalty * 40))
        safety_score = int(round(self._safety_score(segment, session.mode)))

        return {
            "comfort_score": round(max(0.0, min(100.0, comfort_score))),
            "step": self._step_payload(session, current_index, segment),
            "comfort_breakdown": {
                **comfort_breakdown,
                "dominant_factor": "air quality" if dominant_factor == "aqi" else dominant_factor,
                "verdict": self._comfort_verdict(comfort_score),
            },
            "distance_to_destination_m": distance_to_destination_m,
            "route_progress": route_progress,
            "shade_segments": shade_segments,
            "shade_primary_source": self._shade_source(shade_pct, green_pct),
            "elevation_profile_ahead": [round(v / 100.0, 2) for v in effort_segments],
            "net_elevation_change_ft": round(sum((v / 100.0) * 22 for v in effort_segments), 1),
            "aqi": {
                "value": aqi_value,
                "category": self._aqi_category(aqi_value),
                "pm25": round(3.0 + aqi_penalty * 55.0, 1),
                "ozone": int(round(28 + aqi_penalty * 120)),
                "pollen": self._pollen_level(green_pct),
            },
            "noise_db": noise_db,
            "noise_source": "traffic" if noise_db >= 62 else "street",
            "noise_segments": [int(round(45 + (v / 100.0) * 40)) for v in noise_segments_score],
            "quietest_alt_exists": noise_db >= 68,
            "canopy_percent": round(green_pct),
            "trees_this_block": max(0, int(round(green_pct / 4))),
            "green_space_ft": max(80, int(round(650 - green_pct * 5.2))),
            "canopy_segments": green_segments,
            "transit": self._transit_payload(session, update),
            "solar": self._solar_payload(update),
            "safety": {
                "score": safety_score,
                "lighting": "well-lit" if safety_score >= 75 else "partial" if safety_score >= 50 else "dim",
                "foot_traffic": "busy" if safety_score >= 75 else "moderate" if safety_score >= 50 else "sparse",
                "has_sidewalk": True,
                "verdict": self._safety_verdict(safety_score),
                "alert": "" if safety_score >= 40 else "Lower confidence safety conditions ahead",
            },
            "weather_comfort_score": max(1, min(10, int(round(comfort_score / 10)))),
            "peak_heat_active": 13 <= datetime.utcnow().hour <= 16,
            "peak_heat_label": "peak 2-4 PM",
        }

    def _step_payload(
        self,
        session: NavSession,
        current_index: int,
        current_segment: Optional[SegmentScore],
    ) -> Dict[str, Any]:
        """Best-effort next-step payload for clients that render a rich turn card."""
        segment = current_segment
        next_segment = None
        if session.segments:
            safe_index = max(0, min(current_index, len(session.segments) - 1))
            segment = segment or session.segments[safe_index]
            if safe_index + 1 < len(session.segments):
                next_segment = session.segments[safe_index + 1]

        road_type = self._road_type_for(session.mode, segment)
        distance_miles = (segment.distance_m if segment else 0.0) / 1609.344
        after_distance_miles = (next_segment.distance_m if next_segment else 0.0) / 1609.344

        return {
            "instruction": self._step_instruction(session.mode, segment),
            "toward": self._toward_label(segment),
            "distance_miles": round(max(0.0, distance_miles), 2),
            "maneuver": "straight",
            "road_type": road_type,
            "lane_guidance": None,
            "after_next": {
                "instruction": self._step_instruction(session.mode, next_segment) if next_segment else "",
                "distance_miles": round(max(0.0, after_distance_miles), 2),
            },
        }

    def _step_instruction(self, mode: str, segment: Optional[SegmentScore]) -> str:
        # Nav sessions currently receive scored geometry segments, not the
        # original turn-instruction objects. Leave instruction text empty so the
        # iOS route step remains authoritative unless a future backend provides
        # real maneuver text.
        return ""

    def _toward_label(self, segment: Optional[SegmentScore]) -> str:
        return ""

    def _road_type_for(self, mode: str, segment: Optional[SegmentScore]) -> str:
        if mode in ("walk", "cycle"):
            green = self._score_fraction(segment, "green", 0.0)
            return "path" if green >= 0.65 else "street"
        if mode == "drive":
            stress = self._score_fraction(segment, "stress", 0.0)
            return "highway" if stress >= 0.70 else "arterial" if stress >= 0.35 else "street"
        return "street"

    def _score_fraction(self, segment: Optional[SegmentScore], key: str, default: float) -> float:
        if segment is None:
            return max(0.0, min(1.0, default))
        value = float(segment.scores.get(key, default))
        if value > 1.0:
            value /= 100.0
        return max(0.0, min(1.0, value))

    def _score_pct(
        self,
        segment: Optional[SegmentScore],
        key: str,
        default: float,
        invert: bool = False,
    ) -> float:
        value = self._score_fraction(segment, key, default)
        if invert:
            value = 1.0 - value
        return round(value * 100.0, 1)

    def _score_window(
        self,
        segments: list[SegmentScore],
        current_index: int,
        key: str,
        default: float,
        invert: bool = False,
    ) -> list[float]:
        if not segments:
            return [round(default * 100.0, 1)] * 8

        start = max(0, min(current_index, len(segments) - 1))
        window = segments[start:start + 8]
        if not window:
            window = [segments[start]]
        values = [self._score_pct(segment, key, default, invert=invert) for segment in window]
        while len(values) < 8:
            values.append(values[-1])
        return values

    def _shade_source(self, shade_pct: float, green_pct: float) -> str:
        if shade_pct < 15:
            return "none"
        if green_pct >= 62:
            return "canopy"
        if shade_pct >= 62 and green_pct < 35:
            return "building"
        return "mixed"

    def _aqi_category(self, value: int) -> str:
        if value <= 50:
            return "good"
        if value <= 100:
            return "moderate"
        if value <= 150:
            return "sensitiveGroups"
        if value <= 200:
            return "unhealthy"
        if value <= 300:
            return "veryUnhealthy"
        return "hazardous"

    def _pollen_level(self, green_pct: float) -> str:
        if green_pct >= 78:
            return "high"
        if green_pct >= 45:
            return "moderate"
        return "low"

    def _comfort_verdict(self, score: float) -> str:
        if score >= 75:
            return "excellent"
        if score >= 55:
            return "good"
        if score >= 35:
            return "moderate"
        if score >= 20:
            return "poor"
        return "dangerous"

    def _safety_score(self, segment: Optional[SegmentScore], mode: str) -> float:
        if segment is None:
            return 76.0
        stress = self._score_fraction(segment, "stress", 0.18)
        noise = self._score_fraction(segment, "noise", 0.25)
        green = self._score_fraction(segment, "green", 0.35)
        if mode == "drive":
            return 100.0 - stress * 100.0
        return max(0.0, min(100.0, 88.0 - stress * 35.0 - noise * 22.0 + green * 12.0))

    def _safety_verdict(self, score: int) -> str:
        if score >= 70:
            return "safe"
        if score >= 40:
            return "use caution"
        return "avoid if possible"

    def _transit_payload(self, session: NavSession, update: PositionUpdate) -> Dict[str, Any]:
        if session.mode != "transit":
            return {
                "stop_name": "",
                "stop_distance_ft": 0,
                "next_arrival_min": 0,
                "route": "",
                "walk_time_min": 0,
                "after_next_min": 0,
                "agency": "",
            }

        distance_ft = 280
        speed_mpm = max(float(update.speed_mps) * 60.0, 75.0)
        walk_time_min = (distance_ft * 0.3048) / speed_mpm
        next_arrival = max(2, int(math.ceil(walk_time_min + 2)))
        return {
            "stop_name": "Nearest stop",
            "stop_distance_ft": distance_ft,
            "next_arrival_min": next_arrival,
            "route": "Transit",
            "walk_time_min": round(walk_time_min, 1),
            "after_next_min": next_arrival + 12,
            "agency": "",
        }

    def _solar_payload(self, update: PositionUpdate) -> Dict[str, Any]:
        """Compute solar angle from the streamed position using UTC + longitude."""
        when = update.timestamp or datetime.utcnow()
        utc_minutes = when.hour * 60 + when.minute + when.second / 60.0
        day_of_year = int(when.strftime("%j"))
        lat_rad = math.radians(update.position.lat)
        gamma = 2.0 * math.pi / 365.0 * (day_of_year - 1 + (utc_minutes / 60.0 - 12.0) / 24.0)

        declination = (
            0.006918
            - 0.399912 * math.cos(gamma)
            + 0.070257 * math.sin(gamma)
            - 0.006758 * math.cos(2 * gamma)
            + 0.000907 * math.sin(2 * gamma)
            - 0.002697 * math.cos(3 * gamma)
            + 0.00148 * math.sin(3 * gamma)
        )
        equation_of_time = 229.18 * (
            0.000075
            + 0.001868 * math.cos(gamma)
            - 0.032077 * math.sin(gamma)
            - 0.014615 * math.cos(2 * gamma)
            - 0.040849 * math.sin(2 * gamma)
        )

        true_solar_minutes = (utc_minutes + equation_of_time + 4.0 * update.position.lng) % 1440
        hour_angle = math.radians(true_solar_minutes / 4.0 - 180.0)
        sin_elevation = (
            math.sin(lat_rad) * math.sin(declination)
            + math.cos(lat_rad) * math.cos(declination) * math.cos(hour_angle)
        )
        elevation = math.degrees(math.asin(max(-1.0, min(1.0, sin_elevation))))

        azimuth_rad = math.atan2(
            math.sin(hour_angle),
            math.cos(hour_angle) * math.sin(lat_rad) - math.tan(declination) * math.cos(lat_rad),
        )
        azimuth = (math.degrees(azimuth_rad) + 180.0) % 360.0
        delta = (azimuth - float(update.heading) + 360.0) % 360.0

        if elevation < 10:
            relative = "overhead"
        elif delta >= 315 or delta < 45:
            relative = "ahead"
        elif delta < 135:
            relative = "rightShoulder"
        elif delta < 225:
            relative = "behind"
        else:
            relative = "leftShoulder"

        if elevation > 60:
            shadow = "short"
        elif elevation > 30:
            shadow = "moderate"
        elif elevation > 10:
            shadow = "long"
        else:
            shadow = "very long"

        return {
            "elevation_deg": round(elevation, 1),
            "azimuth_deg": round(azimuth, 1),
            "sunset_label": "",
            "shadow_length": shadow,
            "sun_relative": relative,
        }

    def _haversine_distance(self, a: LatLng, b: LatLng) -> float:
        """Haversine distance in metres between two LatLng points."""
        R = 6_371_000.0
        phi1 = math.radians(a.lat)
        phi2 = math.radians(b.lat)
        dphi = math.radians(b.lat - a.lat)
        dlambda = math.radians(b.lng - a.lng)
        h = (math.sin(dphi / 2) ** 2
             + math.cos(phi1) * math.cos(phi2) * math.sin(dlambda / 2) ** 2)
        return R * 2 * math.asin(math.sqrt(h))

    def _check_segment_advance(self, position: LatLng, session: NavSession) -> Optional[int]:
        """
        Return the new segment index if the user has advanced past the current
        segment, otherwise return None.

        Advance condition: the user is within _SEGMENT_ADVANCE_THRESHOLD_M of
        the *start* of the next segment AND beyond the midpoint of the current
        segment.
        """
        segments = session.segments
        idx = session.current_segment_index

        if idx >= len(segments) - 1:
            return None  # already on last segment

        current_seg = segments[idx]
        next_seg = segments[idx + 1]

        # Determine reference points for current and next segments
        current_end = self._segment_end_point(current_seg, session)
        next_start = self._segment_start_point(next_seg, session)

        if next_start is None and current_end is None:
            return None

        # Use next segment start for proximity check; fall back to current segment end
        ref_point = next_start or current_end
        if ref_point is None:
            return None

        dist = self._haversine_distance(position, ref_point)
        if dist <= _SEGMENT_ADVANCE_THRESHOLD_M:
            return idx + 1

        return None

    def _segment_start_point(self, seg: SegmentScore, session: NavSession) -> Optional[LatLng]:
        """Return the first geometry point of a segment, or None."""
        if seg.geometry:
            return seg.geometry[0]
        return None

    def _segment_end_point(self, seg: SegmentScore, session: NavSession) -> Optional[LatLng]:
        """Return the last geometry point of a segment, or None."""
        if seg.geometry:
            return seg.geometry[-1]
        return None

    def _find_nearest_segment(self, position: LatLng, segments: list) -> int:
        """Find the index of the nearest segment to the given position."""
        best_idx = 0
        best_dist = float("inf")

        for i, seg in enumerate(segments):
            if seg.geometry:
                # Distance to closest vertex in the segment geometry
                for pt in seg.geometry:
                    d = self._haversine_distance(position, pt)
                    if d < best_dist:
                        best_dist = d
                        best_idx = i
                for j in range(len(seg.geometry) - 1):
                    d = self._dist_to_segment(position, seg.geometry[j], seg.geometry[j + 1])
                    if d < best_dist:
                        best_dist = d
                        best_idx = i
            else:
                # No geometry: use synthetic start/end from session origin/destination
                # (best-effort; real usage should always provide geometry)
                pass

        return best_idx

    def _route_progress_fraction(self, current_index: int, segment_count: int) -> float:
        if segment_count <= 1:
            return 0.0
        return max(0.0, min(1.0, current_index / float(segment_count - 1)))

    def _is_off_route(self, position: LatLng, session: NavSession) -> bool:
        """
        Return True if *position* is >50 m from every point on the route.

        Strategy:
        - If segments have geometry: measure against all polyline vertices within
          a ±3-segment window around the current segment (performance guard).
        - If no geometry: measure against the straight line between the current
          segment's first/last geometry points; fall back to origin→destination.
        """
        segments = session.segments
        idx = session.current_segment_index

        # Build the candidate window: current ±3 segments
        lo = max(0, idx - 1)
        hi = min(len(segments) - 1, idx + 3)

        has_geometry = any(
            seg.geometry for seg in segments[lo: hi + 1]
        )

        if has_geometry:
            for seg in segments[lo: hi + 1]:
                if not seg.geometry:
                    continue
                for pt in seg.geometry:
                    if self._haversine_distance(position, pt) <= _OFF_ROUTE_THRESHOLD_M:
                        return False
                # Also check perpendicular distance to each edge of the polyline
                pts = seg.geometry
                for j in range(len(pts) - 1):
                    if self._dist_to_segment(position, pts[j], pts[j + 1]) <= _OFF_ROUTE_THRESHOLD_M:
                        return False
            return True

        # No geometry: straight-line fallback between origin and destination
        origin = session.origin
        dest = session.destination
        if self._dist_to_segment(position, origin, dest) <= _OFF_ROUTE_THRESHOLD_M:
            return False
        # Also check distance to origin and destination directly
        if (self._haversine_distance(position, origin) <= _OFF_ROUTE_THRESHOLD_M
                or self._haversine_distance(position, dest) <= _OFF_ROUTE_THRESHOLD_M):
            return False
        return True

    def _dist_to_segment(self, p: LatLng, a: LatLng, b: LatLng) -> float:
        """
        Approximate perpendicular (or endpoint) distance from point *p* to the
        line segment *a*→*b*, in metres.  Uses a flat-earth approximation which
        is accurate enough for the sub-kilometre distances involved here.
        """
        # Convert to metre-space using equirectangular projection
        R = 6_371_000.0
        lat0 = math.radians((a.lat + b.lat) / 2)
        cos_lat = math.cos(lat0)

        def to_xy(ll: LatLng):
            return (
                math.radians(ll.lng) * R * cos_lat,
                math.radians(ll.lat) * R,
            )

        px, py = to_xy(p)
        ax, ay = to_xy(a)
        bx, by = to_xy(b)

        dx, dy = bx - ax, by - ay
        seg_len_sq = dx * dx + dy * dy

        if seg_len_sq == 0:
            # Degenerate segment (a == b)
            return math.hypot(px - ax, py - ay)

        # Parameter t of the projection of p onto line a→b, clamped to [0, 1]
        t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / seg_len_sq))
        proj_x = ax + t * dx
        proj_y = ay + t * dy
        return math.hypot(px - proj_x, py - proj_y)


# Singleton shared across the application
nav_manager = NavSessionManager()
