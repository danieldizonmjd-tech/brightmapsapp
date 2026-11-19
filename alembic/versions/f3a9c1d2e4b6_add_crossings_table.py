"""add crossings table

Revision ID: f3a9c1d2e4b6
Revises: ea917e700eea
Create Date: 2026-08-03 00:00:00.000000

"""
from typing import Sequence, Union

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "f3a9c1d2e4b6"
down_revision: Union[str, Sequence[str], None] = "ea917e700eea"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    """Create the crossings table — PQS Phase 2 (see docs/superpowers/specs/
    2026-08-03-path-quality-score-design.md §3.1). crossing_type and
    parent_road_class are computed at ingest time in Python/SQL, not
    read from osm_tags at query time, so route-scoring stays a cheap
    indexed lookup."""
    op.execute("CREATE EXTENSION IF NOT EXISTS postgis")
    op.execute(
        """
        CREATE TABLE IF NOT EXISTS crossings (
            id                 BIGINT PRIMARY KEY,
            geom               GEOMETRY(POINT, 4326) NOT NULL,
            crossing_type      TEXT,
            parent_road_class  TEXT,
            osm_tags           JSONB,
            city               TEXT NOT NULL DEFAULT 'unknown',
            ingested_at        TIMESTAMPTZ DEFAULT NOW(),
            updated_at         TIMESTAMPTZ DEFAULT NOW()
        )
        """
    )
    op.execute("CREATE INDEX IF NOT EXISTS idx_crossings_city ON crossings (city)")
    op.execute(
        """
        DO $$
        BEGIN
            IF to_regclass('idx_crossings_geom') IS NULL THEN
                CREATE INDEX idx_crossings_geom ON crossings USING GIST (geom);
            END IF;
        END $$;
        """
    )


def downgrade() -> None:
    """Downgrade schema."""
    op.execute("DROP INDEX IF EXISTS idx_crossings_geom")
    op.execute("DROP INDEX IF EXISTS idx_crossings_city")
    op.execute("DROP TABLE IF EXISTS crossings")
