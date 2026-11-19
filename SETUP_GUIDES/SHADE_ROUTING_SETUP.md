# BrightMaps Shade Routing Setup

Last updated: June 5, 2026

This runbook covers the production shade-routing data layer. BrightMaps now uses
PostgreSQL + PostGIS for city spatial data. There are no local city database
files to build or ship.

## Data Layer

Shade routing reads from these PostGIS tables:

- `buildings` — OSM building footprints with estimated `height_m`
- `canopy_grid` — point-sampled NLCD tree canopy coverage
- `osm_trees` — OSM tree and tree-row samples
- `shade_cache` — short-lived cached shade responses

The shared database connection is provided by `backend/db.py` and is controlled
by `DATABASE_URL`. The database must have PostGIS enabled.

## Runtime Flow

The iOS app calls:

```text
POST /v1/shade/route
```

The backend:

1. Computes solar position for each route segment.
2. Queries nearby building footprints from PostGIS.
3. Projects building shadows using the NREL-based solar geometry pipeline.
4. Queries canopy and tree samples from PostGIS.
5. Applies seasonal tree correction.
6. Fuses building shade and canopy shade.
7. Returns the existing route shade response shape.

The core fusion formula is unchanged:

```text
total_shade = building_shade + canopy_shade - (building_shade * canopy_shade)
```

## Spatial Ingest

City data is ingested offline from Overpass and NLCD, then read from PostGIS at
request time. Overpass is an ingest source only.

Run a full ingest for a city:

```bash
railway run python -m backend.scripts.run_ingest --city atlanta
```

Run one data type:

```bash
railway run python -m backend.scripts.run_ingest --city atlanta --data-type buildings
railway run python -m backend.scripts.run_ingest --city atlanta --data-type trees
railway run python -m backend.scripts.run_ingest --city atlanta --data-type canopy --nlcd /path/to/nlcd_tree_canopy.tif
```

Verify spatial data:

```bash
railway run python -m backend.scripts.verify_spatial
```

More detail is in [Spatial Ingest Setup](SPATIAL_INGEST_SETUP.md).

## Feature Flags

Runtime PostGIS layers are controlled by Railway environment variables:

```text
USE_POSTGIS_LAYERS=true
POSTGIS_CITIES=atlanta,phoenix,miami,houston
```

Use `POSTGIS_CITIES` to roll out one city at a time after ingest verification.
If `USE_POSTGIS_LAYERS=false` or the city is not listed, the legacy Overpass
fallback path remains available.

## City Configuration

City bounding boxes and time zones live in one file:

```text
backend/config/cities.py
```

Initial enabled ingest cities:

- Atlanta
- Phoenix
- Miami
- Houston

Dallas and Pittsburgh are defined but disabled until their data is ingested and
verified.

## Local Development

Install Python dependencies:

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
```

Run local API commands with `DATABASE_URL` set:

```bash
DATABASE_URL="postgresql://..." uvicorn backend.main:app --reload
```

For Railway-hosted database commands, prefer:

```bash
railway run python -m backend.scripts.verify_db
railway run python -m backend.scripts.verify_spatial
```

## Production Checklist

- [ ] PostGIS migration reviewed.
- [ ] PostGIS migration applied in Railway/Supabase.
- [ ] `USE_POSTGIS_LAYERS=false` during initial deploy.
- [ ] Ingest completed for target city.
- [ ] `verify_spatial` reports rows and center-point sanity checks.
- [ ] `POSTGIS_CITIES` includes the verified city.
- [ ] `USE_POSTGIS_LAYERS=true` after verification.
- [ ] `/v1/shade/route` returns non-zero shade values for an in-city route.

## Troubleshooting

### Shade is always zero

Check that the route is inside an enabled city and the spatial tables contain
data:

```bash
railway run python -m backend.scripts.verify_spatial
```

Then confirm:

```text
USE_POSTGIS_LAYERS=true
POSTGIS_CITIES=atlanta
```

### Ingest is slow or rate limited

Overpass has public rate limits. Re-run a single data type after a pause:

```bash
railway run python -m backend.scripts.run_ingest --city atlanta --data-type ways
```

The ingest uses upserts, so re-running is safe.

### NLCD canopy is missing

Provide the local NLCD raster path to the canopy ingest:

```bash
railway run python -m backend.scripts.run_ingest --city atlanta --data-type canopy --nlcd /path/to/nlcd.tif
```

`canopy_grid` is point-sampled. There is no raster column or materialized raster
view in the current architecture.
