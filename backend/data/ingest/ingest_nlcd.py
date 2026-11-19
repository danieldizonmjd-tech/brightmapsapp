"""Ingest NLCD Tree Canopy Cover raster data into PostGIS point samples."""

from __future__ import annotations

import argparse
import asyncio
import json
import logging
from pathlib import Path

import numpy as np
import rasterio
from rasterio.crs import CRS
from rasterio.warp import transform
from sqlalchemy import text

from backend.config.cities import CITIES
from backend.data.ingest.ingest_db import ingest_session

log = logging.getLogger(__name__)

NLCD_ENHANCED_2025_URL = "https://s3-us-west-2.amazonaws.com/mrlc/nlcd_tcc_CONUS_2021_v2021-4.zip"
SAMPLE_STRIDE = 2
MIN_TCC_THRESHOLD = 5
BBox = tuple[float, float, float, float]


def _lon_lat_bbox_bounds(bbox: BBox) -> BBox:
    """Return bbox as min_lon, min_lat, max_lon, max_lat.

    CityConfig stores lon/lat bounds, but bbox values are easy to pass around
    as south/west/north/east in ingest paths. Normalize that shape before
    filtering so valid transformed raster points are not rejected.
    """
    first, second, third, fourth = bbox
    if first > 0 and third > 0 and second < 0 and fourth < 0:
        min_lat, min_lon, max_lat, max_lon = bbox
    else:
        min_lon, min_lat, max_lon, max_lat = bbox
    return (
        min(min_lon, max_lon),
        min(min_lat, max_lat),
        max(min_lon, max_lon),
        max(min_lat, max_lat),
    )


async def _insert_canopy_batch(batch: list[dict[str, object]]) -> int:
    if not batch:
        return 0
    sql = text(
        """
        INSERT INTO canopy_grid (geom, tcc_percent, source, city)
        SELECT
            ST_SetSRID(ST_MakePoint(v.lon, v.lat), 4326),
            v.tcc_percent,
            v.source,
            v.city
        FROM jsonb_to_recordset(CAST(:rows AS jsonb)) AS v(
            lon double precision,
            lat double precision,
            tcc_percent integer,
            source text,
            city text
        )
        ON CONFLICT DO NOTHING
        """
    )
    async with ingest_session() as session:
        await session.execute(sql, {"rows": json.dumps(batch)})
    return len(batch)


async def sample_nlcd_raster_to_points(
    tif_path: Path,
    city_slug: str,
    source_label: str = "nlcd_base_2021",
    batch_size: int = 2000,
    dry_run: bool = False,
) -> int:
    """Sample a NLCD TCC raster and insert non-zero canopy points into PostGIS."""
    if city_slug not in CITIES:
        raise ValueError(f"Unknown city: {city_slug}")
    city = CITIES[city_slug]
    min_lon, min_lat, max_lon, max_lat = _lon_lat_bbox_bounds(city.bbox)

    total = 0
    logged_transform_sample = False

    with rasterio.open(tif_path) as src:
        log.info("NLCD raster: %sx%s pixels, CRS=%s", src.width, src.height, src.crs)
        chunk_height = 1000

        for row_start in range(0, src.height, chunk_height * SAMPLE_STRIDE):
            row_end = min(row_start + chunk_height * SAMPLE_STRIDE, src.height)
            window = rasterio.windows.Window(0, row_start, src.width, row_end - row_start)
            data = src.read(1, window=window)
            sampled = data[::SAMPLE_STRIDE, ::SAMPLE_STRIDE]
            rows, cols = np.where(sampled >= MIN_TCC_THRESHOLD)
            if len(rows) == 0:
                continue

            orig_rows = row_start + rows * SAMPLE_STRIDE
            orig_cols = cols * SAMPLE_STRIDE
            xs, ys = rasterio.transform.xy(src.transform, orig_rows, orig_cols)
            lons, lats = transform(src.crs, CRS.from_epsg(4326), xs, ys)
            tcc_values = sampled[rows, cols].tolist()

            if not logged_transform_sample:
                sample_pairs = [
                    (round(float(lons[i]), 6), round(float(lats[i]), 6))
                    for i in range(min(5, len(lons)))
                ]
                log.info("First transformed NLCD lon/lat pairs before bbox filter: %s", sample_pairs)
                logged_transform_sample = True

            batch = []
            for lon_raw, lat_raw, tcc_value in zip(lons, lats, tcc_values, strict=True):
                lon = float(lon_raw)
                lat = float(lat_raw)
                tcc_percent = int(tcc_value)
                if not (-180 <= lon <= 180 and -90 <= lat <= 90):
                    continue
                if not (min_lon <= lon <= max_lon and min_lat <= lat <= max_lat):
                    continue
                if tcc_percent > 100:
                    continue
                batch.append(
                    {
                        "lon": lon,
                        "lat": lat,
                        "tcc_percent": tcc_percent,
                        "source": source_label,
                        "city": city_slug,
                    }
                )

            for i in range(0, len(batch), batch_size):
                sub = batch[i : i + batch_size]
                if dry_run:
                    total += len(sub)
                    continue
                total += await _insert_canopy_batch(sub)

            log.info("Processed rows %s-%s, total points: %s", row_start, row_end, total)

    return total


def main() -> None:
    parser = argparse.ArgumentParser(description="Sample NLCD canopy raster into BrightMaps PostGIS canopy_grid")
    parser.add_argument("--city", required=True, choices=sorted(CITIES))
    parser.add_argument("--nlcd", required=True, type=Path, help="Path to local NLCD Tree Canopy Cover raster")
    parser.add_argument("--source-label", default="nlcd_base_2021")
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()

    logging.basicConfig(level=logging.INFO, format="%(levelname)s %(message)s")
    count = asyncio.run(
        sample_nlcd_raster_to_points(
            args.nlcd,
            args.city,
            source_label=args.source_label,
            dry_run=args.dry_run,
        )
    )
    print(f"{args.city} canopy: {count} rows {'would be ' if args.dry_run else ''}sampled")


if __name__ == "__main__":
    main()
