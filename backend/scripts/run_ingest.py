"""Run full spatial data ingest for one or all cities.

Usage:
  python -m backend.scripts.run_ingest --city atlanta
  python -m backend.scripts.run_ingest --city all
  python -m backend.scripts.run_ingest --city atlanta --data-type parks
  python -m backend.scripts.run_ingest --city atlanta --data-type ways
  python -m backend.scripts.run_ingest --city atlanta --data-type buildings
  python -m backend.scripts.run_ingest --city atlanta --data-type trees
  python -m backend.scripts.run_ingest --city atlanta --data-type waterways
  python -m backend.scripts.run_ingest --city atlanta --data-type heritage
  python -m backend.scripts.run_ingest --city atlanta --data-type pois
  python -m backend.scripts.run_ingest --city atlanta --data-type canopy --nlcd /path/to/nlcd.tif
"""
from __future__ import annotations

import argparse
import asyncio
import logging
import time
from pathlib import Path

from backend.config.cities import CITIES
from backend.data.ingest.ingest_spatial import ingest_buildings, ingest_data_type

log = logging.getLogger(__name__)

INGEST_ORDER = ["ways", "crossings", "parks", "waterways", "buildings", "trees", "heritage", "pois", "canopy"]


async def _ingest_one(
    city_slug: str,
    data_type: str,
    *,
    nlcd_path: Path | None,
    dry_run: bool,
    optimize: bool,
) -> int:
    if data_type == "canopy":
        if nlcd_path is None:
            import os

            env_path = os.environ.get("NLCD_RASTER_PATH")
            nlcd_path = Path(env_path) if env_path else None
        if nlcd_path is None:
            raise RuntimeError("Canopy ingest requires --nlcd or NLCD_RASTER_PATH")
        from backend.data.ingest.ingest_nlcd import sample_nlcd_raster_to_points

        return await sample_nlcd_raster_to_points(
            nlcd_path,
            city_slug,
            dry_run=dry_run,
        )
    if data_type == "buildings":
        return await ingest_buildings(city_slug, dry_run=dry_run, optimize=optimize)
    return await ingest_data_type(city_slug, data_type, dry_run=dry_run)


async def run(
    city: str,
    data_type: str | None,
    *,
    nlcd_path: Path | None,
    dry_run: bool,
    optimize: bool = True,
) -> dict[tuple[str, str], str]:
    city_slugs = [slug for slug, cfg in CITIES.items() if cfg.enabled] if city == "all" else [city]
    data_types = [data_type] if data_type else INGEST_ORDER
    summary: dict[tuple[str, str], str] = {}

    for city_slug in city_slugs:
        for dtype in data_types:
            started = time.perf_counter()
            try:
                count = await _ingest_one(
                    city_slug,
                    dtype,
                    nlcd_path=nlcd_path,
                    dry_run=dry_run,
                    optimize=optimize,
                )
                elapsed = time.perf_counter() - started
                summary[(city_slug, dtype)] = f"{count} rows in {elapsed:.1f}s"
            except Exception as exc:
                log.exception("%s %s ingest failed: %s", city_slug, dtype, exc)
                summary[(city_slug, dtype)] = "FAILED"
                continue
    return summary


def _print_summary(summary: dict[tuple[str, str], str]) -> None:
    print("\nSpatial ingest summary")
    print("======================")
    for (city_slug, data_type), status in summary.items():
        print(f"{city_slug:12} {data_type:12} {status}")


def main() -> None:
    parser = argparse.ArgumentParser(description="Run BrightMaps spatial ingest")
    parser.add_argument("--city", required=True, choices=["all", *sorted(CITIES)])
    parser.add_argument("--data-type", choices=INGEST_ORDER)
    parser.add_argument("--nlcd", type=Path)
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument(
        "--no-optimize",
        action="store_true",
        help="Debug only: bypass building filters and geometry simplification.",
    )
    args = parser.parse_args()

    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    summary = asyncio.run(
        run(
            args.city,
            args.data_type,
            nlcd_path=args.nlcd,
            dry_run=args.dry_run,
            optimize=not args.no_optimize,
        )
    )
    _print_summary(summary)


if __name__ == "__main__":
    main()
