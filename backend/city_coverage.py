"""Global BrightMaps city coverage registry.

This is the product-facing coverage layer from the technical spec's Section 6.
It intentionally stays deterministic and local: routing can ask "what city
profile am I in?" without making a network call, and API customers can inspect
the current coverage footprint.
"""
from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Iterable


@dataclass(frozen=True)
class CityCoverage:
    name: str
    country: str
    region: str
    lat: float
    lng: float
    osm_quality: str
    gtfs_quality: str
    heat_urgency: float
    data_notes: str

    @property
    def quality_score(self) -> float:
        quality = self.osm_quality.lower()
        if quality == "excellent":
            return 0.95
        if quality == "good":
            return 0.78
        if quality == "moderate":
            return 0.58
        return 0.45

    def to_dict(self, include_distance_km: float | None = None) -> dict:
        payload = {
            "name": self.name,
            "country": self.country,
            "region": self.region,
            "lat": self.lat,
            "lng": self.lng,
            "osm_quality": self.osm_quality,
            "gtfs_quality": self.gtfs_quality,
            "heat_urgency": round(self.heat_urgency, 2),
            "quality_score": round(self.quality_score, 2),
            "data_notes": self.data_notes,
            "supported_layers": [
                "osm_streets",
                "gtfs_transit",
                "weather",
                "air_quality",
                "shade",
                "terrain",
                "surface",
                "safety",
                "microclimate",
                "walk_score",
            ],
        }
        if include_distance_km is not None:
            payload["distance_km"] = round(include_distance_km, 1)
        return payload


def _city(
    name: str,
    country: str,
    region: str,
    lat: float,
    lng: float,
    osm_quality: str,
    gtfs_quality: str,
    heat_urgency: float,
    data_notes: str,
) -> CityCoverage:
    return CityCoverage(name, country, region, lat, lng, osm_quality, gtfs_quality, heat_urgency, data_notes)


SUPPORTED_CITIES: tuple[CityCoverage, ...] = (
    _city("Phoenix", "USA", "North America", 33.4484, -112.0740, "Good", "Full", 1.00, "Urban heat island data and high shade-routing urgency."),
    _city("Miami", "USA", "North America", 25.7617, -80.1918, "Good", "Full", 0.92, "Tree canopy, humidity, and walkability data available."),
    _city("Atlanta", "USA", "North America", 33.7490, -84.3880, "Excellent", "Full", 0.82, "MARTA GTFS, tree canopy, and heat island data available."),
    _city("New York City", "USA", "North America", 40.7128, -74.0060, "Excellent", "Full", 0.62, "Best-in-class OSM density plus sidewalk, lighting, and accessibility data."),
    _city("Los Angeles", "USA", "North America", 34.0522, -118.2437, "Good", "Full", 0.88, "Metro GTFS, tree inventory, and heat maps."),
    _city("Houston", "USA", "North America", 29.7604, -95.3698, "Good", "Full", 0.94, "METRO GTFS and heat resilience data."),
    _city("Dallas", "USA", "North America", 32.7767, -96.7970, "Good", "Full", 0.91, "DART GTFS and pedestrian safety data."),
    _city("San Antonio", "USA", "North America", 29.4241, -98.4936, "Good", "Full", 0.97, "VIA GTFS and extreme heat urgency."),
    _city("Las Vegas", "USA", "North America", 36.1699, -115.1398, "Good", "Full", 1.00, "RTC GTFS, limited shade, and extreme heat urgency."),
    _city("Chicago", "USA", "North America", 41.8781, -87.6298, "Excellent", "Full", 0.50, "CTA GTFS with lighting, sidewalk, and accessibility portals."),
    _city("Washington DC", "USA", "North America", 38.9072, -77.0369, "Excellent", "Full", 0.68, "WMATA GTFS and comprehensive open data."),
    _city("Pittsburgh", "USA", "North America", 40.4406, -79.9959, "Good", "Full", 0.52, "PRT GTFS, steep terrain, bridges, dense neighborhoods, and strong OSM building/canopy coverage."),
    _city("San Francisco", "USA", "North America", 37.7749, -122.4194, "Excellent", "Full", 0.36, "BART and Muni GTFS with high pedestrian density."),
    _city("Seattle", "USA", "North America", 47.6062, -122.3321, "Good", "Full", 0.34, "Sound Transit GTFS with tree canopy and accessibility data."),
    _city("Denver", "USA", "North America", 39.7392, -104.9903, "Good", "Full", 0.56, "RTD GTFS and strong walkability culture."),
    _city("Boston", "USA", "North America", 42.3601, -71.0589, "Excellent", "Full", 0.48, "MBTA GTFS and pedestrian safety open data."),
    _city("Austin", "USA", "North America", 30.2672, -97.7431, "Good", "Full", 0.93, "CapMetro GTFS and tree canopy data."),
    _city("Portland", "USA", "North America", 45.5152, -122.6784, "Excellent", "Full", 0.38, "TriMet GTFS and strong pedestrian open data."),
    _city("Minneapolis", "USA", "North America", 44.9778, -93.2650, "Good", "Full", 0.32, "Metro Transit GTFS and skyway/shelter data."),
    _city("New Orleans", "USA", "North America", 29.9511, -90.0715, "Good", "Full", 0.95, "RTA GTFS with high humidity and heat urgency."),
    _city("San Diego", "USA", "North America", 32.7157, -117.1611, "Good", "Full", 0.66, "MTS GTFS and coastal microclimate data."),
    _city("Toronto", "Canada", "North America", 43.6532, -79.3832, "Excellent", "Full", 0.44, "TTC GTFS plus tree canopy, sidewalks, and accessibility data."),
    _city("Vancouver", "Canada", "North America", 49.2827, -123.1207, "Excellent", "Full", 0.30, "TransLink GTFS and strong open data."),
    _city("Montreal", "Canada", "North America", 45.5019, -73.5674, "Excellent", "Full", 0.34, "STM GTFS and underground network data."),
    _city("Mexico City", "Mexico", "North America", 19.4326, -99.1332, "Good", "Full", 0.84, "Metro GTFS and severe air quality urgency."),
    _city("Monterrey", "Mexico", "North America", 25.6866, -100.3161, "Moderate", "Partial", 0.96, "Partial GTFS with extreme summer heat."),
    _city("Guadalajara", "Mexico", "North America", 20.6597, -103.3496, "Moderate", "Full", 0.82, "Growing pedestrian infrastructure investment."),
    _city("London", "UK", "Europe", 51.5072, -0.1276, "Excellent", "Full", 0.30, "TfL GTFS with accessibility, safety, and air quality data."),
    _city("Paris", "France", "Europe", 48.8566, 2.3522, "Excellent", "Full", 0.50, "RATP GTFS plus tree, air quality, and heat island data."),
    _city("Berlin", "Germany", "Europe", 52.5200, 13.4050, "Excellent", "Full", 0.36, "BVG GTFS and strong municipal open data."),
    _city("Amsterdam", "Netherlands", "Europe", 52.3676, 4.9041, "Excellent", "Full", 0.28, "GVB GTFS with pedestrian and cycling data."),
    _city("Barcelona", "Spain", "Europe", 41.3874, 2.1686, "Excellent", "Full", 0.78, "TMB GTFS and heat island data."),
    _city("Madrid", "Spain", "Europe", 40.4168, -3.7038, "Excellent", "Full", 0.76, "EMT GTFS plus air quality and heat data."),
    _city("Rome", "Italy", "Europe", 41.9028, 12.4964, "Good", "Full", 0.74, "ATAC GTFS and Copernicus air quality data."),
    _city("Milan", "Italy", "Europe", 45.4642, 9.1900, "Good", "Full", 0.60, "ATM GTFS and strong open data."),
    _city("Vienna", "Austria", "Europe", 48.2082, 16.3738, "Excellent", "Full", 0.42, "Wiener Linien GTFS and leading city open data."),
    _city("Zurich", "Switzerland", "Europe", 47.3769, 8.5417, "Excellent", "Full", 0.34, "ZVV GTFS and high-quality city data."),
    _city("Brussels", "Belgium", "Europe", 50.8503, 4.3517, "Good", "Full", 0.38, "STIB GTFS and EU environmental data."),
    _city("Stockholm", "Sweden", "Europe", 59.3293, 18.0686, "Excellent", "Full", 0.22, "SL GTFS and strong open data."),
    _city("Copenhagen", "Denmark", "Europe", 55.6761, 12.5683, "Excellent", "Full", 0.24, "Movia GTFS and pedestrian-first data infrastructure."),
    _city("Oslo", "Norway", "Europe", 59.9139, 10.7522, "Excellent", "Full", 0.18, "Ruter GTFS and excellent open data."),
    _city("Helsinki", "Finland", "Europe", 60.1699, 24.9384, "Excellent", "Full", 0.16, "HSL GTFS and smart city pedestrian data."),
    _city("Lisbon", "Portugal", "Europe", 38.7223, -9.1393, "Good", "Full", 0.70, "Carris GTFS and heat island data."),
    _city("Athens", "Greece", "Europe", 37.9838, 23.7275, "Moderate", "Full", 0.86, "High Mediterranean heat urgency with Copernicus data."),
    _city("Warsaw", "Poland", "Europe", 52.2297, 21.0122, "Good", "Full", 0.36, "ZTM GTFS and improving city open data."),
    _city("Prague", "Czech Republic", "Europe", 50.0755, 14.4378, "Good", "Full", 0.38, "DPP GTFS and strong city open data."),
    _city("Budapest", "Hungary", "Europe", 47.4979, 19.0402, "Good", "Full", 0.54, "BKK GTFS and improving city data."),
    _city("Bucharest", "Romania", "Europe", 44.4268, 26.1025, "Moderate", "Full", 0.62, "STB GTFS and Copernicus air quality coverage."),
    _city("Istanbul", "Turkey", "Europe", 41.0082, 28.9784, "Good", "Full", 0.74, "IETT GTFS, high pedestrian density, and heat urgency."),
    _city("Dubai", "UAE", "Middle East & Africa", 25.2048, 55.2708, "Good", "Full", 1.00, "RTA GTFS and extreme heat urgency."),
    _city("Abu Dhabi", "UAE", "Middle East & Africa", 24.4539, 54.3773, "Good", "Full", 1.00, "Integrated Transport GTFS and extreme heat urgency."),
    _city("Riyadh", "Saudi Arabia", "Middle East & Africa", 24.7136, 46.6753, "Moderate", "Partial", 1.00, "Partial GTFS with extreme heat and smart city investment."),
    _city("Doha", "Qatar", "Middle East & Africa", 25.2854, 51.5310, "Moderate", "Full", 1.00, "Qatar Rail GTFS and extreme heat."),
    _city("Tel Aviv", "Israel", "Middle East & Africa", 32.0853, 34.7818, "Good", "Full", 0.86, "Strong open data and high heat urgency."),
    _city("Cairo", "Egypt", "Middle East & Africa", 30.0444, 31.2357, "Moderate", "Partial", 0.96, "Partial Metro GTFS with heat and air quality urgency."),
    _city("Lagos", "Nigeria", "Middle East & Africa", 6.5244, 3.3792, "Moderate", "Limited", 0.88, "Limited GTFS; OSM improving through community mapping."),
    _city("Nairobi", "Kenya", "Middle East & Africa", -1.2921, 36.8219, "Moderate", "Limited", 0.62, "Limited GTFS with improving open data."),
    _city("Johannesburg", "South Africa", "Middle East & Africa", -26.2041, 28.0473, "Moderate", "Full", 0.58, "Gautrain GTFS and improving city data."),
    _city("Cape Town", "South Africa", "Middle East & Africa", -33.9249, 18.4241, "Good", "Full", 0.54, "MyCiTi GTFS and strong open data."),
    _city("Tokyo", "Japan", "Asia", 35.6762, 139.6503, "Excellent", "Full", 0.78, "Full GTFS, strong pedestrian infrastructure data, humid summers."),
    _city("Osaka", "Japan", "Asia", 34.6937, 135.5023, "Excellent", "Full", 0.78, "Full GTFS and excellent pedestrian infrastructure data."),
    _city("Seoul", "South Korea", "Asia", 37.5665, 126.9780, "Excellent", "Full", 0.66, "Full GTFS and pedestrian plus air quality data."),
    _city("Beijing", "China", "Asia", 39.9042, 116.4074, "Good", "Full", 0.76, "GTFS and severe air quality urgency."),
    _city("Shanghai", "China", "Asia", 31.2304, 121.4737, "Good", "Full", 0.82, "GTFS, high pedestrian density, and heat urgency."),
    _city("Shenzhen", "China", "Asia", 22.5431, 114.0579, "Good", "Full", 0.86, "Metro GTFS and strong smart city data."),
    _city("Guangzhou", "China", "Asia", 23.1291, 113.2644, "Good", "Full", 0.88, "Metro GTFS with high humidity and heat urgency."),
    _city("Hong Kong", "China", "Asia", 22.3193, 114.1694, "Excellent", "Full", 0.82, "MTR GTFS, hills, heat, and strong open data."),
    _city("Taipei", "Taiwan", "Asia", 25.0330, 121.5654, "Excellent", "Full", 0.80, "Full GTFS plus air quality and temperature data."),
    _city("Singapore", "Singapore", "Asia", 1.3521, 103.8198, "Excellent", "Full", 1.00, "LTA GTFS and extreme heat urgency."),
    _city("Bangkok", "Thailand", "Asia", 13.7563, 100.5018, "Good", "Full", 0.96, "BTS GTFS, heat, and air quality urgency."),
    _city("Kuala Lumpur", "Malaysia", "Asia", 3.1390, 101.6869, "Good", "Full", 0.92, "Rapid KL GTFS and high heat urgency."),
    _city("Jakarta", "Indonesia", "Asia", -6.2088, 106.8456, "Moderate", "Full", 0.94, "TransJakarta GTFS with heat and air quality urgency."),
    _city("Ho Chi Minh City", "Vietnam", "Asia", 10.8231, 106.6297, "Moderate", "Limited", 0.92, "Limited GTFS and active OSM community."),
    _city("Manila", "Philippines", "Asia", 14.5995, 120.9842, "Moderate", "Full", 0.92, "LRT GTFS and high heat urgency."),
    _city("Mumbai", "India", "Asia", 19.0760, 72.8777, "Good", "Full", 0.95, "Mumbai Rail GTFS with heat, air quality, and extreme pedestrian density."),
    _city("Delhi", "India", "Asia", 28.6139, 77.2090, "Good", "Full", 0.98, "Delhi Metro GTFS with severe air quality and heat urgency."),
    _city("Bangalore", "India", "Asia", 12.9716, 77.5946, "Good", "Full", 0.72, "BMTC GTFS and growing open data adoption."),
    _city("Chennai", "India", "Asia", 13.0827, 80.2707, "Good", "Full", 0.94, "MTC GTFS with coastal heat and humidity urgency."),
    _city("Hyderabad", "India", "Asia", 17.3850, 78.4867, "Good", "Full", 0.86, "TSRTC GTFS and high heat urgency."),
    _city("Kolkata", "India", "Asia", 22.5726, 88.3639, "Good", "Full", 0.90, "Metro GTFS with high humidity and pedestrian density."),
    _city("Dhaka", "Bangladesh", "Asia", 23.8103, 90.4125, "Moderate", "Limited", 0.94, "Limited GTFS with heat, air quality, and pedestrian density urgency."),
    _city("Karachi", "Pakistan", "Asia", 24.8607, 67.0011, "Moderate", "Limited", 0.96, "Limited GTFS and extreme heat urgency."),
    _city("Sao Paulo", "Brazil", "South America", -23.5558, -46.6396, "Good", "Full", 0.72, "SPTrans GTFS with air quality and heat island data."),
    _city("Rio de Janeiro", "Brazil", "South America", -22.9068, -43.1729, "Good", "Full", 0.84, "Rio Onibus GTFS with heat and humidity urgency."),
    _city("Buenos Aires", "Argentina", "South America", -34.6037, -58.3816, "Good", "Full", 0.56, "Subte GTFS and strong pedestrian culture."),
    _city("Bogota", "Colombia", "South America", 4.7110, -74.0721, "Good", "Full", 0.42, "TransMilenio GTFS and strong walking/cycling culture."),
    _city("Lima", "Peru", "South America", -12.0464, -77.0428, "Moderate", "Partial", 0.64, "Partial Metro GTFS and growing open data."),
    _city("Santiago", "Chile", "South America", -33.4489, -70.6693, "Good", "Full", 0.60, "Metro GTFS with air quality and heat data."),
    _city("Medellin", "Colombia", "South America", 6.2442, -75.5812, "Good", "Full", 0.50, "Metro GTFS and urban innovation data culture."),
    _city("Sydney", "Australia", "Oceania", -33.8688, 151.2093, "Excellent", "Full", 0.72, "Transport NSW GTFS with heat, air quality, and accessibility data."),
    _city("Melbourne", "Australia", "Oceania", -37.8136, 144.9631, "Excellent", "Full", 0.62, "PTV GTFS, bushfire smoke, and summer heat urgency."),
    _city("Brisbane", "Australia", "Oceania", -27.4698, 153.0251, "Good", "Full", 0.86, "TransLink GTFS with high heat urgency."),
    _city("Auckland", "New Zealand", "Oceania", -36.8509, 174.7645, "Good", "Full", 0.38, "AT GTFS and strong open data culture."),
)


def haversine_km(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    r = 6371.0
    p1 = math.radians(lat1)
    p2 = math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lng2 - lng1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def list_supported_cities(region: str | None = None) -> list[dict]:
    cities: Iterable[CityCoverage] = SUPPORTED_CITIES
    if region:
        region_lower = region.lower()
        cities = (city for city in cities if city.region.lower() == region_lower)
    return [city.to_dict() for city in cities]


def nearest_supported_city(lat: float, lng: float, max_distance_km: float | None = None) -> dict | None:
    if not SUPPORTED_CITIES:
        return None
    city = min(
        SUPPORTED_CITIES,
        key=lambda candidate: haversine_km(lat, lng, candidate.lat, candidate.lng),
    )
    distance = haversine_km(lat, lng, city.lat, city.lng)
    if max_distance_km is not None and distance > max_distance_km:
        return None
    return city.to_dict(include_distance_km=distance)


def coverage_profile_for_point(lat: float, lng: float) -> dict:
    nearest = nearest_supported_city(lat, lng)
    if not nearest:
        return {"status": "unsupported", "nearest_city": None}

    distance = nearest["distance_km"]
    if distance <= 40:
        status = "native_city"
    elif distance <= 120:
        status = "metro_extended"
    else:
        status = "global_open_data"

    confidence = nearest["quality_score"]
    if status == "metro_extended":
        confidence *= 0.82
    elif status == "global_open_data":
        confidence *= 0.62

    return {
        "status": status,
        "nearest_city": nearest,
        "confidence": round(max(0.35, min(0.98, confidence)), 2),
        "coverage_count": len(SUPPORTED_CITIES),
        "launch_goal": "92 cities",
        "scale_goal": "100+ cities",
    }


# ── Active backend coverage (runtime probe) ──────────────────────────
#
# `SUPPORTED_CITIES` above is the marketing/metadata layer — cities BrightMaps
# *understands*. `ACTIVE_CITIES` below is the runtime layer — cities for which
# the backend has a working OSM extract and is allowed to run the graph router.
# Runtime probing marks each of the configured launch cities active/degraded/
# unavailable based on ingested PostGIS rows; only a subset has crime feeds.
#
# Status enum mirrors the spec's coverage tiers:
#   ACTIVE     — OSM probe passed, crime feed reachable, graph router enabled
#   DEGRADED   — partial data (e.g. OSM passed, crime unreachable)
#   UNAVAILABLE — neither OSM nor crime usable; router falls back to Google

from enum import Enum
from sqlalchemy import text

from backend.config.cities import CITIES
from backend.db import AsyncSessionLocal


class ActiveCityStatus(str, Enum):
    ACTIVE = "active"
    DEGRADED = "degraded"
    UNAVAILABLE = "unavailable"


class ActiveCity:
    """Runtime coverage record for a single city.

    Mutable: probe results update `status`, `osm_way_count`, `has_canopy_data`,
    and `last_probed_at` in place.
    """

    __slots__ = (
        "slug", "name", "bbox", "center",
        "status", "has_crime_data", "has_canopy_data", "osm_way_count",
        "last_probed_at",
    )

    def __init__(self, slug, name, bbox, center, has_crime_data):
        self.slug = slug
        self.name = name
        self.bbox = bbox  # (south, west, north, east)
        self.center = center  # (lat, lng)
        self.status = ActiveCityStatus.UNAVAILABLE
        self.has_crime_data = has_crime_data
        self.has_canopy_data = False
        self.osm_way_count = 0
        self.last_probed_at: str | None = None

    def to_dict(self) -> dict:
        return {
            "slug": self.slug,
            "name": self.name,
            "status": self.status.value,
            "bbox": list(self.bbox),
            "center": list(self.center),
            "osm_way_count": self.osm_way_count,
            "has_crime_data": self.has_crime_data,
            "has_canopy_data": self.has_canopy_data,
            "last_probed_at": self.last_probed_at,
        }


_ACTIVE_CITIES: dict[str, ActiveCity] = {
    slug: ActiveCity(
        slug,
        city.name,
        bbox=city.south_west_north_east,
        center=city.center,
        has_crime_data=slug in {"atlanta", "pittsburgh"},
    )
    for slug, city in CITIES.items()
    if city.enabled
}


def get_active_cities() -> dict[str, ActiveCity]:
    return _ACTIVE_CITIES


def active_city_for_point(lat: float, lng: float) -> ActiveCity | None:
    """Return the ActiveCity record containing (lat,lng), or None."""
    for city in _ACTIVE_CITIES.values():
        s, w, n, e = city.bbox
        if s <= lat <= n and w <= lng <= e:
            return city
    return None


async def probe_active_city(city: ActiveCity) -> ActiveCity:
    """Probe PostGIS for ingested spatial data within a city.

    Mutates `city.status`, `.osm_way_count`, `.has_canopy_data`,
    and `.last_probed_at`.
    """
    import datetime as _dt
    import logging

    city.last_probed_at = _dt.datetime.utcnow().isoformat() + "Z"
    try:
        async with AsyncSessionLocal() as session:
            ways_result = await session.execute(
                text("SELECT COUNT(*) FROM osm_ways WHERE city = :city"),
                {"city": city.slug},
            )
            canopy_result = await session.execute(
                text(
                    """
                    SELECT
                      (SELECT COUNT(*) FROM canopy_grid WHERE city = :city)
                      + (SELECT COUNT(*) FROM osm_trees WHERE city = :city)
                    """
                ),
                {"city": city.slug},
            )
            city.osm_way_count = int(ways_result.scalar_one() or 0)
            city.has_canopy_data = int(canopy_result.scalar_one() or 0) >= 50
    except Exception as exc:
        logging.getLogger("brightmaps.coverage").warning("PostGIS coverage probe failed for %s: %s", city.slug, exc)
        city.status = ActiveCityStatus.UNAVAILABLE
        return city

    if city.osm_way_count >= 500:
        city.status = ActiveCityStatus.ACTIVE
    elif city.osm_way_count >= 100:
        city.status = ActiveCityStatus.DEGRADED
    else:
        city.status = ActiveCityStatus.UNAVAILABLE
    return city

async def run_startup_probe() -> None:
    """Run PostGIS coverage probes for every configured active city."""
    import asyncio as _asyncio
    import logging as _logging
    log = _logging.getLogger("brightmaps.coverage")
    for city in _ACTIVE_CITIES.values():
        await probe_active_city(city)
        await _asyncio.sleep(0.05)
    for c in _ACTIVE_CITIES.values():
        log.info(
            "Coverage probe: %s = %s (ways=%d, canopy=%s)",
            c.slug, c.status.value, c.osm_way_count, c.has_canopy_data,
        )
