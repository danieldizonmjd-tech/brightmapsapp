import asyncio

from backend.models.classification_models import TravelMode
from backend.services.classification_engine import canonical_mode, parse_departure_time
from backend.services.route_classifier import classify_most_direct, classify_mostly_flat


def test_canonical_mode_maps_prompt_values_to_backend_values():
    assert canonical_mode("walking") == TravelMode.PEDESTRIAN
    assert canonical_mode("pedestrian") == TravelMode.PEDESTRIAN
    assert canonical_mode("cycling") == TravelMode.CYCLIST
    assert canonical_mode("cyclist") == TravelMode.CYCLIST


def test_departure_time_parser_defaults_to_now_for_missing_or_unparseable():
    # Missing/unparseable input falls back to "now" (tz-aware) so classification
    # always has a usable departure time rather than failing on None.
    for value in (None, "not-a-date", ""):
        parsed = parse_departure_time(value)
        assert parsed is not None
        assert parsed.tzinfo is not None


def test_departure_time_parser_accepts_iso8601_z():
    parsed = parse_departure_time("2026-06-09T14:30:00Z")
    assert parsed is not None
    assert parsed.isoformat().startswith("2026-06-09T14:30:00")


def test_most_direct_thresholds():
    qualifying = asyncio.run(
        classify_most_direct(
            route_distance_m=1100,
            straight_line_distance_m=1000,
            estimated_time_s=660,
            min_time_in_set_s=600,
            turn_count=2,
        )
    )
    nonqualifying = asyncio.run(
        classify_most_direct(
            route_distance_m=1300,
            straight_line_distance_m=1000,
            estimated_time_s=720,
            min_time_in_set_s=600,
            turn_count=2,
        )
    )
    assert qualifying == 1.0
    assert nonqualifying == 0.0


def test_mostly_flat_uses_canonical_mode_thresholds():
    pedestrian = asyncio.run(
        classify_mostly_flat(
            elevation_gain_m=15,
            max_grade_pct=5.5,
            route_length_m=1200,
            mode="pedestrian",
        )
    )
    cyclist = asyncio.run(
        classify_mostly_flat(
            elevation_gain_m=15,
            max_grade_pct=5.5,
            route_length_m=1200,
            mode="cyclist",
        )
    )
    assert pedestrian == 1.0
    assert cyclist == 0.0
