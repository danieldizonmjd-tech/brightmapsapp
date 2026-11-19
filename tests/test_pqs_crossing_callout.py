"""Crossing callout clause in the detail string — Pro-gated per spec §8.
Free tier still gets score/label/stress_segments; only the crossing-specific
sentence clause is withheld."""
from backend.pqs.contract import build_path_quality_payload
from backend.pqs.corridor import CorridorResult
from backend.pqs.scoring import RoutePQS

def _capped_result():
    return CorridorResult(
        pqs=RoutePQS(score=35, confidence="verified", coverage_fraction=0.95),
        stress_segments=[{"start_pct": 0.0, "end_pct": 1.0, "tier": 1}],
        tier_lengths=[(1, 1000.0)],
    )

def test_pro_user_gets_crossing_clause():
    payload = build_path_quality_payload(_capped_result(), total_m=1000.0, is_pro=True, crossing_street_name="Peachtree St")
    assert "Peachtree St" in payload["detail"]

def test_free_user_gets_no_crossing_clause():
    payload = build_path_quality_payload(_capped_result(), total_m=1000.0, is_pro=False, crossing_street_name="Peachtree St")
    assert "Peachtree St" not in payload["detail"]

def test_no_notable_crossing_no_clause_either_tier():
    payload = build_path_quality_payload(_capped_result(), total_m=1000.0, is_pro=True, crossing_street_name=None)
    assert "crossing" not in payload["detail"].lower()

def test_default_is_pro_false_and_no_crossing_backward_compatible():
    # Existing Phase 1 call sites don't pass these kwargs at all.
    payload = build_path_quality_payload(_capped_result(), total_m=1000.0)
    assert "score" in payload and "detail" in payload
