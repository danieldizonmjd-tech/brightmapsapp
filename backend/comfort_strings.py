"""Canonical raw-number → warm human string converters.

Architecture rule: raw environmental numbers never reach the iOS UI. The client
renders strings; the backend is the brain. These helpers are the single source
of truth for turning sensor values into warm, human-facing copy. Every one
accepts ``None`` and returns an honest "unavailable" string rather than raising
or implying a zero reading.
"""
from __future__ import annotations


def format_aqi(aqi: int | None) -> str:
    if aqi is None:
        return "Air quality unavailable"
    if aqi <= 50:
        return "Good air quality"
    if aqi <= 100:
        return "Acceptable air quality"
    if aqi <= 150:
        return "Sensitive groups: limit long walks"
    if aqi <= 200:
        return "Unhealthy — consider a shorter route"
    return "Poor air quality — stay indoors if possible"


def format_uv(uv: float | None) -> str:
    if uv is None:
        return "UV data unavailable"
    if uv < 3:
        return "Low UV — no protection needed"
    if uv < 6:
        return "Moderate UV — sunscreen recommended"
    if uv < 8:
        return "High UV — seek shade when possible"
    if uv < 11:
        return "Very high UV — limit sun exposure"
    return "Extreme UV — avoid midday walks"


def format_heat_index(hi_f: float | None) -> str:
    if hi_f is None:
        return "Temperature data unavailable"
    if hi_f < 80:
        return "Comfortable temperature"
    if hi_f < 90:
        return "Warm — stay hydrated"
    if hi_f < 100:
        return "Hot — take frequent breaks"
    if hi_f < 110:
        return "Very hot — shorten your walk"
    return "Dangerous heat — consider rescheduling"


def format_humidity(rh: float | None) -> str:
    if rh is None:
        return "Humidity data unavailable"
    if rh < 30:
        return "Dry air"
    if rh < 60:
        return "Comfortable humidity"
    if rh < 75:
        return "Humid — feels warmer than it is"
    return "Very humid — may feel uncomfortable"


def format_pollen(level: str | int | None) -> str:
    if level is None:
        return "Pollen data unavailable"
    level_str = str(level).upper()
    if level_str in ("NONE", "0", "VERY_LOW"):
        return "No pollen today"
    if level_str in ("LOW", "1"):
        return "Low pollen today"
    if level_str in ("MEDIUM", "MODERATE", "2"):
        return "Moderate pollen — sensitive walkers take note"
    if level_str in ("HIGH", "3"):
        return "High pollen — consider a mask"
    return "Very high pollen — sensitive walkers should limit exposure"


def format_wind(speed_mph: float | None) -> str:
    if speed_mph is None:
        return "Wind data unavailable"
    if speed_mph < 5:
        return "Calm conditions"
    if speed_mph < 15:
        return "Light breeze"
    if speed_mph < 25:
        return "Breezy — may feel cooler"
    if speed_mph < 40:
        return "Windy — dress accordingly"
    return "Very windy — use caution"


def format_comfort_strings(raw: dict) -> dict:
    """Map a dict of raw environmental readings to human strings.

    Only converts keys that are present; leaves everything else untouched so
    callers can splat this over an existing response dict.
    """
    out = dict(raw)
    if "aqi" in raw:
        out["air_quality"] = format_aqi(raw.get("aqi"))
    if "uv" in raw or "uv_index" in raw:
        out["uv_summary"] = format_uv(raw.get("uv", raw.get("uv_index")))
    if "heat_index" in raw or "heat_index_f" in raw:
        out["heat_index"] = format_heat_index(raw.get("heat_index", raw.get("heat_index_f")))
    if "humidity" in raw:
        out["humidity_summary"] = format_humidity(raw.get("humidity"))
    if "pollen" in raw or "pollen_level" in raw:
        out["pollen_summary"] = format_pollen(raw.get("pollen", raw.get("pollen_level")))
    if "wind_speed" in raw or "wind_speed_mph" in raw:
        out["wind_summary"] = format_wind(raw.get("wind_speed", raw.get("wind_speed_mph")))
    return out
