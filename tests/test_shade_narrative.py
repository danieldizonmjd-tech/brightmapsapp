"""Tests for _shade_narrative() and _route_shade_summary()'s dynamic,
composition-aware route card text (nighttime clarification + tree/building mix)."""
from backend.routers.routing import _shade_narrative, _route_shade_summary


def test_nighttime_narrative_overrides_everything_else():
    text = _shade_narrative(
        0.0, "exposed",
        canopy_available=True, shadow_available=True,
        is_daylight=False,
    )
    assert "night" in text.lower()


def test_nationwide_only_mentions_tree_canopy_estimate():
    text = _shade_narrative(
        55.0, "tree",
        canopy_available=True, shadow_available=False,
        is_daylight=True, city_verified=False,
    )
    assert "canopy" in text.lower()
    assert "building" not in text.lower() or "isn't modeled" in text.lower() or "not routed" in text.lower()


def test_verified_city_with_no_nearby_buildings_is_not_mislabeled_nationwide():
    """Regression test: a verified-city route through a park or sparse
    residential block can legitimately have no buildings nearby
    (shadow_available=False) without ever touching the nationwide NLCD
    tier. Only city_verified=False should trigger the nationwide framing —
    shadow_available is about this route's building count, not which
    engine produced the number."""
    text = _shade_narrative(
        55.0, "tree",
        canopy_available=True, shadow_available=False,
        is_daylight=True, city_verified=True, tree_share=1.0, building_share=0.0,
    )
    assert "nationwide" not in text.lower()
    assert "outside brightmaps' verified cities" not in text.lower()


def test_verified_city_mostly_tree_says_so():
    text = _shade_narrative(
        60.0, "tree",
        canopy_available=True, shadow_available=True,
        is_daylight=True, city_verified=True, tree_share=0.85, building_share=0.15,
    )
    assert "mostly tree" in text.lower()


def test_verified_city_mostly_building_says_so():
    text = _shade_narrative(
        60.0, "building",
        canopy_available=True, shadow_available=True,
        is_daylight=True, city_verified=True, tree_share=0.1, building_share=0.9,
    )
    assert "mostly building" in text.lower()


def test_verified_city_even_mix_says_mix():
    text = _shade_narrative(
        60.0, "combined",
        canopy_available=True, shadow_available=True,
        is_daylight=True, city_verified=True, tree_share=0.5, building_share=0.5,
    )
    assert "mix" in text.lower()


def test_route_shade_summary_computes_tree_building_share_from_segments():
    shade_score = {
        "avg_shade_percent": 50.0,
        "shade_segments": [
            {"length_m": 100, "shade_percent": 80, "shade_type": "tree"},
            {"length_m": 100, "shade_percent": 80, "shade_type": "tree"},
            {"length_m": 100, "shade_percent": 80, "shade_type": "tree"},
            {"length_m": 100, "shade_percent": 80, "shade_type": "building"},
        ],
    }
    summary = _route_shade_summary(
        shade_score, distance_m=300, canopy_available=True, shadow_available=True,
        is_daylight=True, city_verified=True,
    )
    assert "mostly tree" in summary["shade_narrative"].lower()
    assert summary["is_daylight"] is True


def test_route_shade_summary_nighttime_flag_propagates():
    shade_score = {"avg_shade_percent": 0.0, "shade_segments": []}
    summary = _route_shade_summary(
        shade_score, distance_m=300, canopy_available=True, shadow_available=True, is_daylight=False,
    )
    assert summary["is_daylight"] is False
    assert "night" in summary["shade_narrative"].lower()


def test_route_shade_summary_defaults_to_nationwide_when_not_city_verified():
    shade_score = {
        "avg_shade_percent": 55.0,
        "shade_segments": [{"length_m": 100, "shade_percent": 55, "shade_type": "tree"}],
    }
    summary = _route_shade_summary(
        shade_score, distance_m=100, canopy_available=True, shadow_available=False,
        is_daylight=True,  # city_verified defaults to False
    )
    assert "nationwide" in summary["shade_narrative"].lower()
