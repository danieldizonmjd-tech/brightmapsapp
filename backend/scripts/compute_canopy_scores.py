"""Precompute per-way canopy scores from NLCD canopy points.

This is an offline/background ingest step. It stores one avg_canopy_pct value
per osm_ways row so runtime endpoints do not join every visible way against the
multi-million-row canopy_grid table.
"""
from __future__ import annotations

import argparse
import asyncio
import logging
import sys
from pathlib import Path

import psycopg2
from sqlalchemy import text

if __package__ is None or __package__ == "":
    sys.path.append(str(Path(__file__).resolve().parents[2]))

from backend.config.cities import CITIES, enabled_cities  # noqa: E402
from backend.db import AsyncSessionLocal, engine  # noqa: E402

log = logging.getLogger("brightmaps.compute_canopy_scores")

DEFAULT_BATCH_SIZE = 10_000
DEFAULT_RADIUS_M = 20.0
DEFAULT_STATEMENT_TIMEOUT_MS = 120_000

SCHEMA_SQL = (
    "ALTER TABLE osm_ways ADD COLUMN IF NOT EXISTS avg_canopy_pct FLOAT",
    "ALTER TABLE osm_ways ADD COLUMN IF NOT EXISTS canopy_computed_at TIMESTAMPTZ",
    "CREATE INDEX IF NOT EXISTS idx_osm_ways_avg_canopy ON osm_ways (city, avg_canopy_pct)",
)

PROGRESS_SQL = text(
    """
    SELECT
        COUNT(*) AS total_rows,
        COUNT(*) FILTER (WHERE avg_canopy_pct IS NOT NULL) AS computed_rows,
        COUNT(*) FILTER (WHERE avg_canopy_pct IS NULL) AS remaining_rows
    FROM osm_ways
    WHERE city = :city
    """
)

BATCH_SQL = text(
    """
    WITH target AS MATERIALIZED (
        SELECT id, city, geom
        FROM osm_ways
        WHERE city = :city
          AND avg_canopy_pct IS NULL
        ORDER BY id
        LIMIT :batch_size
    ),
    scored AS (
        SELECT
            t.id,
            COALESCE(AVG(cg.tcc_percent)::float, 0.0) AS avg_canopy_pct
        FROM target t
        LEFT JOIN canopy_grid cg
          ON cg.city = t.city
         AND cg.tcc_percent BETWEEN 0 AND 100
         AND cg.geom && ST_Expand(t.geom, :radius_deg)
         AND ST_DWithin(cg.geom, t.geom, :radius_deg)
        GROUP BY t.id
    )
    UPDATE osm_ways w
    SET
        avg_canopy_pct = scored.avg_canopy_pct,
        canopy_computed_at = NOW()
    FROM scored
    WHERE w.id = scored.id
    RETURNING w.id
    """
)


def _compute_batch_sync(city: str, batch_size: int, radius_m: float) -> int:
    import os
    conn = psycopg2.connect(os.environ["DATABASE_DIRECT_URL"])
    conn.autocommit = False
    try:
        with conn.cursor() as cur:
            cur.execute("SET statement_timeout = 0")
            cur.execute("""
                WITH target AS MATERIALIZED (
                    SELECT id, city, geom
                    FROM osm_ways
                    WHERE city = %s
                      AND avg_canopy_pct IS NULL
                    ORDER BY id
                    LIMIT %s
                ),
                scored AS (
                    SELECT
                        t.id,
                        COALESCE(AVG(cg.tcc_percent)::float, 0.0) AS avg_canopy_pct
                    FROM target t
                    LEFT JOIN canopy_grid cg
                      ON cg.city = t.city
                     AND cg.tcc_percent BETWEEN 0 AND 100
                     AND cg.geom && ST_Expand(t.geom, %s)
                     AND ST_DWithin(cg.geom, t.geom, %s)
                    GROUP BY t.id
                )
                UPDATE osm_ways w
                SET
                    avg_canopy_pct = scored.avg_canopy_pct,
                    canopy_computed_at = NOW()
                FROM scored
                WHERE w.id = scored.id
                RETURNING w.id
            """, (city, batch_size,
                  _radius_degrees(radius_m),
                  _radius_degrees(radius_m)))
            rows = cur.fetchall()
            conn.commit()
            return len(rows)
    except Exception:
        conn.rollback()
        raise
    finally:
        conn.close()


def _radius_degrees(radius_m: float) -> float:
    # Runtime only needs a stable per-way canopy estimate. Using geometry keeps
    # the offline batch on the existing GiST index; the scale covers lon/lat
    # distortion across the supported US city bboxes.
    return max(radius_m / 111_320.0 * 1.55, 0.0001)


async def ensure_schema() -> None:
    async with AsyncSessionLocal() as session:
        async with session.begin():
            for statement in SCHEMA_SQL:
                await session.execute(text(statement))


async def progress_for_city(city: str) -> tuple[int, int, int]:
    async with AsyncSessionLocal() as session:
        row = (await session.execute(PROGRESS_SQL, {"city": city})).mappings().one()
        return (
            int(row["total_rows"] or 0),
            int(row["computed_rows"] or 0),
            int(row["remaining_rows"] or 0),
        )


async def compute_batch(
    *,
    city: str,
    batch_size: int,
    radius_m: float,
    statement_timeout_ms: int,  # kept for signature compatibility, ignored — timeout is disabled in sync fn
) -> int:
    loop = asyncio.get_event_loop()
    return await loop.run_in_executor(None, _compute_batch_sync, city, batch_size, radius_m)


async def compute_city(
    *,
    city: str,
    batch_size: int,
    radius_m: float,
    statement_timeout_ms: int,
    max_batches: int | None,
) -> None:
    total, computed, remaining = await progress_for_city(city)
    if total == 0:
        log.info("[%s] no osm_ways rows found", city)
        return

    log.info("[%s] starting: computed=%s remaining=%s total=%s", city, computed, remaining, total)
    batch_index = 0
    while remaining > 0:
        if max_batches is not None and batch_index >= max_batches:
            log.info("[%s] stopped after max_batches=%s with remaining=%s", city, max_batches, remaining)
            return

        updated = await compute_batch(
            city=city,
            batch_size=batch_size,
            radius_m=radius_m,
            statement_timeout_ms=statement_timeout_ms,
        )
        batch_index += 1
        total, computed, remaining = await progress_for_city(city)
        log.info(
            "[%s] batch=%s updated=%s computed=%s remaining=%s total=%s",
            city,
            batch_index,
            updated,
            computed,
            remaining,
            total,
        )
        if updated == 0:
            break

    log.info("[%s] complete: computed=%s total=%s", city, computed, total)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Precompute osm_ways.avg_canopy_pct in resumable batches.")
    parser.add_argument(
        "--city",
        action="append",
        choices=sorted(CITIES.keys()),
        help="City slug to process. Repeat for multiple cities. Defaults to all enabled cities.",
    )
    parser.add_argument("--batch-size", type=int, default=DEFAULT_BATCH_SIZE)
    parser.add_argument("--radius-m", type=float, default=DEFAULT_RADIUS_M)
    parser.add_argument("--statement-timeout-ms", type=int, default=DEFAULT_STATEMENT_TIMEOUT_MS)
    parser.add_argument("--max-batches", type=int, default=None, help="Optional per-city batch cap for smoke tests.")
    parser.add_argument("--skip-schema", action="store_true", help="Skip idempotent ALTER/CREATE INDEX statements.")
    return parser.parse_args()


async def main() -> None:
    args = parse_args()
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")

    if args.batch_size <= 0:
        raise SystemExit("--batch-size must be positive")
    if args.radius_m <= 0:
        raise SystemExit("--radius-m must be positive")

    if not args.skip_schema:
        await ensure_schema()

    city_slugs = args.city or sorted(enabled_cities().keys())
    try:
        for city in city_slugs:
            await compute_city(
                city=city,
                batch_size=args.batch_size,
                radius_m=args.radius_m,
                statement_timeout_ms=args.statement_timeout_ms,
                max_batches=args.max_batches,
            )
    finally:
        await engine.dispose()


if __name__ == "__main__":
    asyncio.run(main())
