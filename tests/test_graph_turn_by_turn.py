"""Regression coverage for turn-by-turn generation on the internal graph
router's paths (comfort_router_v2) — previously shipped as
`"directions_steps": []` unconditionally, meaning shade-optimized "Comfort"
routes gave zero turn guidance during live navigation.
"""
from backend.routers.routing import _graph_route_turn_by_turn_steps


class _FakeGraph:
    """Minimal stand-in for the pedestrian graph's edge/node interface used
    by `_graph_canopy_shade_score` and `_graph_route_turn_by_turn_steps`."""

    def __init__(self, node_positions: dict[int, tuple[float, float]], edges: dict[tuple[int, int], dict]):
        self._node_positions = node_positions
        self._edges = edges

    @property
    def nodes(self):
        return {n: {"lat": lat, "lng": lng} for n, (lat, lng) in self._node_positions.items()}

    def get_edge_data(self, u: int, v: int):
        data = self._edges.get((u, v))
        if data is None:
            return None
        return {0: data}


def test_same_name_edges_collapse_into_one_leg_and_real_turn_is_detected():
    # L-shaped path: 1 -> 2 -> 3 all on "Main St" (heading east), then
    # 3 -> 4 turns onto "Oak Ave" (heading north).
    nodes = {
        1: (34.0500, -84.4000),
        2: (34.0500, -84.3990),
        3: (34.0500, -84.3980),
        4: (34.0520, -84.3980),
    }
    edges = {
        (1, 2): {"length_m": 90.0, "name": "Main St", "geometry": [nodes[1], nodes[2]]},
        (2, 3): {"length_m": 90.0, "name": "Main St", "geometry": [nodes[2], nodes[3]]},
        (3, 4): {"length_m": 220.0, "name": "Oak Ave", "geometry": [nodes[3], nodes[4]]},
    }
    graph = _FakeGraph(nodes, edges)

    steps = _graph_route_turn_by_turn_steps(graph, [1, 2, 3, 4], speed_m_s=1.35)

    # depart (Main St, merged), turn (Oak Ave), arrive
    assert len(steps) == 3

    depart = steps[0]
    assert depart["maneuver"] == "depart"
    assert "Main St" in depart["instruction"]
    assert depart["street_name"] == "Main St"
    assert depart["distance_m"] == 180.0  # 90 + 90, merged into one leg

    turn = steps[1]
    assert turn["maneuver"] in ("turn-left", "turn-right", "turn-sharp-left", "turn-sharp-right")
    assert "Oak Ave" in turn["instruction"]
    assert turn["street_name"] == "Oak Ave"

    arrive = steps[2]
    assert arrive["maneuver"] == "arrive"
    assert arrive["lat"] == nodes[4][0]
    assert arrive["lng"] == nodes[4][1]


def test_straight_continuation_onto_new_named_street_is_not_a_turn():
    # Path continues in the same direction but the street name changes
    # (e.g. crossing a city boundary) — should be "Continue", not a turn.
    nodes = {
        1: (34.0500, -84.4000),
        2: (34.0500, -84.3990),
        3: (34.0500, -84.3980),
    }
    edges = {
        (1, 2): {"length_m": 90.0, "name": "1st St", "geometry": [nodes[1], nodes[2]]},
        (2, 3): {"length_m": 90.0, "name": "2nd St", "geometry": [nodes[2], nodes[3]]},
    }
    graph = _FakeGraph(nodes, edges)

    steps = _graph_route_turn_by_turn_steps(graph, [1, 2, 3], speed_m_s=1.35)

    assert len(steps) == 3
    assert steps[1]["maneuver"] == "straight"
    assert "Continue" in steps[1]["instruction"]


def test_empty_or_short_path_returns_no_steps():
    graph = _FakeGraph({}, {})
    assert _graph_route_turn_by_turn_steps(graph, [], speed_m_s=1.35) == []
    assert _graph_route_turn_by_turn_steps(graph, [1], speed_m_s=1.35) == []
    assert _graph_route_turn_by_turn_steps(None, [1, 2], speed_m_s=1.35) == []
