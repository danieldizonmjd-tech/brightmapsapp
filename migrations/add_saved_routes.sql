CREATE TABLE IF NOT EXISTS saved_routes (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    origin_lat DOUBLE PRECISION,
    origin_lng DOUBLE PRECISION,
    destination_lat DOUBLE PRECISION,
    destination_lng DOUBLE PRECISION,
    travel_mode TEXT NOT NULL,
    typical_departure_time TIME,
    typical_departure_days INTEGER[],
    forecast_enabled BOOLEAN DEFAULT TRUE,
    notification_minutes_before INT DEFAULT 20,
    created_at TIMESTAMPTZ DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_saved_routes_user
    ON saved_routes(user_id);
