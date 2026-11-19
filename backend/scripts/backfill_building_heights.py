"""One-time backfill: recompute height_m for buildings that were ingested
with the old flat 4.0m fallback, using their already-stored `building` OSM
tag and the improved per-type height estimator. This is a data-only UPDATE
— it does not re-fetch anything from OSM, since the `building` tag value is
already stored per row (see ingest_spatial.py).

Only rows at exactly the old default value (4.0) are touched. A real OSM
height tag being precisely 4.0m is vanishingly rare in practice, and this
matches the exact 14.7M-row population measured before this fix.

Runs in batches (default 50,000 rows/statement, one commit per batch)
rather than a single UPDATE over all ~14.7M rows — Supabase's pooled
connections have a statement timeout well under what one giant transaction
would need, and shorter transactions hold locks on the buildings table for
far less time.

Run: python -m backend.scripts.backfill_building_heights
See: docs/superpowers/specs/2026-07-28-shade-engine-time-of-day-accuracy-design.md
"""
from __future__ import annotations

import asyncio

from sqlalchemy import text

from backend.data.ingest.ingest_spatial import (
    BUILDING_TYPE_HEIGHT_ESTIMATES_M,
    DEFAULT_BUILDING_HEIGHT_M,
)
from backend.db import AsyncSessionLocal

OLD_FLAT_DEFAULT_HEIGHT_M = 4.0
DEFAULT_BATCH_SIZE = 50_000


def _build_update_sql(batch_size: int) -> str:
    when_clauses = "\n".join(
        f"        WHEN building = '{tag}' THEN {height}"
        for tag, height in BUILDING_TYPE_HEIGHT_ESTIMATES_M.items()
    )
    return f"""
    UPDATE buildings
    SET height_m = CASE
{when_clauses}
        ELSE {DEFAULT_BUILDING_HEIGHT_M}
    END
    WHERE id IN (
        SELECT id FROM buildings
        WHERE height_m = {OLD_FLAT_DEFAULT_HEIGHT_M}
        LIMIT {batch_size}
    )
    """


async def backfill_building_heights(batch_size: int = DEFAULT_BATCH_SIZE) -> int:
    sql = _build_update_sql(batch_size)
    total_updated = 0
    async with AsyncSessionLocal() as session:
        while True:
            result = await session.execute(text(sql))
            await session.commit()
            if result.rowcount == 0:
                break
            total_updated += result.rowcount
    return total_updated


async def main() -> None:
    updated = await backfill_building_heights()
    print(f"Backfilled height_m for {updated} buildings.")


if __name__ == "__main__":
    asyncio.run(main())
