"""Runtime feature flags for spatial data rollout."""
import os

from backend.config.cities import CITIES


def _truthy(value: str | None) -> bool:
    return (value or "").strip().lower() in {"1", "true", "yes", "on"}


USE_POSTGIS_LAYERS = _truthy(os.environ.get("USE_POSTGIS_LAYERS", "true"))
_POSTGIS_CITIES_ENV = os.environ.get("POSTGIS_CITIES")
POSTGIS_CITIES = (
    set(_POSTGIS_CITIES_ENV.split(",")) - {""}
    if _POSTGIS_CITIES_ENV
    else set(CITIES.keys())
)


def postgis_enabled_for_city(city_slug: str | None) -> bool:
    """Return whether request-time spatial reads should use PostGIS for a city."""
    return bool(USE_POSTGIS_LAYERS and city_slug and city_slug in POSTGIS_CITIES)
