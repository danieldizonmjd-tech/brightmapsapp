CREATE EXTENSION IF NOT EXISTS postgis;
CREATE EXTENSION IF NOT EXISTS pg_trgm;

CREATE TABLE IF NOT EXISTS buildings (
    id          BIGSERIAL PRIMARY KEY,
    geom        GEOMETRY(POLYGON, 4326) NOT NULL,
    height_m    FLOAT,
    confidence  FLOAT DEFAULT 1.0,
    source      TEXT NOT NULL DEFAULT 'microsoft_ml',
    updated_at  TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS buildings_geom_idx ON buildings USING GIST(geom);
CREATE INDEX IF NOT EXISTS buildings_height_idx ON buildings(height_m)
    WHERE height_m IS NOT NULL AND height_m > 1.0;

CREATE TABLE IF NOT EXISTS canopy_grid (
    id          BIGSERIAL PRIMARY KEY,
    geom        GEOMETRY(POINT, 4326) NOT NULL,
    tcc_percent SMALLINT NOT NULL CHECK (tcc_percent BETWEEN 0 AND 100),
    source      TEXT NOT NULL DEFAULT 'nlcd_base_2021',
    city        TEXT NOT NULL DEFAULT 'unknown'
);
CREATE INDEX IF NOT EXISTS canopy_grid_geom_idx ON canopy_grid USING GIST(geom);
CREATE INDEX IF NOT EXISTS canopy_grid_city_idx ON canopy_grid(city);
CREATE UNIQUE INDEX IF NOT EXISTS uq_canopy_grid_city_snapped_geom
    ON canopy_grid(city, ST_SnapToGrid(geom, 0.0001));

CREATE TABLE IF NOT EXISTS osm_trees (
    id              BIGINT PRIMARY KEY,
    geom            GEOMETRY(POINT, 4326) NOT NULL,
    crown_radius_m  FLOAT NOT NULL DEFAULT 4.5,
    height_m        FLOAT,
    leaf_type       TEXT,
    is_deciduous    BOOLEAN,
    updated_at      TIMESTAMPTZ DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS osm_trees_geom_idx ON osm_trees USING GIST(geom);

CREATE TABLE IF NOT EXISTS shade_cache (
    cache_key       TEXT PRIMARY KEY,
    result_json     JSONB NOT NULL,
    computed_at     TIMESTAMPTZ DEFAULT NOW(),
    expires_at      TIMESTAMPTZ NOT NULL
);
CREATE INDEX IF NOT EXISTS shade_cache_expires_idx ON shade_cache(expires_at);

CREATE OR REPLACE FUNCTION delete_expired_shade_cache()
RETURNS void AS $$
BEGIN
    DELETE FROM shade_cache WHERE expires_at < NOW();
END;
$$ LANGUAGE plpgsql;
