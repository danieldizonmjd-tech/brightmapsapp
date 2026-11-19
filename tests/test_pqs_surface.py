"""Surface modifier classifier — spec §4.2. Pure, mode-aware, no I/O,
mirrors backend.pqs.lts's shape exactly."""
from backend.pqs.surface import surface_modifier

def test_paved_family_is_neutral_both_modes():
    assert surface_modifier({"surface": "asphalt"}, mode="walk") == 1.0
    assert surface_modifier({"surface": "concrete"}, mode="bike") == 1.0
    assert surface_modifier({"surface": "paved"}, mode="walk") == 1.0

def test_gravel_compacted_penalized_more_for_bike():
    walk = surface_modifier({"surface": "gravel"}, mode="walk")
    bike = surface_modifier({"surface": "gravel"}, mode="bike")
    assert walk == 0.9
    assert bike == 0.75
    assert surface_modifier({"surface": "compacted"}, mode="walk") == 0.9

def test_dirt_ground_sand_penalized_more_for_bike():
    assert surface_modifier({"surface": "dirt"}, mode="walk") == 0.8
    assert surface_modifier({"surface": "dirt"}, mode="bike") == 0.55
    assert surface_modifier({"surface": "ground"}, mode="walk") == 0.8
    assert surface_modifier({"surface": "sand"}, mode="bike") == 0.55

def test_unknown_surface_is_neutral():
    assert surface_modifier({}, mode="walk") == 1.0
    assert surface_modifier({"surface": "unknown"}, mode="bike") == 1.0
    assert surface_modifier({"highway": "residential"}, mode="walk") == 1.0

def test_result_is_case_insensitive():
    assert surface_modifier({"surface": "GRAVEL"}, mode="walk") == 0.9

def test_smoothness_can_only_worsen_a_paved_surface_not_improve_unpaved():
    # smoothness=bad on paved asphalt should read as slightly worse than
    # a perfect paved surface, but never override the categorical dirt/gravel
    # penalty upward — smoothness is a secondary signal, surface category
    # is primary.
    good = surface_modifier({"surface": "asphalt", "smoothness": "excellent"}, mode="bike")
    bad = surface_modifier({"surface": "asphalt", "smoothness": "very_bad"}, mode="bike")
    assert good == 1.0
    assert bad < good
    assert bad >= 0.85  # a bad-smoothness paved road is still much better than gravel (0.75 bike)
