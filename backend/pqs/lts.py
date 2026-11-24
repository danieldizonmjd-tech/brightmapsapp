"""Classify traffic stress from OpenStreetMap tags."""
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
_SIDEWALK_TAGS = {"both", "left", "right", "yes", "separate"}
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
    """Return the facility covering the most distance, including roads without one.

    When distances tie, prefer the more protected facility.
    """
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

    if (
        highway in CAR_FREE
        or highway == "living_street"
        or (mode == "bike" and cycle == "track")
    ):
        return LTSResult(1, speed_confidence, speed, cycle)

    if highway in {"residential", "service"}:
        tier = 1 if (speed or 0) <= 42 else 2
    elif highway in {"tertiary", "unclassified"}:
        tier = 3
        if mode == "bike" and cycle == "lane" and (speed or 99) <= 50:
            tier = 2
        if mode == "walk":
            sidewalk = str(tags.get("sidewalk") or "").lower()
            if sidewalk in _SIDEWALK_TAGS and (speed or 99) <= 50:
                tier = 2
            elif sidewalk == "no":
                tier = 4
    elif highway == "secondary":
        tier = 4
        if (speed or 99) <= 58:
            has_bike_lane = mode == "bike" and cycle == "lane"
            if has_bike_lane or (
                mode == "walk"
                and str(tags.get("sidewalk") or "").lower() in _SIDEWALK_TAGS
            ):
                tier = 3
    elif highway in {"primary", "trunk"}:
        tier = 4
    else:
        tier = 3  # Use a middle tier when the road class is unknown.

    # Apply the high-speed rule before the traffic-calming adjustment.
    if speed is not None and speed >= 70:
        tier = 4

    if tags.get("traffic_calming") and highway in {"residential", "service", "tertiary", "unclassified"}:
        tier = max(1, tier - 1)

    return LTSResult(tier, speed_confidence, speed, cycle)
