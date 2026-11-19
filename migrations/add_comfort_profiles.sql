CREATE TABLE IF NOT EXISTS comfort_profiles (
    user_id UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    overheats_easily BOOLEAN DEFAULT FALSE,
    has_respiratory_sensitivity BOOLEAN DEFAULT FALSE,
    has_pollen_allergy BOOLEAN DEFAULT FALSE,
    walks_with_children BOOLEAN DEFAULT FALSE,
    prefers_quiet BOOLEAN DEFAULT FALSE,
    accessibility_needs BOOLEAN DEFAULT FALSE,
    custom_weights JSONB,
    updated_at TIMESTAMPTZ DEFAULT NOW(),
    created_at TIMESTAMPTZ DEFAULT NOW()
);
