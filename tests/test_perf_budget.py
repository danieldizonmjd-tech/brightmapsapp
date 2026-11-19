"""Performance budget assertion for /api/routes/shaded.

Uses the synthetic pedestrian graph (no network required) injected into the
city-graph registry as a stand-in for Atlanta so the route handler exercises
the comfort_router_v2 fast path end-to-end.

Budget: p95 of /api/routes/shaded under 3 seconds (the sprint design spec).
"""
import os
import time
import pytest

# Enable dev bypass *before* importing backend modules so deps.py picks up the flag.
os.environ["WALKMAPS_ENABLE_DEV_BYPASS"] = "1"


@pytest.fixture(scope="module")
def graph_loaded_atl():
    from backend import pedestrian_graph as pg
    from backend.city_coverage import get_active_cities, ActiveCityStatus
    from scipy.spatial import cKDTree
    import numpy as np

    # Build a slightly larger synthetic Atlanta graph: 6 nodes within the ATL bbox.
    import networkx as nx
    g = nx.MultiDiGraph()
    coords = [
        (33.7490, -84.3880),
        (33.7500, -84.3880),
        (33.7510, -84.3880),
        (33.7510, -84.3870),
        (33.7520, -84.3870),
        (33.7530, -84.3870),
    ]
    for i, (lat, lng) in enumerate(coords):
        g.add_node(i, lat=lat, lng=lng)

    def edge(u, v):
        ulat, ulng = coords[u]
        vlat, vlng = coords[v]
        length = pg._haversine_m(ulat, ulng, vlat, vlng)
        a = {
            "length_m": length, "elevation_gain_m": 0.0,
            "surface_score": 1.0, "lighting_score": 1.0, "sidewalk_score": 1.0,
            "crime_density_score": 1.0, "traffic_adjacency_score": 1.0,
            "has_steps": False, "avg_canopy_pct": 50.0,
            "geometry": [(ulat, ulng), (vlat, vlng)],
        }
        g.add_edge(u, v, **a)
        g.add_edge(v, u, **a)

    edge(0, 1); edge(1, 2); edge(2, 3); edge(1, 3); edge(3, 4); edge(4, 5); edge(2, 4)

    ids = list(g.nodes())
    coords_arr = np.array([[g.nodes[n]["lat"], g.nodes[n]["lng"]] for n in ids])
    kdtree = cKDTree(coords_arr)
    arrays = pg.arrays_from_nx_graph("atlanta", g)
    pg._graphs["atlanta"] = pg.CityGraph(
        slug="atlanta", graph=pg.CityGraphFacade(arrays), arrays=arrays,
        node_kdtree=kdtree, node_index_to_id=ids,
    )

    # Force-mark Atlanta ACTIVE for the duration of these tests.
    get_active_cities()["atlanta"].status = ActiveCityStatus.ACTIVE
    yield
    pg._graphs.pop("atlanta", None)


def test_routes_shaded_p95_under_3s(graph_loaded_atl):
    from fastapi.testclient import TestClient
    from backend import deps as _deps
    _deps._DEV_BYPASS_ENABLED = True
    from backend.main import app

    client = TestClient(app)
    headers = {"Authorization": "Bearer dev-bypass"}
    body = {
        "start_lat": 33.7490, "start_lng": -84.3880,
        "end_lat": 33.7530, "end_lng": -84.3870,
        "shade_preference": 0.5, "safety_preference": 0.5,
        "mode": "pedestrian",
    }
    # Warm-up call (the first request always pays for module import + cache miss).
    warm = client.post("/api/routes/shaded", json=body, headers=headers)
    assert warm.status_code == 200, warm.text
    body_warm = warm.json()
    # Confirm we actually hit the comfort_v2 fast path.
    engines = {r.get("engine") for r in body_warm["routes"]}
    assert "comfort_v2" in engines, (
        f"Expected comfort_v2 engine, got {engines}. Response: {body_warm}"
    )

    # Measure subsequent calls. Vary endpoints slightly to avoid the response cache.
    timings = []
    for k in range(5):
        body_k = dict(body)
        body_k["end_lat"] = body["end_lat"] + k * 0.00005
        t0 = time.perf_counter()
        resp = client.post("/api/routes/shaded", json=body_k, headers=headers)
        timings.append(time.perf_counter() - t0)
        assert resp.status_code == 200, resp.text
    timings.sort()
    p95 = timings[int(0.95 * len(timings))] if len(timings) > 1 else timings[-1]
    assert p95 < 3.0, f"p95={p95:.3f}s exceeds 3s sprint budget; timings={timings}"


def test_route_id_persisted_in_envelope_cache(graph_loaded_atl):
    """Smoke check: routes from the graph router include a route_id and the
    /details endpoint resolves it."""
    from fastapi.testclient import TestClient
    from backend import deps as _deps
    _deps._DEV_BYPASS_ENABLED = True
    from backend.main import app
    client = TestClient(app)
    headers = {"Authorization": "Bearer dev-bypass"}
    body = {
        "start_lat": 33.7490, "start_lng": -84.3880,
        "end_lat": 33.7510, "end_lng": -84.3870,
        "shade_preference": 0.5, "safety_preference": 0.5,
        "mode": "pedestrian",
    }
    resp = client.post("/api/routes/shaded", json=body, headers=headers)
    assert resp.status_code == 200
    rid = resp.json()["routes"][0]["route_id"]
    assert rid

    details = client.get(f"/api/routes/{rid}/details", headers=headers)
    assert details.status_code == 200
    assert details.json()["route_id"] == rid
