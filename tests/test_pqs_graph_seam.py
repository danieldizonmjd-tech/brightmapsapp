"""Graph edges must carry the same LTS tier the corridor seam would compute
for identical tags — one classifier, two consumers."""
import asyncio

import networkx as nx

from backend.pedestrian_graph import _score_from_tags, arrays_from_nx_graph, CityGraphFacade
from backend.pqs.lts import classify_lts, effective_cycleway


def test_edge_scores_include_lts_tier_matching_classifier():
    tags = {"highway": "residential", "maxspeed": "25 mph"}
    scores = _score_from_tags(tags)
    assert scores["lts_tier"] == classify_lts(tags, mode="walk").tier == 1


def test_primary_edge_is_lts4():
    assert _score_from_tags({"highway": "primary"})["lts_tier"] == 4


def test_bike_tier_baked_separately():
    # cycleway=track tames primary for bikes (LTS1) but not walkers (LTS4)
    tags = {"highway": "primary", "cycleway": "track"}
    scores = _score_from_tags(tags)
    assert scores["lts_tier"] == 4
    assert scores["lts_tier_bike"] == 1


# ── PQS surface modifiers baked per edge (PQS Phase 3) ─────────────────


def test_gravel_way_bakes_lower_pqs_surface_mod_than_paved():
    paved = _score_from_tags({"highway": "residential", "surface": "asphalt"})
    gravel = _score_from_tags({"highway": "residential", "surface": "gravel"})
    assert gravel["pqs_surface_mod_walk"] < paved["pqs_surface_mod_walk"]
    assert gravel["pqs_surface_mod_bike"] < paved["pqs_surface_mod_bike"]


def test_missing_surface_tag_bakes_neutral_modifier():
    scores = _score_from_tags({"highway": "residential"})
    assert scores["pqs_surface_mod_walk"] == 1.0
    assert scores["pqs_surface_mod_bike"] == 1.0


def test_old_cached_graph_without_surface_field_defaults_neutral():
    # Simulates a graph serialized before the surface-mod fields existed:
    # the nx edge-data dict simply lacks the keys, same as lts_tier's
    # sentinel test above but with 1.0 (neutral multiplier) as the honest
    # degradation value instead of an out-of-band -1 sentinel.
    g = nx.MultiDiGraph()
    g.add_node(0, lat=33.7490, lng=-84.3880)
    g.add_node(1, lat=33.7500, lng=-84.3880)
    g.add_edge(
        0, 1,
        length_m=100.0,
        lts_tier=1,
        lts_tier_bike=1,
        geometry=[(33.7490, -84.3880), (33.7500, -84.3880)],
    )
    arrays = arrays_from_nx_graph("testcity", g)
    facade = CityGraphFacade(arrays)
    edge_data = facade.get_edge_data(0, 1)[0]
    assert edge_data["pqs_surface_mod_walk"] == 1.0
    assert edge_data["pqs_surface_mod_bike"] == 1.0


# ── PQS bike-lane classification baked per edge (PQS Phase 4 Task 4) ───
# Int-coded via backend.pqs.lts._CYCLE_RANK (0=None/1=shared_lane/2=lane/
# 3=track) since numpy arrays don't hold strings; decoded back to a string
# in CityGraphFacade.get_edge_data. Mode-independent — a single field,
# unlike lts_tier/pqs_surface_mod's _walk/_bike-suffixed pairs.


def test_score_from_tags_bakes_cycleway_rank_matching_classifier():
    tags = {"highway": "primary", "cycleway": "track"}
    scores = _score_from_tags(tags)
    assert scores["pqs_cycleway_rank"] == 3
    assert effective_cycleway(tags) == "track"


def test_score_from_tags_bakes_lane_and_shared_lane_ranks():
    assert _score_from_tags({"highway": "residential", "cycleway": "lane"})["pqs_cycleway_rank"] == 2
    assert _score_from_tags({"highway": "residential", "cycleway": "shared"})["pqs_cycleway_rank"] == 1


def test_missing_cycleway_tag_bakes_zero_rank():
    assert _score_from_tags({"highway": "residential"})["pqs_cycleway_rank"] == 0


def test_get_edge_data_decodes_cycleway_rank_to_string():
    g = nx.MultiDiGraph()
    g.add_node(0, lat=33.7490, lng=-84.3880)
    g.add_node(1, lat=33.7500, lng=-84.3880)
    g.add_edge(
        0, 1,
        length_m=100.0,
        lts_tier=1,
        lts_tier_bike=1,
        pqs_cycleway_rank=3,
        geometry=[(33.7490, -84.3880), (33.7500, -84.3880)],
    )
    arrays = arrays_from_nx_graph("testcity", g)
    facade = CityGraphFacade(arrays)
    edge_data = facade.get_edge_data(0, 1)[0]
    assert edge_data["pqs_cycleway"] == "track"


def test_old_cached_graph_without_cycleway_field_decodes_to_none():
    # Simulates a graph serialized before this field existed — same honest
    # degradation as the surface-mod sentinel test above, but decoding to
    # None (no known protection) rather than a neutral 1.0 multiplier,
    # since 0 is both "confirmed no infra" and "not yet computed" here.
    g = nx.MultiDiGraph()
    g.add_node(0, lat=33.7490, lng=-84.3880)
    g.add_node(1, lat=33.7500, lng=-84.3880)
    g.add_edge(
        0, 1,
        length_m=100.0,
        lts_tier=1,
        lts_tier_bike=1,
        geometry=[(33.7490, -84.3880), (33.7500, -84.3880)],
    )
    arrays = arrays_from_nx_graph("testcity", g)
    facade = CityGraphFacade(arrays)
    edge_data = facade.get_edge_data(0, 1)[0]
    assert edge_data["pqs_cycleway"] is None


# ── Crossing severity caps on the graph seam (PQS Phase 2) ─────────────
#
# Hand-built two-edge nx.MultiDiGraph -> CityGraphArrays -> CityGraphFacade,
# mirroring the fixture pattern tests/test_perf_budget.py uses to stand in
# for a real city graph in tests (arrays_from_nx_graph + CityGraphFacade).
# Both edges are pre-baked LTS1 (uncapped score would be 100), so a passing
# crossing cap is unambiguous in the resulting score.

_NODE_COORDS = {
    0: (33.7490, -84.3880),
    1: (33.7500, -84.3880),
    2: (33.7510, -84.3880),
}


def _build_facade():
    from backend.pedestrian_graph import _haversine_m

    g = nx.MultiDiGraph()
    for node_id, (lat, lng) in _NODE_COORDS.items():
        g.add_node(node_id, lat=lat, lng=lng)

    def add_edge(u, v):
        ulat, ulng = _NODE_COORDS[u]
        vlat, vlng = _NODE_COORDS[v]
        g.add_edge(
            u, v,
            length_m=_haversine_m(ulat, ulng, vlat, vlng),
            lts_tier=1,
            lts_tier_bike=1,
            geometry=[(ulat, ulng), (vlat, vlng)],
        )

    add_edge(0, 1)
    add_edge(1, 2)
    arrays = arrays_from_nx_graph("testcity", g)
    return CityGraphFacade(arrays)


def test_graph_seam_applies_crossing_severity_cap(monkeypatch):
    from backend.routers import routing

    # Crossing sits exactly on node 1, an unmarked crossing of a primary
    # road — spec table caps this at 35, well below the uncapped LTS1 score.
    crossing_lat, crossing_lng = _NODE_COORDS[1]

    async def fake_fetch_crossings(city, polylines, buffer_m=20.0):
        return [{
            "id": 1,
            "lat": crossing_lat,
            "lon": crossing_lng,
            "crossing_type": "unmarked",
            "parent_road_class": "primary",
        }]

    monkeypatch.setattr(routing, "fetch_crossings_corridor_postgis", fake_fetch_crossings)

    facade = _build_facade()
    result = asyncio.run(
        routing._graph_route_path_quality(facade, [0, 1, 2], mode="walk", city_slug="testcity")
    )
    assert result["score"] is not None
    assert result["score"] <= 35, result


def test_graph_seam_unaffected_when_no_crossings_found(monkeypatch):
    from backend.routers import routing

    async def fake_fetch_crossings(city, polylines, buffer_m=20.0):
        return []

    monkeypatch.setattr(routing, "fetch_crossings_corridor_postgis", fake_fetch_crossings)

    facade = _build_facade()
    result = asyncio.run(
        routing._graph_route_path_quality(facade, [0, 1, 2], mode="walk", city_slug="testcity")
    )
    # Regression guard: no crossings found -> Phase 1 behavior (uncapped,
    # all-LTS1 route scores the max).
    assert result["score"] == 100, result


# ── Surface + incline modifiers consumed on the graph seam (PQS Phase 3) ──
#
# Same hand-built nx.MultiDiGraph -> arrays_from_nx_graph -> CityGraphFacade
# fixture pattern as the crossing-cap tests above, but each fixture here is
# its own small graph with two independent, non-adjacent edges (rather than
# one connected path) so a "gravel route" and a "paved route" — or a "steep
# route" and a "flat route" — can be scored separately and compared.
# city_slug=None so `_graph_route_path_quality` skips the crossings fetch
# entirely (no monkeypatch needed): matches the "if city_slug and
# route_coords" guard in backend/routers/routing.py.


def test_graph_seam_gravel_edge_scores_lower_than_paved():
    from backend.routers import routing

    g = nx.MultiDiGraph()
    coords = {
        0: (33.7490, -84.3880),
        1: (33.7500, -84.3880),
        2: (33.7600, -84.3880),
        3: (33.7610, -84.3880),
    }
    for node_id, (lat, lng) in coords.items():
        g.add_node(node_id, lat=lat, lng=lng)

    # Identical LTS tier and length on both edges — only the surface
    # modifier differs, so any score gap is attributable to it alone.
    g.add_edge(
        0, 1,
        length_m=200.0,
        lts_tier=2,
        lts_tier_bike=2,
        pqs_surface_mod_walk=0.7,
        pqs_surface_mod_bike=0.7,
        geometry=[coords[0], coords[1]],
    )
    g.add_edge(
        2, 3,
        length_m=200.0,
        lts_tier=2,
        lts_tier_bike=2,
        # No pqs_surface_mod_walk/bike set -> defaults to neutral 1.0
        # (see arrays_from_nx_graph's "old cached graph" fallback above).
        geometry=[coords[2], coords[3]],
    )

    arrays = arrays_from_nx_graph("testcity", g)
    facade = CityGraphFacade(arrays)

    gravel_result = asyncio.run(
        routing._graph_route_path_quality(facade, [0, 1], mode="walk", city_slug=None)
    )
    paved_result = asyncio.run(
        routing._graph_route_path_quality(facade, [2, 3], mode="walk", city_slug=None)
    )
    assert gravel_result["score"] is not None and paved_result["score"] is not None
    assert gravel_result["score"] < paved_result["score"], (gravel_result, paved_result)


def test_graph_seam_steep_edge_scores_lower_than_flat():
    from backend.routers import routing

    g = nx.MultiDiGraph()
    coords = {
        0: (33.7490, -84.3880),
        1: (33.7500, -84.3880),
        2: (33.7600, -84.3880),
        3: (33.7610, -84.3880),
    }
    for node_id, (lat, lng) in coords.items():
        g.add_node(node_id, lat=lat, lng=lng)

    # 12 m of gain over 100 m -> 12% grade, which clears the walk incline
    # threshold (8%, backend/pqs/incline.py's _THRESHOLD_PCT["walk"]) with
    # room to spare before the 15% cap, so incline_modifier lands strictly
    # between the floor (0.6) and neutral (1.0) rather than saturating.
    length_m = 100.0
    elevation_gain_m = 12.0
    grade_pct = elevation_gain_m / length_m * 100.0
    assert grade_pct > 8.0, "fixture must genuinely clear the walk incline threshold"

    g.add_edge(
        0, 1,
        length_m=length_m,
        elevation_gain_m=elevation_gain_m,
        lts_tier=2,
        lts_tier_bike=2,
        geometry=[coords[0], coords[1]],
    )
    g.add_edge(
        2, 3,
        length_m=length_m,
        elevation_gain_m=0.0,
        lts_tier=2,
        lts_tier_bike=2,
        geometry=[coords[2], coords[3]],
    )

    arrays = arrays_from_nx_graph("testcity", g)
    facade = CityGraphFacade(arrays)

    steep_result = asyncio.run(
        routing._graph_route_path_quality(facade, [0, 1], mode="walk", city_slug=None)
    )
    flat_result = asyncio.run(
        routing._graph_route_path_quality(facade, [2, 3], mode="walk", city_slug=None)
    )
    assert steep_result["score"] is not None and flat_result["score"] is not None
    assert steep_result["score"] < flat_result["score"], (steep_result, flat_result)


# ── dominant_cycleway threaded end-to-end through the graph seam
# (PQS Phase 4 Task 4) ──────────────────────────────────────────────────
# Same hand-built nx.MultiDiGraph -> arrays_from_nx_graph -> CityGraphFacade
# fixture pattern as the surface/incline tests above. city_slug=None skips
# the crossings fetch, same as those tests.


def _protected_lane_facade():
    g = nx.MultiDiGraph()
    coords = {0: (33.7490, -84.3880), 1: (33.7500, -84.3880)}
    for node_id, (lat, lng) in coords.items():
        g.add_node(node_id, lat=lat, lng=lng)
    g.add_edge(
        0, 1,
        length_m=200.0,
        lts_tier=2,
        lts_tier_bike=1,
        pqs_cycleway_rank=3,  # track
        geometry=[coords[0], coords[1]],
    )
    return CityGraphFacade(arrays_from_nx_graph("testcity", g))


def _no_infra_facade():
    g = nx.MultiDiGraph()
    coords = {0: (33.7490, -84.3880), 1: (33.7500, -84.3880)}
    for node_id, (lat, lng) in coords.items():
        g.add_node(node_id, lat=lat, lng=lng)
    g.add_edge(
        0, 1,
        length_m=200.0,
        lts_tier=2,
        lts_tier_bike=2,
        # No pqs_cycleway_rank set -> defaults to 0 (no infra / None).
        geometry=[coords[0], coords[1]],
    )
    return CityGraphFacade(arrays_from_nx_graph("testcity", g))


def test_graph_seam_bike_mode_protected_edge_mentions_protection_in_detail():
    from backend.routers import routing

    facade = _protected_lane_facade()
    result = asyncio.run(
        routing._graph_route_path_quality(facade, [0, 1], mode="bike", city_slug=None)
    )
    assert "protected" in result["detail"].lower()


def test_graph_seam_bike_mode_no_infra_edge_mentions_limited_in_detail():
    from backend.routers import routing

    facade = _no_infra_facade()
    result = asyncio.run(
        routing._graph_route_path_quality(facade, [0, 1], mode="bike", city_slug=None)
    )
    detail_lower = result["detail"].lower()
    assert "limited" in detail_lower or "no dedicated" in detail_lower or "unprotected" in detail_lower


def test_graph_seam_walk_mode_never_mentions_bike_lanes():
    from backend.routers import routing

    facade = _protected_lane_facade()
    result = asyncio.run(
        routing._graph_route_path_quality(facade, [0, 1], mode="walk", city_slug=None)
    )
    detail_lower = result["detail"].lower()
    assert "protected" not in detail_lower and "bike lane" not in detail_lower
