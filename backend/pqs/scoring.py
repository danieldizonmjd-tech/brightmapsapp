"""Combine segment scores into a route-level Path Quality Score."""
from __future__ import annotations

from dataclasses import dataclass
from typing import Optional, Sequence

TIER_BASE_POINTS = {1: 100.0, 2: 75.0, 3: 45.0, 4: 15.0}
MIN_COVERAGE_FRACTION = 0.60


@dataclass(frozen=True)
class RoutePQS:
    score: Optional[int]
    confidence: str          # "verified" | "partial" | "unavailable"
    coverage_fraction: float


def aggregate_route_pqs(
    segments: Sequence[tuple[int, float, float, float]],  # (tier, length_m, surface_mod, incline_mod)
    *,
    matched_m: float,
    total_m: float,
    crossing_caps: Sequence[float] = (),
) -> RoutePQS:
    """Average segment scores by distance and apply any crossing caps."""
    coverage = matched_m / total_m if total_m > 0 else 0.0
    reported_coverage = round(coverage, 3)
    if coverage < MIN_COVERAGE_FRACTION or not segments:
        return RoutePQS(None, "unavailable", reported_coverage)
    weighted_points = sum(
        TIER_BASE_POINTS[tier] * surface_mod * incline_mod * length
        for tier, length, surface_mod, incline_mod in segments
    )
    segment_length = sum(length for _, length, _, _ in segments)
    score = weighted_points / segment_length if segment_length else 0.0
    score = min(score, 100.0)
    # A single difficult crossing can cap the score of the whole route.
    if crossing_caps:
        score = min(score, min(crossing_caps))
    confidence = "verified" if coverage >= 0.85 else "partial"
    return RoutePQS(int(round(score)), confidence, reported_coverage)
