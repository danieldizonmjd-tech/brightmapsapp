"""Pro avoidance preferences boost the graph seam's real A* edge-cost
weights for surface/elevation — spec §8. The Google seam has no live
candidate-ranking mechanism to plug avoidance into (confirmed dead code,
tracked separately as backlog #86), so this only tests the graph-seam
weight-merge behavior contract in `_apply_avoidance_weight_boosts`.
"""
from backend.comfort_router_v2 import DEFAULT_WEIGHTS
from backend.deps import ShadedRouteRequest
from backend.routers.routing import _apply_avoidance_weight_boosts


def _req(**overrides) -> ShadedRouteRequest:
    base = dict(
        start_lat=33.749,
        start_lng=-84.388,
        end_lat=33.760,
        end_lng=-84.379,
    )
    base.update(overrides)
    return ShadedRouteRequest(**base)


def test_both_flags_false_leaves_weights_unchanged():
    comfort_weights = {"shade": 0.3, "safety": 0.4}
    req = _req(avoid_gravel=False, avoid_steep_grades=False)
    effective = _apply_avoidance_weight_boosts(comfort_weights, req)
    assert effective == comfort_weights
    # Must not mutate the input dict in place.
    assert effective is not comfort_weights


def test_avoid_gravel_boosts_surface_weight_above_input():
    comfort_weights = {"shade": 0.3, "safety": 0.4, "surface": 0.10}
    req = _req(avoid_gravel=True, avoid_steep_grades=False)
    effective = _apply_avoidance_weight_boosts(comfort_weights, req)
    assert effective["surface"] > comfort_weights["surface"]
    # elevation untouched
    assert effective.get("elevation") == comfort_weights.get("elevation")


def test_avoid_gravel_boosts_surface_above_default_when_key_absent():
    comfort_weights = {"shade": 0.3, "safety": 0.4}  # no "surface" key at all
    req = _req(avoid_gravel=True, avoid_steep_grades=False)
    effective = _apply_avoidance_weight_boosts(comfort_weights, req)
    assert effective["surface"] > DEFAULT_WEIGHTS["surface"]


def test_avoid_steep_grades_boosts_elevation_weight_above_input():
    comfort_weights = {"shade": 0.3, "safety": 0.4, "elevation": 0.15}
    req = _req(avoid_gravel=False, avoid_steep_grades=True)
    effective = _apply_avoidance_weight_boosts(comfort_weights, req)
    assert effective["elevation"] > comfort_weights["elevation"]
    # surface untouched
    assert effective.get("surface") == comfort_weights.get("surface")


def test_avoid_steep_grades_boosts_elevation_above_default_when_key_absent():
    comfort_weights = {"shade": 0.3, "safety": 0.4}  # no "elevation" key at all
    req = _req(avoid_gravel=False, avoid_steep_grades=True)
    effective = _apply_avoidance_weight_boosts(comfort_weights, req)
    assert effective["elevation"] > DEFAULT_WEIGHTS["elevation"]


def test_both_flags_true_boosts_both_independently():
    comfort_weights = {"surface": 0.10, "elevation": 0.15}
    req = _req(avoid_gravel=True, avoid_steep_grades=True)
    effective = _apply_avoidance_weight_boosts(comfort_weights, req)
    assert effective["surface"] > comfort_weights["surface"]
    assert effective["elevation"] > comfort_weights["elevation"]


def test_boost_does_not_lower_an_already_higher_input_weight():
    # If comfort_weights already had a higher surface/elevation weight than
    # the boost floor for some other reason, the override must not clobber
    # it downward — max(), not overwrite.
    comfort_weights = {"surface": 0.9, "elevation": 0.8}
    req = _req(avoid_gravel=True, avoid_steep_grades=True)
    effective = _apply_avoidance_weight_boosts(comfort_weights, req)
    assert effective["surface"] == 0.9
    assert effective["elevation"] == 0.8
