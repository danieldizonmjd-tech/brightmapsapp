"""Score routes by green space coverage — tree canopy, parks, and natural features."""

import asyncio
import hashlib
import logging
import math
from dataclasses import dataclass, field
from typing import List, Optional, Tuple

import httpx
from cachetools import TTLCache
from shapely.geometry import Point, LineString
from shapely.ops import nearest_points

from backend.config import OVERPASS_URL
from backend.geoutil import route_corridor_poly_str
from backend.redis_store import RedisBackedTTLCache
from backend.spatial_queries import fetch_green_features_postgis, should_use_postgis_for_polylines
from backend.trees import fetch_tree_canopy_corridor, DEFAULT_TREE_RADIUS

logger = logging.getLogger("brightmaps.green_scorer")

# Fallback Overpass servers
OVERPASS_SERVERS = [
    OVERPASS_URL,
    "https://overpass.kumi.systems/api/interpreter",
    "https://maps.mail.ru/osm/tools/overpass/api/interpreter",
]

# Cache for green features (1 hour TTL)
_green_cache: TTLCache = RedisBackedTTLCache(
    maxsize=100,
    ttl=3600,
    namespace="green_scorer",
)

# Metres per degree of latitude (constant globally)
_METERS_PER_DEG_LAT = 111_320.0


@dataclass
class GreenEstimate:
    """Green space scoring result for a route segment or full route."""

    green_score: float  # 0.0 = bare concrete, 1.0 = tree-lined/park
    tree_canopy_pct: float  # Percentage of route under tree canopy (0-100)
    park_proximity_m: float  # Distance to nearest park in metres
    green_label: str  # Human-readable label
    green_sources: List[str] = field(default_factory=list)  # e.g., ["street trees", "adjacent park"]


def _cache_key_from_coords(coords: List[List[float]]) -> str:
    """Generate a cache key from route coordinates (simplified to 3 decimal places)."""
    rounded = [(round(c[0], 3), round(c[1], 3)) for c in coords]
    key_str = str(rounded)
    return hashlib.md5(key_str.encode()).hexdigest()[:16]


async def _run_overpass_query(query: str) -> Optional[dict]:
    """Execute an Overpass query against all mirrors; return the first success."""

    async def _fetch_one(server_url: str, client: httpx.AsyncClient):
        resp = await client.post(server_url, data={"data": query}, timeout=25)
        resp.raise_for_status()
        return resp.json()

    data = None
    async with httpx.AsyncClient() as client:
        tasks = [asyncio.create_task(_fetch_one(url, client)) for url in OVERPASS_SERVERS]
        try:
            for fut in asyncio.as_completed(tasks, timeout=27):
                try:
                    data = await fut
                    break
                except Exception as e:
                    logger.warning("Overpass green query error: %s", e)
                    continue
        except Exception:
            data = None
        finally:
            for t in tasks:
                if not t.done():
                    t.cancel()
    return data


def _parse_green_features(data: dict) -> dict:
    """
    Extract green features from Overpass JSON response.

    Returns a dict with:
      - parks: list of park/forest/wood polygons with coords
      - grass_areas: list of grass/meadow areas
      - trees: list of individual tree nodes (separate from tree_canopy fetch)
      - street_info: list of street ways with tags (tree_lined, surface, etc.)
      - penalties: list of penalty areas (industrial, commercial, motorway)
    """
    nodes = {}
    for el in data.get("elements", []):
        if el["type"] == "node" and "lat" in el and "lon" in el:
            nodes[el["id"]] = (el["lon"], el["lat"])

    parks = []
    grass_areas = []
    trees = []
    street_info = []
    penalties = []

    for el in data.get("elements", []):
        tags = el.get("tags", {})
        el_type = el["type"]

        # Individual trees
        if el_type == "node" and tags.get("natural") == "tree":
            trees.append({
                "lat": el["lat"],
                "lng": el["lon"],
            })

        # Parks, forests, woods (ways)
        if el_type == "way":
            coords = []
            for nid in el.get("nodes", []):
                if nid in nodes:
                    coords.append(list(nodes[nid]))

            if len(coords) >= 3:
                leisure = tags.get("leisure", "")
                landuse = tags.get("landuse", "")
                natural = tags.get("natural", "")

                if leisure == "park" or landuse in ("forest", "meadow") or natural in ("wood", "grassland"):
                    parks.append({
                        "type": leisure or landuse or natural,
                        "coords": coords,
                        "center": _polygon_centroid(coords),
                    })
                elif landuse == "grass":
                    grass_areas.append({
                        "type": "grass",
                        "coords": coords,
                        "center": _polygon_centroid(coords),
                    })

            # Street attributes
            highway = tags.get("highway", "")
            if highway:
                center_lat = sum(c[1] for c in coords) / len(coords) if coords else 0
                center_lng = sum(c[0] for c in coords) / len(coords) if coords else 0
                street_info.append({
                    "highway": highway,
                    "tree_lined": tags.get("tree_lined") == "yes",
                    "surface": tags.get("surface", ""),
                    "center": (center_lng, center_lat),
                })

            # Penalty areas
            if landuse in ("industrial", "commercial"):
                penalties.append({
                    "type": landuse,
                    "coords": coords,
                    "center": _polygon_centroid(coords),
                })
            if highway == "motorway":
                penalties.append({
                    "type": "motorway",
                    "coords": coords if len(coords) >= 2 else [],
                    "center": _polygon_centroid(coords) if coords else None,
                })

    return {
        "parks": parks,
        "grass_areas": grass_areas,
        "trees": trees,
        "street_info": street_info,
        "penalties": penalties,
    }


def _polygon_centroid(coords: List[List[float]]) -> Tuple[float, float]:
    """Calculate centroid of a polygon (simple average for now)."""
    if not coords:
        return (0.0, 0.0)
    lng = sum(c[0] for c in coords) / len(coords)
    lat = sum(c[1] for c in coords) / len(coords)
    return (lng, lat)


async def fetch_green_features_corridor(
    polylines: List[List],
    buffer_m: float = 200.0,
) -> dict:
    """
    Fetch green space features within a corridor around route polylines.

    Queries parks, forests, grass, street attributes, and penalty areas.

    Args:
        polylines: list of polylines, each a list of [lng, lat] pairs.
        buffer_m: corridor half-width in metres (default 200m for parks detection).

    Returns dict with parks, grass_areas, trees, street_info, penalties.
    """
    poly_str = route_corridor_poly_str(polylines, buffer_m=buffer_m)
    if not poly_str:
        return {"parks": [], "grass_areas": [], "trees": [], "street_info": [], "penalties": []}

    key = "green:" + hashlib.md5(poly_str.encode()).hexdigest()[:16]
    if key in _green_cache:
        return _green_cache[key]

    city = should_use_postgis_for_polylines(polylines)
    if city:
        features = await fetch_green_features_postgis(city, polylines, buffer_m=buffer_m)
        _green_cache[key] = features
        return features

    # Query for green features, street attributes, and penalty areas
    query = f"""
    [out:json][timeout:25];
    (
      way["leisure"="park"](poly:"{poly_str}");
      way["landuse"="forest"](poly:"{poly_str}");
      way["natural"="wood"](poly:"{poly_str}");
      way["natural"="grassland"](poly:"{poly_str}");
      way["landuse"="grass"](poly:"{poly_str}");
      way["landuse"="meadow"](poly:"{poly_str}");
      node["natural"="tree"](poly:"{poly_str}");
      way["highway"]["tree_lined"](poly:"{poly_str}");
      way["highway"="pedestrian"](poly:"{poly_str}");
      way["landuse"="industrial"](poly:"{poly_str}");
      way["landuse"="commercial"](poly:"{poly_str}");
      way["highway"="motorway"](poly:"{poly_str}");
    );
    out body;
    >;
    out skel qt;
    """

    data = await _run_overpass_query(query)
    if data is None:
        logger.error("All Overpass servers failed for green features corridor query")
        return {"parks": [], "grass_areas": [], "trees": [], "street_info": [], "penalties": []}

    features = _parse_green_features(data)
    _green_cache[key] = features
    logger.info(
        "Green features corridor: %d parks, %d grass areas, %d trees, %d streets, %d penalties",
        len(features["parks"]),
        len(features["grass_areas"]),
        len(features["trees"]),
        len(features["street_info"]),
        len(features["penalties"]),
    )
    return features


def _distance_metres(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    """Calculate approximate distance in metres between two points (Haversine)."""
    R = 6371000  # Earth radius in metres
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    d_phi = math.radians(lat2 - lat1)
    d_lambda = math.radians(lng2 - lng1)
    a = math.sin(d_phi / 2) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(d_lambda / 2) ** 2
    return 2 * R * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def _point_to_polygon_distance(
    point_lng: float,
    point_lat: float,
    polygon_coords: List[List[float]],
) -> float:
    """Calculate minimum distance from a point to a polygon in metres."""
    if not polygon_coords or len(polygon_coords) < 3:
        return float("inf")

    # Approximate conversion to metres at this latitude
    lat_m = _METERS_PER_DEG_LAT
    lng_m = _METERS_PER_DEG_LAT * math.cos(math.radians(point_lat))

    # Convert to approximate metre coordinates
    point = Point(point_lng * lng_m, point_lat * lat_m)
    ring_coords = [(c[0] * lng_m, c[1] * lat_m) for c in polygon_coords]
    ring = LineString(ring_coords)  # Use the ring as a line for distance calc

    return point.distance(ring)


def compute_tree_canopy_pct(
    route_coords: List[List[float]],
    trees: List[dict],
    canopy_radius_m: float = 10.0,
) -> Tuple[float, int]:
    """
    Compute percentage of route points within tree canopy.

    Args:
        route_coords: list of [lng, lat] pairs along the route.
        trees: list of tree dicts from fetch_tree_canopy_corridor.
        canopy_radius_m: radius to consider as "under canopy" from tree centre.

    Returns:
        (canopy_percentage, count_under_canopy)
    """
    if not route_coords or not trees:
        return (0.0, 0)

    # Build list of tree points with their radii
    tree_points = []
    for t in trees:
        if t.get("type") == "tree":
            radius = t.get("radius", DEFAULT_TREE_RADIUS)
            tree_points.append((t["lng"], t["lat"], radius))
        elif t.get("type") == "tree_row":
            # Tree rows provide coverage along their length
            for coord in t.get("coords", []):
                tree_points.append((coord[0], coord[1], t.get("width", 6.0) / 2))

    if not tree_points:
        return (0.0, 0)

    count_under = 0
    sample_lat = route_coords[0][1] if route_coords else 33.749  # Atlanta default
    lng_m = _METERS_PER_DEG_LAT * math.cos(math.radians(sample_lat))
    lat_m = _METERS_PER_DEG_LAT

    for coord in route_coords:
        pt_lng, pt_lat = coord[0], coord[1]
        for tree_lng, tree_lat, radius in tree_points:
            # Quick bounding box check (in degrees, approximate)
            deg_threshold = (radius + canopy_radius_m) / lng_m
            if abs(pt_lng - tree_lng) > deg_threshold or abs(pt_lat - tree_lat) > deg_threshold * (lng_m / lat_m):
                continue
            # Precise distance check
            dist = _distance_metres(pt_lat, pt_lng, tree_lat, tree_lng)
            if dist <= radius + canopy_radius_m:
                count_under += 1
                break

    pct = (count_under / len(route_coords)) * 100 if route_coords else 0
    return (round(pct, 1), count_under)


def compute_park_proximity_factor(
    route_coords: List[List[float]],
    parks: List[dict],
) -> Tuple[float, float, bool]:
    """
    Compute park proximity factor and find nearest park distance.

    Args:
        route_coords: list of [lng, lat] pairs.
        parks: list of park feature dicts with 'center' and 'coords'.

    Returns:
        (proximity_factor: 0.0-1.0, nearest_park_m, passes_through_park)
    """
    if not parks or not route_coords:
        return (0.0, float("inf"), False)

    min_dist = float("inf")
    passes_through = False

    for coord in route_coords:
        pt_lng, pt_lat = coord[0], coord[1]
        for park in parks:
            # Check if point is inside park (rough check via centroid distance)
            center = park.get("center", (0, 0))
            dist = _distance_metres(pt_lat, pt_lng, center[1], center[0])
            if dist < min_dist:
                min_dist = dist

            # Check if route passes through park polygon
            if park.get("coords"):
                poly_dist = _point_to_polygon_distance(pt_lng, pt_lat, park["coords"])
                if poly_dist < 5:  # Within 5m of park boundary = "passing through"
                    passes_through = True
                if poly_dist < min_dist:
                    min_dist = poly_dist

    # Compute factor: 1.0 if inside/through, 0.0 if > 200m away
    if passes_through or min_dist < 10:
        factor = 1.0
    elif min_dist < 50:
        factor = 0.7
    elif min_dist < 100:
        factor = 0.4
    elif min_dist < 200:
        factor = 0.2
    else:
        factor = 0.0

    return (factor, min_dist if min_dist != float("inf") else -1, passes_through)


def compute_street_bonuses(
    route_coords: List[List[float]],
    street_info: List[dict],
    grass_areas: List[dict],
) -> Tuple[float, List[str]]:
    """
    Compute bonuses from street attributes and grass surfaces.

    Returns:
        (total_bonus, list of bonus sources)
    """
    bonuses = 0.0
    sources = []

    # Check for tree-lined streets
    tree_lined_count = sum(1 for s in street_info if s.get("tree_lined"))
    if tree_lined_count > 0:
        bonuses += 0.2
        sources.append("tree-lined boulevard")

    # Check for pedestrian streets (typically greener)
    pedestrian_count = sum(1 for s in street_info if s.get("highway") == "pedestrian")
    if pedestrian_count > 0:
        bonuses += 0.1
        sources.append("pedestrian street")

    # Check for grass/natural surfaces
    grass_surfaces = sum(1 for s in street_info if s.get("surface") in ("grass", "ground", "earth", "dirt"))
    if grass_surfaces > 0:
        bonuses += 0.15
        sources.append("natural surface")

    # Nearby grass areas
    if grass_areas:
        bonuses += 0.05
        sources.append("grass areas nearby")

    return (min(bonuses, 0.5), sources)  # Cap at 0.5


def compute_penalties(
    route_coords: List[List[float]],
    penalties: List[dict],
) -> Tuple[float, List[str]]:
    """
    Compute penalties from industrial/commercial areas and motorways.

    Returns:
        (total_penalty, list of penalty sources)
    """
    total_penalty = 0.0
    penalty_sources = []

    if not penalties or not route_coords:
        return (0.0, [])

    # Check proximity to penalty areas
    for coord in route_coords:
        pt_lng, pt_lat = coord[0], coord[1]
        for penalty in penalties:
            center = penalty.get("center")
            if not center:
                continue

            dist = _distance_metres(pt_lat, pt_lng, center[1], center[0])
            penalty_type = penalty.get("type", "unknown")

            # Apply penalty based on proximity
            if dist < 100:
                if penalty_type == "industrial" and "industrial zone" not in penalty_sources:
                    total_penalty += 0.2
                    penalty_sources.append("industrial zone")
                elif penalty_type == "motorway" and "near motorway" not in penalty_sources:
                    total_penalty += 0.15
                    penalty_sources.append("near motorway")
                elif penalty_type == "commercial" and "commercial strip" not in penalty_sources:
                    total_penalty += 0.1
                    penalty_sources.append("commercial strip")
                break  # Only count once per route

    return (min(total_penalty, 0.5), penalty_sources)  # Cap at 0.5


def compute_green_score(
    tree_canopy_pct: float,
    park_proximity_factor: float,
    green_bonuses: float,
    penalties: float,
) -> float:
    """
    Compute composite green score.

    Args:
        tree_canopy_pct: 0-100 percentage of route under tree canopy.
        park_proximity_factor: 0.0-1.0 based on park proximity.
        green_bonuses: Sum of street/surface bonuses (capped 0-0.5).
        penalties: Sum of penalties (capped 0-0.5).

    Returns:
        float: 0.0-1.0 green score.
    """
    # Normalize canopy percentage to 0-1 (50% canopy = 0.5 contribution)
    canopy_factor = min(tree_canopy_pct / 100.0, 1.0)

    # Base score: 50% canopy weight, 30% park proximity weight
    base = (canopy_factor * 0.5) + (park_proximity_factor * 0.3)

    # Apply bonuses and penalties
    score = base + green_bonuses - penalties

    return max(0.0, min(1.0, score))


def green_to_label(score: float) -> str:
    """Convert green score to human-readable label."""
    if score >= 0.8:
        return "Tree-Lined Paradise"
    elif score >= 0.6:
        return "Leafy Route"
    elif score >= 0.4:
        return "Some Greenery"
    elif score >= 0.2:
        return "Urban"
    else:
        return "Concrete Jungle"


def _sample_route_points(
    route_coords: List[List[float]],
    interval_m: float = 20.0,
) -> List[List[float]]:
    """Sample points along route at regular intervals for scoring."""
    if len(route_coords) < 2:
        return route_coords

    sampled = [route_coords[0]]
    accumulated = 0.0

    for i in range(1, len(route_coords)):
        prev = route_coords[i - 1]
        curr = route_coords[i]
        dist = _distance_metres(prev[1], prev[0], curr[1], curr[0])
        accumulated += dist

        if accumulated >= interval_m:
            sampled.append(curr)
            accumulated = 0.0

    # Always include last point
    if sampled[-1] != route_coords[-1]:
        sampled.append(route_coords[-1])

    return sampled


class GreenScorer:
    """Score routes by green space coverage and environmental quality."""

    def __init__(self):
        self._sample_interval_m = 20.0  # Sample every 20m for scoring

    async def score_segment(self, segment_data: dict) -> GreenEstimate:
        """
        Score greenery for a single segment.

        Args:
            segment_data: dict with 'coords' (list of [lng, lat]), optional 'trees', 'parks'.

        Returns:
            GreenEstimate for this segment.
        """
        coords = segment_data.get("coords", [])
        if not coords:
            return GreenEstimate(
                green_score=0.0,
                tree_canopy_pct=0.0,
                park_proximity_m=-1,
                green_label="Unknown",
                green_sources=[],
            )

        # Fetch green features if not provided
        trees = segment_data.get("trees")
        green_features = segment_data.get("green_features")

        if trees is None:
            trees = await fetch_tree_canopy_corridor([coords], buffer_m=50.0)

        if green_features is None:
            green_features = await fetch_green_features_corridor([coords], buffer_m=200.0)

        parks = green_features.get("parks", [])
        grass_areas = green_features.get("grass_areas", [])
        street_info = green_features.get("street_info", [])
        penalties_data = green_features.get("penalties", [])

        # Sample points for efficient scoring
        sampled = _sample_route_points(coords, self._sample_interval_m)

        # Compute individual factors
        canopy_pct, _ = compute_tree_canopy_pct(sampled, trees)
        park_factor, park_dist, passes_through = compute_park_proximity_factor(sampled, parks)
        bonuses, bonus_sources = compute_street_bonuses(sampled, street_info, grass_areas)
        penalty, penalty_sources = compute_penalties(sampled, penalties_data)

        # Build green sources list
        sources = []
        if canopy_pct > 20:
            sources.append("street trees")
        if passes_through:
            sources.append("passes through park")
        elif park_factor > 0.5:
            sources.append("adjacent park")
        elif park_factor > 0:
            sources.append("park nearby")
        sources.extend(bonus_sources)

        # Compute final score
        score = compute_green_score(canopy_pct, park_factor, bonuses, penalty)
        label = green_to_label(score)

        return GreenEstimate(
            green_score=round(score, 2),
            tree_canopy_pct=canopy_pct,
            park_proximity_m=round(park_dist, 1) if park_dist >= 0 else -1,
            green_label=label,
            green_sources=sources,
        )

    async def score_route(self, route_coords: List[List[float]]) -> dict:
        """
        Score entire route for green space coverage.

        Args:
            route_coords: list of [lng, lat] pairs for the full route.

        Returns:
            dict with 'green_score', 'canopy_pct', 'label', 'park_proximity_m',
            'sources', and 'highlights' (notable green features along route).
        """
        if not route_coords or len(route_coords) < 2:
            return {
                "green_score": 0.0,
                "canopy_pct": 0.0,
                "label": "Unknown",
                "park_proximity_m": -1,
                "sources": [],
                "highlights": [],
            }

        # Fetch all green data for the route
        trees, green_features = await asyncio.gather(
            fetch_tree_canopy_corridor([route_coords], buffer_m=50.0),
            fetch_green_features_corridor([route_coords], buffer_m=200.0),
        )

        parks = green_features.get("parks", [])
        grass_areas = green_features.get("grass_areas", [])
        street_info = green_features.get("street_info", [])
        penalties_data = green_features.get("penalties", [])

        # Sample points for efficient scoring
        sampled = _sample_route_points(route_coords, self._sample_interval_m)

        # Compute individual factors
        canopy_pct, canopy_count = compute_tree_canopy_pct(sampled, trees)
        park_factor, park_dist, passes_through = compute_park_proximity_factor(sampled, parks)
        bonuses, bonus_sources = compute_street_bonuses(sampled, street_info, grass_areas)
        penalty, penalty_sources = compute_penalties(sampled, penalties_data)

        # Build sources list
        sources = []
        if canopy_pct > 20:
            sources.append("street trees")
        if passes_through:
            sources.append("passes through park")
        elif park_factor > 0.5:
            sources.append("adjacent park")
        elif park_factor > 0:
            sources.append("park nearby")
        sources.extend(bonus_sources)

        # Compute final score
        score = compute_green_score(canopy_pct, park_factor, bonuses, penalty)
        label = green_to_label(score)

        # Build highlights
        highlights = []
        for park in parks[:3]:  # Top 3 parks
            park_type = park.get("type", "park")
            highlights.append({
                "type": park_type,
                "location": park.get("center"),
                "description": f"Near {park_type}",
            })

        if canopy_pct > 50:
            highlights.append({
                "type": "canopy",
                "description": f"{canopy_pct}% tree canopy coverage",
            })

        # Include penalty warnings
        if penalty_sources:
            for p_src in penalty_sources:
                highlights.append({
                    "type": "warning",
                    "description": f"Route passes {p_src}",
                })

        return {
            "green_score": round(score, 2),
            "canopy_pct": canopy_pct,
            "label": label,
            "park_proximity_m": round(park_dist, 1) if park_dist >= 0 else -1,
            "sources": sources,
            "highlights": highlights,
            "stats": {
                "sampled_points": len(sampled),
                "points_under_canopy": canopy_count,
                "parks_found": len(parks),
                "trees_found": len(trees),
            },
        }


# Module-level scorer instance for convenience
_scorer = GreenScorer()


async def score_route_green(route_coords: List[List[float]]) -> dict:
    """Convenience function to score a route's green coverage."""
    return await _scorer.score_route(route_coords)
