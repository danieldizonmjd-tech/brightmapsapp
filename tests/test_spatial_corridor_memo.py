"""The route-enrichment chain calls fetch_osm_ways_corridor_postgis four
times per candidate with identical args (surface, lighting, traffic, PQS).
The module-level TTL memo must collapse those to a single DB round-trip —
these tests count session.execute invocations against a fake session."""
from __future__ import annotations

import asyncio
from contextlib import asynccontextmanager
from unittest.mock import AsyncMock, MagicMock, patch

import pytest

import backend.spatial_queries as spatial_queries
from backend.spatial_queries import fetch_osm_ways_corridor_postgis

POLYLINE = [[-84.3900, 33.7500], [-84.3810, 33.7500]]


@pytest.fixture(autouse=True)
def _clear_memo():
    spatial_queries._corridor_ways_memo.clear()
    yield
    spatial_queries._corridor_ways_memo.clear()


def _fake_session() -> MagicMock:
    session = MagicMock()
    result = MagicMock()
    result.all.return_value = []
    session.execute = AsyncMock(return_value=result)
    return session


def _patched_session_local(session: MagicMock):
    @asynccontextmanager
    async def session_cm():
        yield session

    return patch.object(spatial_queries, "AsyncSessionLocal", side_effect=session_cm)


def test_identical_calls_hit_the_memo():
    session = _fake_session()
    with _patched_session_local(session):
        async def run():
            first = await fetch_osm_ways_corridor_postgis("atlanta", [POLYLINE], buffer_m=120.0)
            second = await fetch_osm_ways_corridor_postgis("atlanta", [POLYLINE], buffer_m=120.0)
            return first, second

        first, second = asyncio.run(run())

    assert session.execute.await_count == 1
    assert first == second == []


def test_different_buffer_misses_the_memo():
    session = _fake_session()
    with _patched_session_local(session):
        async def run():
            await fetch_osm_ways_corridor_postgis("atlanta", [POLYLINE], buffer_m=120.0)
            await fetch_osm_ways_corridor_postgis("atlanta", [POLYLINE], buffer_m=60.0)

        asyncio.run(run())

    assert session.execute.await_count == 2
