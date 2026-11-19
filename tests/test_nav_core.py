"""Core unit tests for live-navigation backend helpers."""

from __future__ import annotations

import asyncio
import uuid
from unittest.mock import AsyncMock, MagicMock

import pytest

from backend.alert_engine import ComfortAlertEngine
from backend.nav_models import LatLng, NavSession, RoutePreferences, SegmentScore
from backend.reroute_engine import RerouteEngine, RerouteProposal
from backend.turn_instructions import TurnInstructionGenerator


def make_segment(
    seg_id: str = "seg1",
    shade: float = 0.7,
    aqi: float = 0.4,
    noise: float = 0.3,
    green: float = 0.6,
    distance: float = 100.0,
    duration: float = 30.0,
    extra_scores: dict | None = None,
) -> SegmentScore:
    scores = {
        "shade": shade,
        "aqi": aqi,
        "noise": noise,
        "green": green,
    }
    if extra_scores:
        scores.update(extra_scores)
    return SegmentScore(
        segment_id=seg_id,
        distance_m=distance,
        duration_s=duration,
        scores=scores,
        dominant_score="shade",
    )


def default_prefs() -> RoutePreferences:
    return RoutePreferences()


def neutral_prefs() -> RoutePreferences:
    return RoutePreferences(
        shade_weight=0.5,
        aqi_weight=0.5,
        noise_weight=0.5,
        green_weight=0.5,
        stress_weight=0.5,
        thermal_weight=0.5,
        effort_weight=0.5,
    )


def make_session(
    mode: str = "walk",
    segments: list[SegmentScore] | None = None,
    current_index: int = 0,
) -> NavSession:
    return NavSession(
        mode=mode,
        origin=LatLng(lat=33.749, lng=-84.388),
        destination=LatLng(lat=33.760, lng=-84.370),
        preferences=default_prefs(),
        segments=segments or [],
        current_segment_index=current_index,
    )


class TestComfortAlertEngine:
    def _engine(self) -> ComfortAlertEngine:
        return ComfortAlertEngine()

    def test_aqi_spike_warning(self) -> None:
        engine = self._engine()
        seg = make_segment(seg_id="s1", aqi=0.45)
        session = make_session(segments=[seg])
        alerts = engine.check_segment(session, seg)
        assert len(alerts) == 1
        assert alerts[0].type == "aqi_spike"
        assert alerts[0].severity == "warning"
        assert "s1" in alerts[0].segment_ids_affected

    def test_aqi_spike_critical(self) -> None:
        engine = self._engine()
        seg = make_segment(seg_id="s2", aqi=0.75)
        session = make_session(segments=[seg])
        alerts = engine.check_segment(session, seg)
        aqi_alerts = [a for a in alerts if a.type == "aqi_spike"]
        assert len(aqi_alerts) == 1
        assert aqi_alerts[0].severity == "critical"

    def test_noise_warning_walking(self) -> None:
        engine = self._engine()
        seg = make_segment(seg_id="s3", noise=0.75)
        session = make_session(segments=[seg])
        alerts = engine.check_segment(session, seg)
        noise_alerts = [a for a in alerts if a.type == "noise_zone"]
        assert len(noise_alerts) == 1
        assert noise_alerts[0].severity == "warning"

    def test_noise_no_alert_driving(self) -> None:
        engine = self._engine()
        seg = make_segment(seg_id="s4", noise=0.8)
        session = make_session(mode="drive", segments=[seg])
        alerts = engine.check_segment(session, seg)
        noise_alerts = [a for a in alerts if a.type == "noise_zone"]
        assert len(noise_alerts) == 0

    def test_shade_gap_three_consecutive(self) -> None:
        engine = self._engine()
        segs = [
            make_segment(seg_id="g1", shade=0.10),
            make_segment(seg_id="g2", shade=0.15),
            make_segment(seg_id="g3", shade=0.20),
        ]
        session = make_session(segments=segs, current_index=2)
        alerts = engine.check_segment(session, segs[-1])
        shade_alerts = [a for a in alerts if a.type == "shade_gap"]
        assert len(shade_alerts) == 1
        assert set(["g1", "g2", "g3"]).issubset(set(shade_alerts[0].segment_ids_affected))

    def test_shade_gap_not_triggered_early(self) -> None:
        engine = self._engine()
        segs = [
            make_segment(seg_id="h1", shade=0.10),
            make_segment(seg_id="h2", shade=0.20),
        ]
        session = make_session(segments=segs, current_index=1)
        alerts = engine.check_segment(session, segs[-1])
        shade_alerts = [a for a in alerts if a.type == "shade_gap"]
        assert len(shade_alerts) == 0

    def test_thermal_drive_alert(self) -> None:
        engine = self._engine()
        seg = make_segment(seg_id="t1", extra_scores={"thermal": 0.70})
        session = make_session(mode="drive", segments=[seg])
        alerts = engine.check_segment(session, seg)
        thermal_alerts = [a for a in alerts if a.type == "heat_zone"]
        assert len(thermal_alerts) == 1
        assert thermal_alerts[0].severity == "warning"

    def test_no_duplicate_alerts(self) -> None:
        engine = self._engine()
        seg = make_segment(seg_id="dup1", aqi=0.45)
        session = make_session(segments=[seg])

        first = engine.check_segment(session, seg)
        session.active_alerts.extend(first)
        second = engine.check_segment(session, seg)

        assert len([a for a in first if a.type == "aqi_spike"]) == 1
        assert len([a for a in second if a.type == "aqi_spike"]) == 0

    def test_comfort_score_walk(self) -> None:
        engine = self._engine()
        prefs = neutral_prefs()

        seg_best = make_segment(shade=1.0, aqi=0.0, noise=0.0, green=1.0)
        assert engine.compute_comfort_score(seg_best, prefs, "walk") == pytest.approx(100.0, abs=0.5)

        seg_half = make_segment(shade=0.5, aqi=0.5, noise=0.5, green=0.5)
        assert engine.compute_comfort_score(seg_half, prefs, "walk") == pytest.approx(50.0, abs=0.5)

        seg_custom = make_segment(shade=0.8, aqi=0.6, noise=0.4, green=0.7)
        expected_penalty = 0.35 * (1.0 - 0.8) + 0.25 * 0.6 + 0.20 * 0.4 + 0.20 * (1.0 - 0.7)
        expected = round((1.0 - expected_penalty) * 100, 1)
        assert engine.compute_comfort_score(seg_custom, prefs, "walk") == pytest.approx(expected, abs=0.1)

    def test_comfort_score_drive(self) -> None:
        engine = self._engine()
        prefs = neutral_prefs()
        seg = make_segment(extra_scores={"stress": 0.8, "thermal": 0.6})
        s = seg.scores
        expected_penalty = (
            0.30 * s.get("stress", 0.5)
            + 0.20 * s.get("noise", 0.5)
            + 0.20 * s.get("aqi", 0.5)
            + 0.15 * s.get("thermal", 0.5)
            + 0.15 * (1.0 - s.get("green", 0.5))
        )
        expected = round((1.0 - expected_penalty) * 100, 1)
        assert engine.compute_comfort_score(seg, prefs, "drive") == pytest.approx(expected, abs=0.1)

    def test_approaching_drop_alert(self) -> None:
        engine = self._engine()
        segs = [
            make_segment(seg_id="c0", shade=1.0, aqi=0.0, noise=0.0, green=1.0),
            make_segment(seg_id="c1", shade=0.1, aqi=0.9, noise=0.9, green=0.1),
            make_segment(seg_id="c2", shade=0.1, aqi=0.9, noise=0.9, green=0.1),
        ]
        session = make_session(segments=segs, current_index=0)
        alerts = engine.check_approaching(session, lookahead_segments=2)
        assert len(alerts) == 1
        assert alerts[0].type == "approaching_comfort_drop"


class TestTurnInstructionGenerator:
    gen = TurnInstructionGenerator()

    def _seg(self, **kwargs) -> SegmentScore:
        return make_segment(**kwargs)

    def test_shade_comfort_note_high(self) -> None:
        note = self.gen._generate_comfort_note(self._seg(seg_id="c1"), self._seg(seg_id="n1", shade=0.85), "walk", default_prefs())
        assert note is not None
        assert "shaded" in note.lower()

    def test_shade_comfort_note_low(self) -> None:
        note = self.gen._generate_comfort_note(self._seg(seg_id="c2"), self._seg(seg_id="n2", shade=0.15), "walk", default_prefs())
        assert note is not None
        assert "exposed" in note.lower()

    def test_noise_comfort_note(self) -> None:
        note = self.gen._generate_comfort_note(None, self._seg(seg_id="n3", noise=0.85), "walk", default_prefs())
        assert note is not None
        assert "noisy" in note.lower()

    def test_walk_extras_crosswalk(self) -> None:
        extras = self.gen._walk_extras({"maneuver": "crosswalk turn-left", "distance": 50, "duration": 15}, self._seg())
        assert extras["is_crosswalk"] is True

    def test_walk_extras_no_crosswalk(self) -> None:
        extras = self.gen._walk_extras({"maneuver": "turn-right", "distance": 50, "duration": 15}, self._seg())
        assert extras["is_crosswalk"] is False

    def test_drive_traffic_heavy(self) -> None:
        extras = self.gen._drive_extras({}, self._seg(extra_scores={"traffic": 0.80}))
        assert extras["traffic_level"] == "heavy"

    def test_drive_traffic_light(self) -> None:
        extras = self.gen._drive_extras({}, self._seg(extra_scores={"traffic": 0.20}))
        assert extras["traffic_level"] == "light"

    def test_cycle_gradient_climb(self) -> None:
        note = self.gen._generate_comfort_note(None, self._seg(seg_id="n4", extra_scores={"gradient": 0.80}), "cycle", default_prefs())
        assert note is not None
        assert "climb" in note.lower() or "steep" in note.lower()

    def test_no_comfort_note_neutral(self) -> None:
        note = self.gen._generate_comfort_note(None, self._seg(seg_id="n5", shade=0.5, aqi=0.5, noise=0.5, green=0.5), "walk", default_prefs())
        assert note is None

    def test_maneuver_normalization_turn_left(self) -> None:
        assert self.gen._normalize_maneuver("turn left") == "turn-left"

    def test_maneuver_normalization_turn_right(self) -> None:
        assert self.gen._normalize_maneuver("Turn Right") == "turn-right"

    def test_maneuver_normalization_unknown(self) -> None:
        assert self.gen._normalize_maneuver("some-unknown-thing") == "continue"

    def test_segment_comfort_score_walk(self) -> None:
        seg = self._seg(shade=0.8, aqi=0.7, noise=0.6, green=0.5)
        expected = round((0.8 * 0.35 + (1.0 - 0.7) * 0.25 + (1.0 - 0.6) * 0.20 + 0.5 * 0.20) * 100, 1)
        score = self.gen._compute_segment_score(seg, default_prefs(), "walk")
        assert score == pytest.approx(expected, abs=0.1)

    def test_generate_instructions_full(self) -> None:
        steps = [
            {"maneuver": "depart", "name": "Main St", "distance": {"value": 200}, "duration": {"value": 60}},
            {"maneuver": "turn-right", "name": "Oak Ave", "distance": {"value": 150}, "duration": {"value": 45}},
            {"maneuver": "arrive", "name": "", "distance": {"value": 0}, "duration": {"value": 0}},
        ]
        segments = [make_segment(seg_id=f"seg{i}", shade=0.7, aqi=0.4) for i in range(3)]
        result = self.gen.generate_instructions(steps, segments, "walk", default_prefs())

        assert len(result) == 3
        assert result[0]["maneuver"] == "depart"
        assert result[1]["maneuver"] == "turn-right"
        assert result[2]["maneuver"] == "arrive"
        for instruction in result:
            assert "comfort_note" in instruction
            assert "step_index" in instruction
            assert "distance_to_maneuver_m" in instruction
            assert "is_crosswalk" in instruction

    def test_generate_instructions_osrm_scalar_distance(self) -> None:
        steps = [
            {"maneuver": "depart", "name": "A St", "distance": 300.0, "duration": 90.0},
            {"maneuver": "arrive", "name": "", "distance": 0.0, "duration": 0.0},
        ]
        segments = [make_segment(seg_id=f"s{i}") for i in range(2)]
        result = self.gen.generate_instructions(steps, segments, "walk", default_prefs())
        assert len(result) == 2
        assert result[0]["distance_to_maneuver_m"] == pytest.approx(300.0)


class TestRerouteEngine:
    def _make_engine(self) -> RerouteEngine:
        mock_alert = MagicMock()
        mock_alert.compute_comfort_score.return_value = 70.0
        mock_nav = MagicMock()
        return RerouteEngine(nav_manager=mock_nav, alert_engine=mock_alert)

    def _segs(self, n: int = 3, distance: float = 200.0) -> list[SegmentScore]:
        return [
            make_segment(seg_id=f"seg{i}", shade=0.6, aqi=0.4, distance=distance, duration=60.0)
            for i in range(n)
        ]

    def test_compute_route_comfort_uniform(self) -> None:
        engine = self._make_engine()
        score = engine._compute_route_comfort(self._segs(3, distance=100.0), default_prefs(), "walk")
        assert score == pytest.approx(70.0, abs=0.1)

    def test_compute_route_comfort_distance_weighted(self) -> None:
        engine = self._make_engine()
        seg_a = make_segment(seg_id="a", distance=900.0, duration=60.0)
        seg_b = make_segment(seg_id="b", distance=100.0, duration=60.0)
        engine.alert_engine.compute_comfort_score.side_effect = (
            lambda seg, prefs, mode: 80.0 if seg.segment_id == "a" else 20.0
        )
        score = engine._compute_route_comfort([seg_a, seg_b], default_prefs(), "walk")
        assert score == pytest.approx(74.0, abs=0.1)

    def test_compute_route_comfort_empty(self) -> None:
        engine = self._make_engine()
        assert engine._compute_route_comfort([], default_prefs(), "walk") == 0.0

    def test_build_summary_shaded(self) -> None:
        engine = self._make_engine()
        segs = self._segs(3)
        for seg in segs:
            seg.scores["shade"] = 0.85
        summary = engine._build_summary(60.0, 75.0, 120, segs, "walk")
        assert "shaded" in summary.lower()

    def test_build_summary_aqi(self) -> None:
        engine = self._make_engine()
        segs = self._segs(3)
        for seg in segs:
            seg.scores["shade"] = 0.3
            seg.scores["aqi"] = 0.15
        summary = engine._build_summary(55.0, 70.0, 60, segs, "drive")
        assert "cleaner air" in summary.lower()

    def test_build_summary_generic(self) -> None:
        engine = self._make_engine()
        segs = self._segs(3)
        for seg in segs:
            seg.scores["shade"] = 0.4
            seg.scores["aqi"] = 0.4
        summary = engine._build_summary(50.0, 62.0, 0, segs, "walk")
        assert "comfortable" in summary.lower()

    def test_reroute_score_delta_below_threshold(self) -> None:
        engine = self._make_engine()
        alt_segs = self._segs(2, distance=150.0)
        engine._fetch_osrm_alternatives = AsyncMock(return_value=[(alt_segs, 300.0)])
        engine.alert_engine.compute_comfort_score.side_effect = lambda seg, prefs, mode: 75.0

        session = MagicMock()
        session.segments = self._segs(3)
        session.current_segment_index = 0
        session.preferences = default_prefs()
        session.mode = "walk"
        session.current_position = LatLng(lat=33.75, lng=-84.38)
        session.destination = LatLng(lat=33.76, lng=-84.37)

        proposal = asyncio.run(engine._check_environmental_reroute(session))
        assert proposal is None

    def test_reroute_score_delta_above_threshold(self) -> None:
        engine = self._make_engine()
        alt_segs = self._segs(2, distance=150.0)
        engine._fetch_osrm_alternatives = AsyncMock(return_value=[(alt_segs, 300.0)])

        original_segs = [make_segment(seg_id=f"orig{i}", distance=200.0, duration=60.0) for i in range(3)]

        def score_side(seg, prefs, mode):
            return 60.0 if seg.segment_id.startswith("orig") else 80.0

        engine.alert_engine.compute_comfort_score.side_effect = score_side

        session = MagicMock()
        session.segments = original_segs
        session.current_segment_index = 0
        session.preferences = default_prefs()
        session.mode = "walk"
        session.current_position = LatLng(lat=33.75, lng=-84.38)
        session.destination = LatLng(lat=33.76, lng=-84.37)

        proposal = asyncio.run(engine._check_environmental_reroute(session))
        assert proposal is not None
        assert proposal.trigger == "environmental_improvement"
        assert proposal.score_delta >= engine.REROUTE_SCORE_THRESHOLD

    def test_reroute_proposal_auto_id(self) -> None:
        proposal = RerouteProposal(
            trigger="deviation",
            original_remaining_score=70.0,
            proposed_score=75.0,
            score_delta=5.0,
            time_delta_s=0,
            summary="Recalculating…",
        )
        uuid.UUID(proposal.proposal_id)

    def test_reroute_proposal_serialises(self) -> None:
        proposal = RerouteProposal(
            trigger="environmental_improvement",
            original_remaining_score=60.0,
            proposed_score=75.0,
            score_delta=15.0,
            time_delta_s=120,
            summary="Shaded route, +2 min, +15 comfort",
        )
        dumped = proposal.model_dump()
        assert dumped["trigger"] == "environmental_improvement"
        assert dumped["score_delta"] == 15.0
