"""Application configuration."""
import os
from pathlib import Path

from dotenv import load_dotenv

load_dotenv()

# ── Atlanta Metro Default ──────────────────────────────────────────
DEFAULT_LAT = 33.749
DEFAULT_LNG = -84.388
DEFAULT_ZOOM = 14

# ── Google Maps API ────────────────────────────────────────────────
GOOGLE_MAPS_API_KEY = os.getenv("GOOGLE_MAPS_API_KEY", "")
GOOGLE_AIR_QUALITY_API_KEY = os.getenv("GOOGLE_AIR_QUALITY_API_KEY", "") or GOOGLE_MAPS_API_KEY
GOOGLE_ELEVATION_API_KEY = os.getenv("GOOGLE_ELEVATION_API_KEY", "") or GOOGLE_MAPS_API_KEY
GOOGLE_WEATHER_API_KEY = os.getenv("GOOGLE_WEATHER_API_KEY", "")
PLACES_MOCK_MODE = os.getenv("PLACES_MOCK_MODE", "").strip().lower() in {"1", "true", "yes", "on"}

# ── Fallback Open-Source URLs (used when Google key is missing) ────
OSRM_FOOT_URL = os.getenv("OSRM_FOOT_URL", "https://routing.openstreetmap.de/routed-foot")
OSRM_BIKE_URL = os.getenv("OSRM_BIKE_URL", "https://routing.openstreetmap.de/routed-bike")
OSRM_CAR_URL = os.getenv("OSRM_CAR_URL", "https://routing.openstreetmap.de/routed-car")
OVERPASS_URL = os.getenv("OVERPASS_URL", "https://overpass-api.de/api/interpreter")
NOMINATIM_URL = os.getenv("NOMINATIM_URL", "https://nominatim.openstreetmap.org")
MARTA_API_KEY = os.getenv("MARTA_API_KEY", "")
FIREBASE_PROJECT_ID = os.getenv("FIREBASE_PROJECT_ID", "")
FIREBASE_WEB_API_KEY = os.getenv("FIREBASE_WEB_API_KEY", "")
FIREBASE_AUTH_DOMAIN = os.getenv("FIREBASE_AUTH_DOMAIN", "")
FIREBASE_APP_ID = os.getenv("FIREBASE_APP_ID", "")
FIREBASE_STORAGE_BUCKET = os.getenv("FIREBASE_STORAGE_BUCKET", "")
FIREBASE_MESSAGING_SENDER_ID = os.getenv("FIREBASE_MESSAGING_SENDER_ID", "")
FIREBASE_MEASUREMENT_ID = os.getenv("FIREBASE_MEASUREMENT_ID", "")
FIREBASE_SERVICE_ACCOUNT_PATH = os.getenv("FIREBASE_SERVICE_ACCOUNT_PATH", "")
FIREBASE_SERVICE_ACCOUNT_JSON = os.getenv("FIREBASE_SERVICE_ACCOUNT_JSON", "")

# ── Crime Data ─────────────────────────────────────────────────────
FBI_API_KEY = os.getenv("FBI_API_KEY", "")
ATLANTA_CRIME_SOCRATA_URL = "https://services3.arcgis.com/Et5Qfajgiyosiw4d/arcgis/rest/services/COBRA2024/FeatureServer/0/query"
CRIME_CACHE_TTL = int(os.getenv("CRIME_CACHE_TTL", "3600"))

# ── Cache Settings ─────────────────────────────────────────────────
SHADOW_CACHE_TTL = int(os.getenv("SHADOW_CACHE_TTL", "300"))  # seconds
BUILDING_CACHE_TTL = int(os.getenv("BUILDING_CACHE_TTL", "3600"))
MAX_CACHE_ENTRIES = int(os.getenv("MAX_CACHE_ENTRIES", "100"))

# ── Shadow Calculation ─────────────────────────────────────────────
DEFAULT_BUILDING_HEIGHT = 10.0  # meters, when no height data
METERS_PER_LEVEL = 3.0
SHADOW_SAMPLE_INTERVAL = 6.0  # meters between shade sample points on route
CITY_DB_DIR = Path(os.getenv("CITY_DB_DIR", "/data/cities"))

# ── Bike Infrastructure ────────────────────────────────────────────
BIKE_INFRA_FETCH_RADIUS = 2000  # meters radius for bike infra queries
