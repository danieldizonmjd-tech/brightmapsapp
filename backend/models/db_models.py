"""SQLAlchemy ORM models for Phase 1 BrightMaps PostgreSQL tables."""
from __future__ import annotations

from sqlalchemy import (
    BigInteger,
    CheckConstraint,
    Column,
    DateTime,
    Float,
    ForeignKey,
    Identity,
    Index,
    Integer,
    PrimaryKeyConstraint,
    Text,
    UniqueConstraint,
    text,
)

from backend.db import Base


class BuildingHeight(Base):
    __tablename__ = "building_heights"

    osm_id = Column(Text, primary_key=True)
    height_m = Column(Float, nullable=False)
    source = Column(Text, nullable=False)
    confidence = Column(Float, server_default=text("0.5"))
    updated_at = Column(DateTime(timezone=True), server_default=text("CURRENT_TIMESTAMP"))

    __table_args__ = (Index("idx_building_heights_updated", "updated_at"),)


class ShadeForecast(Base):
    __tablename__ = "shade_forecasts"

    segment_key = Column(Text, nullable=False)
    date = Column(Text, nullable=False)
    forecast_json = Column(Text, nullable=False)
    computed_at = Column(DateTime(timezone=True), server_default=text("CURRENT_TIMESTAMP"))
    expires_at = Column(DateTime(timezone=True), nullable=True)

    __table_args__ = (
        PrimaryKeyConstraint("segment_key", "date", name="pk_shade_forecasts"),
        Index("idx_shade_forecasts_expires", "expires_at"),
    )


class RouteScore(Base):
    __tablename__ = "route_scores"

    route_hash = Column(Text, primary_key=True)
    origin_lat = Column(Float, nullable=False)
    origin_lng = Column(Float, nullable=False)
    dest_lat = Column(Float, nullable=False)
    dest_lng = Column(Float, nullable=False)
    mode = Column(Text, nullable=False)
    scores_json = Column(Text, nullable=False)
    computed_at = Column(DateTime(timezone=True), server_default=text("CURRENT_TIMESTAMP"))

    __table_args__ = (
        Index("idx_route_scores_computed", "computed_at"),
        Index("idx_route_scores_mode", "mode"),
    )


class UserPreference(Base):
    __tablename__ = "user_preferences"

    user_id = Column(Text, primary_key=True)
    preferences_json = Column(Text, nullable=False)
    updated_at = Column(DateTime(timezone=True), server_default=text("CURRENT_TIMESTAMP"))


class RouteHistory(Base):
    __tablename__ = "route_history"

    id = Column(BigInteger, Identity(), primary_key=True)
    user_id = Column(Text, nullable=True)
    origin_lat = Column(Float, nullable=False)
    origin_lng = Column(Float, nullable=False)
    dest_lat = Column(Float, nullable=False)
    dest_lng = Column(Float, nullable=False)
    mode = Column(Text, nullable=False)
    route_hash = Column(Text, nullable=True)
    comfort_score = Column(Float, nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=text("CURRENT_TIMESTAMP"))

    __table_args__ = (
        Index("idx_route_history_user", "user_id"),
        Index("idx_route_history_created", "created_at"),
    )


class RouteFeedback(Base):
    __tablename__ = "route_feedback"

    id = Column(BigInteger, Identity(), primary_key=True)
    user_id = Column(Text, nullable=False)
    route_id = Column(Text, nullable=True)
    rating = Column(Integer, nullable=False)
    comfort_dimension = Column(Text, nullable=True)
    lat = Column(Float, nullable=True)
    lng = Column(Float, nullable=True)
    note = Column(Text, nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=text("CURRENT_TIMESTAMP"))

    __table_args__ = (
        CheckConstraint("rating BETWEEN 1 AND 5", name="ck_route_feedback_rating"),
        Index("idx_feedback_user", "user_id", "created_at"),
        Index("idx_route_feedback_created", "created_at"),
    )


class ComfortProfileRecord(Base):
    __tablename__ = "comfort_profiles"

    user_id = Column(Text, primary_key=True)
    overheats_easily = Column(Integer, server_default=text("0"))
    has_respiratory_sensitivity = Column(Integer, server_default=text("0"))
    has_pollen_allergy = Column(Integer, server_default=text("0"))
    walks_with_children = Column(Integer, server_default=text("0"))
    prefers_quiet = Column(Integer, server_default=text("0"))
    accessibility_needs = Column(Integer, server_default=text("0"))
    custom_weights = Column(Text, server_default=text("'{}'"))
    updated_at = Column(DateTime(timezone=True), server_default=text("CURRENT_TIMESTAMP"))
    created_at = Column(DateTime(timezone=True), server_default=text("CURRENT_TIMESTAMP"))

    __table_args__ = (
        Index("idx_comfort_profiles_updated", "updated_at"),
        Index("idx_comfort_profiles_created", "created_at"),
    )


class JourneyHistory(Base):
    __tablename__ = "journey_history"

    id = Column(Text, primary_key=True, server_default=text("replace(gen_random_uuid()::text, '-', '')"))
    user_id = Column(Text, nullable=False)
    completed_at = Column(DateTime(timezone=True), nullable=False)
    origin_label = Column(Text, nullable=True)
    destination_label = Column(Text, nullable=True)
    travel_mode = Column(Text, nullable=False)
    duration_seconds = Column(Integer, nullable=True)
    distance_meters = Column(Float, nullable=True)
    route_comfort_score = Column(Float, nullable=True)
    route_comfort_label = Column(Text, nullable=True)
    layer_scores = Column(Text, nullable=True)
    encoded_polyline = Column(Text, nullable=True)
    avoided_aqi_zone = Column(Integer, server_default=text("0"))
    shaded_distance_meters = Column(Float, nullable=True)
    green_space_distance_meters = Column(Float, nullable=True)
    worst_layer = Column(Text, nullable=True)
    weather_summary = Column(Text, nullable=True)
    created_at = Column(DateTime(timezone=True), server_default=text("CURRENT_TIMESTAMP"))

    __table_args__ = (
        Index("idx_journey_history_user_date", "user_id", "completed_at"),
        Index("idx_journey_history_created", "created_at"),
    )


class CommuteRoute(Base):
    __tablename__ = "commute_routes"

    # Renamed from backend/db.py's saved_routes to avoid conflict with user saved trips.
    id = Column(Text, primary_key=True, server_default=text("replace(gen_random_uuid()::text, '-', '')"))
    user_id = Column(Text, nullable=False)
    name = Column(Text, nullable=False)
    origin_lat = Column(Float, nullable=True)
    origin_lng = Column(Float, nullable=True)
    destination_lat = Column(Float, nullable=True)
    destination_lng = Column(Float, nullable=True)
    travel_mode = Column(Text, nullable=False)
    typical_departure_time = Column(Text, nullable=True)
    typical_departure_days = Column(Text, nullable=True)
    forecast_enabled = Column(Integer, server_default=text("1"))
    notification_minutes_before = Column(Integer, server_default=text("20"))
    created_at = Column(DateTime(timezone=True), server_default=text("CURRENT_TIMESTAMP"))

    __table_args__ = (
        Index("idx_commute_routes_user", "user_id"),
        Index("idx_commute_routes_created", "created_at"),
    )


class User(Base):
    __tablename__ = "users"

    id = Column(BigInteger, Identity(), primary_key=True)
    email = Column(Text, nullable=False, unique=True)
    password_hash = Column(Text, nullable=False)
    password_salt = Column(Text, nullable=False)
    created_at = Column(Text, nullable=False)
    trial_ends_at = Column(Text, nullable=False)
    paid_at = Column(Text, nullable=True)
    payment_amount_cents = Column(Integer, server_default=text("0"))
    prefs_json = Column(Text, server_default=text("'{}'"))
    recent_trips_json = Column(Text, server_default=text("'[]'"))
    provider = Column(Text, nullable=True)
    provider_sub = Column(Text, nullable=True)
    apple_refresh_token = Column(Text, nullable=True)
    display_name = Column(Text, nullable=True)
    is_pro = Column(Integer, server_default=text("0"))
    pro_unlocked_at = Column(Text, nullable=True)

    __table_args__ = (
        Index("idx_users_email", "email", unique=True),
        Index(
            "idx_users_provider_sub",
            "provider",
            "provider_sub",
            unique=True,
            postgresql_where=text("provider IS NOT NULL AND provider_sub IS NOT NULL"),
        ),
        Index("idx_users_created_at", "created_at"),
    )


class Session(Base):
    __tablename__ = "sessions"

    token = Column(Text, primary_key=True)
    user_id = Column(BigInteger, ForeignKey("users.id"), nullable=False)
    created_at = Column(Text, nullable=False)
    expires_at = Column(Text, nullable=False)
    revoked = Column(Integer, server_default=text("0"))

    __table_args__ = (
        Index("idx_sessions_user_id", "user_id"),
        Index("idx_sessions_expires_at", "expires_at"),
    )


class FirebaseIdentity(Base):
    __tablename__ = "firebase_identities"

    firebase_uid = Column(Text, primary_key=True)
    user_id = Column(BigInteger, ForeignKey("users.id", ondelete="CASCADE"), nullable=False, unique=True)
    email = Column(Text, nullable=False)
    provider = Column(Text, nullable=False, server_default=text("'password'"))
    created_at = Column(Text, nullable=False)
    last_login_at = Column(Text, nullable=False)

    __table_args__ = (
        Index("idx_firebase_identities_email", "email"),
        Index("idx_firebase_identities_user", "user_id"),
    )


class IncidentReport(Base):
    __tablename__ = "incident_reports"

    id = Column(BigInteger, Identity(), primary_key=True)
    user_id = Column(BigInteger, nullable=True)
    lat = Column(Float, nullable=False)
    lng = Column(Float, nullable=False)
    category = Column(Text, nullable=False)
    description = Column(Text, nullable=True)
    severity = Column(Text, server_default=text("'medium'"))
    created_at = Column(Text, server_default=text("to_char(now() at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS+00:00')"))
    expires_at = Column(Text, nullable=True)
    upvotes = Column(Integer, server_default=text("0"))
    active = Column(Integer, server_default=text("1"))

    __table_args__ = (
        Index("idx_incidents_location", "lat", "lng"),
        Index("idx_incidents_active", "active", "created_at"),
        Index("idx_incidents_user", "user_id"),
        Index("idx_incidents_expires_at", "expires_at"),
    )


class Collection(Base):
    __tablename__ = "collections"

    id = Column(BigInteger, Identity(), primary_key=True)
    user_id = Column(BigInteger, nullable=False)
    name = Column(Text, nullable=False)
    description = Column(Text, nullable=True)
    is_public = Column(Integer, server_default=text("0"))
    share_token = Column(Text, unique=True, nullable=True)
    created_at = Column(Text, server_default=text("to_char(now() at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS+00:00')"))

    __table_args__ = (
        Index("idx_collections_user", "user_id"),
        Index("idx_collections_share", "share_token"),
        Index("idx_collections_created_at", "created_at"),
    )


class SavedPlace(Base):
    __tablename__ = "saved_places"

    id = Column(BigInteger, Identity(), primary_key=True)
    collection_id = Column(BigInteger, ForeignKey("collections.id", ondelete="CASCADE"), nullable=False)
    place_id = Column(Text, nullable=True)
    name = Column(Text, nullable=False)
    lat = Column(Float, nullable=False)
    lng = Column(Float, nullable=False)
    address = Column(Text, nullable=True)
    note = Column(Text, nullable=True)
    created_at = Column(Text, server_default=text("to_char(now() at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS+00:00')"))

    __table_args__ = (
        Index("idx_saved_places_collection", "collection_id"),
        Index("idx_saved_places_created_at", "created_at"),
    )


class Rating(Base):
    __tablename__ = "ratings"

    id = Column(BigInteger, Identity(), primary_key=True)
    user_id = Column(BigInteger, nullable=False)
    target_type = Column(Text, nullable=False)
    target_id = Column(Text, nullable=False)
    safety = Column(Integer, nullable=True)
    comfort = Column(Integer, nullable=True)
    vibe = Column(Integer, nullable=True)
    comment = Column(Text, nullable=True)
    created_at = Column(Text, server_default=text("to_char(now() at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS+00:00')"))

    __table_args__ = (
        CheckConstraint("safety BETWEEN 1 AND 5", name="ck_ratings_safety"),
        CheckConstraint("comfort BETWEEN 1 AND 5", name="ck_ratings_comfort"),
        CheckConstraint("vibe BETWEEN 1 AND 5", name="ck_ratings_vibe"),
        Index("idx_ratings_target", "target_type", "target_id"),
        Index("idx_ratings_user", "user_id"),
        Index("idx_ratings_created_at", "created_at"),
    )


class WalkSession(Base):
    __tablename__ = "walk_sessions"

    id = Column(BigInteger, Identity(), primary_key=True)
    user_id = Column(BigInteger, nullable=False)
    share_token = Column(Text, unique=True, nullable=False)
    lat = Column(Float, nullable=True)
    lng = Column(Float, nullable=True)
    updated_at = Column(Text, server_default=text("to_char(now() at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS+00:00')"))
    emergency_contacts = Column(Text, nullable=True)
    active = Column(Integer, server_default=text("1"))
    created_at = Column(Text, server_default=text("to_char(now() at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS+00:00')"))

    __table_args__ = (
        Index("idx_walk_sessions_token", "share_token"),
        Index("idx_walk_sessions_active", "active"),
        Index("idx_walk_sessions_user", "user_id"),
        Index("idx_walk_sessions_created_at", "created_at"),
    )


class IncidentUpvote(Base):
    __tablename__ = "incident_upvotes"

    incident_id = Column(BigInteger, ForeignKey("incident_reports.id", ondelete="CASCADE"), nullable=False)
    user_id = Column(BigInteger, nullable=False)
    created_at = Column(Text, server_default=text("to_char(now() at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS+00:00')"))

    __table_args__ = (
        PrimaryKeyConstraint("incident_id", "user_id", name="pk_incident_upvotes"),
        Index("idx_incident_upvotes_user", "user_id"),
        Index("idx_incident_upvotes_created_at", "created_at"),
    )


class SavedTrip(Base):
    __tablename__ = "saved_trips"

    # Renamed from backend/accounts.py's saved_routes. This is the user favorite trip table.
    id = Column(BigInteger, Identity(), primary_key=True)
    user_id = Column(BigInteger, ForeignKey("users.id"), nullable=False)
    name = Column(Text, nullable=False)
    origin_name = Column(Text, nullable=True)
    dest_name = Column(Text, nullable=True)
    distance_m = Column(Float, nullable=True)
    duration_minutes = Column(Integer, nullable=True)
    shade_pct = Column(Float, nullable=True)
    comfort_score = Column(Float, nullable=True)
    geometry_json = Column(Text, nullable=True)
    created_at = Column(Text, server_default=text("to_char(now() at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS+00:00')"))

    __table_args__ = (
        Index("idx_saved_trips_user", "user_id"),
        Index("idx_saved_trips_created_at", "created_at"),
    )


class FavoritePlace(Base):
    __tablename__ = "favorite_places"

    id = Column(BigInteger, Identity(), primary_key=True)
    user_id = Column(BigInteger, ForeignKey("users.id"), nullable=False)
    place_id = Column(Text, nullable=False)
    name = Column(Text, nullable=False)
    address = Column(Text, nullable=True)
    lat = Column(Float, nullable=True)
    lng = Column(Float, nullable=True)
    category = Column(Text, nullable=True)
    created_at = Column(Text, server_default=text("to_char(now() at time zone 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS+00:00')"))

    __table_args__ = (
        UniqueConstraint("user_id", "place_id", name="uq_favorite_places_user_place"),
        Index("idx_fav_places_user", "user_id"),
        Index("idx_fav_places_created_at", "created_at"),
    )


class RefreshToken(Base):
    __tablename__ = "refresh_tokens"

    token = Column(Text, primary_key=True)
    user_id = Column(BigInteger, ForeignKey("users.id", ondelete="CASCADE"), nullable=False)
    created_at = Column(Text, nullable=False)
    expires_at = Column(Text, nullable=False)
    revoked_at = Column(Text, nullable=True)

    __table_args__ = (
        Index("idx_refresh_tokens_user", "user_id"),
        Index("idx_refresh_tokens_expires", "expires_at"),
    )


class EntitlementTransaction(Base):
    __tablename__ = "entitlement_transactions"

    transaction_id = Column(Text, primary_key=True)
    user_id = Column(BigInteger, ForeignKey("users.id", ondelete="CASCADE"), nullable=False)
    created_at = Column(Text, nullable=False)
    provider = Column(Text, nullable=False, server_default=text("'apple'"))

    __table_args__ = (
        Index("idx_entitlement_transactions_user", "user_id"),
        Index("idx_entitlement_transactions_created_at", "created_at"),
    )
