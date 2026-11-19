"""add_apple_refresh_token

Revision ID: e12f4a91b7c3
Revises: d67e3caa9012
Create Date: 2026-06-18 00:00:00.000000

"""
from typing import Sequence, Union

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "e12f4a91b7c3"
down_revision: Union[str, Sequence[str], None] = "d67e3caa9012"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.execute("ALTER TABLE users ADD COLUMN IF NOT EXISTS apple_refresh_token TEXT")


def downgrade() -> None:
    op.execute("ALTER TABLE users DROP COLUMN IF EXISTS apple_refresh_token")
