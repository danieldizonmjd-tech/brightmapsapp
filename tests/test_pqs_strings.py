"""Dominant-factor clause in the detail string (PQS Phase 3 Task 9, spec
§4.4) — mentions surface or incline when one of them is a real drag on the
route's score, so the number isn't unexplained."""
from backend.pqs.contract import build_path_quality_payload
from backend.pqs.corridor import CorridorResult
from backend.pqs.scoring import RoutePQS


def _capped_result():
    return CorridorResult(
        pqs=RoutePQS(score=35, confidence="verified", coverage_fraction=0.95),
        stress_segments=[{"start_pct": 0.0, "end_pct": 1.0, "tier": 1}],
        tier_lengths=[(1, 1000.0)],
    )


def test_gravel_dominant_route_mentions_surface():
    payload = build_path_quality_payload(
        _capped_result(), total_m=1000.0, avg_surface_mod=0.75, avg_incline_mod=1.0,
    )
    assert "unpaved" in payload["detail"].lower() or "gravel" in payload["detail"].lower()


def test_steep_dominant_route_mentions_incline():
    payload = build_path_quality_payload(
        _capped_result(), total_m=1000.0, avg_surface_mod=1.0, avg_incline_mod=0.65,
    )
    assert "steep" in payload["detail"].lower() or "incline" in payload["detail"].lower() or "hill" in payload["detail"].lower()


def test_neutral_route_mentions_neither():
    payload = build_path_quality_payload(
        _capped_result(), total_m=1000.0, avg_surface_mod=1.0, avg_incline_mod=1.0,
    )
    detail_lower = payload["detail"].lower()
    assert "unpaved" not in detail_lower and "gravel" not in detail_lower
    assert "steep" not in detail_lower and "incline" not in detail_lower


def test_default_kwargs_backward_compatible():
    # Existing call sites that don't pass avg_surface_mod/avg_incline_mod
    # at all must keep working exactly as before.
    payload = build_path_quality_payload(_capped_result(), total_m=1000.0)
    assert "score" in payload and "detail" in payload


# ── Bike-lane protection clause (PQS Phase 4 Task 4, spec §9) ──────────
# Bike-mode-only addition to the detail string, appended last after any
# terrain/crossing clauses. Behavior contract: bike + protected majority ->
# mentions protection; bike + no infra anywhere -> mentions the gap; walk
# mode never mentions bike lanes regardless of dominant_cycleway's value
# (it's meaningless for a walking route).


def test_bike_mode_protected_lane_mentions_protection():
    payload = build_path_quality_payload(
        _capped_result(), total_m=1000.0, mode="bike", dominant_cycleway="track",
    )
    assert "protected" in payload["detail"].lower()


def test_bike_mode_painted_lane_mentions_painted():
    payload = build_path_quality_payload(
        _capped_result(), total_m=1000.0, mode="bike", dominant_cycleway="lane",
    )
    assert "painted" in payload["detail"].lower()


def test_bike_mode_no_infra_mentions_limited():
    payload = build_path_quality_payload(
        _capped_result(), total_m=1000.0, mode="bike", dominant_cycleway=None,
    )
    detail_lower = payload["detail"].lower()
    assert "limited" in detail_lower or "no dedicated" in detail_lower or "unprotected" in detail_lower


def test_bike_mode_shared_lane_gets_no_clause():
    # Middling case — intentionally silent, matching Task 9's "only speak
    # up when there's something informative to say" philosophy.
    payload = build_path_quality_payload(
        _capped_result(), total_m=1000.0, mode="bike", dominant_cycleway="shared_lane",
    )
    detail_lower = payload["detail"].lower()
    assert "protected" not in detail_lower and "painted" not in detail_lower
    assert "limited" not in detail_lower and "no dedicated" not in detail_lower


def test_walk_mode_never_mentions_bike_lanes_regardless_of_cycleway_value():
    payload = build_path_quality_payload(
        _capped_result(), total_m=1000.0, mode="walk", dominant_cycleway="track",
    )
    detail_lower = payload["detail"].lower()
    assert "protected" not in detail_lower and "bike lane" not in detail_lower


def test_walk_mode_no_infra_value_also_silent():
    payload = build_path_quality_payload(
        _capped_result(), total_m=1000.0, mode="walk", dominant_cycleway=None,
    )
    detail_lower = payload["detail"].lower()
    assert "bike" not in detail_lower


def test_default_kwargs_backward_compatible_for_bike_clause():
    # Existing call sites that don't pass mode/dominant_cycleway at all
    # keep working (default mode="walk" means no bike clause ever fires).
    payload = build_path_quality_payload(_capped_result(), total_m=1000.0)
    assert "score" in payload and "detail" in payload
    assert "bike" not in payload["detail"].lower()
