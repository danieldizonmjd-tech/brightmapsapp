"""add_osm_way_canopy_scores

Revision ID: cb3d8b5f8a19
Revises: 99c2342414ae
Create Date: 2026-06-09 00:00:00.000000

"""
from typing import Sequence, Union

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "cb3d8b5f8a19"
down_revision: Union[str, Sequence[str], None] = "99c2342414ae"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    """Add cached canopy scores to OSM ways.

    The values are populated by backend/scripts/compute_canopy_scores.py after
    spatial ingest. Runtime endpoints read this column instead of joining every
    visible way against canopy_grid on each request.
    """
    op.execute("ALTER TABLE osm_ways ADD COLUMN IF NOT EXISTS avg_canopy_pct FLOAT")
    op.execute("ALTER TABLE osm_ways ADD COLUMN IF NOT EXISTS canopy_computed_at TIMESTAMPTZ")
    op.execute("CREATE INDEX IF NOT EXISTS idx_osm_ways_avg_canopy ON osm_ways (city, avg_canopy_pct)")


def downgrade() -> None:
    op.execute("DROP INDEX IF EXISTS idx_osm_ways_avg_canopy")
    op.execute("ALTER TABLE osm_ways DROP COLUMN IF EXISTS canopy_computed_at")
    op.execute("ALTER TABLE osm_ways DROP COLUMN IF EXISTS avg_canopy_pct")
