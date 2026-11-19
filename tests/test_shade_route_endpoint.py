"""POST /v1/shade/route must resolve a city_slug from the route's coordinates.

Previously compute_route_shade() was always called with city_slug=None,
which short-circuits to a hardcoded shade_percent=0.0 for every segment
regardless of location or time of day — this endpoint (used by the iOS
client's live route-card shade refresh) was never computing real shade for
any request, in or out of a verified city."""
from unittest.mock import AsyncMock, patch

from fastapi.testclient import TestClient


def test_resolves_city_slug_for_in_city_route():
    from backend.main import app

    # Downtown Atlanta — well inside the atlanta bbox.
    body = {"coordinates": [[33.749, -84.388], [33.751, -84.386]]}

    with patch(
        "backend.routers.shade.compute_route_shade", new_callable=AsyncMock
    ) as mock_compute:
        mock_compute.return_value = []
        client = TestClient(app)
        resp = client.post(
            "/v1/shade/route",
            json=body,
            headers={"X-Device-ID": "550e8400-e29b-41d4-a716-446655440050"},
        )

    assert resp.status_code == 200, resp.text
    mock_compute.assert_called_once()
    _, kwargs = mock_compute.call_args
    call_args = mock_compute.call_args.args
    city_slug = kwargs.get("city_slug") if "city_slug" in kwargs else call_args[3]
    assert city_slug == "atlanta"


def test_out_of_city_route_passes_none():
    from backend.main import app

    # Middle of nowhere, Nevada desert — not inside any verified city bbox.
    body = {"coordinates": [[38.5, -117.5], [38.51, -117.49]]}

    with patch(
        "backend.routers.shade.compute_route_shade", new_callable=AsyncMock
    ) as mock_compute:
        mock_compute.return_value = []
        client = TestClient(app)
        resp = client.post(
            "/v1/shade/route",
            json=body,
            headers={"X-Device-ID": "550e8400-e29b-41d4-a716-446655440051"},
        )

    assert resp.status_code == 200, resp.text
    mock_compute.assert_called_once()
    _, kwargs = mock_compute.call_args
    call_args = mock_compute.call_args.args
    city_slug = kwargs.get("city_slug") if "city_slug" in kwargs else call_args[3]
    assert city_slug is None
