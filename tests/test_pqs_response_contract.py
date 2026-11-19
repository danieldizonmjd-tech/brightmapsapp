"""The path_quality payload shape is a contract with iOS — lock it."""
from backend.pqs.contract import build_path_quality_payload, unavailable_path_quality_payload
from backend.pqs.corridor import CorridorResult
from backend.pqs.scoring import RoutePQS

def test_payload_shape_scored():
    cr = CorridorResult(
        pqs=RoutePQS(score=92, confidence="verified", coverage_fraction=0.95),
        stress_segments=[{"start_pct": 0.0, "end_pct": 1.0, "tier": 1}],
        tier_lengths=[(1, 900.0), (4, 100.0)],
    )
    payload = build_path_quality_payload(cr, total_m=1000.0)
    assert payload == {
        "score": 92,
        "label": "Quiet route",
        "detail": "90% of this route follows low-stress streets, with 10% along busier roads.",
        "stress_segments": [{"start_pct": 0.0, "end_pct": 1.0, "tier": 1}],
        "confidence": "verified",
    }

def test_payload_shape_unavailable():
    cr = CorridorResult(
        pqs=RoutePQS(score=None, confidence="unavailable", coverage_fraction=0.2),
        stress_segments=[], tier_lengths=[],
    )
    payload = build_path_quality_payload(cr, total_m=1000.0)
    assert payload["score"] is None
    assert payload["label"] == "Street data not verified here"
    assert payload["stress_segments"] == []

def test_unavailable_helper_shape():
    payload = unavailable_path_quality_payload()
    assert payload["score"] is None
    assert payload["label"] == "Street data not verified here"
    assert payload["stress_segments"] == []
    assert payload["confidence"] == "unavailable"
