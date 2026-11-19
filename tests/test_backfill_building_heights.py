"""The 4.0m flat default was already baked into ~14.7M of the 22.3M
ingested building rows at ingest time — the improved estimator in Task 5
only affects buildings ingested from now on. This backfill recomputes
height_m for exactly those already-defaulted rows using their own stored
`building` tag column, without touching rows that have a real (non-default)
height. Runs in batches rather than one giant UPDATE, since a single
transaction over ~14.7M rows risks exceeding Supabase's pooled-connection
statement timeout and holds locks far longer than necessary. Uses a fake
in-memory session, not the real database, so it's cheap to run in CI and
doesn't depend on Supabase connectivity.
"""
from __future__ import annotations

import asyncio
from contextlib import asynccontextmanager
from unittest.mock import AsyncMock, MagicMock, patch

from backend.scripts.backfill_building_heights import backfill_building_heights


def _session_with_rowcounts(rowcounts: list[int]) -> MagicMock:
    session = MagicMock()
    results = []
    for count in rowcounts:
        result = MagicMock()
        result.rowcount = count
        results.append(result)
    session.execute = AsyncMock(side_effect=results)
    session.commit = AsyncMock()
    return session


def test_backfill_stops_after_a_single_empty_batch():
    session = _session_with_rowcounts([42, 0])

    @asynccontextmanager
    async def session_cm():
        yield session

    with patch("backend.scripts.backfill_building_heights.AsyncSessionLocal", side_effect=session_cm):
        updated = asyncio.run(backfill_building_heights())

    assert updated == 42
    assert session.execute.await_count == 2
    sql_text = str(session.execute.await_args_list[0].args[0])
    assert "WHERE id IN (" in sql_text
    assert "WHERE height_m = 4.0" in sql_text
    assert "LIMIT" in sql_text
    assert "WHEN building = 'house' THEN 6.0" in sql_text
    assert "WHEN building = 'apartments' THEN 12.0" in sql_text
    assert session.commit.await_count == 2


def test_backfill_sums_across_multiple_nonempty_batches():
    session = _session_with_rowcounts([50_000, 50_000, 3_412, 0])

    @asynccontextmanager
    async def session_cm():
        yield session

    with patch("backend.scripts.backfill_building_heights.AsyncSessionLocal", side_effect=session_cm):
        updated = asyncio.run(backfill_building_heights())

    assert updated == 103_412
    assert session.execute.await_count == 4
    assert session.commit.await_count == 4


def test_backfill_respects_custom_batch_size():
    session = _session_with_rowcounts([10, 0])

    @asynccontextmanager
    async def session_cm():
        yield session

    with patch("backend.scripts.backfill_building_heights.AsyncSessionLocal", side_effect=session_cm):
        updated = asyncio.run(backfill_building_heights(batch_size=10))

    assert updated == 10
    sql_text = str(session.execute.await_args_list[0].args[0])
    assert "LIMIT 10" in sql_text
