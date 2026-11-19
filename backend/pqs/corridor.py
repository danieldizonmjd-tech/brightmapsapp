"""Google-seam PQS: score a candidate polyline against PostGIS corridor ways.

The caller fetches ways once per candidate via
spatial_queries.fetch_osm_ways_corridor_postgis (PostGIS only — Overpass
never enters this path, CLAUDE.md §3.6) and passes the way dicts here.
Pure geometry + classification; no I/O, so it's unit-testable and shared
logic stays identical to the graph seam via backend.pqs.lts."""
from __future__ import annotations
import math
from dataclasses import dataclass
from typing import Optional, Sequence

from backend.pqs.crossings import crossing_severity_cap
from backend.pqs.incline import incline_modifier
from backend.pqs.lts import classify_lts, dominant_cycleway as _dominant_cycleway, Mode
from backend.pqs.scoring import RoutePQS, aggregate_route_pqs
from backend.pqs.surface import surface_modifier

MATCH_GATE_M = 25.0
DEFAULT_LEG_SPLIT_M = 40.0


@dataclass(frozen=True)
class CorridorResult:
    pqs: RoutePQS
    stress_segments: list  # [{"start_pct","end_pct","tier"}]
    tier_lengths: list     # [(tier, meters)] for detail strings
    # Street name of the crossing whose severity cap was the binding
    # min(caps) — feeds the Pro-gated callout clause in
    # backend.pqs.strings.pqs_detail. None when no crossing capped the
    # route (or the capping crossing has no resolved parent road name).
    capping_crossing_street: Optional[str] = None
    # Length-weighted average surface_mod/incline_mod across the route's
    # matched steps (PQS Phase 3 Task 9) — feeds the dominant-factor clause
    # in backend.pqs.strings.pqs_detail. Neutral 1.0 default (no drag)
    # rather than None so callers can pass these straight through as
    # build_path_quality_payload kwargs without a null check.
    avg_surface_mod: float = 1.0
    avg_incline_mod: float = 1.0
    # Length-weighted dominant bike-lane classification across the route's
    # matched steps (PQS Phase 4 Task 4) — "track"/"lane"/"shared_lane"/None,
    # same values as backend.pqs.lts.effective_cycleway. Feeds the bike-mode
    # protection clause in backend.pqs.strings.pqs_detail; meaningless (and
    # unused) for walk-mode routes. None default so walk-mode/legacy callers
    # need no null check.
    dominant_cycleway: Optional[str] = None


def _m_per_deg(lat: float) -> tuple[float, float]:
    return 111_320.0 * math.cos(math.radians(lat)), 110_540.0


def _point_seg_dist_m(px, py, ax, ay, bx, by, mx, my) -> float:
    apx, apy = (px - ax) * mx, (py - ay) * my
    abx, aby = (bx - ax) * mx, (by - ay) * my
    ab2 = abx * abx + aby * aby
    t = 0.0 if ab2 == 0 else max(0.0, min(1.0, (apx * abx + apy * aby) / ab2))
    dx, dy = apx - t * abx, apy - t * aby
    return math.hypot(dx, dy)


def _nearest_way_match(mid_lat, mid_lon, ways, tiers_by_id) -> tuple[int, object] | None:
    """Returns (tier, way_id) of the nearest way within MATCH_GATE_M, or None.
    Single distance search shared by both the tier lookup and the surface-mod
    lookup, so a step's surface_mod always comes from the SAME matched way as
    its tier — not a separately-computed nearest match."""
    mx, my = _m_per_deg(mid_lat)
    best_d, best_match = MATCH_GATE_M, None
    for way in ways:
        geom = way.get("geometry") or []
        tier = tiers_by_id.get(way["id"])
        if tier is None or len(geom) < 2:
            continue
        for a, b in zip(geom, geom[1:]):
            d = _point_seg_dist_m(mid_lon, mid_lat, a["lon"], a["lat"], b["lon"], b["lat"], mx, my)
            if d < best_d:
                best_d, best_match = d, (tier, way["id"])
    return best_match


def _local_grade_pct(elevations_m: Sequence[float], frac_mid: float, total_m: float) -> float:
    """Local grade (%) at a fractional position along the route, from an
    elevation series that is evenly spaced by SAMPLE INDEX (not by matched
    distance). Maps frac_mid -> a fractional index into elevations_m, takes
    the two nearest raw samples bracketing that index (elev_behind, elev_ahead),
    and divides their difference by the physical distance between them
    (total_m / (n - 1), since samples are evenly spaced across the whole
    route) to get percent grade."""
    n = len(elevations_m)
    if n < 2 or total_m <= 0:
        return 0.0
    frac_mid = max(0.0, min(1.0, frac_mid))
    pos = frac_mid * (n - 1)
    i0 = max(0, min(int(math.floor(pos)), n - 2))
    i1 = i0 + 1
    sample_spacing_m = total_m / (n - 1)
    if sample_spacing_m <= 0:
        return 0.0
    elev_behind, elev_ahead = elevations_m[i0], elevations_m[i1]
    return (elev_ahead - elev_behind) / sample_spacing_m * 100.0


def evaluate_polyline(
    polyline: Sequence[tuple[float, float]],   # (lat, lon)
    ways: Sequence[dict],
    *,
    mode: Mode,
    leg_split_m: float = DEFAULT_LEG_SPLIT_M,
    elevations_m: Optional[Sequence[float]] = None,
) -> CorridorResult:
    # Single classify_lts call per way, shared by tier and cycleway lookups
    # below (mirrors the existing shared-match-search discipline: a step's
    # cycleway should always come from the SAME classification as its tier).
    lts_by_id = {w["id"]: classify_lts(w.get("tags") or {}, mode=mode) for w in ways}
    tiers_by_id = {wid: r.tier for wid, r in lts_by_id.items()}
    cycleways_by_id = {wid: r.effective_cycleway for wid, r in lts_by_id.items()}
    surface_mods_by_id = {w["id"]: surface_modifier(w.get("tags") or {}, mode=mode) for w in ways}

    # Walk the polyline in ~leg_split_m steps; match each step's midpoint.
    steps: list[tuple[float, int | None, object]] = []   # (length_m, tier|None, way_id|None)
    total_m = 0.0
    for (lat1, lon1), (lat2, lon2) in zip(polyline, polyline[1:]):
        mx, my = _m_per_deg((lat1 + lat2) / 2)
        leg_m = math.hypot((lon2 - lon1) * mx, (lat2 - lat1) * my)
        if leg_m <= 0:
            continue
        n = max(1, int(leg_m // leg_split_m))
        for i in range(n):
            f0, f1 = i / n, (i + 1) / n
            mid_lat = lat1 + (lat2 - lat1) * (f0 + f1) / 2
            mid_lon = lon1 + (lon2 - lon1) * (f0 + f1) / 2
            match = _nearest_way_match(mid_lat, mid_lon, ways, tiers_by_id)
            tier, way_id = match if match is not None else (None, None)
            steps.append((leg_m / n, tier, way_id))
        total_m += leg_m

    matched_m = sum(l for l, t, _wid in steps if t is not None)
    tier_lengths_map: dict[int, float] = {}
    for length, tier, _wid in steps:
        if tier is not None:
            tier_lengths_map[tier] = tier_lengths_map.get(tier, 0.0) + length
    tier_lengths = sorted(tier_lengths_map.items())

    # Per-step segments for aggregation: each step's surface_mod comes from
    # the SAME matched way as its tier (shared _nearest_way_match search),
    # and its incline_mod comes from interpolating elevations_m at the
    # step's midpoint position along the route. `tier_lengths` above stays
    # the coarser 2-tuple (tier, length) shape on CorridorResult since
    # backend.pqs.strings.pqs_detail still destructures it that way for the
    # calm/busy percentage split.
    agg_segments: list[tuple[int, float, float, float]] = []
    # Length-weighted per-category totals feeding dominant_cycleway (PQS
    # Phase 4 Task 4) — accumulated over the same matched steps as
    # agg_segments, so the aggregation basis matches avg_surface_mod/
    # avg_incline_mod below.
    cycleway_lengths: dict[Optional[str], float] = {}
    cursor = 0.0
    for length, tier, way_id in steps:
        if tier is not None:
            surface_mod = surface_mods_by_id.get(way_id, 1.0)
            cycleway = cycleways_by_id.get(way_id)
            cycleway_lengths[cycleway] = cycleway_lengths.get(cycleway, 0.0) + length
            if elevations_m:
                frac_mid = ((cursor + length / 2) / total_m) if total_m > 0 else 0.0
                grade_pct = _local_grade_pct(elevations_m, frac_mid, total_m)
                incline_mod = incline_modifier(grade_pct, mode=mode)
            else:
                incline_mod = 1.0
            agg_segments.append((tier, length, surface_mod, incline_mod))
        cursor += length

    pqs = aggregate_route_pqs(agg_segments, matched_m=matched_m, total_m=total_m)

    # Length-weighted average surface_mod/incline_mod across matched steps
    # (PQS Phase 3 Task 9) — same weighting basis (matched length) as
    # aggregate_route_pqs itself uses, so a route dominated by unmatched
    # steps doesn't get diluted toward a false-neutral average.
    weight_total = sum(length for _tier, length, _s, _i in agg_segments)
    if weight_total > 0:
        avg_surface_mod = sum(length * s for _tier, length, s, _i in agg_segments) / weight_total
        avg_incline_mod = sum(length * i for _tier, length, _s, i in agg_segments) / weight_total
    else:
        avg_surface_mod = 1.0
        avg_incline_mod = 1.0

    route_dominant_cycleway = _dominant_cycleway(cycleway_lengths)

    segments: list[dict] = []
    if pqs.score is not None and total_m > 0:
        cursor = 0.0
        for length, tier, _wid in steps:
            start_pct, end_pct = cursor / total_m, (cursor + length) / total_m
            cursor += length
            eff = tier if tier is not None else (segments[-1]["tier"] if segments else 1)
            if segments and segments[-1]["tier"] == eff:
                segments[-1]["end_pct"] = round(end_pct, 4)
            else:
                segments.append({"start_pct": round(start_pct, 4), "end_pct": round(end_pct, 4), "tier": eff})
    return CorridorResult(
        pqs=pqs,
        stress_segments=segments,
        tier_lengths=tier_lengths,
        avg_surface_mod=avg_surface_mod,
        avg_incline_mod=avg_incline_mod,
        dominant_cycleway=route_dominant_cycleway,
    )


CROSSING_MATCH_GATE_M = 10.0  # spec §4.3: "within 10 m"


def evaluate_polyline_with_crossings(
    polyline: Sequence[tuple[float, float]],
    ways: Sequence[dict],
    crossings: Sequence[dict],  # [{"id","crossing_type","parent_road_class","lat","lon"}]
    *,
    mode: Mode,
    leg_split_m: float = DEFAULT_LEG_SPLIT_M,
    elevations_m: Optional[Sequence[float]] = None,
) -> CorridorResult:
    """Like evaluate_polyline, plus the crossing severity-cap rule (spec §4.3):
    caps are min'd in, never averaged — one bad crossing can drag the whole
    route score down regardless of how calm the rest of it is."""
    from dataclasses import replace

    base = evaluate_polyline(polyline, ways, mode=mode, leg_split_m=leg_split_m, elevations_m=elevations_m)
    if base.pqs.score is None or not crossings:
        return base

    mx, my = _m_per_deg(polyline[0][0])
    caps: list[int] = []
    cap_streets: list[Optional[str]] = []
    for crossing in crossings:
        cap = crossing_severity_cap(crossing.get("crossing_type"), crossing.get("parent_road_class"))
        if cap is None:
            continue
        on_route = any(
            _point_seg_dist_m(crossing["lon"], crossing["lat"], lon1, lat1, lon2, lat2, mx, my) < CROSSING_MATCH_GATE_M
            for (lat1, lon1), (lat2, lon2) in zip(polyline, polyline[1:])
        )
        if on_route:
            caps.append(cap)
            cap_streets.append(crossing.get("parent_road_name"))

    if not caps:
        return base

    min_cap = min(caps)
    new_score = min(base.pqs.score, min_cap)
    capping_street = next(
        (street for cap, street in zip(caps, cap_streets) if cap == min_cap and street),
        None,
    )
    return CorridorResult(
        pqs=replace(base.pqs, score=new_score),
        stress_segments=base.stress_segments,
        tier_lengths=base.tier_lengths,
        capping_crossing_street=capping_street,
        avg_surface_mod=base.avg_surface_mod,
        avg_incline_mod=base.avg_incline_mod,
        dominant_cycleway=base.dominant_cycleway,
    )
