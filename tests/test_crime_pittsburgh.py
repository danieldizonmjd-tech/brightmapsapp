"""Tests for Pittsburgh crime integration and per-city safety dispatch."""
import pytest


def test_pittsburgh_bbox_check():
    from backend.crime_pittsburgh import is_in_pittsburgh, in_pittsburgh_point

    # Downtown Pittsburgh
    assert in_pittsburgh_point(40.4406, -79.9959)
    # Atlanta (not Pittsburgh)
    assert not in_pittsburgh_point(33.749, -84.388)

    # Bbox overlap
    assert is_in_pittsburgh(40.40, -80.05, 40.48, -79.90)
    assert not is_in_pittsburgh(33.70, -84.50, 33.80, -84.30)


def test_severity_classification():
    from backend.crime_pittsburgh import _classify_severity

    assert _classify_severity("HOMICIDE") == "high"
    assert _classify_severity("Aggravated assault on victim") == "high"
    assert _classify_severity("BURGLARY OF DWELLING") == "medium"
    assert _classify_severity("RETAIL THEFT") == "low"
    assert _classify_severity("") == "low"


def test_dispatch_to_pittsburgh(monkeypatch):
    """safety.fetch_crime_incidents should dispatch to Pittsburgh for PGH bboxes."""
    import asyncio
    from backend import safety, crime_pittsburgh

    called = {"pgh": False, "atl": False}

    async def fake_pgh(south, west, north, east, limit=5000):
        called["pgh"] = True
        return [{"lat": 40.44, "lng": -79.99, "type": "TEST", "severity": "low", "neighborhood": "", "date": ""}]

    monkeypatch.setattr(crime_pittsburgh, "fetch_pittsburgh_incidents", fake_pgh)
    monkeypatch.setattr(safety, "fetch_pittsburgh_incidents", fake_pgh)
    # Clear cache to avoid stale hit
    safety._crime_cache.clear()

    result = asyncio.run(safety.fetch_crime_incidents(40.40, -80.05, 40.48, -79.90))
    assert called["pgh"]
    assert len(result) == 1


def test_active_city_for_point():
    from backend.city_coverage import active_city_for_point

    atl = active_city_for_point(33.749, -84.388)
    assert atl is not None and atl.slug == "atlanta"

    pgh = active_city_for_point(40.4406, -79.9959)
    assert pgh is not None and pgh.slug == "pittsburgh"

    # Outside both
    assert active_city_for_point(0.0, 0.0) is None


def test_coverage_endpoint_shape():
    """Smoke check: endpoint returns the two ACTIVE cities."""
    import os
    os.environ["WALKMAPS_ENABLE_DEV_BYPASS"] = "1"
    from fastapi.testclient import TestClient
    from backend.main import app
    client = TestClient(app)
    resp = client.get("/api/cities/coverage")
    assert resp.status_code == 200
    body = resp.json()
    slugs = sorted([c["slug"] for c in body["active_cities"]])
    assert slugs == ["atlanta", "pittsburgh"]
