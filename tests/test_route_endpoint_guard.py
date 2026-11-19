from datetime import datetime, timezone
from types import SimpleNamespace

import networkx as nx
import pytest

from backend.deps import ShadedRouteRequest
from backend.routers import routing as routing_router


@pytest.mark.asyncio
async def test_graph_router_rejects_distant_endpoint_snaps(monkeypatch):
    """A broad Atlanta bbox must not turn an Acworth trip into a Smyrna route."""
    graph = nx.MultiDiGraph()
    graph.add_node(1, lat=33.883, lng=-84.514)
    graph.add_node(2, lat=33.890, lng=-84.500)
    city = SimpleNamespace(slug="atlanta", name="Atlanta")

    import backend.city_coverage as city_coverage
    import backend.comfort_router_v2 as comfort_router
    import backend.pedestrian_graph as pedestrian_graph

    monkeypatch.setattr(city_coverage, "active_city_for_point", lambda lat, lng: city)
    monkeypatch.setattr(
        pedestrian_graph,
        "get_city_graph",
        lambda slug: SimpleNamespace(graph=graph),
    )
    monkeypatch.setattr(
        pedestrian_graph,
        "nearest_node",
        lambda slug, lat, lng: 1 if lat > 34.04 else 2,
    )

    route_search_called = False

    def unexpected_route_search(*args, **kwargs):
        nonlocal route_search_called
        route_search_called = True
        return []

    monkeypatch.setattr(comfort_router, "find_comfort_paths", unexpected_route_search)

    request = ShadedRouteRequest(
        start_lat=34.0664,
        start_lng=-84.6760,
        end_lat=34.0234,
        end_lng=-84.6155,
        mode="pedestrian",
    )
    result = await routing_router._try_graph_router(
        request,
        datetime.now(timezone.utc),
    )

    assert result is None
    assert route_search_called is False


@pytest.mark.asyncio
async def test_fast_elevation_uses_first_valid_provider(monkeypatch):
    async def unavailable_google(*args, **kwargs):
        return None

    async def free_profile(*args, **kwargs):
        assert kwargs["prefer_google"] is False
        return {
            "source": "open_elevation_fallback",
            "elevations": [300.0, 305.0, 303.0],
            "gain": 5.0,
            "loss": 2.0,
        }

    monkeypatch.setattr(routing_router, "fetch_google_elevation_profile", unavailable_google)
    monkeypatch.setattr(routing_router, "get_route_elevation_profile", free_profile)

    result = await routing_router._fetch_fast_route_elevation(
        [[-84.6760, 34.0664], [-84.6155, 34.0234]],
        sample_count=48,
    )

    assert result["gain"] == 5.0
    assert result["elevations"] == [300.0, 305.0, 303.0]


def test_real_route_labels_ignore_list_position():
    """Google's alternative ordering must not decide the shade label.

    Reproduces the LA -> Hollywood report: the route at index 1 (which would
    have been labeled "shadiest" by position alone) actually has less shade
    than the route at index 2 once real shade % is known.
    """
    routes = [
        {"duration_s": 600},  # index 0: fastest by duration
        {"duration_s": 900},  # index 1: would've been "shadiest" by old positional logic
        {"duration_s": 950},  # index 2: actually the shadiest route
    ]
    shade_percents = [12.0, 0.0, 45.0]

    labels = routing_router._real_route_labels(routes, shade_percents)

    assert labels[0] == "fastest"
    assert labels[1] == "greenest"
    assert labels[2] == "shadiest"


def test_real_route_labels_no_shadiest_below_threshold():
    """If no non-fastest route clears 5% shade, none should be labeled shadiest."""
    routes = [{"duration_s": 600}, {"duration_s": 700}]
    shade_percents = [8.0, 2.0]

    labels = routing_router._real_route_labels(routes, shade_percents)

    assert labels[0] == "fastest"
    assert labels[1] == "greenest"
