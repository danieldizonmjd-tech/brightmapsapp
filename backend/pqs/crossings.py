"""Crossing classification and route-level severity caps — PQS Phase 2.
Spec: docs/superpowers/specs/2026-08-03-path-quality-score-design.md §3.1, §4.3.

Pure functions, no I/O — mirrors backend/pqs/lts.py's shape so both live in
the same reviewable, testable style.
"""
from __future__ import annotations
from typing import Optional

_ZEBRA_LIKE = {"marked", "zebra"}
_MOTORIZED_CLASSES = {"primary", "trunk", "secondary", "tertiary", "unclassified", "residential", "service"}


def classify_crossing_type(tags: dict) -> Optional[str]:
    """Returns 'signalized' | 'marked' | 'unmarked' | None (unknown).

    None is a distinct, neutral outcome from 'unmarked' — a crossing with no
    crossing=* tag at all tells us nothing, while crossing=unmarked is an
    explicit negative signal. Never conflate the two."""
    crossing = str(tags.get("crossing") or "").lower()
    crossing_ref = str(tags.get("crossing_ref") or "").lower()
    signals = str(tags.get("crossing:signals") or "").lower()
    markings = tags.get("crossing:markings")
    markings_str = str(markings).lower() if markings is not None else None

    if crossing == "traffic_signals" or signals == "yes":
        return "signalized"

    if crossing in _ZEBRA_LIKE or crossing_ref == "zebra":
        return "marked"
    if crossing == "uncontrolled":
        if markings_str == "no":
            return "unmarked"
        if markings_str == "yes":
            return "marked"
        return None

    if crossing == "unmarked" or markings_str == "no":
        return "unmarked"

    return None


# (crossing_type, parent_road_class) -> severity cap. Absent entry (or a
# class not in this table) means "no cap" — the crossing doesn't drag the
# route score down. Spec §4.3's exact table.
_CAP_TABLE: dict[tuple[Optional[str], str], int] = {
    ("unmarked", "primary"): 35,
    ("unmarked", "trunk"): 35,
    ("unmarked", "secondary"): 45,
    (None, "primary"): 55,
    (None, "trunk"): 55,
    ("marked", "primary"): 60,
    ("marked", "trunk"): 60,
}


def crossing_severity_cap(crossing_type: Optional[str], parent_road_class: Optional[str]) -> Optional[int]:
    """None return means this crossing imposes no cap on route PQS —
    signalized crossings and residential-class crossings are always None."""
    if crossing_type == "signalized":
        return None
    if not parent_road_class:
        return None
    return _CAP_TABLE.get((crossing_type, parent_road_class))
