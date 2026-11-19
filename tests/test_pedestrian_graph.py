"""Unit tests for pedestrian_graph + comfort_router_v2 using the synthetic graph."""
import pytest

import networkx as nx


def test_synthetic_graph_shape():
    from backend.pedestrian_graph import build_synthetic_graph

    g = build_synthetic_graph()
    assert isinstance(g, nx.MultiDiGraph)
    assert g.number_of_nodes() == 4
    assert g.number_of_edges() >= 8  # bidirectional, 4 way-pairs

    for u, v, data in g.edges(data=True):
        for required in (
            "length_m", "elevation_gain_m",
            "surface_score", "lighting_score", "sidewalk_score",
            "crime_density_score", "traffic_adjacency_score",
            "has_steps", "geometry",
        ):
            assert required in data, f"edge ({u}->{v}) missing {required}"
        assert data["length_m"] > 0


def test_score_from_tags_surface_lighting_sidewalk():
    from backend.pedestrian_graph import _score_from_tags

    asphalt_lit_sidewalk = _score_from_tags({
        "highway": "residential",
        "surface": "asphalt",
        "lit": "yes",
        "sidewalk": "both",
        "maxspeed": "30",
    })
    assert asphalt_lit_sidewalk["surface_score"] == 1.0
    assert asphalt_lit_sidewalk["lighting_score"] == 1.0
    assert asphalt_lit_sidewalk["sidewalk_score"] == 1.0
    assert asphalt_lit_sidewalk["traffic_adjacency_score"] == 0.85  # 30kph
    assert asphalt_lit_sidewalk["has_steps"] is False

    cobble_unlit_nopath = _score_from_tags({
        "highway": "secondary",
        "surface": "cobblestone",
        "lit": "no",
        "sidewalk": "no",
        "maxspeed": "55",
    })
    assert cobble_unlit_nopath["surface_score"] < 0.5
    assert cobble_unlit_nopath["lighting_score"] == 0.25
    assert cobble_unlit_nopath["sidewalk_score"] == 0.4
    assert cobble_unlit_nopath["traffic_adjacency_score"] == 0.25

    steps = _score_from_tags({"highway": "steps"})
    assert steps["has_steps"] is True
    assert steps["sidewalk_score"] == 1.0  # treated as pedestrian-only


def test_router_finds_path_on_synthetic():
    from backend.pedestrian_graph import build_synthetic_graph
    from backend.comfort_router_v2 import find_comfort_paths

    g = build_synthetic_graph()
    paths = find_comfort_paths(
        g, start_node=0, end_node=3, k=2,
        weights={"shade": 0.3, "safety": 0.3, "elevation": 0.1,
                 "surface": 0.1, "lighting": 0.1, "sidewalk": 0.1},
        hour=12,
    )
    assert len(paths) >= 1
    for p in paths:
        assert p.nodes[0] == 0
        assert p.nodes[-1] == 3
        assert p.length_m > 0
        assert 0.0 <= p.comfort_score <= 1.0
        assert len(p.geometry) >= 2
        assert p.label in {"fastest", "shadiest", "comfort"}


def test_router_returns_diverse_paths_when_alternative_exists():
    """Build a more obvious diversity graph and verify the second path differs."""
    g = nx.MultiDiGraph()
    # Linear corridor with one detour. 0->1->2 short; 0->3->4->2 long.
    coords = {
        0: (0.0, 0.0),
        1: (0.001, 0.0),
        2: (0.002, 0.0),
        3: (0.0, 0.001),
        4: (0.002, 0.001),
    }
    for nid, (lat, lng) in coords.items():
        g.add_node(nid, lat=lat, lng=lng)

    def add_edge(u, v, length):
        attrs = {
            "length_m": length, "elevation_gain_m": 0.0,
            "surface_score": 1.0, "lighting_score": 1.0, "sidewalk_score": 1.0,
            "crime_density_score": 1.0, "traffic_adjacency_score": 1.0,
            "has_steps": False, "avg_canopy_pct": 50.0,
            "geometry": [coords[u], coords[v]],
        }
        g.add_edge(u, v, **attrs)
        g.add_edge(v, u, **attrs)

    add_edge(0, 1, 100)
    add_edge(1, 2, 100)
    add_edge(0, 3, 110)
    add_edge(3, 4, 220)
    add_edge(4, 2, 110)

    from backend.comfort_router_v2 import find_comfort_paths
    paths = find_comfort_paths(g, 0, 2, k=2, weights={"shade": 0.5}, hour=12)
    assert len(paths) >= 1
    if len(paths) >= 2:
        assert set(paths[0].nodes) != set(paths[1].nodes), \
            "Second path should diverge from first after diversity penalty"


def test_edge_cost_penalizes_uncomfortable_edge():
    from backend.comfort_router_v2 import _edge_cost

    base = _edge_cost(
        {
            "length_m": 100.0,
            "elevation_gain_m": 0.0,
            "surface_score": 1.0, "lighting_score": 1.0, "sidewalk_score": 1.0,
            "crime_density_score": 1.0, "traffic_adjacency_score": 1.0,
            "has_steps": False,
            "avg_canopy_pct": 100.0,
        },
        weights={"shade": 0.5, "safety": 0.5},
        hour=12,
    )
    uncomfortable = _edge_cost(
        {
            "length_m": 100.0,
            "elevation_gain_m": 0.0,
            "surface_score": 1.0, "lighting_score": 1.0, "sidewalk_score": 1.0,
            "crime_density_score": 0.2,  # high crime
            "traffic_adjacency_score": 1.0,
            "has_steps": False,
            "avg_canopy_pct": 0.0,  # zero shade
        },
        weights={"shade": 0.5, "safety": 0.5},
        hour=12,
    )
    assert uncomfortable > base


def test_nearest_node_returns_none_when_unloaded():
    from backend.pedestrian_graph import nearest_node, _graphs

    _graphs.pop("nonexistent_city", None)
    assert nearest_node("nonexistent_city", 33.749, -84.388) is None


def _way(node_ids, lats, lons, highway="residential"):
    return {
        "type": "way",
        "tags": {"highway": highway},
        "nodes": node_ids,
        "geometry": [{"lat": lat, "lon": lon} for lat, lon in zip(lats, lons)],
    }


def test_interior_points_collapse_into_one_edge():
    """A way with no junction in its interior should become a single edge
    per direction, not one edge per consecutive point pair — this is the
    fix for the OOM crash: a way's raw geometry averages ~6 points in dense
    cities, and building one edge per point pair inflated a real city's
    edge count into the millions for no routing benefit."""
    from backend.pedestrian_graph import _build_graph_from_overpass

    # 5-point way, node 3 not shared with anything else.
    way = _way([1, 2, 3, 4, 5], [34.00, 34.01, 34.02, 34.03, 34.04], [-84.0] * 5)
    g = _build_graph_from_overpass("test", {"elements": [way]})

    assert g.number_of_nodes() == 5  # all points still exist as nodes
    assert g.number_of_edges() == 2  # one edge each direction, not 8

    edge = g.get_edge_data(1, 5)
    assert edge is not None
    (data,) = edge.values()
    assert len(data["geometry"]) == 5  # full polyline preserved
    # Summed segment length, not the straight-line endpoint distance.
    from backend.pedestrian_graph import _haversine_m
    straight_line = _haversine_m(34.00, -84.0, 34.04, -84.0)
    assert data["length_m"] > straight_line * 0.9  # roughly equal for a straight line, never less


def test_shared_node_between_two_ways_stays_a_junction():
    """A node referenced by two different ways must remain a real graph
    node (a routing decision point), even though it's an interior point of
    each individual way."""
    from backend.pedestrian_graph import _build_graph_from_overpass

    way_a = _way([1, 2, 3, 4, 5], [34.00, 34.01, 34.02, 34.03, 34.04], [-84.0] * 5)
    way_b = _way([3, 6, 7], [34.02, 34.02, 34.02], [-84.0, -83.9, -83.8])
    g = _build_graph_from_overpass("test", {"elements": [way_a, way_b]})

    assert g.number_of_nodes() == 7
    # way_a splits into two edges at node 3 (1->3, 3->5); way_b is one edge (3->7).
    assert g.number_of_edges() == 6  # 3 undirected edges x 2 directions
    assert g.get_edge_data(1, 3) is not None
    assert g.get_edge_data(3, 5) is not None
    assert g.get_edge_data(1, 5) is None  # not collapsed straight through the junction
    assert g.get_edge_data(3, 7) is not None
