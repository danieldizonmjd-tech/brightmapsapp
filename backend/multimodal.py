"""Multi-modal pedestrian summaries.

BrightMaps remains walking-first: transit, bike share, and scooter suggestions
are framed around the comfort of the walking legs instead of raw vehicle speed.
"""
from __future__ import annotations


def summarize_multimodal_options(route: dict, transit_route: dict | None = None) -> dict:
    distance_m = float(route.get("distance_m", 0) or 0)
    duration_min = float(route.get("duration_min", 0) or 0)
    shade_percent = float(route.get("shade_score", {}).get("avg_shade_percent", 0) or 0)
    safety_percent = float(route.get("safety_score", 0.75) or 0.75) * 100

    options = [
        {
            "mode": "walk_only",
            "label": "Walk only",
            "duration_min": round(duration_min, 1),
            "comfort_note": f"{shade_percent:.0f}% shade on the full walking route",
            "walking_leg_shade_percent": round(shade_percent, 1),
        }
    ]

    if transit_route:
        transit_duration = float(transit_route.get("duration_min", duration_min) or duration_min)
        options.append({
            "mode": "walk_transit",
            "label": "Walk + transit",
            "duration_min": round(transit_duration, 1),
            "comfort_note": "Shade optimized on the first and last walking legs",
            "fare": transit_route.get("fare", ""),
            "departure_time": transit_route.get("departure_time", ""),
            "arrival_time": transit_route.get("arrival_time", ""),
        })

    if distance_m >= 1800:
        options.append({
            "mode": "bike_share",
            "label": "Bike share candidate",
            "duration_min": round(max(6.0, duration_min * 0.55), 1),
            "comfort_note": "Use if nearby docks are available; route still favors calm streets",
            "walking_leg_shade_percent": round(shade_percent, 1),
        })

    if distance_m >= 2400 and safety_percent >= 62:
        options.append({
            "mode": "scooter",
            "label": "Scooter candidate",
            "duration_min": round(max(5.0, duration_min * 0.45), 1),
            "comfort_note": "Only recommended on safer, lower-stress corridors",
            "walking_leg_shade_percent": round(shade_percent, 1),
        })

    best = min(options, key=lambda item: item["duration_min"])
    return {
        "label": best["label"],
        "best_mode": best["mode"],
        "option_count": len(options),
        "options": options,
    }

