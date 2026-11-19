from __future__ import annotations

from datetime import datetime
from typing import Any


def duration_label(minutes: float, *, including_stops: bool = False) -> str:
    rounded = max(1, int(round(minutes)))
    suffix = " including stops" if including_stops else ""
    if rounded < 5:
        return f"Just a few minutes{suffix}"
    if rounded < 60:
        return f"About {rounded} minutes{suffix}"
    hours = rounded // 60
    mins = rounded % 60
    if mins == 0:
        return f"About {hours} hour{'s' if hours != 1 else ''}{suffix}"
    return f"About {hours} hour{'s' if hours != 1 else ''} {mins} minutes{suffix}"


def distance_label(meters: float) -> str:
    miles = max(0.0, meters) / 1609.344
    if miles < 0.1:
        return "A short route"
    if miles < 10:
        return f"{miles:.1f} miles total"
    return f"{round(miles)} miles total"


def target_elapsed_label(minutes: int) -> str:
    return f"Around {minutes} minutes in"


def walking_detour_label(distance_m: float, avg_speed_mpm: float) -> str:
    detour_minutes = max(0.0, distance_m / max(avg_speed_mpm, 1.0))
    if detour_minutes < 1:
        return "Right on your route"
    if detour_minutes < 2.5:
        return "About 1 min off your route"
    return f"About {int(round(detour_minutes))} min out of the way"


def added_time_label(minutes: float) -> str:
    rounded = max(0, int(round(minutes)))
    if rounded <= 0:
        return "Adds almost no extra time"
    return f"Adds about {rounded} minutes"


def no_stop_label(minutes: int) -> str:
    return f"No restroom found around the {minutes}-minute mark"


def fee_label(has_fee: bool | None) -> str | None:
    if has_fee is True:
        return "Small fee required"
    if has_fee is False:
        return "Free"
    return None


def accessibility_label(is_accessible: bool | None) -> str | None:
    return "Wheelchair accessible" if is_accessible is True else None


def place_type_label(primary_type: str | None) -> str:
    mapping = {
        "park": "Park",
        "cafe": "Cafe",
        "coffee_shop": "Cafe",
        "restaurant": "Restaurant",
        "fast_food_restaurant": "Restaurant",
        "library": "Library",
        "community_center": "Community Center",
        "shopping_mall": "Shopping Center",
        "transit_station": "Transit Station",
        "subway_station": "Transit Station",
        "train_station": "Transit Station",
        "bus_station": "Transit Station",
        "visitor_center": "Visitor Center",
        "tourist_attraction": "Visitor Stop",
        "sports_complex": "Sports Complex",
        "fitness_center": "Fitness Center",
        "gas_station": "Convenience Stop",
        "convenience_store": "Convenience Stop",
        "supermarket": "Market",
        "department_store": "Store",
        "public_restroom": "Public Restroom",
    }
    return mapping.get((primary_type or "").strip(), "Rest Stop")


def opening_hours_label(place: dict[str, Any]) -> tuple[bool | None, str | None]:
    hours = place.get("currentOpeningHours") or place.get("regularOpeningHours") or {}
    open_now = hours.get("openNow")
    if open_now is False:
        return False, "Closed right now"
    if open_now is True:
        close_label = _closing_time_label(hours)
        return True, close_label or "Open right now"
    return None, None


def osm_opening_hours_label(tags: dict[str, Any]) -> str | None:
    value = str(tags.get("opening_hours") or "").strip().lower()
    if not value:
        return None
    if value in {"24/7", "always"}:
        return "Open all day"
    return "Hours listed"


def _closing_time_label(hours: dict[str, Any]) -> str | None:
    periods = hours.get("periods")
    if not isinstance(periods, list):
        return None
    now = datetime.now().time()
    for period in periods:
        close = (period or {}).get("close") or {}
        hour = close.get("hour")
        minute = close.get("minute", 0)
        if not isinstance(hour, int):
            continue
        try:
            close_time = datetime.now().replace(hour=hour, minute=int(minute), second=0, microsecond=0).time()
        except ValueError:
            continue
        if close_time > now:
            return f"Open until {_format_clock(hour, int(minute))}"
    return "Open right now"


def _format_clock(hour: int, minute: int) -> str:
    suffix = "AM" if hour < 12 else "PM"
    hour12 = hour % 12 or 12
    if minute == 0:
        return f"{hour12} {suffix}"
    return f"{hour12}:{minute:02d} {suffix}"

