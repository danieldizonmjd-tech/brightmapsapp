CREATE TABLE IF NOT EXISTS journey_history (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    completed_at TIMESTAMPTZ NOT NULL,
    origin_label TEXT,
    destination_label TEXT,
    travel_mode TEXT NOT NULL,
    duration_seconds INTEGER,
    distance_meters FLOAT,
    route_comfort_score FLOAT,
    route_comfort_label TEXT,
    layer_scores JSONB,
    encoded_polyline TEXT,
    avoided_aqi_zone BOOLEAN DEFAULT FALSE,
    shaded_distance_meters FLOAT,
    green_space_distance_meters FLOAT,
    worst_layer TEXT,
    weather_summary TEXT,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_journey_history_user_date
    ON journey_history(user_id, completed_at DESC);
