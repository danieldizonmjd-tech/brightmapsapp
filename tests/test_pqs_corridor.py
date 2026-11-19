"""Corridor evaluation: polyline legs → nearest way → LTS tier → merged
stress segments + RoutePQS. Uses synthetic ways, no DB."""
from backend.pqs.corridor import evaluate_polyline

# Straight east-west route along a residential street, crossing nothing.
ROUTE = [(33.7500, -84.3900), (33.7500, -84.3810)]  # ~830m at this latitude

def _way(way_id, tags, lat, lon_start, lon_end):
    return {"id": way_id, "tags": tags,
            "geometry": [{"lat": lat, "lon": lon_start}, {"lat": lat, "lon": lon_end}]}

def test_single_residential_way_full_match():
    ways = [_way(1, {"highway": "residential", "maxspeed": "25 mph"}, 33.7500, -84.3900, -84.3810)]
    result = evaluate_polyline(ROUTE, ways, mode="walk")
    assert result.pqs.score == 100
    assert result.stress_segments == [{"start_pct": 0.0, "end_pct": 1.0, "tier": 1}]

def test_tier_change_splits_segments():
    ways = [
        _way(1, {"highway": "residential", "maxspeed": "25 mph"}, 33.7500, -84.3900, -84.3855),
        _way(2, {"highway": "primary"}, 33.7500, -84.3855, -84.3810),
    ]
    result = evaluate_polyline(ROUTE, ways, mode="walk", leg_split_m=20.0)
    tiers = [s["tier"] for s in result.stress_segments]
    assert tiers == [1, 4]
    assert abs(result.stress_segments[0]["end_pct"] - 0.5) < 0.08

def test_far_ways_dont_match_and_guard_fires():
    ways = [_way(1, {"highway": "residential"}, 33.7600, -84.3900, -84.3810)]  # ~1.1km north
    result = evaluate_polyline(ROUTE, ways, mode="walk")
    assert result.pqs.score is None

def test_empty_ways_is_unavailable_not_crash():
    result = evaluate_polyline(ROUTE, [], mode="walk")
    assert result.pqs.score is None

from backend.pqs.corridor import evaluate_polyline_with_crossings

def test_crossing_within_10m_caps_score():
    # Same residential route as the existing "single_residential_way_full_match"
    # test, but with an unmarked crossing of a primary road sitting on the route.
    ways = [{"id": 1, "tags": {"highway": "residential", "maxspeed": "25 mph"},
             "geometry": [{"lat": 33.7500, "lon": -84.3900}, {"lat": 33.7500, "lon": -84.3810}]}]
    crossings = [{"id": 501, "crossing_type": "unmarked", "parent_road_class": "primary",
                  "lat": 33.7500, "lon": -84.3855}]
    result = evaluate_polyline_with_crossings(ROUTE, ways, crossings, mode="walk")
    assert result.pqs.score == 35  # capped, not the uncapped 100

def test_crossing_far_from_route_does_not_cap():
    ways = [{"id": 1, "tags": {"highway": "residential", "maxspeed": "25 mph"},
             "geometry": [{"lat": 33.7500, "lon": -84.3900}, {"lat": 33.7500, "lon": -84.3810}]}]
    crossings = [{"id": 502, "crossing_type": "unmarked", "parent_road_class": "primary",
                  "lat": 33.7700, "lon": -84.3855}]  # ~2.2km north, not near the route
    result = evaluate_polyline_with_crossings(ROUTE, ways, crossings, mode="walk")
    assert result.pqs.score == 100

def test_signalized_crossing_never_caps():
    ways = [{"id": 1, "tags": {"highway": "residential", "maxspeed": "25 mph"},
             "geometry": [{"lat": 33.7500, "lon": -84.3900}, {"lat": 33.7500, "lon": -84.3810}]}]
    crossings = [{"id": 503, "crossing_type": "signalized", "parent_road_class": "primary",
                  "lat": 33.7500, "lon": -84.3855}]
    result = evaluate_polyline_with_crossings(ROUTE, ways, crossings, mode="walk")
    assert result.pqs.score == 100

def test_no_crossings_behaves_like_plain_evaluate_polyline():
    ways = [{"id": 1, "tags": {"highway": "residential", "maxspeed": "25 mph"},
             "geometry": [{"lat": 33.7500, "lon": -84.3900}, {"lat": 33.7500, "lon": -84.3810}]}]
    result = evaluate_polyline_with_crossings(ROUTE, ways, [], mode="walk")
    assert result.pqs.score == 100


def test_gravel_way_scores_lower_than_paved_of_same_tier():
    # Build two single-way corridors, identical LTS tier (residential,
    # low speed -> tier 1), one paved one gravel. Gravel route's PQS
    # score must be strictly lower.
    paved_ways = [{"id": 1, "tags": {"highway": "residential", "surface": "asphalt"},
                   "geometry": [{"lat": ROUTE[0][0], "lon": ROUTE[0][1]},
                                {"lat": ROUTE[-1][0], "lon": ROUTE[-1][1]}]}]
    gravel_ways = [{"id": 1, "tags": {"highway": "residential", "surface": "gravel"},
                    "geometry": [{"lat": ROUTE[0][0], "lon": ROUTE[0][1]},
                                 {"lat": ROUTE[-1][0], "lon": ROUTE[-1][1]}]}]
    paved = evaluate_polyline(ROUTE, paved_ways, mode="walk")
    gravel = evaluate_polyline(ROUTE, gravel_ways, mode="walk")
    assert gravel.pqs.score < paved.pqs.score


def test_elevations_none_falls_back_to_neutral_incline():
    ways = [{"id": 1, "tags": {"highway": "residential"},
             "geometry": [{"lat": ROUTE[0][0], "lon": ROUTE[0][1]},
                          {"lat": ROUTE[-1][0], "lon": ROUTE[-1][1]}]}]
    with_none = evaluate_polyline(ROUTE, ways, mode="walk", elevations_m=None)
    without_arg = evaluate_polyline(ROUTE, ways, mode="walk")
    assert with_none.pqs.score == without_arg.pqs.score


def test_steep_elevation_profile_scores_lower_than_flat():
    ways = [{"id": 1, "tags": {"highway": "residential"},
             "geometry": [{"lat": ROUTE[0][0], "lon": ROUTE[0][1]},
                          {"lat": ROUTE[-1][0], "lon": ROUTE[-1][1]}]}]
    flat = evaluate_polyline(ROUTE, ways, mode="walk", elevations_m=[10.0] * len(ROUTE))
    # ROUTE is ~833m at this latitude (see comment above) and len(ROUTE) == 2,
    # so a synthetic elevation series here only ever has 2 samples spanning
    # the whole route. The plan's literal `step=20` example produces a delta
    # of just 20m over ~833m (~2.4% grade) — well under the walk incline
    # threshold of 8% (backend/pqs/incline.py), so it would silently fail to
    # exercise the incline penalty at all. Using a 100m rise over ~833m gives
    # ~12.0% grade, comfortably above the 8% threshold and below the 15% cap,
    # so this genuinely exercises the linear-interpolation branch of
    # incline_modifier rather than just the floor.
    climb = list(range(0, len(ROUTE) * 100, 100))[: len(ROUTE)]  # steep steady climb
    steep = evaluate_polyline(ROUTE, ways, mode="walk", elevations_m=[float(e) for e in climb])
    assert steep.pqs.score < flat.pqs.score


def test_with_crossings_forwards_elevations_to_incline_modifier():
    ways = [{"id": 1, "tags": {"highway": "residential"},
             "geometry": [{"lat": ROUTE[0][0], "lon": ROUTE[0][1]},
                          {"lat": ROUTE[-1][0], "lon": ROUTE[-1][1]}]}]
    flat = evaluate_polyline_with_crossings(ROUTE, ways, [], mode="walk", elevations_m=[10.0] * len(ROUTE))
    # As with test_steep_elevation_profile_scores_lower_than_flat above, the
    # plan's literal step=20 example only produces a ~2.4% grade over this
    # ~833m ROUTE fixture (len(ROUTE) == 2) — below the 8% walk incline
    # threshold in backend/pqs/incline.py. Use step=100 (~12% grade) so this
    # genuinely exercises the incline penalty rather than passing by
    # coincidence.
    climb = [float(e) for e in range(0, len(ROUTE) * 100, 100)][: len(ROUTE)]
    steep = evaluate_polyline_with_crossings(ROUTE, ways, [], mode="walk", elevations_m=climb)
    assert steep.pqs.score < flat.pqs.score


# ── dominant_cycleway (PQS Phase 4 Task 4) ──────────────────────────────
# Same ROUTE/_way fixtures as the gravel-surface tests above, one whole-route
# way tagged with a cycleway value.


def test_route_mostly_protected_track_reports_track():
    ways = [_way(1, {"highway": "residential", "cycleway": "track"}, 33.7500, -84.3900, -84.3810)]
    result = evaluate_polyline(ROUTE, ways, mode="bike")
    assert result.dominant_cycleway == "track"


def test_route_mostly_painted_lane_reports_lane():
    ways = [_way(1, {"highway": "residential", "cycleway": "lane"}, 33.7500, -84.3900, -84.3810)]
    result = evaluate_polyline(ROUTE, ways, mode="bike")
    assert result.dominant_cycleway == "lane"


def test_route_with_zero_bike_infra_reports_none():
    ways = [_way(1, {"highway": "residential"}, 33.7500, -84.3900, -84.3810)]
    result = evaluate_polyline(ROUTE, ways, mode="bike")
    assert result.dominant_cycleway is None


def test_dominant_cycleway_picks_longer_protected_segment_over_shorter_none():
    # Two ways sharing the route: a long protected-track stretch and a
    # short unclassified (no-cycleway) stretch. The greater-length category
    # should win the length-weighted aggregation.
    ways = [
        _way(1, {"highway": "residential", "cycleway": "track"}, 33.7500, -84.3900, -84.3820),
        _way(2, {"highway": "residential"}, 33.7500, -84.3820, -84.3810),
    ]
    result = evaluate_polyline(ROUTE, ways, mode="bike", leg_split_m=20.0)
    assert result.dominant_cycleway == "track"


def test_dominant_cycleway_survives_crossings_wrapper():
    ways = [_way(1, {"highway": "residential", "cycleway": "track"}, 33.7500, -84.3900, -84.3810)]
    result = evaluate_polyline_with_crossings(ROUTE, ways, [], mode="bike")
    assert result.dominant_cycleway == "track"


def test_walk_mode_still_computes_dominant_cycleway_field():
    # effective_cycleway is mode-independent — even a walk-mode evaluation
    # populates dominant_cycleway (mode gating for whether it's SURFACED in
    # the detail string happens downstream in backend.pqs.strings.pqs_detail,
    # not here).
    ways = [_way(1, {"highway": "residential", "cycleway": "track"}, 33.7500, -84.3900, -84.3810)]
    result = evaluate_polyline(ROUTE, ways, mode="walk")
    assert result.dominant_cycleway == "track"
