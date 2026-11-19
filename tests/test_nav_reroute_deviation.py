"""Regression coverage for the off-route recovery path.

Previously, detecting the user was >50m off-route sent the client a bare
{"position", "reason"} payload with no actual new route. The client set
`state = .rerouting` and had nothing that ever transitioned it back to
`.navigating` — any real-world deviation (an easy 50m: a different
crosswalk, a shortcut, GPS drift) permanently stranded live navigation for
the rest of the session, even though `reroute_engine.handle_deviation`
already existed and computed a real replacement route — it was just never
called from the position-update handler.
"""
from __future__ import annotations

import asyncio
from unittest.mock import AsyncMock, patch

import pytest

from backend.nav_models import LatLng, NavSession, PositionUpdate, RoutePreferences, SegmentScore
from backend.nav_session_manager import NavSessionManager
from backend.reroute_engine import RerouteProposal


def _make_segment(seg_id: str, distance: float = 100.0) -> SegmentScore:
    return SegmentScore(
        segment_id=seg_id,
        distance_m=distance,
        duration_s=60.0,
        scores={"shade": 0.5, "aqi": 0.5, "noise": 0.5, "green": 0.5},
        dominant_score="shade",
        instruction="Continue on route",
    )


def _make_manager_with_session(current_index: int = 1) -> tuple[NavSessionManager, str]:
    manager = NavSessionManager()
    session = NavSession(
        mode="walk",
        origin=LatLng(lat=33.749, lng=-84.388),
        destination=LatLng(lat=33.760, lng=-84.370),
        preferences=RoutePreferences(),
        segments=[_make_segment(f"orig{i}") for i in range(4)],
        current_segment_index=current_index,
    )
    manager._sessions[session.session_id] = session
    return manager, session.session_id


def test_off_route_with_real_alternative_replaces_session_segments_and_sends_proposal():
    manager, session_id = _make_manager_with_session(current_index=1)
    new_segments = [_make_segment("reroute_0", distance=250.0), _make_segment("reroute_1", distance=180.0)]
    proposal = RerouteProposal(
        trigger="deviation",
        original_remaining_score=60.0,
        proposed_score=72.0,
        score_delta=12.0,
        time_delta_s=0,
        segments=[s.model_dump() for s in new_segments],
        summary="Recalculating route from current position…",
    )

    with patch.object(manager, "_is_off_route", return_value=True), \
         patch("backend.reroute_engine.reroute_engine.handle_deviation", new=AsyncMock(return_value=proposal)):
        update = asyncio.run(
            manager.process_position_update(
                PositionUpdate(session_id=session_id, position=LatLng(lat=33.755, lng=-84.380))
            )
        )

    assert update is not None
    assert update.type == "reroute_forced"
    payload_proposal = update.payload.get("proposal")
    assert payload_proposal is not None
    assert len(payload_proposal["segments"]) == 2

    # The session itself must be mutated so subsequent position updates are
    # scored against the NEW path, not silently stuck on the old one.
    session = manager._sessions[session_id]
    assert len(session.segments) == 1 + 2  # kept segment before current_index, plus the 2 new ones
    assert session.segments[0].segment_id == "orig0"
    assert session.segments[1].segment_id == "reroute_0"
    assert session.segments[2].segment_id == "reroute_1"
    assert session.current_segment_index == 1


def test_off_route_with_no_alternative_degrades_honestly_without_crashing():
    manager, session_id = _make_manager_with_session(current_index=0)

    with patch.object(manager, "_is_off_route", return_value=True), \
         patch("backend.reroute_engine.reroute_engine.handle_deviation", new=AsyncMock(return_value=None)):
        update = asyncio.run(
            manager.process_position_update(
                PositionUpdate(session_id=session_id, position=LatLng(lat=33.755, lng=-84.380))
            )
        )

    assert update is not None
    assert update.type == "reroute_forced"
    assert update.payload.get("proposal") is None
    assert "reason" in update.payload
    # Original segments must survive untouched — nothing to replace them with.
    session = manager._sessions[session_id]
    assert len(session.segments) == 4


def test_parse_osrm_route_carries_real_instruction_and_geometry():
    from backend.reroute_engine import reroute_engine

    route_data = {
        "legs": [
            {
                "steps": [
                    {
                        "distance": 120.0,
                        "duration": 90.0,
                        "name": "Peachtree St NE",
                        "maneuver": {"type": "depart", "modifier": ""},
                        "geometry": {"coordinates": [[-84.388, 33.749], [-84.387, 33.750]]},
                    },
                    {
                        "distance": 60.0,
                        "duration": 40.0,
                        "name": "10th St NE",
                        "maneuver": {"type": "turn", "modifier": "left"},
                        "geometry": {"coordinates": [[-84.387, 33.750], [-84.386, 33.751]]},
                    },
                ]
            }
        ]
    }

    segments = reroute_engine._parse_osrm_route(route_data, "walk")

    assert len(segments) == 2
    assert "Peachtree St NE" in segments[0].instruction
    assert segments[0].geometry is not None
    assert segments[0].geometry[0].lat == 33.749
    assert segments[0].geometry[0].lng == -84.388

    assert "left" in segments[1].instruction.lower()
    assert "10th St NE" in segments[1].instruction


def test_low_accuracy_fix_does_not_trigger_false_arrival():
    """A single noisy fix reading <20m from destination shouldn't end
    navigation if its own accuracy radius is wider than that threshold —
    the true position could plausibly still be far away."""
    manager, session_id = _make_manager_with_session(current_index=0)
    session = manager._sessions[session_id]
    # Position genuinely close to the destination...
    near_destination = LatLng(lat=session.destination.lat, lng=session.destination.lng)

    update = asyncio.run(
        manager.process_position_update(
            PositionUpdate(
                session_id=session_id,
                position=near_destination,
                horizontal_accuracy=120.0,  # far worse than the 20m arrival threshold
            )
        )
    )

    assert update is not None
    assert update.type != "arrival"
    assert manager._sessions[session_id].is_active is True


def test_accurate_fix_still_triggers_real_arrival():
    manager, session_id = _make_manager_with_session(current_index=0)
    session = manager._sessions[session_id]
    near_destination = LatLng(lat=session.destination.lat, lng=session.destination.lng)

    update = asyncio.run(
        manager.process_position_update(
            PositionUpdate(session_id=session_id, position=near_destination, horizontal_accuracy=8.0)
        )
    )

    assert update is not None
    assert update.type == "arrival"


def test_missing_accuracy_preserves_old_behavior():
    """Older clients that don't send accuracy at all shouldn't be newly
    blocked from arrival/reroute — no signal to distrust the fix."""
    manager, session_id = _make_manager_with_session(current_index=0)
    session = manager._sessions[session_id]
    near_destination = LatLng(lat=session.destination.lat, lng=session.destination.lng)

    update = asyncio.run(
        manager.process_position_update(
            PositionUpdate(session_id=session_id, position=near_destination)
        )
    )

    assert update is not None
    assert update.type == "arrival"


def test_low_accuracy_fix_does_not_trigger_false_reroute():
    manager, session_id = _make_manager_with_session(current_index=1)

    with patch.object(manager, "_is_off_route", return_value=True):
        update = asyncio.run(
            manager.process_position_update(
                PositionUpdate(
                    session_id=session_id,
                    position=LatLng(lat=33.755, lng=-84.380),
                    horizontal_accuracy=200.0,  # far worse than the 50m off-route threshold
                )
            )
        )

    assert update is not None
    assert update.type != "reroute_forced"
    # Segments must be untouched — no reroute should have been attempted.
    assert len(manager._sessions[session_id].segments) == 4
