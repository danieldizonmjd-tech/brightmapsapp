"""Crossing ingestion row-building. Does not hit Overpass or the DB —
tests the pure element->row transform."""
from backend.data.ingest.ingest_spatial import crossing_row_from_element


def test_signalized_crossing_row():
    element = {
        "type": "node", "id": 12345, "lat": 33.75, "lon": -84.39,
        "tags": {"highway": "crossing", "crossing": "traffic_signals"},
    }
    row = crossing_row_from_element(element, city_slug="atlanta")
    assert row["id"] == 12345
    assert row["crossing_type"] == "signalized"
    assert row["city"] == "atlanta"
    assert "POINT" in row["wkt"]


def test_unmarked_crossing_row():
    element = {
        "type": "node", "id": 999, "lat": 33.75, "lon": -84.39,
        "tags": {"highway": "crossing", "crossing": "unmarked"},
    }
    row = crossing_row_from_element(element, city_slug="atlanta")
    assert row["crossing_type"] == "unmarked"


def test_element_without_coords_returns_none():
    element = {"type": "node", "id": 1, "tags": {"highway": "crossing"}}
    assert crossing_row_from_element(element, city_slug="atlanta") is None


def test_osm_tags_preserved_as_json():
    import json
    element = {
        "type": "node", "id": 5, "lat": 1.0, "lon": 2.0,
        "tags": {"highway": "crossing", "crossing": "marked", "crossing_ref": "zebra"},
    }
    row = crossing_row_from_element(element, city_slug="atlanta")
    tags = json.loads(row["osm_tags"])
    assert tags["crossing_ref"] == "zebra"
