"""ComfortAlertEngine — fires contextual comfort alerts during live navigation."""
from __future__ import annotations

import logging
from typing import List

from .nav_models import ComfortAlert, NavSession, RoutePreferences, SegmentScore

logger = logging.getLogger("brightmaps.nav.alerts")


class ComfortAlertEngine:
    """
    Monitors live navigation conditions and fires comfort alerts.
    Called after each position/segment update and periodically for
    environmental refreshes.

    All score inputs are normalised to [0, 1] where 1 = worst condition
    (maximum noise, maximum AQI, minimum shade, etc.) unless stated otherwise.
    """

    # ── Default thresholds ─────────────────────────────────────────────────────

    # AQI score (normalised): 0.4 ≈ AQI 100 (warning), 0.6 ≈ AQI 150 (critical)
    AQI_WARNING_THRESHOLD = 0.4
    AQI_CRITICAL_THRESHOLD = 0.6

    # Noise score (normalised): 0.5 = moderate, 0.7 = heavy
    NOISE_WARNING_THRESHOLD = 0.5
    NOISE_CRITICAL_THRESHOLD = 0.7

    # Shade score (normalised): below 0.3 = poor shade coverage
    SHADE_GAP_THRESHOLD = 0.3
    SHADE_GAP_CONSECUTIVE = 3  # consecutive low-shade segments required

    # Thermal score (normalised): driving only — heat-island signal
    THERMAL_DRIVE_WARNING = 0.65
    THERMAL_DRIVE_CRITICAL = 0.8

    # Comfort-drop threshold for look-ahead alerts
    APPROACHING_DROP_DELTA = 15.0  # comfort score drop over lookahead window

    def __init__(self) -> None:
        pass

    # ── Public API ─────────────────────────────────────────────────────────────

    def check_segment(
        self, session: NavSession, segment: SegmentScore
    ) -> List[ComfortAlert]:
        """
        Check a single segment's scores against thresholds.
        Returns a (possibly empty) list of new alerts to fire.
        Deduplicates against session.active_alerts.
        """
        alerts: List[ComfortAlert] = []
        scores = segment.scores

        # ── AQI ────────────────────────────────────────────────────────────────
        aqi = scores.get("aqi", 0.0)
        if aqi >= self.AQI_CRITICAL_THRESHOLD:
            if not self._already_alerted(session, "aqi_spike", segment.segment_id):
                alerts.append(
                    ComfortAlert(
                        type="aqi_spike",
                        severity="critical",
                        message=(
                            "Very poor air quality on this segment. "
                            "Consider a mask or an alternate route."
                        ),
                        segment_ids_affected=[segment.segment_id],
                        suggested_action="Find a less-polluted alternate route.",
                    )
                )
        elif aqi >= self.AQI_WARNING_THRESHOLD:
            if not self._already_alerted(session, "aqi_spike", segment.segment_id):
                alerts.append(
                    ComfortAlert(
                        type="aqi_spike",
                        severity="warning",
                        message="Moderate air quality — elevated pollution ahead.",
                        segment_ids_affected=[segment.segment_id],
                        suggested_action="Consider a mask if you're sensitive to air quality.",
                    )
                )

        # ── Noise (walk + cycle only) ──────────────────────────────────────────
        if session.mode in ("walk", "cycle"):
            noise = scores.get("noise", 0.0)
            if noise >= self.NOISE_CRITICAL_THRESHOLD:
                if not self._already_alerted(session, "noise_zone", segment.segment_id):
                    alerts.append(
                        ComfortAlert(
                            type="noise_zone",
                            severity="warning",
                            message="High noise level on this segment.",
                            segment_ids_affected=[segment.segment_id],
                            suggested_action="Use a quieter parallel street if available.",
                        )
                    )
            elif noise >= self.NOISE_WARNING_THRESHOLD:
                if not self._already_alerted(session, "noise_zone", segment.segment_id):
                    alerts.append(
                        ComfortAlert(
                            type="noise_zone",
                            severity="info",
                            message="Moderate noise level ahead.",
                            segment_ids_affected=[segment.segment_id],
                        )
                    )

        # ── Shade gap (walk + cycle only) ──────────────────────────────────────
        if session.mode in ("walk", "cycle"):
            shade_alerts = self._check_shade_gap(session, segment)
            alerts.extend(shade_alerts)

        # ── Thermal (drive only) ───────────────────────────────────────────────
        if session.mode == "drive":
            thermal = scores.get("thermal", 0.0)
            if thermal >= self.THERMAL_DRIVE_CRITICAL:
                if not self._already_alerted(session, "heat_zone", segment.segment_id):
                    alerts.append(
                        ComfortAlert(
                            type="heat_zone",
                            severity="critical",
                            message="Intense heat island zone — cabin temperature may rise significantly.",
                            segment_ids_affected=[segment.segment_id],
                            suggested_action="Pre-cool the cabin or adjust climate settings.",
                        )
                    )
            elif thermal >= self.THERMAL_DRIVE_WARNING:
                if not self._already_alerted(session, "heat_zone", segment.segment_id):
                    alerts.append(
                        ComfortAlert(
                            type="heat_zone",
                            severity="warning",
                            message="Elevated heat zone ahead.",
                            segment_ids_affected=[segment.segment_id],
                        )
                    )

        return alerts

    def check_approaching(
        self, session: NavSession, lookahead_segments: int = 3
    ) -> List[ComfortAlert]:
        """
        Look ahead at the next *lookahead_segments* upcoming segments and fire
        an 'approaching_comfort_drop' alert if the average comfort score drops
        significantly compared to the current segment.
        """
        segments = session.segments
        idx = session.current_segment_index

        if not segments or idx >= len(segments):
            return []

        current_seg = segments[idx]
        current_comfort = self.compute_comfort_score(
            current_seg, session.preferences, session.mode
        )

        ahead_start = idx + 1
        ahead_end = min(len(segments), idx + 1 + lookahead_segments)
        ahead_segs = segments[ahead_start:ahead_end]

        if not ahead_segs:
            return []

        avg_ahead = sum(
            self.compute_comfort_score(s, session.preferences, session.mode)
            for s in ahead_segs
        ) / len(ahead_segs)

        drop = current_comfort - avg_ahead
        if drop < self.APPROACHING_DROP_DELTA:
            return []

        # Don't fire the same approaching alert within the same segment window
        alert_key = f"approaching_comfort_drop__seg{idx}"
        for a in session.active_alerts:
            if a.type == "approaching_comfort_drop" and alert_key in a.segment_ids_affected:
                return []

        severity: str
        if drop >= 30:
            severity = "critical"
        elif drop >= 20:
            severity = "warning"
        else:
            severity = "info"

        affected_ids = [s.segment_id for s in ahead_segs]
        return [
            ComfortAlert(
                type="approaching_comfort_drop",
                severity=severity,  # type: ignore[arg-type]
                message=(
                    f"Comfort drops by ~{drop:.0f} points in the next "
                    f"{len(ahead_segs)} segment(s)."
                ),
                segment_ids_affected=[alert_key] + affected_ids,
                suggested_action="Consider checking if an alternate route is available.",
            )
        ]

    def compute_comfort_score(
        self,
        segment: SegmentScore,
        preferences: RoutePreferences,
        mode: str,
    ) -> float:
        """
        Compute a 0–100 composite comfort score for *segment* given *mode*.

        All input scores are normalised [0, 1] where 1 = worst condition.
        The output is inverted so that 100 = perfectly comfortable.

        Mode weights:
        - walk:    shade 35 %, noise 20 %, aqi 25 %, green 20 %
        - drive:   stress 30 %, noise 20 %, aqi 20 %, thermal 15 %, green 15 %
        - cycle:   shade 30 %, effort 20 %, aqi 25 %, noise 15 %, green 10 %
        - transit: aqi 40 %, noise 30 %, green 30 % (walk legs);
                   vehicle legs return 100 (no environmental exposure).
        """
        s = segment.scores

        def g(key: str) -> float:
            """Get normalised score, default 0 (best)."""
            return float(s.get(key, 0.0))

        if mode == "walk":
            # shade score: 0 = no shade (bad), 1 = full shade (good) — invert
            shade_penalty = 1.0 - g("shade")
            raw = (
                0.35 * shade_penalty
                + 0.20 * g("noise")
                + 0.25 * g("aqi")
                + 0.20 * (1.0 - g("green"))  # green: 1 = lots of green (good)
            )

        elif mode == "drive":
            raw = (
                0.30 * g("stress")
                + 0.20 * g("noise")
                + 0.20 * g("aqi")
                + 0.15 * g("thermal")
                + 0.15 * (1.0 - g("green"))
            )

        elif mode == "cycle":
            shade_penalty = 1.0 - g("shade")
            raw = (
                0.30 * shade_penalty
                + 0.20 * g("effort")
                + 0.25 * g("aqi")
                + 0.15 * g("noise")
                + 0.10 * (1.0 - g("green"))
            )

        elif mode == "transit":
            # For walk legs (scores present), use aqi/noise/green mix.
            # Detect vehicle legs by absence of meaningful scores.
            meaningful = any(
                g(k) > 0 for k in ("aqi", "noise", "shade", "stress", "effort")
            )
            if not meaningful:
                return 100.0
            raw = (
                0.40 * g("aqi")
                + 0.30 * g("noise")
                + 0.30 * (1.0 - g("green"))
            )

        else:
            raw = 0.0  # unknown mode — return max comfort

        # Apply preference boosts: scale each dimension by its weight (0–1)
        # This allows users to emphasise axes they care about most.
        # We apply a mild boost (±10 %) to prevent huge swings.
        pref_adjustment = self._preference_adjustment(s, preferences, mode)
        raw = max(0.0, min(1.0, raw + pref_adjustment))

        # Invert: raw=0 → score=100, raw=1 → score=0
        return round((1.0 - raw) * 100.0, 1)

    # ── Internal helpers ──────────────────────────────────────────────────────

    def _check_shade_gap(
        self, session: NavSession, segment: SegmentScore
    ) -> List[ComfortAlert]:
        """
        Fire a 'shade_gap' alert if *SHADE_GAP_CONSECUTIVE* or more consecutive
        segments (ending with *segment*) all have shade < SHADE_GAP_THRESHOLD.
        """
        segments = session.segments
        current_idx = session.current_segment_index

        if current_idx < self.SHADE_GAP_CONSECUTIVE - 1:
            return []

        # Check the last N segments including the current one
        window = segments[
            max(0, current_idx - self.SHADE_GAP_CONSECUTIVE + 1): current_idx + 1
        ]
        if len(window) < self.SHADE_GAP_CONSECUTIVE:
            return []

        all_low_shade = all(
            s.scores.get("shade", 1.0) < self.SHADE_GAP_THRESHOLD for s in window
        )
        if not all_low_shade:
            return []

        affected_ids = [s.segment_id for s in window]
        # Don't repeat if we already have an alert for the same last segment
        if self._already_alerted(session, "shade_gap", segment.segment_id):
            return []

        return [
            ComfortAlert(
                type="shade_gap",
                severity="warning",
                message=(
                    f"{self.SHADE_GAP_CONSECUTIVE} consecutive segments with "
                    "poor shade coverage. Sun exposure risk is elevated."
                ),
                segment_ids_affected=affected_ids,
                suggested_action="Seek shade where possible or apply sun protection.",
            )
        ]

    def _already_alerted(
        self, session: NavSession, alert_type: str, segment_id: str
    ) -> bool:
        """True if an active alert of *alert_type* already covers *segment_id*."""
        for a in session.active_alerts:
            if a.type == alert_type and segment_id in a.segment_ids_affected:
                return True
        return False

    def _preference_adjustment(
        self,
        scores: dict,
        preferences: RoutePreferences,
        mode: str,
    ) -> float:
        """
        Compute a small [-0.10, +0.10] adjustment to the raw discomfort score
        based on the user's preference weights.  Higher weight on an axis means
        that axis penalises (or rewards) more strongly.

        Adjustment is intentionally small to avoid drowning out objective data.
        """
        adjustment = 0.0
        weight_sum = 0.0

        def apply(score_val: float, pref_weight: float, invert: bool = False) -> None:
            nonlocal adjustment, weight_sum
            v = (1.0 - score_val) if invert else score_val
            # Deviation from neutral weight (0.5) amplifies the score
            delta_w = pref_weight - 0.5
            adjustment += delta_w * v * 0.2
            weight_sum += abs(delta_w)

        if mode == "walk":
            apply(1.0 - float(scores.get("shade", 0.0)), preferences.shade_weight)
            apply(float(scores.get("aqi", 0.0)), preferences.aqi_weight)
            apply(float(scores.get("noise", 0.0)), preferences.noise_weight)
            apply(float(scores.get("green", 0.0)), preferences.green_weight, invert=True)
        elif mode == "drive":
            apply(float(scores.get("stress", 0.0)), preferences.stress_weight)
            apply(float(scores.get("thermal", 0.0)), preferences.thermal_weight)
            apply(float(scores.get("aqi", 0.0)), preferences.aqi_weight)
        elif mode == "cycle":
            apply(1.0 - float(scores.get("shade", 0.0)), preferences.shade_weight)
            apply(float(scores.get("effort", 0.0)), preferences.effort_weight)
            apply(float(scores.get("aqi", 0.0)), preferences.aqi_weight)

        # Clamp to ±0.10
        return max(-0.10, min(0.10, adjustment))


# Singleton shared across the application
alert_engine = ComfortAlertEngine()
