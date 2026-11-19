"""Ingest Microsoft GlobalML Building Footprints into PostGIS."""

from __future__ import annotations

import gzip
import json
import logging
from pathlib import Path
from typing import Iterator

import httpx
from shapely.geometry import shape
from shapely.wkb import dumps as wkb_dumps
from sqlalchemy import text

from backend.data.ingest.ingest_db import ingest_session

log = logging.getLogger(__name__)

DEFAULT_HEIGHT_M = 7.0
MAX_HEIGHT_M = 400.0


async def download_state_links(state_abbreviation: str) -> list[str]:
    """Return GeoJSONL.gz download URLs for all counties in a state."""
    csv_url = "https://minedbuildings.z5.web.core.windows.net/global-buildings/dataset-links.csv"
    async with httpx.AsyncClient(timeout=60) as client:
        resp = await client.get(csv_url)
        resp.raise_for_status()

    urls: list[str] = []
    for line in resp.text.splitlines()[1:]:
        parts = line.split(",")
        if len(parts) >= 4 and parts[1].strip().upper() == state_abbreviation.upper():
            urls.append(parts[3].strip())
    return urls


def iter_buildings_from_geojsonl_gz(gz_path: Path) -> Iterator[dict]:
    """Yield building feature dictionaries from a GeoJSONL.gz file."""
    with gzip.open(gz_path, "rt", encoding="utf-8") as handle:
        for line in handle:
            line = line.strip()
            if not line:
                continue
            try:
                yield json.loads(line)
            except json.JSONDecodeError:
                continue


def extract_height(properties: dict) -> float | None:
    """Extract height in meters from MS/OSM-style building properties."""
    for key in ("height", "Height", "building:height", "est_height_m"):
        value = properties.get(key)
        if value is None:
            continue
        try:
            height = float(str(value).rstrip("m").strip())
            if 1.5 <= height <= MAX_HEIGHT_M:
                return height
        except (TypeError, ValueError):
            continue
    return None


async def load_geojsonl_gz_to_postgis(gz_path: Path, conn_string: str, batch_size: int = 5000) -> int:
    """Bulk insert one GeoJSONL.gz building footprint file into PostGIS."""
    inserted = 0
    batch: list[dict[str, object]] = []

    for feature in iter_buildings_from_geojsonl_gz(gz_path):
        geom = shape(feature["geometry"])
        if not geom.is_valid:
            geom = geom.buffer(0)
        if geom.is_empty:
            continue

        props = feature.get("properties", {})
        height = extract_height(props) or DEFAULT_HEIGHT_M
        confidence = float(props.get("confidence", 1.0) or 1.0)
        geom_wkb = wkb_dumps(geom, hex=True, include_srid=True, srid=4326)
        batch.append({
            "geom_wkb": geom_wkb,
            "height_m": height,
            "confidence": confidence,
            "source": "microsoft_ml",
        })

        if len(batch) >= batch_size:
            await _insert_batch(batch)
            inserted += len(batch)
            batch.clear()
            log.info("Inserted %s buildings so far", inserted)

    if batch:
        await _insert_batch(batch)
        inserted += len(batch)

    return inserted


async def _insert_batch(batch: list[dict[str, object]]) -> None:
    sql = text(
        """
        INSERT INTO buildings (geom, height_m, confidence, source)
        SELECT
            ST_GeomFromWKB(decode(v.geom_wkb, 'hex'), 4326),
            v.height_m,
            v.confidence,
            v.source
        FROM jsonb_to_recordset(CAST(:rows AS jsonb)) AS v(
            geom_wkb text,
            height_m double precision,
            confidence double precision,
            source text
        )
        ON CONFLICT DO NOTHING
        """
    )
    async with ingest_session() as session:
        await session.execute(sql, {"rows": json.dumps(batch)})


async def ingest_state(state: str, conn_string: str, cache_dir: Path) -> int:
    """Download and ingest all MS building footprint files for a state."""
    urls = await download_state_links(state)
    total = 0
    cache_dir.mkdir(parents=True, exist_ok=True)

    async with httpx.AsyncClient(timeout=300, follow_redirects=True) as client:
        for url in urls:
            filename = url.split("/")[-1]
            local_path = cache_dir / filename
            if not local_path.exists():
                log.info("Downloading %s", url)
                resp = await client.get(url)
                resp.raise_for_status()
                local_path.write_bytes(resp.content)

            count = await load_geojsonl_gz_to_postgis(local_path, conn_string)
            total += count
            log.info("Loaded %s buildings from %s", count, filename)

    return total
