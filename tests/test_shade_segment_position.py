"""_normalize_shade_segments_for_client() must always compute start_pct/end_pct
from each segment's length_m, regardless of tier — the iOS map renderer
matches shade color to route-line position using these fields, and only one
tier (the graph router) was ever setting them, so every other tier's route
line had no reliable way to color-match segments to their real position."""
from backend.routers.routing import _normalize_shade_segments_for_client


def test_start_end_pct_computed_from_length_for_every_tier():
    shade_score = {
        "avg_shade_percent": 50.0,
        "shade_segments": [
            {"index": 0, "length_m": 100, "shade_percent": 80, "shade_type": "tree"},
            {"index": 1, "length_m": 300, "shade_percent": 20, "shade_type": "exposed"},
            {"index": 2, "length_m": 100, "shade_percent": 60, "shade_type": "building"},
        ],
    }
    segments = _normalize_shade_segments_for_client(shade_score)

    assert segments[0]["start_pct"] == 0.0
    assert segments[0]["end_pct"] == 0.2  # 100 / 500
    assert segments[1]["start_pct"] == 0.2
    assert segments[1]["end_pct"] == 0.8  # (100+300) / 500
    assert segments[2]["start_pct"] == 0.8
    assert segments[2]["end_pct"] == 1.0


def test_missing_length_falls_back_to_equal_weighting():
    shade_score = {
        "avg_shade_percent": 50.0,
        "shade_segments": [
            {"index": 0, "shade_percent": 80},
            {"index": 1, "shade_percent": 20},
        ],
    }
    segments = _normalize_shade_segments_for_client(shade_score)

    assert segments[0]["start_pct"] == 0.0
    assert segments[0]["end_pct"] == 0.5
    assert segments[1]["start_pct"] == 0.5
    assert segments[1]["end_pct"] == 1.0


def test_empty_segments_does_not_crash():
    shade_score = {"avg_shade_percent": 0.0, "shade_segments": []}
    segments = _normalize_shade_segments_for_client(shade_score)
    assert segments == []
