"""Regression test for the elevation "already complete" race in routing.py.

The main route enrichment flow gives elevation a short (~2.5s) timeout and
moves on with a zero-gain/zero-loss placeholder if it doesn't land in time,
marking the route enrichment "complete". `_publish_route_elevation_when_ready`
runs concurrently as a shielded background task on the *same* elevation
fetch and can resolve with real data after that "complete" was published.
It used to discard that real result outright once status was already
"complete", permanently freezing hilly routes at 0ft gain/loss.
"""
import asyncio

import pytest

from backend.routers import routing


@pytest.mark.asyncio
async def test_late_real_elevation_upgrades_completed_placeholder():
    routing._route_enrichment_cache.clear()
    routing._route_envelope_cache.clear()

    route_id = "test-route-late-elevation"
    route = {"polyline": [[-122.4194, 37.7749], [-122.4337, 37.7502]], "distance_m": 3000}

    placeholder_entry = {
        **routing._route_envelope_entry(route, route_id, 0),
        "status": "complete",
        "enrichment_status": "complete",
        "elevation": {"elevations": [0.0, 0.0], "gain": 0.0, "loss": 0.0, "source": "summary_profile"},
        "elevation_status": "pending",
    }
    routing._route_enrichment_cache[route_id] = {
        "status": "complete",
        "route_id": route_id,
        "route": placeholder_entry,
    }
    routing._route_envelope_cache[route_id] = {"entry": dict(placeholder_entry)}

    real_elevation = {
        "source": "google_elevation",
        "elevations": [15.6, 60.4, 98.8, 62.4],
        "min": 15.6,
        "max": 98.8,
        "gain": 84.6,
        "loss": 36.8,
    }

    async def _slow_real_result():
        return real_elevation

    elevation_task = asyncio.create_task(_slow_real_result())

    await routing._publish_route_elevation_when_ready(
        route=route,
        route_id=route_id,
        index=0,
        elevation_task=elevation_task,
    )

    updated = routing._route_enrichment_cache[route_id]
    updated_elevation = updated["route"]["elevation"]
    assert updated_elevation["gain"] == 84.6
    assert updated_elevation["loss"] == 36.8
    assert updated["route"]["elevation_status"] == "complete"
    assert routing._route_envelope_cache[route_id]["entry"]["elevation"]["gain"] == 84.6


@pytest.mark.asyncio
async def test_already_real_completed_elevation_is_not_overwritten():
    """A completed entry that already has real (non-zero) elevation should be
    left alone — this guard exists to avoid clobbering good data, not to
    block every update once "complete" is set."""
    routing._route_enrichment_cache.clear()
    routing._route_envelope_cache.clear()

    route_id = "test-route-already-real"
    route = {"polyline": [[-122.4194, 37.7749], [-122.4337, 37.7502]], "distance_m": 3000}

    real_entry = {
        **routing._route_envelope_entry(route, route_id, 0),
        "status": "complete",
        "enrichment_status": "complete",
        "elevation": {"elevations": [15.6, 60.0], "gain": 50.0, "loss": 20.0, "source": "google_elevation"},
        "elevation_status": "complete",
    }
    routing._route_enrichment_cache[route_id] = {
        "status": "complete",
        "route_id": route_id,
        "route": real_entry,
    }

    async def _different_result():
        return {"source": "open_elevation_fallback", "elevations": [0.0, 0.0], "gain": 0.0, "loss": 0.0}

    elevation_task = asyncio.create_task(_different_result())

    await routing._publish_route_elevation_when_ready(
        route=route,
        route_id=route_id,
        index=0,
        elevation_task=elevation_task,
    )

    updated = routing._route_enrichment_cache[route_id]
    assert updated["route"]["elevation"]["gain"] == 50.0
    assert updated["route"]["elevation"]["loss"] == 20.0


def test_merge_route_entry_keeps_real_elevation_over_stale_placeholder():
    """This is the actual root cause behind elevation staying stuck at 0ft
    even with the late-publish fix in place: the main enrichment flow
    captures its own local `elev` early (~2.5s timeout) and can finish
    several seconds later, writing that entry via `_merge_route_entry`
    against whatever is currently cached. If the late-elevation-publish task
    already wrote real data to the cache in the meantime, the main flow's
    stale placeholder must not be allowed to win just because it was written
    later — `_merge_route_entry` has to prefer real data over a placeholder
    regardless of write order.
    """
    existing_real = {
        "elevation": {"elevations": [15.6, 60.4, 98.8, 62.4], "gain": 84.6, "loss": 36.8, "source": "google_elevation"},
        "elevation_status": "complete",
        "other_field": "from_late_publish",
    }
    incoming_stale_placeholder = {
        "elevation": {"elevations": [0.0, 0.0], "gain": 0.0, "loss": 0.0, "source": "summary_profile"},
        "elevation_status": "complete",
        "other_field": "from_main_flow",
    }

    merged = routing._merge_route_entry(existing_real, incoming_stale_placeholder)

    assert merged["elevation"]["gain"] == 84.6
    assert merged["elevation"]["loss"] == 36.8
    # Non-elevation fields still take the incoming (main flow) values —
    # this is a targeted elevation-only preservation, not a full revert.
    assert merged["other_field"] == "from_main_flow"


def test_merge_route_entry_lets_real_incoming_elevation_win():
    """The common, correct case: incoming has real data — it should simply win,
    same as before."""
    existing_placeholder = {
        "elevation": {"elevations": [0.0, 0.0], "gain": 0.0, "loss": 0.0, "source": "summary_profile"},
    }
    incoming_real = {
        "elevation": {"elevations": [15.6, 60.4], "gain": 84.6, "loss": 36.8, "source": "google_elevation"},
    }

    merged = routing._merge_route_entry(existing_placeholder, incoming_real)

    assert merged["elevation"]["gain"] == 84.6
