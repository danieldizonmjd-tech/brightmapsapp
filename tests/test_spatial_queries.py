"""Bounds-based POI query for the amenities map layer. Mirrors the
DB-mocking pattern established in test_spatial_corridor_memo.py: patch
spatial_queries.AsyncSessionLocal with a fake async-context-managed session
whose execute() returns a canned result."""
from __future__ import annotations

import asyncio
from contextlib import asynccontextmanager
from unittest.mock import AsyncMock, MagicMock, patch

import backend.spatial_queries as spatial_queries
from backend.spatial_queries import fetch_pois_bounds_postgis

BOUNDS = {"south": 33.74, "west": -84.40, "north": 33.76, "east": -84.38}


def _fake_session(rows: list[dict]) -> MagicMock:
    session = MagicMock()
    result = MagicMock()
    result.mappings.return_value.all.return_value = rows
    session.execute = AsyncMock(return_value=result)
    return session


def _patched_session_local(session: MagicMock):
    @asynccontextmanager
    async def session_cm():
        yield session

    return patch.object(spatial_queries, "AsyncSessionLocal", side_effect=session_cm)


def test_fetch_pois_bounds_postgis_returns_rows():
    rows = [
        {"id": 1, "lng": -84.39, "lat": 33.75, "name": "Station Plaza Racks",
         "amenity": "bicycle_parking", "tourism": None, "historic": None, "osm_tags": {}},
    ]
    session = _fake_session(rows)
    with _patched_session_local(session):
        result = asyncio.run(
            fetch_pois_bounds_postgis("atlanta", **BOUNDS)
        )

    assert result == rows
    session.execute.assert_awaited_once()


def test_fetch_pois_bounds_postgis_scopes_query_by_city_and_bounds():
    session = _fake_session([])
    with _patched_session_local(session):
        asyncio.run(fetch_pois_bounds_postgis("atlanta", **BOUNDS, limit=50))

    params = session.execute.await_args.args[1]
    assert params["city"] == "atlanta"
    assert params["south"] == BOUNDS["south"]
    assert params["west"] == BOUNDS["west"]
    assert params["north"] == BOUNDS["north"]
    assert params["east"] == BOUNDS["east"]
    assert params["limit"] == 50


def test_fetch_pois_bounds_postgis_default_limit():
    session = _fake_session([])
    with _patched_session_local(session):
        asyncio.run(fetch_pois_bounds_postgis("atlanta", **BOUNDS))

    params = session.execute.await_args.args[1]
    assert params["limit"] == 200
