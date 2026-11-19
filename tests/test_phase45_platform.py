from datetime import datetime, timezone

from backend.approved_cities import (
    audit_city,
    build_pipeline_manifest,
    certification_for_point,
    route_shade_reliability,
)
from backend.city_coverage import SUPPORTED_CITIES, coverage_profile_for_point, nearest_supported_city
from backend.microclimate import score_route_microclimate
from backend.time_optimizer import compute_departure_windows
from backend.walk_score import compute_brightmaps_walk_score


ATL_ROUTE = [
    [-84.3880, 33.7490],
    [-84.3840, 33.7510],
    [-84.3800, 33.7550],
]


def test_global_coverage_registry_matches_spec_count():
    assert len(SUPPORTED_CITIES) == 92
    nearest = nearest_supported_city(33.7500, -84.3900)
    assert nearest["name"] == "Atlanta"

    profile = coverage_profile_for_point(33.7500, -84.3900)
    assert profile["status"] == "native_city"
    assert profile["coverage_count"] == 92


def test_approved_city_pipeline_certifies_launch_markets():
    manifest = build_pipeline_manifest()
    assert manifest["city_count"] >= 12
    assert manifest["certified_city_count"] >= 10

    atl = certification_for_point(33.7500, -84.3900)
    assert atl["tier"] == "certified"
    assert atl["shade_routing_enabled"] is True
    assert atl["map_segment_coloring_enabled"] is True
    assert atl["city"]["name"] == "Atlanta"

    la = certification_for_point(34.0522, -118.2437)
    assert la["tier"] == "certified"
    assert la["city"]["name"] == "Los Angeles"


def test_approved_city_pipeline_blocks_uncertified_shade():
    remote = certification_for_point(41.2565, -95.9345)  # Omaha: supported globally, not approved shortlist.
    assert remote["tier"] == "unsupported"
    assert remote["shade_routing_enabled"] is False

    reliability = route_shade_reliability(
        remote,
        building_count=100,
        tree_count=100,
        route_distance_m=1200,
        shade_segments_count=10,
    )
    assert reliability["routing_enabled"] is False
    assert reliability["map_segment_coloring_enabled"] is False


def test_route_shade_reliability_requires_live_corridor_evidence():
    certified = certification_for_point(33.7500, -84.3900)
    weak = route_shade_reliability(
        certified,
        building_count=0,
        tree_count=0,
        route_distance_m=1800,
        shade_segments_count=0,
    )
    strong = route_shade_reliability(
        certified,
        building_count=80,
        tree_count=55,
        route_distance_m=1800,
        shade_segments_count=18,
    )

    assert weak["routing_enabled"] is True
    assert weak["map_segment_coloring_enabled"] is False
    assert weak["tier"] == "certified"
    assert weak["city"]["name"] == "Atlanta"
    assert strong["routing_enabled"] is True
    assert strong["map_segment_coloring_enabled"] is True
    assert audit_city("Atlanta")["shade_score"] >= 0.84


def test_microclimate_rewards_shade_and_cool_corridors():
    when = datetime(2026, 7, 15, 18, tzinfo=timezone.utc)
    exposed = score_route_microclimate(
        ATL_ROUTE,
        shade_percent=10,
        green_score=0.15,
        surface_score=0.45,
        aqi_score=0.65,
        when=when,
    )
    cool = score_route_microclimate(
        ATL_ROUTE,
        shade_percent=80,
        green_score=0.80,
        surface_score=0.85,
        aqi_score=0.80,
        when=when,
    )

    assert cool["score"] > exposed["score"]
    assert cool["heat_delta_f"] < exposed["heat_delta_f"]
    assert cool["cool_corridor_percent"] > exposed["cool_corridor_percent"]
    assert cool["segments"]


def test_departure_windows_return_ranked_time_options():
    windows = compute_departure_windows(
        ATL_ROUTE,
        base_time=datetime(2026, 7, 15, 14, tzinfo=timezone.utc),
        duration_min=24,
        shade_percent=62,
        safety_percent=82,
        elevation_gain_m=22,
        microclimate={"heat_delta_f": 3.2, "cool_corridor_percent": 58},
        lighting_score=0.88,
    )

    assert len(windows) == 3
    assert windows[0]["rank"] == 1
    assert windows[0]["score"] >= windows[1]["score"] >= windows[2]["score"]
    assert "Best around" in windows[0]["label"]


def test_walk_score_shifts_weights_after_dark():
    route = {
        "shade_score": {"avg_shade_percent": 90},
        "safety_score": 0.40,
        "surface_score": 0.65,
        "lighting_score": 0.35,
        "traffic_speed_score": 0.50,
        "infra_coverage": 0.40,
        "distance_m": 1400,
        "elevation": {"gain": 10, "loss": 0},
    }

    day = compute_brightmaps_walk_score(route, microclimate={"score": 75}, time_context="day")
    night = compute_brightmaps_walk_score(route, microclimate={"score": 75}, time_context="night")

    assert day["weights"]["shade"] > night["weights"]["shade"]
    assert night["weights"]["safety"] > day["weights"]["safety"]
    assert night["score"] < day["score"]
