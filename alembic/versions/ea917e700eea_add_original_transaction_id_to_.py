"""add original_transaction_id to entitlement_transactions

Revision ID: ea917e700eea
Revises: e12f4a91b7c3
Create Date: 2026-07-28 17:31:48.325075

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


# revision identifiers, used by Alembic.
revision: str = 'ea917e700eea'
down_revision: Union[str, Sequence[str], None] = 'e12f4a91b7c3'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    """Upgrade schema."""
    op.add_column(
        "entitlement_transactions",
        sa.Column("original_transaction_id", sa.Text(), nullable=True),
    )
    op.create_index(
        "idx_entitlement_transactions_original_txn",
        "entitlement_transactions",
        ["original_transaction_id"],
    )


def downgrade() -> None:
    """Downgrade schema."""
    op.drop_index("idx_entitlement_transactions_original_txn", table_name="entitlement_transactions")
    op.drop_column("entitlement_transactions", "original_transaction_id")
