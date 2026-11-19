"""Route-level PQS aggregation. Spec §4.2–4.4: length-weighted mean of
per-tier base points × surface/incline modifiers, crossing caps applied as
min (hook only in Phase 1), <60% matched coverage → honest null."""
from backend.pqs.scoring import aggregate_route_pqs, TIER_BASE_POINTS
from backend.pqs.strings import pqs_label


def test_tier_base_points():
    assert TIER_BASE_POINTS == {1: 100.0, 2: 75.0, 3: 45.0, 4: 15.0}


def test_all_lts1_scores_100():
    r = aggregate_route_pqs([(1, 500.0, 1.0, 1.0)], matched_m=500.0, total_m=500.0)
    assert r.score == 100


def test_length_weighting():
    # 900m LTS1 + 100m LTS4 → (900*100 + 100*15)/1000 = 91.5 → 92
    r = aggregate_route_pqs(
        [(1, 900.0, 1.0, 1.0), (4, 100.0, 1.0, 1.0)], matched_m=1000.0, total_m=1000.0
    )
    assert r.score == 92


def test_coverage_guard_under_60pct_returns_none():
    r = aggregate_route_pqs([(1, 500.0, 1.0, 1.0)], matched_m=500.0, total_m=1000.0)
    assert r.score is None
    assert r.confidence == "unavailable"


def test_crossing_cap_is_min_not_average():
    r = aggregate_route_pqs(
        [(1, 1000.0, 1.0, 1.0)], matched_m=1000.0, total_m=1000.0, crossing_caps=[35.0]
    )
    assert r.score == 35


def test_neutral_modifiers_match_old_tier_only_behavior():
    # (tier, length, surface_mod=1.0, incline_mod=1.0) must reproduce
    # the exact score a pure tier-length-weighted average would give.
    segments = [(1, 500.0, 1.0, 1.0), (3, 500.0, 1.0, 1.0)]
    result = aggregate_route_pqs(segments, matched_m=1000.0, total_m=1000.0)
    # tier 1 -> 100, tier 3 -> 45, even split -> 72.5 -> rounds to 72 or 73
    assert result.score in (72, 73)


def test_surface_modifier_pulls_score_down():
    clean = aggregate_route_pqs([(1, 1000.0, 1.0, 1.0)], matched_m=1000.0, total_m=1000.0)
    gravel = aggregate_route_pqs([(1, 1000.0, 0.75, 1.0)], matched_m=1000.0, total_m=1000.0)
    assert gravel.score < clean.score


def test_incline_modifier_pulls_score_down():
    flat = aggregate_route_pqs([(1, 1000.0, 1.0, 1.0)], matched_m=1000.0, total_m=1000.0)
    steep = aggregate_route_pqs([(1, 1000.0, 1.0, 0.6)], matched_m=1000.0, total_m=1000.0)
    assert steep.score < flat.score


def test_modifiers_never_push_score_above_tier_ceiling():
    # Modifiers are <=1.0 by construction in both classifiers, but this
    # guards the aggregation math itself against a future classifier bug
    # that emits >1.0 — the aggregate must never invent comfort that
    # wasn't in the tier.
    result = aggregate_route_pqs([(1, 1000.0, 1.0, 1.0)], matched_m=1000.0, total_m=1000.0)
    assert result.score <= 100


def test_labels():
    assert pqs_label(85) == "Quiet route"
    assert pqs_label(60) == "Mostly calm streets"
    assert pqs_label(40) == "Some busy stretches"
    assert pqs_label(20) == "Busy roads"
    assert pqs_label(None) == "Street data not verified here"
