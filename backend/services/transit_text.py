"""Warm server-side text generation for transit routing."""
from __future__ import annotations

from datetime import datetime


def duration_label(total_seconds: int) -> str:
    minutes = max(1, round(total_seconds / 60))
    if minutes < 5:
        return "Just a few minutes away"
    if minutes <= 60:
        return f"About {minutes} minutes"
    hours = minutes // 60
    remainder = minutes % 60
    if remainder == 0:
        return f"About {hours} hour{'s' if hours != 1 else ''}"
    return f"About {hours} hour{'s' if hours != 1 else ''} {remainder} minutes"


def leg_duration_label(total_seconds: int, leg_type: str, line_name: str | None = None) -> str:
    minutes = max(1, round(total_seconds / 60))
    if leg_type == "bike":
        return f"{minutes} min ride"
    if leg_type == "transit":
        line = (line_name or "line").strip()
        return f"{minutes} min on the {line}"
    return f"{minutes} min walk"


def distance_label(distance_meters: float) -> str:
    miles = max(0.0, distance_meters / 1609.344)
    if miles < 0.1:
        feet = max(50, int(round(distance_meters * 3.28084 / 50) * 50))
        return f"{feet} ft"
    if miles < 10:
        return f"{miles:.1f} miles"
    return f"{round(miles)} miles"


def total_distance_label(distance_meters: float) -> str:
    return f"{distance_label(distance_meters)} total"


def arrives_at_label(arrival: datetime) -> str:
    return f"Arrives around {arrival.strftime('%-I:%M %p')}"


def time_label(value: datetime | None) -> str:
    if value is None:
        return ""
    return value.strftime("%-I:%M %p")


def stop_count_label(count: int) -> str:
    if count == 1:
        return "1 stop"
    if count <= 5:
        return f"{count} stops"
    return f"{count} stops — settle in"


def headway_label(headway_seconds: int | None) -> str | None:
    if headway_seconds is None:
        return None
    minutes = max(1, round(headway_seconds / 60))
    if minutes >= 20:
        return None
    return f"Runs every {minutes} min"


def comfort_label(score: float | None) -> str:
    if score is None:
        return "Comfort details are settling in"
    if score >= 80:
        return "Very comfortable"
    if score >= 60:
        return "Comfortable"
    if score >= 40:
        return "Decent walk"
    if score >= 20:
        return "A bit exposed"
    return "Challenging stretch"


def comfort_nudge(score: float | None, mode: str) -> str | None:
    if score is None or score < 70:
        return None
    if mode == "bike":
        return "Calm first ride to the station"
    if score >= 85:
        return "Gentle shade on the station walk"
    return "Comfortable walk to the station"


def vehicle_type_label(raw_type: str | None) -> str:
    value = (raw_type or "TRANSIT").replace("_", " ").strip().title()
    labels = {
        "Bus": "Bus",
        "Subway": "Subway",
        "Train": "Train",
        "Rail": "Rail",
        "Light Rail": "Light rail",
        "Tram": "Tram",
        "Ferry": "Ferry",
        "Cable Car": "Cable car",
        "Gondola Lift": "Gondola",
        "Funicular": "Funicular",
        "Monorail": "Monorail",
    }
    return labels.get(value, value if value != "Transit" else "Transit")


def vehicle_icon_label(raw_type: str | None) -> str:
    value = (raw_type or "").upper()
    if value == "BUS":
        return "bus"
    if value in {"SUBWAY", "METRO_RAIL"}:
        return "tram"
    if value in {"TRAIN", "RAIL", "HEAVY_RAIL", "COMMUTER_TRAIN"}:
        return "train"
    if value in {"LIGHT_RAIL", "TRAM"}:
        return "lightrail"
    if value == "FERRY":
        return "ferry"
    if value in {"CABLE_CAR", "GONDOLA_LIFT", "FUNICULAR"}:
        return "cablecar"
    return "transit"


def summary_label(first_line_name: str, transfer_count: int) -> str:
    line = first_line_name.strip() or "Transit"
    if transfer_count == 0:
        return f"{line} · Direct"
    transfer_word = "transfer" if transfer_count == 1 else "transfers"
    return f"{line} · {transfer_count} {transfer_word}"


def clean_instruction(value: str | None, fallback: str = "Continue ahead") -> str:
    text = (value or "").replace("\n", " ").strip()
    while "  " in text:
        text = text.replace("  ", " ")
    return text or fallback
