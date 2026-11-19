"""Aggregate per-segment LTS tiers + surface/incline modifiers into a
route-level 0-100 PQS. Crossing caps are min'd in, never averaged
(spec §4.3). Coverage guard mirrors the shade honesty rule: thin
matching produces null, never a confident number."""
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
    coverage = (matched_m / total_m) if total_m > 0 else 0.0
    if coverage < MIN_COVERAGE_FRACTION or not segments:
        return RoutePQS(None, "unavailable", round(coverage, 3))
    weighted = sum(
        TIER_BASE_POINTS[tier] * surface_mod * incline_mod * length
        for tier, length, surface_mod, incline_mod in segments
    )
    length_sum = sum(length for _, length, _, _ in segments)
    score = weighted / length_sum if length_sum else 0.0
    score = min(score, 100.0)
    if crossing_caps:
        score = min(score, min(crossing_caps))
    confidence = "verified" if coverage >= 0.85 else "partial"
    return RoutePQS(int(round(score)), confidence, round(coverage, 3))
