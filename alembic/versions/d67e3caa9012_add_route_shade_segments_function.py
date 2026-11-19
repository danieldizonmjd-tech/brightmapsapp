"""add_route_shade_segments_function

Revision ID: d67e3caa9012
Revises: cb3d8b5f8a19
Create Date: 2026-06-09 00:00:00.000000

"""
from typing import Sequence, Union

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "d67e3caa9012"
down_revision: Union[str, Sequence[str], None] = "cb3d8b5f8a19"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    """Expose route shade segments from precomputed OSM way canopy scores.

    Building shadows are currently computed in Python from building footprints
    and solar position; they are not stored per-way in PostGIS. This function
    therefore reports canopy-derived shade and marks shadow availability false.
    """
    op.execute(
        """
        CREATE OR REPLACE FUNCTION brightmaps_route_shade_segments(
            route_geom GEOMETRY,
            route_time TIMESTAMPTZ,
            route_city TEXT DEFAULT NULL
        )
        RETURNS TABLE (
            segment_id TEXT,
            geometry JSONB,
            shade_type TEXT,
            shade_fraction DOUBLE PRECISION,
            shade_label TEXT,
            shade_color_hex TEXT,
            canopy_available BOOLEAN,
            shadow_available BOOLEAN
        )
        LANGUAGE sql
        STABLE
        AS $$
            WITH segments AS (
                SELECT
                    (row_number() OVER () - 1)::TEXT AS segment_id,
                    (dumped).geom::GEOMETRY(LineString, 4326) AS geom
                FROM ST_DumpSegments(ST_LineMerge(route_geom)) AS dumped
            ),
            scored AS (
                SELECT
                    s.segment_id,
                    s.geom,
                    COALESCE(canopy.avg_canopy_pct, 0.0) AS canopy_pct,
                    canopy.avg_canopy_pct IS NOT NULL AS canopy_available
                FROM segments s
                LEFT JOIN LATERAL (
                    SELECT AVG(w.avg_canopy_pct) AS avg_canopy_pct
                    FROM osm_ways w
                    WHERE (route_city IS NULL OR w.city = route_city)
                      AND w.avg_canopy_pct IS NOT NULL
                      AND ST_DWithin(w.geom::geography, s.geom::geography, 20)
                ) canopy ON TRUE
            )
            SELECT
                scored.segment_id,
                ST_AsGeoJSON(scored.geom)::jsonb AS geometry,
                CASE WHEN scored.canopy_pct >= 15 THEN 'tree' ELSE 'exposed' END AS shade_type,
                LEAST(1.0, GREATEST(0.0, scored.canopy_pct / 100.0)) AS shade_fraction,
                CASE WHEN scored.canopy_pct >= 15 THEN 'Tree shade' ELSE 'Exposed' END AS shade_label,
                CASE WHEN scored.canopy_pct >= 15 THEN '#2D6A4F' ELSE '#F5F0D0' END AS shade_color_hex,
                scored.canopy_available,
                FALSE AS shadow_available
            FROM scored
            ORDER BY scored.segment_id::INTEGER
        $$;
        """
    )


def downgrade() -> None:
    op.execute("DROP FUNCTION IF EXISTS brightmaps_route_shade_segments(GEOMETRY, TIMESTAMPTZ, TEXT)")
