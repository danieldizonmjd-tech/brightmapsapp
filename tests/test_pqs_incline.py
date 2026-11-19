"""Incline modifier — spec §4.2. walk penalty starts at 8% grade, bike at
4%; linear down to x0.6 at walk>=15% / bike>=10%. Pure, mode-aware."""
from backend.pqs.incline import incline_modifier

def test_flat_and_downhill_are_neutral():
    assert incline_modifier(0.0, mode="walk") == 1.0
    assert incline_modifier(-5.0, mode="bike") == 1.0

def test_below_threshold_is_neutral():
    assert incline_modifier(5.0, mode="walk") == 1.0   # walk threshold is 8%
    assert incline_modifier(3.0, mode="bike") == 1.0    # bike threshold is 4%

def test_at_or_above_cap_grade_hits_floor():
    assert incline_modifier(15.0, mode="walk") == 0.6
    assert incline_modifier(20.0, mode="walk") == 0.6   # clamps, doesn't go below floor
    assert incline_modifier(10.0, mode="bike") == 0.6
    assert incline_modifier(25.0, mode="bike") == 0.6

def test_linear_interpolation_between_threshold_and_cap():
    # walk: 8% -> 1.0, 15% -> 0.6, midpoint 11.5% -> ~0.8
    mid = incline_modifier(11.5, mode="walk")
    assert 0.75 < mid < 0.85
    # bike: 4% -> 1.0, 10% -> 0.6, midpoint 7% -> ~0.8
    mid_bike = incline_modifier(7.0, mode="bike")
    assert 0.75 < mid_bike < 0.85

def test_never_below_floor_for_extreme_grade():
    assert incline_modifier(90.0, mode="walk") == 0.6
