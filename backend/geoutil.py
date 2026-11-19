"""Shared geospatial utilities — route corridor polygon generation."""
import math
from typing import List

from shapely.geometry import LineString
from shapely.ops import unary_union

# Meters per degree of latitude (constant globally)
_METERS_PER_DEG_LAT = 111_320.0


def route_corridor_poly_str(
    polylines: List[List],
    buffer_m: float = 120.0,
    max_vertices: int = 50,
) -> str:
    """
    Build an Overpass ``poly:`` query string for a corridor around one or more
    route polylines.

    Each polyline is a list of ``[lng, lat]`` pairs (GeoJSON coordinate order).
    The corridor is created by buffering the merged route geometry by ``buffer_m``
    metres, simplifying to at most ``max_vertices`` polygon vertices, then
    formatting as the space-separated ``"lat1 lon1 lat2 lon2 ..."`` string that
    the Overpass ``(poly:"...")`` filter expects.

    Returns an empty string if the input contains no valid line segments.
    """
    all_pts = [pt for pl in polylines for pt in pl]
    if not all_pts:
        return ""

    center_lat = sum(pt[1] for pt in all_pts) / len(all_pts)
    lng_m = _METERS_PER_DEG_LAT * math.cos(math.radians(center_lat))
    lat_m = _METERS_PER_DEG_LAT

    # Project into a local metres space centred on the route so Shapely buffer
    # distances are accurate regardless of latitude.
    lines = []
    for pl in polylines:
        if len(pl) >= 2:
            pts_m = [(pt[0] * lng_m, pt[1] * lat_m) for pt in pl]
            lines.append(LineString(pts_m))

    if not lines:
        return ""

    merged = unary_union(lines) if len(lines) > 1 else lines[0]

    # resolution=4 → 16 arc segments per circle; enough for a smooth buffer
    # without generating too many vertices.
    buffered = merged.buffer(buffer_m, resolution=4)
    if buffered.is_empty:
        return ""

    # Simplify — tolerance = 20 % of buffer radius keeps the shape tight but
    # trims redundant collinear vertices.
    simplified = buffered.simplify(buffer_m * 0.2, preserve_topology=True)

    # If the result is a MultiPolygon (disconnected corridors), use convex hull
    # so Overpass receives a single polygon.
    if hasattr(simplified, "geoms"):
        simplified = simplified.convex_hull

    coords = list(simplified.exterior.coords)

    # Downsample if still above the vertex budget.
    if len(coords) > max_vertices:
        step = max(1, len(coords) // max_vertices)
        coords = coords[::step]
        # Always re-close the ring after downsampling.
        if coords[0] != coords[-1]:
            coords.append(coords[0])

    # Convert back to geographic degrees and format as "lat lon lat lon ..."
    parts = [
        f"{round(y / lat_m, 6)} {round(x / lng_m, 6)}"
        for x, y in coords
    ]
    return " ".join(parts)
