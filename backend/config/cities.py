"""Canonical city configuration for PostGIS spatial ingest and runtime lookup."""
from __future__ import annotations

from dataclasses import dataclass


@dataclass(frozen=True)
class CityConfig:
    name: str
    slug: str
    bbox: tuple[float, float, float, float]  # (min_lon, min_lat, max_lon, max_lat)
    timezone: str
    enabled: bool = True
    has_buildings: bool = True

    @property
    def south_west_north_east(self) -> tuple[float, float, float, float]:
        min_lon, min_lat, max_lon, max_lat = self.bbox
        return (min_lat, min_lon, max_lat, max_lon)

    @property
    def center(self) -> tuple[float, float]:
        min_lon, min_lat, max_lon, max_lat = self.bbox
        return ((min_lat + max_lat) / 2.0, (min_lon + max_lon) / 2.0)


CITIES: dict[str, CityConfig] = {
    "atlanta": CityConfig(
        name="Atlanta",
        slug="atlanta",
        bbox=(-84.9, 33.4, -84.0, 34.2),
        timezone="America/New_York",
        has_buildings=True,
    ),
    "phoenix": CityConfig(
        name="Phoenix",
        slug="phoenix",
        bbox=(-112.8, 33.0, -111.5, 33.9),
        timezone="America/Phoenix",
        has_buildings=True,
    ),
    "miami": CityConfig(
        name="Miami",
        slug="miami",
        bbox=(-80.7, 25.4, -80.0, 26.3),
        timezone="America/New_York",
        has_buildings=True,
    ),
    "houston": CityConfig(
        name="Houston",
        slug="houston",
        bbox=(-95.9, 29.4, -94.9, 30.2),
        timezone="America/Chicago",
        has_buildings=True,
    ),
    "dallas": CityConfig(
        name="Dallas",
        slug="dallas",
        bbox=(-97.5, 32.4, -96.4, 33.3),
        timezone="America/Chicago",
        has_buildings=True,
    ),
    "nyc": CityConfig(
        name="New York City",
        slug="nyc",
        bbox=(-74.5, 40.4, -73.6, 41.1),
        timezone="America/New_York",
        has_buildings=True,
    ),
    "chicago": CityConfig(
        name="Chicago",
        slug="chicago",
        bbox=(-88.3, 41.5, -87.5, 42.3),
        timezone="America/Chicago",
        has_buildings=True,
    ),
    "los_angeles": CityConfig(
        name="Los Angeles",
        slug="los_angeles",
        bbox=(-118.7, 33.7, -117.6, 34.4),
        timezone="America/Los_Angeles",
        has_buildings=True,
    ),
    "san_francisco": CityConfig(
        name="San Francisco",
        slug="san_francisco",
        bbox=(-122.6, 37.4, -121.7, 38.0),
        timezone="America/Los_Angeles",
        has_buildings=True,
    ),
    "washington_dc": CityConfig(
        name="Washington DC",
        slug="washington_dc",
        bbox=(-77.5, 38.7, -76.8, 39.2),
        timezone="America/New_York",
        has_buildings=True,
    ),
    "boston": CityConfig(
        name="Boston",
        slug="boston",
        bbox=(-71.5, 42.1, -70.8, 42.6),
        timezone="America/New_York",
        has_buildings=True,
    ),
    "seattle": CityConfig(
        name="Seattle",
        slug="seattle",
        bbox=(-122.5, 47.3, -121.9, 47.8),
        timezone="America/Los_Angeles",
        has_buildings=True,
    ),
    "austin": CityConfig(
        name="Austin",
        slug="austin",
        bbox=(-98.1, 30.0, -97.4, 30.7),
        timezone="America/Chicago",
        has_buildings=True,
    ),
    "denver": CityConfig(
        name="Denver",
        slug="denver",
        bbox=(-105.3, 39.5, -104.6, 40.0),
        timezone="America/Denver",
        has_buildings=True,
    ),
    "nashville": CityConfig(
        name="Nashville",
        slug="nashville",
        bbox=(-87.1, 35.9, -86.4, 36.4),
        timezone="America/Chicago",
        has_buildings=True,
    ),
    "portland": CityConfig(
        name="Portland",
        slug="portland",
        bbox=(-123.0, 45.3, -122.3, 45.7),
        timezone="America/Los_Angeles",
        has_buildings=True,
    ),
    "san_diego": CityConfig(
        name="San Diego",
        slug="san_diego",
        bbox=(-117.4, 32.5, -116.8, 33.1),
        timezone="America/Los_Angeles",
        has_buildings=True,
    ),
    "philadelphia": CityConfig(
        name="Philadelphia",
        slug="philadelphia",
        bbox=(-75.5, 39.8, -74.9, 40.2),
        timezone="America/New_York",
        has_buildings=True,
    ),
    "new_orleans": CityConfig(
        name="New Orleans",
        slug="new_orleans",
        bbox=(-90.4, 29.8, -89.6, 30.2),
        timezone="America/Chicago",
        has_buildings=True,
    ),
    "tampa": CityConfig(
        name="Tampa",
        slug="tampa",
        bbox=(-82.8, 27.7, -82.1, 28.2),
        timezone="America/New_York",
        has_buildings=True,
    ),
    "charlotte": CityConfig(
        name="Charlotte",
        slug="charlotte",
        bbox=(-81.2, 35.0, -80.5, 35.5),
        timezone="America/New_York",
        has_buildings=True,
    ),
    "birmingham": CityConfig(
        name="Birmingham",
        slug="birmingham",
        bbox=(-87.1, 33.3, -86.5, 33.7),
        timezone="America/Chicago",
        has_buildings=True,
    ),
    "savannah": CityConfig(
        name="Savannah",
        slug="savannah",
        bbox=(-81.4, 31.9, -80.9, 32.2),
        timezone="America/New_York",
        has_buildings=True,
    ),
    "charleston": CityConfig(
        name="Charleston",
        slug="charleston",
        bbox=(-80.3, 32.6, -79.8, 33.0),
        timezone="America/New_York",
        has_buildings=True,
    ),
    "salt_lake_city": CityConfig(
        name="Salt Lake City",
        slug="salt_lake_city",
        bbox=(-112.2, 40.4, -111.6, 40.9),
        timezone="America/Denver",
        has_buildings=True,
    ),
}


def enabled_cities() -> dict[str, CityConfig]:
    return {slug: city for slug, city in CITIES.items() if city.enabled}


def city_for_coordinate(lat: float, lon: float, *, enabled_only: bool = False) -> CityConfig | None:
    candidates = enabled_cities() if enabled_only else CITIES
    for city in candidates.values():
        min_lon, min_lat, max_lon, max_lat = city.bbox
        if min_lat <= lat <= max_lat and min_lon <= lon <= max_lon:
            return city
    return None


def city_for_bbox(
    south: float,
    west: float,
    north: float,
    east: float,
    *,
    enabled_only: bool = False,
) -> CityConfig | None:
    return city_for_coordinate((south + north) / 2.0, (west + east) / 2.0, enabled_only=enabled_only)


def city_for_polyline(polylines: list[list[list[float]]], *, enabled_only: bool = False) -> CityConfig | None:
    coords = [coord for polyline in polylines for coord in polyline if len(coord) >= 2]
    if not coords:
        return None
    # Resolve to a city only when EVERY point lies inside that one city's bbox.
    # If any point falls outside (a route that leaves the metro), return None so
    # the caller uses nationwide NLCD for the whole route instead of producing a
    # city-fusion result with coverage holes on the out-of-bbox portion.
    centroid_lon = sum(coord[0] for coord in coords) / len(coords)
    centroid_lat = sum(coord[1] for coord in coords) / len(coords)
    city = city_for_coordinate(centroid_lat, centroid_lon, enabled_only=enabled_only)
    if city is None:
        return None
    min_lon, min_lat, max_lon, max_lat = city.bbox
    for coord in coords:
        lon, lat = coord[0], coord[1]
        if not (min_lat <= lat <= max_lat and min_lon <= lon <= max_lon):
            return None
    return city


