"""Incline modifier — spec §4.2. Grade-based penalty, mode-aware. Pure,
no I/O. Input is a signed grade percentage (negative = downhill); only
uphill grade is penalized, matching how both seams source their grade
data (Google: elevation-profile deltas; graph: baked uphill-only
edge_elevation_gain_m)."""
from __future__ import annotations
from typing import Literal

Mode = Literal["walk", "bike"]

_THRESHOLD_PCT = {"walk": 8.0, "bike": 4.0}
_CAP_PCT = {"walk": 15.0, "bike": 10.0}
_FLOOR_MOD = 0.6


def incline_modifier(grade_pct: float, *, mode: Mode) -> float:
    grade = max(0.0, grade_pct)  # downhill never penalized
    threshold, cap = _THRESHOLD_PCT[mode], _CAP_PCT[mode]
    if grade <= threshold:
        return 1.0
    if grade >= cap:
        return _FLOOR_MOD
    frac = (grade - threshold) / (cap - threshold)
    return round(1.0 - frac * (1.0 - _FLOOR_MOD), 3)
