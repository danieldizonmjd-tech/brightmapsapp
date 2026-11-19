"""Level of Traffic Stress classifier — the single source of truth for both
routing seams (Google-candidate corridor scoring AND pedestrian-graph edge
baking). Spec: docs/superpowers/specs/2026-08-03-path-quality-score-design.md §4.1.

Simplified Mekuria/Furth LTS mapped onto the OSM tags we actually ingest.
Pure functions, no I/O — keep it that way so both seams stay in lockstep.
"""
from __future__ import annotations
from dataclasses import dataclass
from typing import Literal, Optional

Mode = Literal["walk", "bike"]
MPH_TO_KPH = 1.609344

# Inferred speed by highway class when maxspeed is untagged (km/h, urban-typical).
CLASS_SPEED_DEFAULTS_KPH = {
    "living_street": 15.0, "service": 25.0, "residential": 40.0,
    "unclassified": 40.0, "tertiary": 48.0, "secondary": 56.0,
    "primary": 64.0, "trunk": 80.0,
}
CAR_FREE = {"footway", "path", "pedestrian", "cycleway", "track", "steps"}
_CYCLE_RANK = {"track": 3, "lane": 2, "shared_lane": 1}


@dataclass(frozen=True)
class LTSResult:
    tier: int                    # 1 (calm) … 4 (hostile)
    speed_confidence: str        # "verified" | "partial"
    speed_kph: Optional[float]
    effective_cycleway: Optional[str]


def parse_maxspeed_kph(raw: object) -> Optional[float]:
    if raw is None:
        return None
    text = str(raw).strip().lower()
    if not text or text in {"none", "walk", "signals", "variable"}:
        return None
    parts = text.split()
    try:
        value = float(parts[0])
    except ValueError:
        return None
    if "mph" in text:
        return round(value * MPH_TO_KPH, 1)
    return value


def effective_cycleway(tags: dict) -> Optional[str]:
    """Best cycling provision across cycleway / cycleway:left|right|both.
    'opposite_lane' → lane, 'share_busway'/'shared' → shared_lane."""
    best, best_rank = None, 0
    for key in ("cycleway", "cycleway:both", "cycleway:left", "cycleway:right"):
        value = str(tags.get(key) or "").lower()
        if value.startswith("opposite_"):
            value = value.removeprefix("opposite_")
        if value in {"share_busway", "shared", "shared_lane"}:
            value = "shared_lane"
        rank = _CYCLE_RANK.get(value, 0)
        if rank > best_rank:
            best, best_rank = value, rank
    return best


def dominant_cycleway(length_by_cycleway: dict) -> Optional[str]:
    """Length-weighted dominant bike-lane classification across a route's
    matched steps/edges (PQS Phase 4 Task 4) — shared by both the Google
    corridor seam (backend.pqs.corridor.evaluate_polyline) and the graph
    seam (backend.routers.routing._graph_route_path_quality) so a route
    scored via either producer reports an identical bike-lane detail
    clause. `length_by_cycleway` maps each effective_cycleway() value seen
    on the route (including None) to the total matched length exhibiting
    it. Picks whichever category has the greatest total length; ties
    broken by _CYCLE_RANK so an exact split (e.g. 50/50 track vs. no
    infra) reports the better-provisioned category rather than an
    arbitrary dict-iteration pick."""
    if not length_by_cycleway:
        return None
    return max(
        length_by_cycleway.items(),
        key=lambda kv: (kv[1], _CYCLE_RANK.get(kv[0], 0)),
    )[0]


def classify_lts(tags: dict, *, mode: Mode) -> LTSResult:
    highway = str(tags.get("highway") or "").lower()
    cycle = effective_cycleway(tags)
    raw_speed = parse_maxspeed_kph(tags.get("maxspeed"))
    speed = raw_speed if raw_speed is not None else CLASS_SPEED_DEFAULTS_KPH.get(highway)
    speed_confidence = "verified" if raw_speed is not None else "partial"

    if highway in CAR_FREE or highway == "living_street":
        return LTSResult(1, speed_confidence, speed, cycle)

    if mode == "bike" and cycle == "track":
        return LTSResult(1, speed_confidence, speed, cycle)

    # Base tier from highway class.
    if highway in {"residential", "service"}:
        tier = 1 if (speed or 0) <= 42 else 2
    elif highway in {"tertiary", "unclassified"}:
        tier = 3
        if mode == "bike" and cycle == "lane" and (speed or 99) <= 50:
            tier = 2
        if mode == "walk":
            sidewalk = str(tags.get("sidewalk") or "").lower()
            if sidewalk in {"both", "left", "right", "yes", "separate"} and (speed or 99) <= 50:
                tier = 2
            elif sidewalk == "no":
                tier = 4
    elif highway == "secondary":
        tier = 4
        if (speed or 99) <= 58:
            if mode == "bike" and cycle in {"lane", "track"}:
                tier = 3
            elif mode == "walk" and str(tags.get("sidewalk") or "").lower() in {"both", "left", "right", "yes", "separate"}:
                tier = 3
    elif highway in {"primary", "trunk"}:
        tier = 4
    else:
        tier = 3  # unknown motorized class: cautious middle, never a crash

    # High measured/inferred speed dominates everything but car-free/track.
    if speed is not None and speed >= 70:
        tier = 4

    if tags.get("traffic_calming") and highway in {"residential", "service", "tertiary", "unclassified"}:
        tier = max(1, tier - 1)

    return LTSResult(tier, speed_confidence, speed, cycle)
