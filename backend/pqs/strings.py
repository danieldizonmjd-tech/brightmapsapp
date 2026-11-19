"""Human strings for PQS — composed server-side per CLAUDE.md §3.1;
iOS renders these verbatim and never sees raw tiers/tags."""
from typing import Optional


def pqs_label(score: Optional[int]) -> str:
    if score is None:
        return "Street data not verified here"
    if score >= 80:
        return "Quiet route"
    if score >= 55:
        return "Mostly calm streets"
    if score >= 35:
        return "Some busy stretches"
    return "Busy roads"


def pqs_detail(
    score,
    tier_lengths,
    total_m: float,
    *,
    is_pro: bool = False,
    crossing_street_name: Optional[str] = None,
    avg_surface_mod: float = 1.0,
    avg_incline_mod: float = 1.0,
    mode: str = "walk",
    dominant_cycleway: Optional[str] = None,
) -> str:
    if score is None or total_m <= 0:
        return "We don't have verified street-level data for this area yet."
    matched_m = sum(l for _, l in tier_lengths) or 1.0
    calm_pct = int(round(100.0 * sum(l for t, l in tier_lengths if t <= 2) / matched_m))
    busy_pct = int(round(100.0 * sum(l for t, l in tier_lengths if t == 4) / matched_m))
    if busy_pct > 0:
        base = f"{calm_pct}% of this route follows low-stress streets, with {busy_pct}% along busier roads."
    else:
        base = f"{calm_pct}% of this route follows low-stress streets."
    # Dominant-factor clause (PQS Phase 3 Task 9, spec §4.4): only fires for
    # a real categorical surface change (gravel/dirt, 0.55-0.9) or a real
    # incline penalty (down to 0.6) — the 0.85 threshold intentionally
    # excludes Task 1's smoothness-only penalty floor (0.85) so pure
    # pavement-roughness noise on an otherwise-paved surface stays silent.
    if avg_surface_mod <= avg_incline_mod and avg_surface_mod < 0.85:
        base += " Includes some unpaved or gravel sections."
    elif avg_incline_mod < 0.85:
        base += " Includes a steep incline."
    if is_pro and crossing_street_name:
        base += f" Crosses {crossing_street_name} at an unmarked crossing."
    # Bike-lane protection clause (PQS Phase 4 Task 4, spec §9) — bike-mode
    # only, since dominant_cycleway is meaningless for a walking route.
    # Appended LAST, after any terrain/crossing clauses above, so the more
    # common walk-relevant sentence structure isn't interrupted. Only the
    # clearly-good (track) and clearly-notable-gap (None) cases add a
    # sentence, matching the dominant-factor clause's "only speak up when
    # there's something informative to say" philosophy above —
    # "shared_lane" is a middling case not worth calling out either way.
    if mode == "bike":
        if dominant_cycleway == "track":
            base += " Mostly protected bike lanes."
        elif dominant_cycleway == "lane":
            base += " Mostly painted bike lanes."
        elif dominant_cycleway is None:
            base += " Limited dedicated bike infrastructure."
    return base
