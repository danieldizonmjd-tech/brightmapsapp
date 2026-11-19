"""Single builder for the path_quality response payload — both seams call
this so iOS sees one shape regardless of which router produced the route."""
from typing import Optional

from backend.pqs.corridor import CorridorResult
from backend.pqs.scoring import RoutePQS
from backend.pqs.strings import pqs_label, pqs_detail


def build_path_quality_payload(
    result: CorridorResult,
    *,
    total_m: float,
    is_pro: bool = False,
    crossing_street_name: Optional[str] = None,
    avg_surface_mod: float = 1.0,
    avg_incline_mod: float = 1.0,
    mode: str = "walk",
    dominant_cycleway: Optional[str] = None,
) -> dict:
    score = result.pqs.score
    return {
        "score": score,
        "label": pqs_label(score),
        "detail": pqs_detail(
            score,
            result.tier_lengths,
            total_m,
            is_pro=is_pro,
            crossing_street_name=crossing_street_name,
            avg_surface_mod=avg_surface_mod,
            avg_incline_mod=avg_incline_mod,
            mode=mode,
            dominant_cycleway=dominant_cycleway,
        ),
        "stress_segments": result.stress_segments if score is not None else [],
        "confidence": result.pqs.confidence,
    }


def unavailable_path_quality_payload() -> dict:
    """Honest null payload for non-verified cities and evaluation failures."""
    return build_path_quality_payload(
        CorridorResult(RoutePQS(None, "unavailable", 0.0), [], []), total_m=0
    )


def should_replace_path_quality(existing: dict | None) -> bool:
    """Enrichment recomputes PQS only when no real score exists yet —
    graph-seam values come from exact traversed edges and outrank the
    corridor approximation."""
    return not existing or existing.get("score") is None
