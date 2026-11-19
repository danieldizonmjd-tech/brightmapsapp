"""Tests for /api/feedback endpoints."""
import os
import pytest
from fastapi.testclient import TestClient

# Enable dev bypass BEFORE importing backend modules (the flag is read at import time).
os.environ["WALKMAPS_ENABLE_DEV_BYPASS"] = "1"


@pytest.fixture(scope="module")
def client():
    # Patch the in-module flag in case backend.deps was imported earlier under a
    # different test that did not enable bypass.
    from backend import deps as _deps
    _deps._DEV_BYPASS_ENABLED = True
    from backend.main import app
    return TestClient(app)


def test_post_then_list_feedback(client):
    headers = {"Authorization": "Bearer dev-bypass"}
    resp = client.post(
        "/api/feedback",
        json={"rating": 4, "comfort_dimension": "shade", "note": "lots of canopy on 10th"},
        headers=headers,
    )
    assert resp.status_code == 200, resp.text
    body = resp.json()
    assert body["rating"] == 4
    assert body["comfort_dimension"] == "shade"

    listed = client.get("/api/feedback/me", headers=headers)
    assert listed.status_code == 200
    items = listed.json()
    assert len(items) >= 1
    assert any(it["note"] == "lots of canopy on 10th" for it in items)


def test_rating_validation(client):
    headers = {"Authorization": "Bearer dev-bypass"}
    resp = client.post("/api/feedback", json={"rating": 6}, headers=headers)
    assert resp.status_code == 422


def test_requires_auth(client):
    resp = client.post("/api/feedback", json={"rating": 5})
    assert resp.status_code == 401
