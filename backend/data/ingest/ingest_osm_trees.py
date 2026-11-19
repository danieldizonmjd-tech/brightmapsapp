"""Extract individual tree nodes from an OSM PBF file into PostGIS."""

from __future__ import annotations

import asyncio
import json
import logging
from pathlib import Path

from sqlalchemy import text

from backend.data.ingest.ingest_db import ingest_session

try:
    import osmium
except ModuleNotFoundError:  # pragma: no cover - optional CLI dependency
    osmium = None

log = logging.getLogger(__name__)

DEFAULT_CROWN_RADIUS_M = 4.5
HEIGHT_TO_CROWN_RATIO = 0.35


class TreeHandler(osmium.SimpleHandler if osmium is not None else object):
    def __init__(self):
        if osmium is None:
            raise RuntimeError("osmium is required for PBF tree ingest. Install requirements.txt first.")
        super().__init__()
        self.trees: list[tuple] = []

    def node(self, n):
        tags = dict(n.tags)
        if tags.get("natural") != "tree":
            return

        lon = n.location.lon
        lat = n.location.lat
        if not (-180 <= lon <= 180 and -90 <= lat <= 90):
            return

        crown_radius = DEFAULT_CROWN_RADIUS_M
        diameter = tags.get("diameter_crown")
        if diameter:
            try:
                crown_radius = float(str(diameter).rstrip("m").strip()) / 2.0
            except ValueError:
                pass

        height_m = None
        height_tag = tags.get("height")
        if height_tag:
            try:
                height_m = float(str(height_tag).rstrip("m").strip())
                if height_m > 0 and crown_radius == DEFAULT_CROWN_RADIUS_M:
                    crown_radius = height_m * HEIGHT_TO_CROWN_RATIO
            except ValueError:
                pass

        leaf_type = tags.get("leaf_type")
        is_deciduous = None
        if leaf_type == "broadleaved":
            is_deciduous = True
        elif leaf_type == "needleleaved":
            is_deciduous = False

        self.trees.append((n.id, lon, lat, crown_radius, height_m, leaf_type, is_deciduous))


def ingest_osm_trees(pbf_path: Path, conn_string: str) -> int:
    """Extract natural=tree nodes and upsert them into PostGIS."""
    handler = TreeHandler()
    handler.apply_file(str(pbf_path), locations=True)
    log.info("Found %s OSM trees in %s", len(handler.trees), pbf_path.name)

    asyncio.run(_upsert_trees(handler.trees))
    return len(handler.trees)


async def _upsert_trees(trees: list[tuple]) -> None:
    if not trees:
        return
    rows = [
        {
            "id": tree_id,
            "lon": lon,
            "lat": lat,
            "crown_radius_m": crown_radius_m,
            "height_m": height_m,
            "leaf_type": leaf_type,
            "is_deciduous": is_deciduous,
            "city": "unknown",
        }
        for tree_id, lon, lat, crown_radius_m, height_m, leaf_type, is_deciduous in trees
    ]
    sql = text(
        """
        INSERT INTO osm_trees
            (id, geom, crown_radius_m, height_m, leaf_type, is_deciduous, city, updated_at)
        SELECT
            v.id,
            ST_SetSRID(ST_MakePoint(v.lon, v.lat), 4326),
            v.crown_radius_m,
            v.height_m,
            v.leaf_type,
            v.is_deciduous,
            v.city,
            NOW()
        FROM jsonb_to_recordset(CAST(:rows AS jsonb)) AS v(
            id bigint,
            lon double precision,
            lat double precision,
            crown_radius_m double precision,
            height_m double precision,
            leaf_type text,
            is_deciduous boolean,
            city text
        )
        ON CONFLICT (id) DO UPDATE SET
            geom = EXCLUDED.geom,
            crown_radius_m = EXCLUDED.crown_radius_m,
            height_m = EXCLUDED.height_m,
            leaf_type = EXCLUDED.leaf_type,
            is_deciduous = EXCLUDED.is_deciduous,
            city = EXCLUDED.city,
            updated_at = NOW()
        """
    )
    async with ingest_session() as session:
        await session.execute(sql, {"rows": json.dumps(rows)})
