"""BrightMaps proprietary walk scoring.

This is the Phase 5 data-product primitive: a route/neighborhood score that
can be shown to users and also exposed to B2B customers as a stable API field.
"""
from __future__ import annotations


def _clamp(value: float, low: float = 0.0, high: float = 1.0) -> float:
    return max(low, min(high, value))


def _percent(value: float, default: float = 0.5) -> float:
    try:
        numeric = float(value)
    except (TypeError, ValueError):
        return default
    return _clamp(numeric / 100.0 if numeric > 1 else numeric)


def compute_brightmaps_walk_score(route: dict, *, microclimate: dict | None = None, time_context: str = "day") -> dict:
    """Compute the 0-100 BrightMaps Walk Score and component breakdown."""
    shade = _percent(route.get("shade_score", {}).get("avg_shade_percent", 0))
    safety = _percent(route.get("safety_score", 0.75))
    surface = _percent(route.get("surface_score", 0.70))
    lighting = _percent(route.get("lighting_score", 0.85))
    traffic_calm = _percent(route.get("traffic_speed_score", 0.70))
    infra = _percent(route.get("infra_coverage", 0.0))
    micro_score = _percent((microclimate or {}).get("score", 55.0), default=0.55)

    elev = route.get("elevation", {}) or {}
    gain = float(elev.get("gain", elev.get("elevation_gain", 0)) or 0)
    loss = float(elev.get("loss", elev.get("elevation_loss", 0)) or 0)
    dist_km = max(float(route.get("distance_m", 1) or 1) / 1000.0, 0.1)
    terrain = _clamp(1.0 - ((gain + loss) / dist_km) / 80.0)

    env = route.get("environment", {}) or {}
    air_raw = env.get("avg_aqi_score", route.get("aqi_score"))
    air_available = air_raw is not None
    air = _percent(air_raw, default=0.0)
    aesthetics = _clamp(micro_score * 0.42 + shade * 0.30 + surface * 0.16 + infra * 0.12)

    if time_context == "night":
        weights = {
            "safety": 0.30,
            "lighting": 0.20,
            "terrain": 0.16,
            "surface": 0.12,
            "traffic_calm": 0.10,
            "microclimate": 0.05,
            "air_quality": 0.04,
            "aesthetics": 0.03,
            "shade": 0.00,
        }
    else:
        weights = {
            "shade": 0.18,
            "microclimate": 0.17,
            "safety": 0.16,
            "terrain": 0.14,
            "surface": 0.10,
            "traffic_calm": 0.08,
            "air_quality": 0.07,
            "aesthetics": 0.06,
            "lighting": 0.04,
        }

    components = {
        "shade": shade,
        "microclimate": micro_score,
        "safety": safety,
        "lighting": lighting,
        "terrain": terrain,
        "surface": surface,
        "traffic_calm": traffic_calm,
        "air_quality": air,
        "aesthetics": aesthetics,
    }

    if not air_available:
        weights = dict(weights)
        removed = weights.pop("air_quality", 0.0)
        if removed:
            scale = 1.0 / max(0.01, sum(weights.values()))
            weights = {key: value * scale for key, value in weights.items()}

    score = sum(components[key] * weight for key, weight in weights.items()) * 100.0
    score = max(0.0, min(100.0, score))

    if score >= 85:
        label = "Exceptional walk"
    elif score >= 74:
        label = "Strong walk"
    elif score >= 62:
        label = "Comfortable walk"
    elif score >= 48:
        label = "Mixed comfort"
    else:
        label = "Needs caution"

    return {
        "score": round(score, 1),
        "label": label,
        "time_context": time_context,
        "components": {key: round(value * 100, 1) for key, value in components.items()},
        "weights": {key: round(value, 3) for key, value in weights.items()},
        "data_product": {
            "version": "brightmaps_walk_score_v1",
            "suitable_for": ["consumer_route_cards", "real_estate", "tourism", "city_planning"],
            "confidence": round(_clamp((surface + safety + micro_score + terrain) / 4.0), 2),
        },
    }
