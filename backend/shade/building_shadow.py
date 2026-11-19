"""Building footprint shadow projection and segment intersection logic."""

from __future__ import annotations

from dataclasses import dataclass
import math

from shapely.affinity import translate
from shapely.geometry import LineString, MultiPolygon, Polygon
from shapely.ops import unary_union

from .solar import SolarPosition, shadow_direction_deg, shadow_length_multiplier


FootprintGeometry = Polygon | MultiPolygon


@dataclass
class BuildingRecord:
    footprint: FootprintGeometry
    height_m: float
    centroid_lat: float


def _meters_to_degrees(dx_m: float, dy_m: float, lat: float) -> tuple[float, float]:
    lat_rad = math.radians(lat)
    cos_lat = max(0.01, abs(math.cos(lat_rad)))
    return dx_m / (111320.0 * cos_lat), dy_m / 111320.0


def project_shadow_for_footprint(
    footprint: FootprintGeometry,
    height_m: float,
    centroid_lat: float,
    solar: SolarPosition,
) -> Polygon | MultiPolygon | None:
    """Project any footprint (a building polygon, a tree's circular crown,
    etc.) into a shadow polygon for a solar position. This is the shared
    geometry math behind `project_shadow` (buildings) and canopy.py's tree
    shadow projection — only the footprint shape differs between them."""
    mult = shadow_length_multiplier(solar.elevation_deg)
    if mult is None or height_m <= 0:
        return None

    shadow_length_m = min(height_m * mult, 500.0)
    shadow_dir_rad = math.radians(shadow_direction_deg(solar.azimuth_deg))
    dx_m = shadow_length_m * math.sin(shadow_dir_rad)
    dy_m = shadow_length_m * math.cos(shadow_dir_rad)
    dlon, dlat = _meters_to_degrees(dx_m, dy_m, centroid_lat)

    translated = translate(footprint, xoff=dlon, yoff=dlat)

    # A pure union of original and translated footprints leaves gaps for long
    # shadows. Convex hull gives the swept area expected by the routing overlay.
    swept = unary_union([footprint, translated]).convex_hull
    if swept.is_empty:
        return None
    return swept


def project_shadow(building: BuildingRecord, solar: SolarPosition) -> Polygon | MultiPolygon | None:
    """Project a building footprint into a shadow polygon for a solar position."""
    return project_shadow_for_footprint(building.footprint, building.height_m, building.centroid_lat, solar)


def compute_segment_building_shade(
    segment_line: LineString,
    buildings: list[BuildingRecord],
    solar: SolarPosition,
    segment_length_m: float,
) -> float:
    """Return fraction of a segment covered by building shadows."""
    del segment_length_m  # Shapely length ratio is used in the segment CRS.
    if not solar.is_daylight or not buildings:
        return 0.0

    shadow_polygons = []
    for building in buildings:
        shadow = project_shadow(building, solar)
        if shadow is not None and shadow.is_valid:
            shadow_polygons.append(shadow)

    if not shadow_polygons:
        return 0.0

    combined_shadow = unary_union(shadow_polygons)
    shaded_portion = segment_line.intersection(combined_shadow)
    if shaded_portion.is_empty or segment_line.length == 0:
        return 0.0

    return min(1.0, max(0.0, shaded_portion.length / segment_line.length))

