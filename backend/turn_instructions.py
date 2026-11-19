"""
TurnInstructionGenerator — enriches raw route steps with BrightMaps comfort notes.

The key differentiator: each TurnInstruction carries a ``comfort_note`` that
previews the environmental quality of the *next* segment before the user arrives.
"""
from __future__ import annotations

from typing import List, Optional

from .nav_models import RoutePreferences, SegmentScore

MANEUVER_LABELS: dict[str, str] = {
    "turn-left": "Turn left",
    "turn-right": "Turn right",
    "turn-slight-left": "Turn slightly left",
    "turn-slight-right": "Turn slightly right",
    "turn-sharp-left": "Sharp left",
    "turn-sharp-right": "Sharp right",
    "straight": "Continue straight",
    "continue": "Continue",
    "arrive": "Arrive at destination",
    "depart": "Head",
    "merge": "Merge",
    "ramp-left": "Take ramp left",
    "ramp-right": "Take ramp right",
    "fork-left": "Keep left",
    "fork-right": "Keep right",
    "roundabout": "Enter roundabout",
    "rotary": "Enter rotary",
    "u-turn": "Make U-turn",
}


class TurnInstructionGenerator:
    """
    Generates rich TurnInstruction dicts for a route.

    Accepts both Google Directions format (distance/duration as ``{"value": N}``)
    and OSRM format (distance/duration as plain numbers).
    """

    SIGNIFICANT_SCORE_DELTA = 0.15  # 15-point swing triggers a comfort note

    def generate_instructions(
        self,
        steps: list,
        segments: List[SegmentScore],
        mode: str,
        preferences: RoutePreferences,
    ) -> list:
        """
        Takes raw route steps (Google Directions or OSRM) plus scored segments.
        Returns a list of enriched TurnInstruction dicts.
        """
        instructions = []

        for i, step in enumerate(steps):
            segment = self._find_segment_for_step(step, segments, i)
            next_segment = (
                self._find_segment_for_step(steps[i + 1], segments, i + 1)
                if i + 1 < len(steps)
                else None
            )

            comfort_note = self._generate_comfort_note(
                segment, next_segment, mode, preferences
            )
            upcoming_score = (
                self._compute_segment_score(next_segment, preferences, mode)
                if next_segment
                else None
            )

            maneuver = step.get("maneuver", step.get("html_instructions", "continue"))
            maneuver_type = self._normalize_maneuver(maneuver)

            instruction = {
                "step_index": i,
                "maneuver": maneuver_type,
                "street_name": step.get("name", step.get("road_name", "")),
                "distance_to_maneuver_m": self._extract_scalar(
                    step.get("distance", 0)
                ),
                "duration_s": self._extract_scalar(step.get("duration", 0)),
                "comfort_note": comfort_note,
                "upcoming_segment_score": upcoming_score,
                "mode": mode,
            }

            if mode == "walk":
                instruction.update(self._walk_extras(step, segment))
            elif mode == "drive":
                instruction.update(self._drive_extras(step, segment))
            elif mode == "cycle":
                instruction.update(self._cycle_extras(step, segment))
            elif mode == "transit":
                instruction.update(self._transit_extras(step, segment))

            instructions.append(instruction)

        return instructions

    # ── Comfort note generation ───────────────────────────────────────────

    def _generate_comfort_note(
        self,
        current_seg: Optional[SegmentScore],
        next_seg: Optional[SegmentScore],
        mode: str,
        preferences: RoutePreferences,
    ) -> Optional[str]:
        """
        Returns a contextual comfort preview if the *next* segment has a
        significant score on the dominant dimension for this mode.

        Thresholds:
          Walking  — shade, AQI, noise, surface
          Driving  — stress, thermal, noise
          Cycling  — gradient, shade, infrastructure
          Transit  — shows vehicle/stop information
        """
        if not next_seg:
            return None

        scores = next_seg.scores

        if mode == "walk":
            shade = scores.get("shade", 0.5)
            if shade > 0.8:
                return "Entering shaded corridor ☀️"
            if shade < 0.2:
                return "Exposed stretch ahead — sun exposure"

            aqi = scores.get("aqi", 0.5)
            if aqi < 0.25:
                return "Air quality improves ahead 🌿"
            if aqi > 0.7:
                return "Poor air quality zone ahead"

            noise = scores.get("noise", 0.5)
            if noise > 0.7:
                return "Noisy intersection ahead — stay alert"

            surface = scores.get("surface", 1.0)
            if surface < 0.4:
                return "Unpaved path ahead 🪨"

        elif mode == "drive":
            stress = scores.get("stress", 0.5)
            if stress > 0.7:
                return "Complex interchange — stay focused"
            if stress < 0.3:
                return "Calm road ahead 🌿"

            thermal = scores.get("thermal", 0.5)
            if thermal > 0.65:
                return "Hot corridor — cabin heat may rise"

            noise = scores.get("noise", 0.5)
            if noise < 0.25:
                return "Quieter road ahead"

        elif mode == "cycle":
            gradient = scores.get("gradient", 0.5)
            if gradient > 0.7:
                return "Steep climb ahead — shift gears 🚵"
            if gradient < 0.2:
                return "Downhill ahead — maintain control"

            shade = scores.get("shade", 0.5)
            if shade > 0.8:
                return "Shaded cycling path ahead 🌳"

            infra = scores.get("infrastructure", 0.5)
            if infra > 0.8:
                return "Protected bike lane ahead 🚴"

        return None

    # ── Maneuver normalisation ────────────────────────────────────────────

    def _normalize_maneuver(self, maneuver_raw: str) -> str:
        """Map raw Google/OSRM maneuver strings to canonical BrightMaps types."""
        m = str(maneuver_raw).lower().replace(" ", "-")
        for key in MANEUVER_LABELS:
            if key in m:
                return key
        return "continue"

    # ── Segment lookup ────────────────────────────────────────────────────

    def _find_segment_for_step(
        self, step: dict, segments: List[SegmentScore], index: int
    ) -> Optional[SegmentScore]:
        """Match a route step to a scored segment by positional index."""
        if index < len(segments):
            return segments[index]
        return segments[-1] if segments else None

    # ── Per-segment comfort score ─────────────────────────────────────────

    def _compute_segment_score(
        self, segment: SegmentScore, preferences: RoutePreferences, mode: str
    ) -> float:
        """Quick 0–100 comfort score for a single segment."""
        s = segment.scores
        if mode == "walk":
            raw = (
                s.get("shade", 0.5) * 0.35
                + (1.0 - s.get("aqi", 0.5)) * 0.25
                + (1.0 - s.get("noise", 0.5)) * 0.20
                + s.get("green", 0.5) * 0.20
            )
        elif mode == "drive":
            raw = (
                (1.0 - s.get("stress", 0.5)) * 0.30
                + (1.0 - s.get("noise", 0.5)) * 0.20
                + (1.0 - s.get("aqi", 0.5)) * 0.20
                + (1.0 - s.get("thermal", 0.5)) * 0.15
                + s.get("green", 0.5) * 0.15
            )
        elif mode == "cycle":
            raw = (
                s.get("shade", 0.5) * 0.30
                + (1.0 - s.get("effort", 0.5)) * 0.20
                + (1.0 - s.get("aqi", 0.5)) * 0.25
                + (1.0 - s.get("noise", 0.5)) * 0.15
                + s.get("green", 0.5) * 0.10
            )
        else:
            raw = (
                (1.0 - s.get("aqi", 0.5)) * 0.40
                + (1.0 - s.get("noise", 0.5)) * 0.30
                + s.get("green", 0.5) * 0.30
            )
        return round(raw * 100, 1)

    # ── Mode-specific extras ──────────────────────────────────────────────

    def _walk_extras(
        self, step: dict, segment: Optional[SegmentScore]
    ) -> dict:
        maneuver_str = str(step.get("maneuver", ""))
        elevation_gain_m = (
            segment.scores.get("elevation_gain", 0.0) if segment else 0.0
        )
        elevation_gain_ft = round(elevation_gain_m * 3.28084)
        return {
            "surface_type": "paved",
            "is_crosswalk": "crosswalk" in maneuver_str.lower(),
            "elevation_gain_ft": elevation_gain_ft,
        }

    def _drive_extras(
        self, step: dict, segment: Optional[SegmentScore]
    ) -> dict:
        traffic_score = segment.scores.get("traffic", 0.5) if segment else 0.5
        return {
            "traffic_level": self._score_to_traffic(traffic_score),
            "has_toll": step.get("toll", False),
        }

    def _cycle_extras(
        self, step: dict, segment: Optional[SegmentScore]
    ) -> dict:
        elevation_gain = (
            segment.scores.get("elevation_gain", 0.0) if segment else 0.0
        )
        return {
            "elevation_gain_m": elevation_gain,
            "infrastructure_type": "road",  # string tags stored outside scores dict
        }

    def _transit_extras(
        self, step: dict, segment: Optional[SegmentScore]
    ) -> dict:
        td = step.get("transit_details", {})
        line = td.get("line", {})
        return {
            "transit_mode": line.get("vehicle", {}).get("type", "bus"),
            "line_name": line.get("short_name", ""),
            "stop_name": td.get("departure_stop", {}).get("name", ""),
        }

    # ── Utility ───────────────────────────────────────────────────────────

    @staticmethod
    def _extract_scalar(value) -> float:
        """Accept both ``{"value": N}`` (Google) and plain numeric (OSRM) formats."""
        if isinstance(value, dict):
            return float(value.get("value", 0))
        if isinstance(value, (int, float)):
            return float(value)
        return 0.0

    @staticmethod
    def _score_to_traffic(score: float) -> str:
        if score > 0.7:
            return "heavy"
        if score > 0.4:
            return "moderate"
        return "light"


# Module-level singleton
instruction_generator = TurnInstructionGenerator()
