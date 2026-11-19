"""Verify BrightMaps PostGIS spatial table coverage by city."""
from __future__ import annotations

import asyncio
import sys
import time
from datetime import datetime, timezone

from sqlalchemy import text

from backend.config.cities import CITIES
from backend.db import AsyncSessionLocal
from backend.services.classification_engine import classify_route

TABLES = {
    "osm_ways": "osm_ways",
    "park_polygons": "park_polygons",
    "waterways": "waterways",
    "buildings": "buildings",
    "osm_trees": "osm_trees",
    "heritage_pois": "heritage_pois",
    "pois": "pois",
    "canopy_grid": "canopy_grid",
}


async def _count_table(session, table: str, city: str) -> int:
    result = await session.execute(text(f"SELECT COUNT(*) FROM {table} WHERE city = :city"), {"city": city})
    return int(result.scalar_one() or 0)


async def _ways_near_center(session, city: str, lat: float, lon: float) -> int:
    result = await session.execute(
        text(
            """
            SELECT COUNT(*)
            FROM osm_ways
            WHERE city = :city
              AND ST_DWithin(geom::geography, ST_SetSRID(ST_MakePoint(:lon, :lat), 4326)::geography, 500)
            """
        ),
        {"city": city, "lat": lat, "lon": lon},
    )
    return int(result.scalar_one() or 0)


async def _classification_smoke_test(session) -> bool:
    city = CITIES["atlanta"]
    lat, lon = city.center
    end_lon = lon + 0.0054
    route_wkt = f"LINESTRING({lon:.7f} {lat:.7f}, {end_lon:.7f} {lat:.7f})"
    started = time.perf_counter()
    result = await classify_route(
        route_id="verify-atlanta-classification",
        route_geometry_wkt=route_wkt,
        route_length_m=500,
        elevation_gain_m=0,
        max_grade_pct=0,
        mode="pedestrian",
        city_slug=city.slug,
        departure_time=datetime.now(timezone.utc).isoformat(),
        all_routes_in_set=[
            {
                "route_id": "verify-atlanta-classification",
                "distance_m": 500,
                "estimated_time_s": 420,
                "origin": {"lat": lat, "lng": lon},
                "destination": {"lat": lat, "lng": end_lon},
                "turn_count": 0,
            }
        ],
        db=session,
        existing_shade_pct=0,
    )
    elapsed_ms = (time.perf_counter() - started) * 1000
    labels = [item.key.value for item in result.classifications]
    print("Atlanta classification smoke test:")
    print(f"  response time       {elapsed_ms:10.1f} ms")
    print(f"  classifications     {len(labels):10,} {labels}")
    print(f"  ADA                 accessible={result.ada_accessible} complete={result.ada_data_complete}")
    print(f"  degraded            {result.classification_degraded}")
    return bool(labels) and elapsed_ms < 500 and not result.classification_degraded


async def main() -> int:
    ok = True
    async with AsyncSessionLocal() as session:
        for slug, city in CITIES.items():
            print(f"{city.name}:")
            for label, table in TABLES.items():
                try:
                    count = await _count_table(session, table, slug)
                    status = "[OK]" if count > 0 or not city.enabled else "[EMPTY]"
                    print(f"  {label:18} {count:10,} rows  {status}")
                    if city.enabled and label == "osm_ways" and count == 0:
                        ok = False
                except Exception as exc:
                    print(f"  {label:18} {'ERROR':>10}  [{exc}]")
                    if city.enabled:
                        ok = False
            lat, lon = city.center
            try:
                nearby = await _ways_near_center(session, slug, lat, lon)
                if nearby > 0:
                    print(f"  spatial check       {nearby:10,} ways near center  [OK]")
                else:
                    print("  spatial check                0 ways near center  [SPATIAL ERROR - check bbox or ingest]")
                    if city.enabled:
                        ok = False
            except Exception as exc:
                print(f"  spatial check            ERROR  [{exc}]")
                if city.enabled:
                    ok = False
            print()
        try:
            if not await _classification_smoke_test(session):
                ok = False
        except Exception as exc:
            print(f"Atlanta classification smoke test failed: {exc}")
            ok = False
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(asyncio.run(main()))
