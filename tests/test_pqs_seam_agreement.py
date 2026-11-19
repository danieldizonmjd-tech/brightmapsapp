"""Both seams must classify identical OSM tags identically. If this breaks,
users would see a street change stress tier depending on which router served
the request — the exact failure mode the unified pqs module exists to prevent."""
from backend.pedestrian_graph import _score_from_tags
from backend.pqs.corridor import evaluate_polyline

CASES = [
    {"highway": "residential", "maxspeed": "25 mph"},
    {"highway": "tertiary"},
    {"highway": "tertiary", "sidewalk": "no"},
    {"highway": "secondary", "sidewalk": "both", "maxspeed": "35 mph"},
    {"highway": "primary"},
    {"highway": "footway"},
]

def test_seams_agree_walk_mode():
    route = [(33.75, -84.39), (33.75, -84.381)]
    for tags in CASES:
        way = {"id": 1, "tags": tags,
               "geometry": [{"lat": 33.75, "lon": -84.39}, {"lat": 33.75, "lon": -84.381}]}
        corridor_tier = evaluate_polyline(route, [way], mode="walk").stress_segments[0]["tier"]
        graph_tier = _score_from_tags(tags)["lts_tier"]
        assert corridor_tier == graph_tier, f"seam disagreement for {tags}"


def test_seams_agree_bike_mode():
    route = [(33.75, -84.39), (33.75, -84.381)]
    bike_cases = CASES + [
        {"highway": "primary", "cycleway": "track"},
        {"highway": "tertiary", "cycleway": "lane", "maxspeed": "30 mph"},
    ]
    for tags in bike_cases:
        way = {"id": 1, "tags": tags,
               "geometry": [{"lat": 33.75, "lon": -84.39}, {"lat": 33.75, "lon": -84.381}]}
        corridor_tier = evaluate_polyline(route, [way], mode="bike").stress_segments[0]["tier"]
        graph_tier = _score_from_tags(tags)["lts_tier_bike"]
        assert corridor_tier == graph_tier, f"seam disagreement for {tags}"
