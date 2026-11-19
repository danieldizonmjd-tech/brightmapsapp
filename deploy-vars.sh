#!/bin/bash
set -e

# Railway variable deployment script
# Extracts values from .env and sets them in Railway

echo "Reading environment variables from .env..."

# Function to extract value from .env (handles multiline values)
get_env_value() {
    local key="$1"
    local value=$(sed -n "/^${key}=/,/^[A-Z_]*=/p" .env | sed "1s/^${key}=//")
    # Remove trailing newline and handle multiline by removing everything after the next KEY=
    echo "$value" | sed '$d' | head -1
}

# For multiline values (like Firebase JSON), use a different approach
get_multiline_env_value() {
    local key="$1"
    awk -v k="$key" 'BEGIN{found=0} /^'"$key"'=/{found=1; sub(/^'"$key"'=/, ""); print; next} found && /^[A-Z_]*=/{exit} found{print}' .env
}

# Extract values
GOOGLE_MAPS_API_KEY=$(grep "^GOOGLE_MAPS_API_KEY=" .env | cut -d '=' -f 2-)
FIREBASE_PROJECT_ID=$(grep "^FIREBASE_PROJECT_ID=" .env | cut -d '=' -f 2-)
FIREBASE_WEB_API_KEY=$(grep "^FIREBASE_WEB_API_KEY=" .env | cut -d '=' -f 2-)
FIREBASE_AUTH_DOMAIN=$(grep "^FIREBASE_AUTH_DOMAIN=" .env | cut -d '=' -f 2-)
FIREBASE_APP_ID=$(grep "^FIREBASE_APP_ID=" .env | cut -d '=' -f 2-)
MARTA_API_KEY=$(grep "^MARTA_API_KEY=" .env | cut -d '=' -f 2-)

# Get the Firebase JSON (handles multiline)
FIREBASE_SERVICE_ACCOUNT_JSON=$(get_multiline_env_value "FIREBASE_SERVICE_ACCOUNT_JSON")

echo "✅ Values extracted from .env"
echo ""
echo "Setting Railway variables..."
echo ""

# Set each variable
railway variables set GOOGLE_MAPS_API_KEY="$GOOGLE_MAPS_API_KEY" && echo "✓ GOOGLE_MAPS_API_KEY set"
railway variables set FIREBASE_PROJECT_ID="$FIREBASE_PROJECT_ID" && echo "✓ FIREBASE_PROJECT_ID set"
railway variables set FIREBASE_WEB_API_KEY="$FIREBASE_WEB_API_KEY" && echo "✓ FIREBASE_WEB_API_KEY set"
railway variables set FIREBASE_AUTH_DOMAIN="$FIREBASE_AUTH_DOMAIN" && echo "✓ FIREBASE_AUTH_DOMAIN set"
railway variables set FIREBASE_APP_ID="$FIREBASE_APP_ID" && echo "✓ FIREBASE_APP_ID set"
railway variables set MARTA_API_KEY="$MARTA_API_KEY" && echo "✓ MARTA_API_KEY set"
railway variables set FIREBASE_SERVICE_ACCOUNT_JSON="$FIREBASE_SERVICE_ACCOUNT_JSON" && echo "✓ FIREBASE_SERVICE_ACCOUNT_JSON set"

echo ""
echo "⚠️  Still need to set manually:"
echo ""
echo "1. FBI_API_KEY (get free at https://api.usa.gov/signup/):"
echo "   railway variables set FBI_API_KEY=\"your-fbi-api-key-here\""
echo ""
echo "2. Optional - CORS_ORIGINS (if using custom domain):"
echo "   railway variables set CORS_ORIGINS=\"https://yourdomain.com\""
echo ""
echo "✅ Core variables set! Next: railway up"
