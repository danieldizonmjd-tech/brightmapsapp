import asyncio
from unittest.mock import AsyncMock, patch

import pytest

import backend.rest_stops as rest_stops
from backend.rest_stops import (
    _comfort_tags,
    _display_name,
    _kind_from_tags,
    _parse_elements,
    _project_point_to_route,
    _summary,
    fetch_amenities_for_bounds,
)


def test_rest_stop_kind_from_osm_tags():
    assert _kind_from_tags({"amenity": "bench"}) == "bench"
    assert _kind_from_tags({"amenity": "drinking_water"}) == "water"
    assert _kind_from_tags({"amenity": "toilets"}) == "restroom"
    assert _kind_from_tags({"highway": "bus_stop"}) == "shelter"
    assert _kind_from_tags({"amenity": "cafe"}) == "cafe"
    assert _kind_from_tags({"amenity": "parking"}) is None


def test_project_point_to_route_reports_progress():
    route = [
        [-84.3900, 33.7500],
        [-84.3800, 33.7500],
        [-84.3700, 33.7500],
    ]

    projection = _project_point_to_route(33.7504, -84.3800, route)

    assert projection.distance_to_route_m < 60
    assert 0.45 <= projection.route_progress <= 0.55
    assert projection.distance_along_route_m > 800


def test_parse_elements_dedupes_and_sorts_along_route():
    route = [
        [-84.3900, 33.7500],
        [-84.3800, 33.7500],
        [-84.3700, 33.7500],
    ]
    elements = [
        {"id": 2, "lat": 33.7501, "lon": -84.372, "tags": {"amenity": "drinking_water"}},
        {"id": 1, "lat": 33.7501, "lon": -84.388, "tags": {"amenity": "bench"}},
        {"id": 1, "lat": 33.7501, "lon": -84.388, "tags": {"amenity": "bench"}},
    ]

    stops = _parse_elements(elements, route)

    assert len(stops) == 2
    assert [stop["kind"] for stop in stops] == ["bench", "water"]
    assert stops[0]["distance_along_route_m"] < stops[1]["distance_along_route_m"]


def test_bicycle_parking_tag_classified():
    tags = {"amenity": "bicycle_parking"}
    assert _kind_from_tags(tags) == "bicycle_parking"


def test_bicycle_parking_display_name_default():
    assert _display_name("bicycle_parking", {}) == "Bike parking"


def test_bicycle_parking_display_name_uses_real_name_when_present():
    assert _display_name("bicycle_parking", {"name": "Station Plaza Racks"}) == "Station Plaza Racks"


def test_bicycle_parking_comfort_tags_covered_and_capacity():
    tags = {"covered": "yes", "capacity": "12"}
    result = _comfort_tags("bicycle_parking", tags)
    assert "covered" in result


def test_summary_by_kind_includes_bicycle_parking_bucket():
    stops = [{"kind": "bicycle_parking", "distance_along_route_m": 100.0, "distance_to_route_m": 5.0}]
    summary = _summary(stops, route_distance_m=1000.0)
    assert summary["by_kind"]["bicycle_parking"] == 1


@pytest.fixture(autouse=True)
def _clear_rest_stop_cache():
    rest_stops._rest_stop_cache.clear()
    yield
    rest_stops._rest_stop_cache.clear()


def test_fetch_amenities_for_bounds_uses_postgis_when_available():
    rows = [
        {"id": 1, "lat": 33.751, "lng": -84.388, "name": "", "amenity": "bicycle_parking",
         "tourism": None, "historic": None, "osm_tags": {}},
        {"id": 2, "lat": 33.752, "lng": -84.389, "name": "", "amenity": "bench",
         "tourism": None, "historic": None, "osm_tags": {}},
    ]
    with patch.object(rest_stops, "should_use_postgis_for_bbox", return_value="atlanta") as mock_city, \
         patch.object(rest_stops, "fetch_pois_bounds_postgis", new=AsyncMock(return_value=rows)) as mock_fetch:
        result = asyncio.run(fetch_amenities_for_bounds(33.74, -84.40, 33.76, -84.38))

    mock_city.assert_called_once_with(33.74, -84.40, 33.76, -84.38)
    mock_fetch.assert_awaited_once()
    assert result["summary"]["count"] == 2
    assert {stop["kind"] for stop in result["stops"]} == {"bicycle_parking", "bench"}


def test_fetch_amenities_for_bounds_falls_back_to_overpass():
    overpass_payload = {
        "elements": [
            {"id": 3, "lat": 33.753, "lon": -84.386, "tags": {"amenity": "bicycle_parking"}},
        ]
    }
    with patch.object(rest_stops, "should_use_postgis_for_bbox", return_value=None), \
         patch.object(rest_stops, "_fetch_overpass", new=AsyncMock(return_value=overpass_payload)) as mock_overpass:
        result = asyncio.run(fetch_amenities_for_bounds(33.74, -84.40, 33.76, -84.38))

    mock_overpass.assert_awaited_once()
    query = mock_overpass.await_args.args[0]
    assert "bicycle_parking" in query
    assert "(33.74,-84.4,33.76,-84.38)" in query
    assert result["summary"]["count"] == 1
    assert result["stops"][0]["kind"] == "bicycle_parking"


def test_fetch_amenities_for_bounds_overpass_failure_returns_empty():
    with patch.object(rest_stops, "should_use_postgis_for_bbox", return_value=None), \
         patch.object(rest_stops, "_fetch_overpass", new=AsyncMock(side_effect=RuntimeError("boom"))):
        result = asyncio.run(fetch_amenities_for_bounds(33.74, -84.40, 33.76, -84.38))

    assert result["stops"] == []
    assert result["summary"]["count"] == 0

