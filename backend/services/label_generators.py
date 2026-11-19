from __future__ import annotations


def aqi_label(aqi: int) -> str:
    if aqi <= 50:
        return "Good"
    if aqi <= 100:
        return "Moderate"
    if aqi <= 150:
        return "Unhealthy for some"
    return "Poor"


def aqi_severity(aqi: int) -> str:
    if aqi <= 50:
        return "good"
    if aqi <= 100:
        return "moderate"
    return "poor"


def pollen_label(level: int) -> str:
    labels = {
        0: "None",
        1: "Very low",
        2: "Low",
        3: "Moderate",
        4: "High",
        5: "Very high",
    }
    return labels.get(max(0, min(5, int(level))), "Unknown")


def pollen_severity(level: int) -> str:
    if level <= 2:
        return "low"
    if level == 3:
        return "moderate"
    return "high"


def heat_severity(feels_like_f: float) -> str:
    if feels_like_f < 80:
        return "comfortable"
    if feels_like_f < 95:
        return "warm"
    return "hot"


def build_condition_summary(aqi: int, shade_fraction: float, feels_like_f: float) -> str:
    parts: list[str] = []
    if shade_fraction >= 0.7:
        parts.append("Good shade")
    elif shade_fraction < 0.3:
        parts.append("Exposed")
    if aqi > 100:
        parts.append("poor air")
    if feels_like_f >= 95:
        parts.append("very warm")
    summary = " · ".join(parts) if parts else "Comfortable conditions"
    return summary[:25]


def generate_aqi_explanation(aqi: int) -> str:
    if aqi <= 50:
        return "Air quality is good right now. No concerns for your walk."
    if aqi <= 100:
        return "Air quality is acceptable. Sensitive people may notice minor symptoms."
    return "Air quality is reduced ahead. Consider a calmer route or returning later."


def generate_pollen_explanation(level: int) -> str:
    if level <= 2:
        return "Pollen is low, so most people should feel comfortable outside."
    if level == 3:
        return "Pollen is noticeable today. Sensitive walkers may want a gentler route."
    return "Pollen is elevated. BrightMaps will favor clearer corridors when possible."


def generate_heat_explanation(feels_like_f: float, humidity_pct: float | None = None) -> str:
    severity = heat_severity(feels_like_f)
    if severity == "comfortable":
        return "Heat is not a major concern on this stretch."
    if severity == "warm":
        return "It feels warm outside. Shade and water breaks will help."
    return "Heat is high. Prefer shade and consider a shorter route."


def format_distance(meters: float) -> str:
    miles = max(0.0, meters) / 1609.344
    if miles < 0.15:
        return "A short stretch left"
    return f"{miles:.1f} miles left"


def format_eta(dt) -> str:
    try:
        return dt.strftime("%-I:%M %p")
    except Exception:
        return "soon"

