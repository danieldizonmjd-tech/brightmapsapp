"""
RerouteEngine — background reroute monitoring per active NavSession.

Two triggers:
  - Environmental improvement (every 60 s): re-score remaining segments,
    compare against OSRM alternatives, propose if delta ≥ threshold.
  - Deviation (immediate): user strayed > 50 m from route; force recalculate.
"""
from __future__ import annotations

import asyncio
import logging
import uuid
from typing import List, Optional, Tuple

from pydantic import BaseModel, Field

logger = logging.getLogger(__name__)


class RerouteProposal(BaseModel):
    proposal_id: str = Field(default_factory=lambda: str(uuid.uuid4()))
    trigger: str  # "environmental_improvement" | "deviation" | "alert"
    original_remaining_score: float
    proposed_score: float
    score_delta: float
    time_delta_s: int
    segments: List[dict] = []  # new SegmentScore dicts
    summary: str


class RerouteEngine:
    """
    Runs as a background async task per active session.

    Every 60 s: re-scores remaining route, queries alternatives,
    broadcasts ``reroute_available`` if improvement > threshold.

    On deviation: broadcasts ``reroute_forced`` with recalculated route.
    """

    REROUTE_SCORE_THRESHOLD = 10.0   # min score improvement to propose reroute
    DEVIATION_DISTANCE_M = 50.0      # metres off-route to trigger forced reroute
    REROUTE_INTERVAL_S = 60          # seconds between environmental checks

    def __init__(self, nav_manager, alert_engine) -> None:
        self.nav_manager = nav_manager
        self.alert_engine = alert_engine
        self._tasks: dict = {}  # session_id → asyncio.Task

    # ── Session lifecycle ─────────────────────────────────────────────────

    def start_session_monitor(self, session_id: str) -> None:
        """Start background reroute monitoring for a session."""
        task = asyncio.create_task(self._monitor_loop(session_id))
        self._tasks[session_id] = task

    def stop_session_monitor(self, session_id: str) -> None:
        if session_id in self._tasks:
            self._tasks[session_id].cancel()
            del self._tasks[session_id]

    # ── Background loop ───────────────────────────────────────────────────

    async def _monitor_loop(self, session_id: str) -> None:
        """Periodic loop: every 60 s check for a better environmental route."""
        while True:
            try:
                await asyncio.sleep(self.REROUTE_INTERVAL_S)
                session = await self.nav_manager.get_session(session_id)
                if not session or not session.is_active or session.completed:
                    break

                proposal = await self._check_environmental_reroute(session)
                if proposal:
                    from .nav_models import NavUpdate

                    update = NavUpdate(
                        type="reroute_available",
                        session_id=session_id,
                        payload={"proposal": proposal.model_dump()},
                    )
                    await self.nav_manager.broadcast(session_id, update)

            except asyncio.CancelledError:
                break
            except Exception as e:
                logger.error(f"Reroute monitor error for {session_id}: {e}")

    # ── Environmental reroute check ───────────────────────────────────────

    async def _check_environmental_reroute(
        self, session
    ) -> Optional[RerouteProposal]:
        """
        Re-score remaining segments with current sun angle + conditions.
        Compares against OSRM alternatives for the remaining leg.
        Returns a RerouteProposal if improvement ≥ REROUTE_SCORE_THRESHOLD.
        """
        remaining = session.segments[session.current_segment_index :]
        if not remaining:
            return None

        original_score = self._compute_route_comfort(
            remaining, session.preferences, session.mode
        )

        if session.current_position:
            alternatives = await self._fetch_osrm_alternatives(
                session.current_position, session.destination, session.mode
            )
            for alt_segments, _duration_s in alternatives:
                alt_score = self._compute_route_comfort(
                    alt_segments, session.preferences, session.mode
                )
                delta = alt_score - original_score
                if delta >= self.REROUTE_SCORE_THRESHOLD:
                    time_delta = int(
                        sum(s.duration_s for s in alt_segments)
                        - sum(s.duration_s for s in remaining)
                    )
                    summary = self._build_summary(
                        original_score, alt_score, time_delta, alt_segments, session.mode
                    )
                    return RerouteProposal(
                        trigger="environmental_improvement",
                        original_remaining_score=original_score,
                        proposed_score=alt_score,
                        score_delta=delta,
                        time_delta_s=time_delta,
                        segments=[s.model_dump() for s in alt_segments],
                        summary=summary,
                    )
        return None

    # ── Deviation handler ─────────────────────────────────────────────────

    async def handle_deviation(
        self, session, new_position
    ) -> Optional[RerouteProposal]:
        """Called immediately when a reroute_forced event is needed."""
        alternatives = await self._fetch_osrm_alternatives(
            new_position, session.destination, session.mode
        )
        if alternatives:
            segments, _duration_s = alternatives[0]
            score = self._compute_route_comfort(
                segments, session.preferences, session.mode
            )
            return RerouteProposal(
                trigger="deviation",
                original_remaining_score=session.current_comfort_score,
                proposed_score=score,
                score_delta=score - session.current_comfort_score,
                time_delta_s=0,
                segments=[s.model_dump() for s in segments],
                summary="Recalculating route from current position…",
            )
        return None

    # ── OSRM integration ──────────────────────────────────────────────────

    async def _fetch_osrm_alternatives(
        self, origin, destination, mode: str
    ) -> List[Tuple]:
        """
        Query OSRM for up to 2 alternative routes for the remaining leg.
        Returns list of (segments, total_duration_s) tuples.
        Falls back to empty list if OSRM is unreachable.
        """
        try:
            import httpx

            profile = {
                "walk": "foot",
                "drive": "car",
                "cycle": "bicycle",
                "transit": "foot",
            }.get(mode, "foot")
            url = (
                f"http://router.project-osrm.org/route/v1/{profile}/"
                f"{origin.lng},{origin.lat};{destination.lng},{destination.lat}"
                f"?alternatives=true&steps=true&overview=full&geometries=geojson"
            )
            async with httpx.AsyncClient(timeout=8.0) as client:
                resp = await client.get(url)
                if resp.status_code != 200:
                    return []
                data = resp.json()
                results = []
                for route in data.get("routes", [])[:2]:
                    segments = self._parse_osrm_route(route, mode)
                    duration = route.get("duration", 0)
                    results.append((segments, duration))
                return results
        except Exception as e:
            logger.warning(f"OSRM alternatives fetch failed: {e}")
            return []

    def _parse_osrm_route(self, route_data: dict, mode: str) -> list:
        """Convert OSRM route legs/steps into SegmentScore objects.

        Previously this discarded OSRM's own maneuver/street data entirely,
        shipping every rerouted segment with a blank instruction and no
        geometry — a user who deviated off-route and got auto-rerouted would
        see a route line with zero turn-by-turn guidance for the rest of
        their walk. `_osrm_instruction` (backend/routing.py) already builds
        real human-readable text from OSRM's maneuver type/modifier/street
        name for the initial route computation; reused here so a reroute
        gets the same real guidance instead of silence.

        The environmental/comfort scores are still neutral placeholders
        (0.5) — OSRM has no shade/AQI/noise data, and computing real values
        for an arbitrary ad-hoc reroute path would need the full shade
        pipeline. Flagged here rather than left undocumented.
        """
        from backend.routing import _osrm_instruction
        from .nav_models import LatLng, SegmentScore

        segments = []
        step_counter = 0  # global counter across all legs to ensure unique IDs
        for leg in route_data.get("legs", []):
            for step in leg.get("steps", []):
                maneuver = step.get("maneuver") or {}
                street = step.get("name") or ""
                instruction = _osrm_instruction(
                    maneuver.get("type") or "continue",
                    maneuver.get("modifier") or "",
                    street,
                )
                coords = ((step.get("geometry") or {}).get("coordinates")) or []
                geometry = [LatLng(lat=c[1], lng=c[0]) for c in coords if len(c) >= 2] or None
                seg = SegmentScore(
                    segment_id=f"reroute_{step_counter}",
                    distance_m=step.get("distance", 0),
                    duration_s=step.get("duration", 0),
                    scores={"shade": 0.5, "aqi": 0.5, "noise": 0.5, "green": 0.5},
                    dominant_score="shade",
                    geometry=geometry,
                    instruction=instruction,
                )
                segments.append(seg)
                step_counter += 1
        return segments

    # ── Scoring helpers ───────────────────────────────────────────────────

    def _compute_route_comfort(
        self, segments: list, preferences, mode: str
    ) -> float:
        """Distance-weighted average comfort score (0–100) for a segment list."""
        if not segments:
            return 0.0
        total_dist = sum(s.distance_m for s in segments)
        if total_dist == 0:
            return 0.0
        weighted_sum = sum(
            self.alert_engine.compute_comfort_score(s, preferences, mode) * s.distance_m
            for s in segments
        )
        return weighted_sum / total_dist

    def _build_summary(
        self,
        orig_score: float,
        new_score: float,
        time_delta: int,
        segments: list,
        mode: str,
    ) -> str:
        """Human-readable summary for a reroute proposal."""
        delta = int(new_score - orig_score)
        if time_delta > 0:
            time_str = f"+{time_delta // 60} min"
        elif time_delta < 0:
            time_str = f"{abs(time_delta) // 60} min faster"
        else:
            time_str = "same time"

        if mode in ("walk", "cycle") and segments:
            shade_avg = (
                sum(s.scores.get("shade", 0.0) for s in segments) / len(segments)
            )
            if shade_avg > 0.7:
                return f"Shaded route, {time_str}, +{delta} comfort"

        if segments:
            aqi_avg = (
                sum(s.scores.get("aqi", 0.0) for s in segments) / len(segments)
            )
            if aqi_avg < 0.3:
                return f"Cleaner air route, {time_str}, +{delta} comfort"

        return f"More comfortable route, {time_str}, +{delta} comfort score"


# Module-level singleton — imported by navigation.py
from .nav_session_manager import nav_manager as _nav_manager  # noqa: E402
from .comfort_alerts import alert_engine as _alert_engine      # noqa: E402

reroute_engine = RerouteEngine(_nav_manager, _alert_engine)
