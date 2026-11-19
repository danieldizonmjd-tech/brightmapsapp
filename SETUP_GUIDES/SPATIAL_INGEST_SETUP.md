# BrightMaps Spatial Ingest Setup

This guide explains how to populate BrightMaps PostGIS spatial tables for city
comfort routing, shade routing, infrastructure layers, and POI-based features.

## Tables

The Phase 2 spatial migration creates:

- `osm_ways`
- `crossings`
- `park_polygons`
- `waterways`
- `buildings`
- `osm_trees`
- `canopy_grid`
- `heritage_pois`
- `pois`
- `shade_cache`

Every geometry column has a GiST index.

## Environment

Required Railway variables:

```text
DATABASE_URL=postgresql://...pooler.supabase.com:5432/postgres?sslmode=require
DATABASE_DIRECT_URL=postgresql://...@db.vklmlnamqyfglcjqdeis.supabase.co:5432/postgres?sslmode=require
USE_POSTGIS_LAYERS=false
POSTGIS_CITIES=
```

`DATABASE_URL` is for the FastAPI runtime and can use Supabase's pooler.
`DATABASE_DIRECT_URL` is for ingest scripts and must use the direct Supabase
host on port `5432`. Bulk ingest writes should not use the session pooler.

After a city is ingested and verified:

```text
USE_POSTGIS_LAYERS=true
POSTGIS_CITIES=atlanta
```

`POSTGIS_CITIES` is comma-separated. Empty means no city uses PostGIS at
runtime.

## Cities

City definitions live in:

```text
backend/config/cities.py
```

To add a city, add a `CityConfig` with:

- `name`
- `slug`
- `bbox` as `(min_lon, min_lat, max_lon, max_lat)`
- `timezone`
- `enabled`

Only enabled cities are included by default in `--city all`.

## Run Ingest

Full ingest for one city:

```bash
railway run python -m backend.scripts.run_ingest --city atlanta
```

Dry run:

```bash
railway run python -m backend.scripts.run_ingest --city atlanta --dry-run
```

Specific data type:

```bash
railway run python -m backend.scripts.run_ingest --city atlanta --data-type ways
railway run python -m backend.scripts.run_ingest --city atlanta --data-type crossings
railway run python -m backend.scripts.run_ingest --city atlanta --data-type parks
railway run python -m backend.scripts.run_ingest --city atlanta --data-type waterways
railway run python -m backend.scripts.run_ingest --city atlanta --data-type buildings
railway run python -m backend.scripts.run_ingest --city atlanta --data-type trees
railway run python -m backend.scripts.run_ingest --city atlanta --data-type heritage
railway run python -m backend.scripts.run_ingest --city atlanta --data-type pois
railway run python -m backend.scripts.run_ingest --city atlanta --data-type canopy --nlcd /path/to/nlcd_tree_canopy.tif
```

All ingest writes are idempotent upserts. Re-running is safe.

## Ingest Order

The runner processes:

```text
ways -> crossings -> parks -> waterways -> buildings -> trees -> heritage -> pois -> canopy
```

`crossings` must run after `ways`: its `parent_road_class` lookup queries the
city's already-ingested `osm_ways` rows, and runs NULL (silently, not an
error) if ways for that city aren't populated yet.

If one data type fails, the runner logs it and continues with the rest.

## NLCD Canopy

BrightMaps uses point-sampled NLCD canopy data in `canopy_grid`. There is no
PostGIS raster column in this architecture.

Use a local NLCD tree canopy raster and pass it to the canopy ingest:

```bash
railway run python -m backend.scripts.run_ingest \
  --city atlanta \
  --data-type canopy \
  --nlcd /path/to/NLCD_2021_Tree_Canopy.tif
```

The script samples raster cells within the city bbox and writes points with
`tcc_percent`.

## Verify

After ingest:

```bash
railway run python -m backend.scripts.verify_spatial
```

The verifier reports row counts per city and checks that `osm_ways` exists
within 500 meters of each city center.

## Rollout

1. Deploy with `USE_POSTGIS_LAYERS=false`.
2. Apply the reviewed spatial migration.
3. Ingest one city.
4. Run `verify_spatial`.
5. Set `POSTGIS_CITIES` to the verified city slug.
6. Set `USE_POSTGIS_LAYERS=true`.
7. Test route cards, shade overlays, bike/pedestrian infrastructure, rest stops,
   and route comfort scoring in that city.

## Refresh Schedule

Recommended cadence:

- `osm_ways`: weekly
- `park_polygons`: weekly
- `waterways`: monthly
- `buildings`: monthly
- `osm_trees`: monthly
- `heritage_pois`: monthly
- `pois`: weekly
- `canopy_grid`: when NLCD releases a new dataset
