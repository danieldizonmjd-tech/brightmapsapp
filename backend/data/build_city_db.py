"""PostGIS spatial ingest entrypoint for BrightMaps city data.

Phase 2 treats city spatial data as a fresh PostGIS ingest. This module is kept
as a compatibility CLI wrapper around the new ingest runner.
"""
from __future__ import annotations

import argparse
import asyncio
import logging
from pathlib import Path

from backend.config.cities import CITIES
from backend.scripts.run_ingest import run


def main() -> None:
    parser = argparse.ArgumentParser(description="Ingest BrightMaps city spatial data into PostGIS")
    parser.add_argument("--city", required=True, choices=["all", *sorted(CITIES)])
    parser.add_argument("--data-type", choices=["ways", "parks", "waterways", "buildings", "trees", "heritage", "pois", "canopy"])
    parser.add_argument("--nlcd", type=Path)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    summary = asyncio.run(run(args.city, args.data_type, nlcd_path=args.nlcd, dry_run=args.dry_run))
    for (city, data_type), status in summary.items():
        print(f"{city:12} {data_type:12} {status}")


if __name__ == "__main__":
    main()
