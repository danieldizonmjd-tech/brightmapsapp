"""Tests for POST /api/routes/warm-city — the Pro-gated home-city warming endpoint."""
from types import SimpleNamespace
from unittest.mock import MagicMock

import pytest
from fastapi.testclient import TestClient

from backend.deps import EffectiveTier, get_effective_tier


@pytest.fixture
def client():
    from backend.main import app

    app.state.limiter = MagicMock()
    yield TestClient(app)
    app.dependency_overrides.pop(get_effective_tier, None)


def test_free_tier_is_rejected(client):
    """No signed transaction and no Authorization header -> free tier -> 402."""
    resp = client.post(
        "/api/routes/warm-city",
        json={"city_slug": "atlanta"},
        headers={"X-Device-ID": "550e8400-e29b-41d4-a716-446655440000"},
    )
    assert resp.status_code == 402


def test_unknown_city_slug_is_rejected(client):
    from backend.main import app

    app.dependency_overrides[get_effective_tier] = lambda: EffectiveTier.PRO

    resp = client.post(
        "/api/routes/warm-city",
        json={"city_slug": "not_a_real_city"},
        headers={"X-Device-ID": "550e8400-e29b-41d4-a716-446655440000"},
    )
    assert resp.status_code == 404


def test_already_warm_city_reports_status(client, monkeypatch):
    from backend.main import app
    import backend.city_coverage as city_coverage
    import backend.pedestrian_graph as pedestrian_graph

    app.dependency_overrides[get_effective_tier] = lambda: EffectiveTier.PRO
    monkeypatch.setattr(
        city_coverage,
        "get_active_cities",
        lambda: {"atlanta": SimpleNamespace(slug="atlanta")},
    )
    monkeypatch.setattr(pedestrian_graph, "get_city_graph", lambda slug: SimpleNamespace(slug=slug))

    resp = client.post(
        "/api/routes/warm-city",
        json={"city_slug": "atlanta"},
        headers={"X-Device-ID": "550e8400-e29b-41d4-a716-446655440000"},
    )
    assert resp.status_code == 200
    assert resp.json() == {"status": "already_warm", "city_slug": "atlanta"}
