"""Crossing type classification and severity cap lookup.
Spec §3.1 (classification) and §4.3 (cap table, min-not-averaged rule)."""
from backend.pqs.crossings import classify_crossing_type, crossing_severity_cap

def test_traffic_signals_is_signalized():
    assert classify_crossing_type({"crossing": "traffic_signals"}) == "signalized"

def test_crossing_signals_yes_is_signalized():
    assert classify_crossing_type({"crossing:signals": "yes"}) == "signalized"

def test_marked_zebra_is_marked():
    assert classify_crossing_type({"crossing": "zebra"}) == "marked"
    assert classify_crossing_type({"crossing": "marked"}) == "marked"
    assert classify_crossing_type({"crossing_ref": "zebra"}) == "marked"

def test_uncontrolled_with_markings_is_marked():
    assert classify_crossing_type({"crossing": "uncontrolled", "crossing:markings": "yes"}) == "marked"

def test_unmarked_tag_is_unmarked():
    assert classify_crossing_type({"crossing": "unmarked"}) == "unmarked"

def test_markings_no_is_unmarked():
    assert classify_crossing_type({"crossing": "uncontrolled", "crossing:markings": "no"}) == "unmarked"

def test_no_tags_is_unknown_not_unmarked():
    # Spec §3.1: "unknown ≠ unmarked; unknown is neutral, unmarked is a negative signal"
    assert classify_crossing_type({}) is None
    assert classify_crossing_type({"crossing": "island"}) is None

def test_cap_unmarked_primary():
    assert crossing_severity_cap("unmarked", "primary") == 35
    assert crossing_severity_cap("unmarked", "trunk") == 35

def test_cap_unmarked_secondary():
    assert crossing_severity_cap("unmarked", "secondary") == 45

def test_cap_unknown_primary():
    assert crossing_severity_cap(None, "primary") == 55

def test_cap_marked_unsignalized_primary():
    assert crossing_severity_cap("marked", "primary") == 60

def test_cap_signalized_never_caps():
    assert crossing_severity_cap("signalized", "primary") is None
    assert crossing_severity_cap("signalized", None) is None

def test_cap_residential_class_never_caps():
    assert crossing_severity_cap("unmarked", "residential") is None
    assert crossing_severity_cap(None, "residential") is None
    assert crossing_severity_cap(None, None) is None

def test_cap_marked_secondary_no_cap():
    # Only 'marked-but-unsignalized × primary' is capped per spec §4.3 —
    # marked crossings of secondary+ roads are not in the cap table.
    assert crossing_severity_cap("marked", "secondary") is None
