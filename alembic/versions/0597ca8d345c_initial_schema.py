"""initial_schema

Revision ID: 0597ca8d345c
Revises:
Create Date: 2026-06-05 21:21:27.380509

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


revision: str = "0597ca8d345c"
down_revision: Union[str, Sequence[str], None] = None
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def _utc_text_default() -> sa.TextClause:
    return sa.text("to_char(now() at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS+00:00')")


def upgrade() -> None:
    """Create Phase 1 application and auth tables."""
    op.execute("CREATE EXTENSION IF NOT EXISTS pgcrypto")

    op.create_table(
        "building_heights",
        sa.Column("osm_id", sa.Text(), nullable=False),
        sa.Column("height_m", sa.Float(), nullable=False),
        sa.Column("source", sa.Text(), nullable=False),
        sa.Column("confidence", sa.Float(), server_default=sa.text("0.5")),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.text("CURRENT_TIMESTAMP")),
        sa.PrimaryKeyConstraint("osm_id"),
    )
    op.create_index("idx_building_heights_updated", "building_heights", ["updated_at"])

    op.create_table(
        "shade_forecasts",
        sa.Column("segment_key", sa.Text(), nullable=False),
        sa.Column("date", sa.Text(), nullable=False),
        sa.Column("forecast_json", sa.Text(), nullable=False),
        sa.Column("computed_at", sa.DateTime(timezone=True), server_default=sa.text("CURRENT_TIMESTAMP")),
        sa.Column("expires_at", sa.DateTime(timezone=True)),
        sa.PrimaryKeyConstraint("segment_key", "date", name="pk_shade_forecasts"),
    )
    op.create_index("idx_shade_forecasts_expires", "shade_forecasts", ["expires_at"])

    op.create_table(
        "route_scores",
        sa.Column("route_hash", sa.Text(), nullable=False),
        sa.Column("origin_lat", sa.Float(), nullable=False),
        sa.Column("origin_lng", sa.Float(), nullable=False),
        sa.Column("dest_lat", sa.Float(), nullable=False),
        sa.Column("dest_lng", sa.Float(), nullable=False),
        sa.Column("mode", sa.Text(), nullable=False),
        sa.Column("scores_json", sa.Text(), nullable=False),
        sa.Column("computed_at", sa.DateTime(timezone=True), server_default=sa.text("CURRENT_TIMESTAMP")),
        sa.PrimaryKeyConstraint("route_hash"),
    )
    op.create_index("idx_route_scores_computed", "route_scores", ["computed_at"])
    op.create_index("idx_route_scores_mode", "route_scores", ["mode"])

    op.create_table(
        "user_preferences",
        sa.Column("user_id", sa.Text(), nullable=False),
        sa.Column("preferences_json", sa.Text(), nullable=False),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.text("CURRENT_TIMESTAMP")),
        sa.PrimaryKeyConstraint("user_id"),
    )

    op.create_table(
        "users",
        sa.Column("id", sa.BigInteger(), sa.Identity(), nullable=False),
        sa.Column("email", sa.Text(), nullable=False),
        sa.Column("password_hash", sa.Text(), nullable=False),
        sa.Column("password_salt", sa.Text(), nullable=False),
        sa.Column("created_at", sa.Text(), nullable=False),
        sa.Column("trial_ends_at", sa.Text(), nullable=False),
        sa.Column("paid_at", sa.Text()),
        sa.Column("payment_amount_cents", sa.Integer(), server_default=sa.text("0")),
        sa.Column("prefs_json", sa.Text(), server_default=sa.text("'{}'")),
        sa.Column("recent_trips_json", sa.Text(), server_default=sa.text("'[]'")),
        sa.Column("provider", sa.Text()),
        sa.Column("provider_sub", sa.Text()),
        sa.Column("display_name", sa.Text()),
        sa.Column("is_pro", sa.Integer(), server_default=sa.text("0")),
        sa.Column("pro_unlocked_at", sa.Text()),
        sa.PrimaryKeyConstraint("id"),
        sa.UniqueConstraint("email", name="uq_users_email"),
    )
    op.create_index("idx_users_email", "users", ["email"], unique=True)
    op.create_index("idx_users_created_at", "users", ["created_at"])
    op.create_index(
        "idx_users_provider_sub",
        "users",
        ["provider", "provider_sub"],
        unique=True,
        postgresql_where=sa.text("provider IS NOT NULL AND provider_sub IS NOT NULL"),
    )

    op.create_table(
        "sessions",
        sa.Column("token", sa.Text(), nullable=False),
        sa.Column("user_id", sa.BigInteger(), sa.ForeignKey("users.id"), nullable=False),
        sa.Column("created_at", sa.Text(), nullable=False),
        sa.Column("expires_at", sa.Text(), nullable=False),
        sa.Column("revoked", sa.Integer(), server_default=sa.text("0")),
        sa.PrimaryKeyConstraint("token"),
    )
    op.create_index("idx_sessions_user_id", "sessions", ["user_id"])
    op.create_index("idx_sessions_expires_at", "sessions", ["expires_at"])

    op.create_table(
        "firebase_identities",
        sa.Column("firebase_uid", sa.Text(), nullable=False),
        sa.Column("user_id", sa.BigInteger(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("email", sa.Text(), nullable=False),
        sa.Column("provider", sa.Text(), nullable=False, server_default=sa.text("'password'")),
        sa.Column("created_at", sa.Text(), nullable=False),
        sa.Column("last_login_at", sa.Text(), nullable=False),
        sa.PrimaryKeyConstraint("firebase_uid"),
        sa.UniqueConstraint("user_id", name="uq_firebase_identities_user_id"),
    )
    op.create_index("idx_firebase_identities_email", "firebase_identities", ["email"])
    op.create_index("idx_firebase_identities_user", "firebase_identities", ["user_id"])

    op.create_table(
        "route_history",
        sa.Column("id", sa.BigInteger(), sa.Identity(), nullable=False),
        sa.Column("user_id", sa.Text()),
        sa.Column("origin_lat", sa.Float(), nullable=False),
        sa.Column("origin_lng", sa.Float(), nullable=False),
        sa.Column("dest_lat", sa.Float(), nullable=False),
        sa.Column("dest_lng", sa.Float(), nullable=False),
        sa.Column("mode", sa.Text(), nullable=False),
        sa.Column("route_hash", sa.Text()),
        sa.Column("comfort_score", sa.Float()),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.text("CURRENT_TIMESTAMP")),
        sa.PrimaryKeyConstraint("id"),
    )
    op.create_index("idx_route_history_user", "route_history", ["user_id"])
    op.create_index("idx_route_history_created", "route_history", ["created_at"])

    op.create_table(
        "route_feedback",
        sa.Column("id", sa.BigInteger(), sa.Identity(), nullable=False),
        sa.Column("user_id", sa.Text(), nullable=False),
        sa.Column("route_id", sa.Text()),
        sa.Column("rating", sa.Integer(), nullable=False),
        sa.Column("comfort_dimension", sa.Text()),
        sa.Column("lat", sa.Float()),
        sa.Column("lng", sa.Float()),
        sa.Column("note", sa.Text()),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.text("CURRENT_TIMESTAMP")),
        sa.CheckConstraint("rating BETWEEN 1 AND 5", name="ck_route_feedback_rating"),
        sa.PrimaryKeyConstraint("id"),
    )
    op.create_index("idx_feedback_user", "route_feedback", ["user_id", "created_at"])
    op.create_index("idx_route_feedback_created", "route_feedback", ["created_at"])

    op.create_table(
        "comfort_profiles",
        sa.Column("user_id", sa.Text(), nullable=False),
        sa.Column("overheats_easily", sa.Integer(), server_default=sa.text("0")),
        sa.Column("has_respiratory_sensitivity", sa.Integer(), server_default=sa.text("0")),
        sa.Column("has_pollen_allergy", sa.Integer(), server_default=sa.text("0")),
        sa.Column("walks_with_children", sa.Integer(), server_default=sa.text("0")),
        sa.Column("prefers_quiet", sa.Integer(), server_default=sa.text("0")),
        sa.Column("accessibility_needs", sa.Integer(), server_default=sa.text("0")),
        sa.Column("custom_weights", sa.Text(), server_default=sa.text("'{}'")),
        sa.Column("updated_at", sa.DateTime(timezone=True), server_default=sa.text("CURRENT_TIMESTAMP")),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.text("CURRENT_TIMESTAMP")),
        sa.PrimaryKeyConstraint("user_id"),
    )
    op.create_index("idx_comfort_profiles_updated", "comfort_profiles", ["updated_at"])
    op.create_index("idx_comfort_profiles_created", "comfort_profiles", ["created_at"])

    op.create_table(
        "journey_history",
        sa.Column("id", sa.Text(), server_default=sa.text("replace(gen_random_uuid()::text, '-', '')"), nullable=False),
        sa.Column("user_id", sa.Text(), nullable=False),
        sa.Column("completed_at", sa.DateTime(timezone=True), nullable=False),
        sa.Column("origin_label", sa.Text()),
        sa.Column("destination_label", sa.Text()),
        sa.Column("travel_mode", sa.Text(), nullable=False),
        sa.Column("duration_seconds", sa.Integer()),
        sa.Column("distance_meters", sa.Float()),
        sa.Column("route_comfort_score", sa.Float()),
        sa.Column("route_comfort_label", sa.Text()),
        sa.Column("layer_scores", sa.Text()),
        sa.Column("encoded_polyline", sa.Text()),
        sa.Column("avoided_aqi_zone", sa.Integer(), server_default=sa.text("0")),
        sa.Column("shaded_distance_meters", sa.Float()),
        sa.Column("green_space_distance_meters", sa.Float()),
        sa.Column("worst_layer", sa.Text()),
        sa.Column("weather_summary", sa.Text()),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.text("CURRENT_TIMESTAMP")),
        sa.PrimaryKeyConstraint("id"),
    )
    op.create_index("idx_journey_history_user_date", "journey_history", ["user_id", "completed_at"])
    op.create_index("idx_journey_history_created", "journey_history", ["created_at"])

    op.create_table(
        "commute_routes",
        sa.Column("id", sa.Text(), server_default=sa.text("replace(gen_random_uuid()::text, '-', '')"), nullable=False),
        sa.Column("user_id", sa.Text(), nullable=False),
        sa.Column("name", sa.Text(), nullable=False),
        sa.Column("origin_lat", sa.Float()),
        sa.Column("origin_lng", sa.Float()),
        sa.Column("destination_lat", sa.Float()),
        sa.Column("destination_lng", sa.Float()),
        sa.Column("travel_mode", sa.Text(), nullable=False),
        sa.Column("typical_departure_time", sa.Text()),
        sa.Column("typical_departure_days", sa.Text()),
        sa.Column("forecast_enabled", sa.Integer(), server_default=sa.text("1")),
        sa.Column("notification_minutes_before", sa.Integer(), server_default=sa.text("20")),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.text("CURRENT_TIMESTAMP")),
        sa.PrimaryKeyConstraint("id"),
    )
    op.create_index("idx_commute_routes_user", "commute_routes", ["user_id"])
    op.create_index("idx_commute_routes_created", "commute_routes", ["created_at"])

    op.create_table(
        "incident_reports",
        sa.Column("id", sa.BigInteger(), sa.Identity(), nullable=False),
        sa.Column("user_id", sa.BigInteger()),
        sa.Column("lat", sa.Float(), nullable=False),
        sa.Column("lng", sa.Float(), nullable=False),
        sa.Column("category", sa.Text(), nullable=False),
        sa.Column("description", sa.Text()),
        sa.Column("severity", sa.Text(), server_default=sa.text("'medium'")),
        sa.Column("created_at", sa.Text(), server_default=_utc_text_default()),
        sa.Column("expires_at", sa.Text()),
        sa.Column("upvotes", sa.Integer(), server_default=sa.text("0")),
        sa.Column("active", sa.Integer(), server_default=sa.text("1")),
        sa.PrimaryKeyConstraint("id"),
    )
    op.create_index("idx_incidents_location", "incident_reports", ["lat", "lng"])
    op.create_index("idx_incidents_active", "incident_reports", ["active", "created_at"])
    op.create_index("idx_incidents_user", "incident_reports", ["user_id"])
    op.create_index("idx_incidents_expires_at", "incident_reports", ["expires_at"])

    op.create_table(
        "collections",
        sa.Column("id", sa.BigInteger(), sa.Identity(), nullable=False),
        sa.Column("user_id", sa.BigInteger(), nullable=False),
        sa.Column("name", sa.Text(), nullable=False),
        sa.Column("description", sa.Text()),
        sa.Column("is_public", sa.Integer(), server_default=sa.text("0")),
        sa.Column("share_token", sa.Text()),
        sa.Column("created_at", sa.Text(), server_default=_utc_text_default()),
        sa.PrimaryKeyConstraint("id"),
        sa.UniqueConstraint("share_token", name="uq_collections_share_token"),
    )
    op.create_index("idx_collections_user", "collections", ["user_id"])
    op.create_index("idx_collections_share", "collections", ["share_token"])
    op.create_index("idx_collections_created_at", "collections", ["created_at"])

    op.create_table(
        "saved_places",
        sa.Column("id", sa.BigInteger(), sa.Identity(), nullable=False),
        sa.Column("collection_id", sa.BigInteger(), sa.ForeignKey("collections.id", ondelete="CASCADE"), nullable=False),
        sa.Column("place_id", sa.Text()),
        sa.Column("name", sa.Text(), nullable=False),
        sa.Column("lat", sa.Float(), nullable=False),
        sa.Column("lng", sa.Float(), nullable=False),
        sa.Column("address", sa.Text()),
        sa.Column("note", sa.Text()),
        sa.Column("created_at", sa.Text(), server_default=_utc_text_default()),
        sa.PrimaryKeyConstraint("id"),
    )
    op.create_index("idx_saved_places_collection", "saved_places", ["collection_id"])
    op.create_index("idx_saved_places_created_at", "saved_places", ["created_at"])

    op.create_table(
        "ratings",
        sa.Column("id", sa.BigInteger(), sa.Identity(), nullable=False),
        sa.Column("user_id", sa.BigInteger(), nullable=False),
        sa.Column("target_type", sa.Text(), nullable=False),
        sa.Column("target_id", sa.Text(), nullable=False),
        sa.Column("safety", sa.Integer()),
        sa.Column("comfort", sa.Integer()),
        sa.Column("vibe", sa.Integer()),
        sa.Column("comment", sa.Text()),
        sa.Column("created_at", sa.Text(), server_default=_utc_text_default()),
        sa.CheckConstraint("safety BETWEEN 1 AND 5", name="ck_ratings_safety"),
        sa.CheckConstraint("comfort BETWEEN 1 AND 5", name="ck_ratings_comfort"),
        sa.CheckConstraint("vibe BETWEEN 1 AND 5", name="ck_ratings_vibe"),
        sa.PrimaryKeyConstraint("id"),
    )
    op.create_index("idx_ratings_target", "ratings", ["target_type", "target_id"])
    op.create_index("idx_ratings_user", "ratings", ["user_id"])
    op.create_index("idx_ratings_created_at", "ratings", ["created_at"])

    op.create_table(
        "walk_sessions",
        sa.Column("id", sa.BigInteger(), sa.Identity(), nullable=False),
        sa.Column("user_id", sa.BigInteger(), nullable=False),
        sa.Column("share_token", sa.Text(), nullable=False),
        sa.Column("lat", sa.Float()),
        sa.Column("lng", sa.Float()),
        sa.Column("updated_at", sa.Text(), server_default=_utc_text_default()),
        sa.Column("emergency_contacts", sa.Text()),
        sa.Column("active", sa.Integer(), server_default=sa.text("1")),
        sa.Column("created_at", sa.Text(), server_default=_utc_text_default()),
        sa.PrimaryKeyConstraint("id"),
        sa.UniqueConstraint("share_token", name="uq_walk_sessions_share_token"),
    )
    op.create_index("idx_walk_sessions_token", "walk_sessions", ["share_token"])
    op.create_index("idx_walk_sessions_active", "walk_sessions", ["active"])
    op.create_index("idx_walk_sessions_user", "walk_sessions", ["user_id"])
    op.create_index("idx_walk_sessions_created_at", "walk_sessions", ["created_at"])

    op.create_table(
        "incident_upvotes",
        sa.Column("incident_id", sa.BigInteger(), sa.ForeignKey("incident_reports.id", ondelete="CASCADE"), nullable=False),
        sa.Column("user_id", sa.BigInteger(), nullable=False),
        sa.Column("created_at", sa.Text(), server_default=_utc_text_default()),
        sa.PrimaryKeyConstraint("incident_id", "user_id", name="pk_incident_upvotes"),
    )
    op.create_index("idx_incident_upvotes_user", "incident_upvotes", ["user_id"])
    op.create_index("idx_incident_upvotes_created_at", "incident_upvotes", ["created_at"])

    op.create_table(
        "saved_trips",
        sa.Column("id", sa.BigInteger(), sa.Identity(), nullable=False),
        sa.Column("user_id", sa.BigInteger(), sa.ForeignKey("users.id"), nullable=False),
        sa.Column("name", sa.Text(), nullable=False),
        sa.Column("origin_name", sa.Text()),
        sa.Column("dest_name", sa.Text()),
        sa.Column("distance_m", sa.Float()),
        sa.Column("duration_minutes", sa.Integer()),
        sa.Column("shade_pct", sa.Float()),
        sa.Column("comfort_score", sa.Float()),
        sa.Column("geometry_json", sa.Text()),
        sa.Column("created_at", sa.Text(), server_default=_utc_text_default()),
        sa.PrimaryKeyConstraint("id"),
    )
    op.create_index("idx_saved_trips_user", "saved_trips", ["user_id"])
    op.create_index("idx_saved_trips_created", "saved_trips", ["created_at"])

    op.create_table(
        "favorite_places",
        sa.Column("id", sa.BigInteger(), sa.Identity(), nullable=False),
        sa.Column("user_id", sa.BigInteger(), sa.ForeignKey("users.id"), nullable=False),
        sa.Column("place_id", sa.Text(), nullable=False),
        sa.Column("name", sa.Text(), nullable=False),
        sa.Column("address", sa.Text()),
        sa.Column("lat", sa.Float()),
        sa.Column("lng", sa.Float()),
        sa.Column("category", sa.Text()),
        sa.Column("created_at", sa.Text(), server_default=_utc_text_default()),
        sa.PrimaryKeyConstraint("id"),
        sa.UniqueConstraint("user_id", "place_id", name="uq_favorite_places_user_place"),
    )
    op.create_index("idx_fav_places_user", "favorite_places", ["user_id"])
    op.create_index("idx_fav_places_created_at", "favorite_places", ["created_at"])

    op.create_table(
        "refresh_tokens",
        sa.Column("token", sa.Text(), nullable=False),
        sa.Column("user_id", sa.BigInteger(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("created_at", sa.Text(), nullable=False),
        sa.Column("expires_at", sa.Text(), nullable=False),
        sa.Column("revoked_at", sa.Text()),
        sa.PrimaryKeyConstraint("token"),
    )
    op.create_index("idx_refresh_tokens_user", "refresh_tokens", ["user_id"])
    op.create_index("idx_refresh_tokens_expires", "refresh_tokens", ["expires_at"])

    op.create_table(
        "entitlement_transactions",
        sa.Column("transaction_id", sa.Text(), nullable=False),
        sa.Column("user_id", sa.BigInteger(), sa.ForeignKey("users.id", ondelete="CASCADE"), nullable=False),
        sa.Column("created_at", sa.Text(), nullable=False),
        sa.Column("provider", sa.Text(), nullable=False, server_default=sa.text("'apple'")),
        sa.PrimaryKeyConstraint("transaction_id"),
    )
    op.create_index("idx_entitlement_transactions_user", "entitlement_transactions", ["user_id"])
    op.create_index("idx_entitlement_transactions_created_at", "entitlement_transactions", ["created_at"])


def downgrade() -> None:
    """Drop Phase 1 application and auth tables."""
    for table_name in [
        "entitlement_transactions",
        "refresh_tokens",
        "favorite_places",
        "saved_trips",
        "incident_upvotes",
        "walk_sessions",
        "ratings",
        "saved_places",
        "collections",
        "incident_reports",
        "commute_routes",
        "journey_history",
        "comfort_profiles",
        "route_feedback",
        "route_history",
        "firebase_identities",
        "sessions",
        "users",
        "user_preferences",
        "route_scores",
        "shade_forecasts",
        "building_heights",
    ]:
        op.drop_table(table_name)
