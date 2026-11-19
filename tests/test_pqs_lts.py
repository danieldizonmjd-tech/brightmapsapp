"""LTS classifier truth table. Spec §4.1: highway class is the primary
driver; cycleway (bike) / sidewalk (walk) and maxspeed are modifiers.
Unknown tags must degrade confidence, never crash or skew the tier."""
from backend.pqs.lts import parse_maxspeed_kph, classify_lts, LTSResult


def test_parse_maxspeed_mph_and_kph():
    assert parse_maxspeed_kph("25 mph") == 40.2
    assert parse_maxspeed_kph("30") == 30.0          # bare = km/h per OSM
    assert parse_maxspeed_kph("50 km/h") == 50.0
    assert parse_maxspeed_kph("walk") is None
    assert parse_maxspeed_kph(None) is None


def test_footway_is_lts1_both_modes():
    for mode in ("walk", "bike"):
        r = classify_lts({"highway": "footway"}, mode=mode)
        assert r.tier == 1


def test_quiet_residential_lts1():
    r = classify_lts({"highway": "residential", "maxspeed": "25 mph"}, mode="walk")
    assert r.tier == 1
    assert r.speed_confidence == "verified"


def test_residential_no_speed_infers_partial_confidence():
    r = classify_lts({"highway": "residential"}, mode="walk")
    assert r.tier == 1
    assert r.speed_confidence == "partial"


def test_protected_track_tames_primary_for_bikes():
    r = classify_lts({"highway": "primary", "cycleway": "track", "maxspeed": "45 mph"}, mode="bike")
    assert r.tier == 1


def test_primary_no_infra_is_lts4():
    for mode in ("walk", "bike"):
        assert classify_lts({"highway": "primary"}, mode=mode).tier == 4


def test_tertiary_painted_lane_bike_lts2():
    r = classify_lts({"highway": "tertiary", "cycleway": "lane", "maxspeed": "30 mph"}, mode="bike")
    assert r.tier == 2


def test_tertiary_bare_is_lts3():
    assert classify_lts({"highway": "tertiary"}, mode="bike").tier == 3


def test_cycleway_right_tag_counts_via_jsonb_sidecar():
    r = classify_lts({"highway": "tertiary", "cycleway:right": "lane", "maxspeed": "30 mph"}, mode="bike")
    assert r.tier == 2


def test_walk_mode_sidewalk_no_worsens_tertiary():
    with_sw = classify_lts({"highway": "tertiary", "sidewalk": "both"}, mode="walk")
    without = classify_lts({"highway": "tertiary", "sidewalk": "no"}, mode="walk")
    assert without.tier > with_sw.tier


def test_speed_45mph_forces_lts4():
    r = classify_lts({"highway": "residential", "maxspeed": "45 mph"}, mode="walk")
    assert r.tier == 4


def test_traffic_calming_improves_one_tier():
    base = classify_lts({"highway": "tertiary"}, mode="bike")
    calmed = classify_lts({"highway": "tertiary", "traffic_calming": "table"}, mode="bike")
    assert calmed.tier == base.tier - 1
