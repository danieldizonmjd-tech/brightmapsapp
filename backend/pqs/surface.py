"""Surface-quality modifier — spec §4.2. Pure functions, mode-aware,
no I/O — mirrors backend.pqs.lts's shape so both routing seams can
share one classifier the same way they already share LTS."""
from __future__ import annotations
from typing import Literal

Mode = Literal["walk", "bike"]

_PAVED = {"paved", "asphalt", "concrete", "concrete:plates", "concrete:lanes",
          "paving_stones", "sett", "cobblestone", "metal", "wood"}
_GRAVEL_COMPACTED = {"gravel", "compacted", "fine_gravel"}
_DIRT_GROUND_SAND = {"dirt", "ground", "earth", "sand", "mud", "grass"}

_MOD_GRAVEL = {"walk": 0.9, "bike": 0.75}
_MOD_DIRT = {"walk": 0.8, "bike": 0.55}

_SMOOTHNESS_PENALTY = {
    "excellent": 0.0, "good": 0.0, "intermediate": 0.02,
    "bad": 0.06, "very_bad": 0.10, "horrible": 0.10, "very_horrible": 0.10, "impassable": 0.10,
}


def surface_modifier(tags: dict, *, mode: Mode) -> float:
    surface = str(tags.get("surface") or "").lower()
    if surface in _GRAVEL_COMPACTED:
        return _MOD_GRAVEL[mode]
    if surface in _DIRT_GROUND_SAND:
        return _MOD_DIRT[mode]
    # Paved or unknown: neutral base, optionally shaded down by smoothness.
    base = 1.0
    smoothness = str(tags.get("smoothness") or "").lower()
    penalty = _SMOOTHNESS_PENALTY.get(smoothness, 0.0)
    return round(max(0.85, base - penalty), 3)
