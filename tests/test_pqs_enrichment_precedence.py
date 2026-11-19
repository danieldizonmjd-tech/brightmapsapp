"""Graph-seam path_quality is computed from the exact traversed edges;
enrichment's corridor-snap recompute is an approximation and must never
replace a real graph-seam score — only fill in when nothing real exists."""
from backend.pqs.contract import should_replace_path_quality, unavailable_path_quality_payload


def test_missing_payload_is_replaced():
    assert should_replace_path_quality(None) is True
    assert should_replace_path_quality({}) is True


def test_unavailable_payload_is_replaced():
    assert should_replace_path_quality({"score": None, "confidence": "unavailable"}) is True
    assert should_replace_path_quality(unavailable_path_quality_payload()) is True


def test_real_score_is_preserved():
    assert should_replace_path_quality({"score": 72, "confidence": "verified"}) is False
    assert should_replace_path_quality({"score": 0, "confidence": "partial"}) is False
