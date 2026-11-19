"""Solar position computation for shade projection.

Returns solar elevation angle (degrees above horizon) and azimuth (degrees
clockwise from North) for a location and datetime. The implementation is based
on the Spencer/Iqbal engineering approximation and avoids external APIs.
"""

from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timezone
import math


@dataclass(frozen=True)
class SolarPosition:
    elevation_deg: float
    azimuth_deg: float
    is_daylight: bool


def compute_solar_position(lat: float, lon: float, dt: datetime) -> SolarPosition:
    """Compute solar elevation and azimuth for a WGS84 point and datetime."""
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    dt_utc = dt.astimezone(timezone.utc)

    doy = dt_utc.timetuple().tm_yday
    hour_decimal = dt_utc.hour + dt_utc.minute / 60.0 + dt_utc.second / 3600.0

    b = math.radians((360.0 / 365.0) * (doy - 81))
    eot_minutes = 9.87 * math.sin(2 * b) - 7.53 * math.cos(b) - 1.5 * math.sin(b)
    solar_time = hour_decimal + (lon / 15.0) + (eot_minutes / 60.0)
    hour_angle = math.radians(15.0 * (solar_time - 12.0))

    declination = math.radians(23.45 * math.sin(math.radians((360.0 / 365.0) * (doy - 81))))
    lat_rad = math.radians(lat)

    sin_elev = (
        math.sin(lat_rad) * math.sin(declination)
        + math.cos(lat_rad) * math.cos(declination) * math.cos(hour_angle)
    )
    sin_elev = max(-1.0, min(1.0, sin_elev))
    elevation_rad = math.asin(sin_elev)
    elevation_deg = math.degrees(elevation_rad)

    cos_az = (
        (math.sin(declination) - math.sin(lat_rad) * sin_elev)
        / (math.cos(lat_rad) * math.cos(elevation_rad) + 1e-10)
    )
    cos_az = max(-1.0, min(1.0, cos_az))
    azimuth_deg = math.degrees(math.acos(cos_az))
    if hour_angle > 0:
        azimuth_deg = 360.0 - azimuth_deg

    return SolarPosition(
        elevation_deg=elevation_deg,
        azimuth_deg=azimuth_deg,
        is_daylight=elevation_deg > 0,
    )


def shadow_length_multiplier(elevation_deg: float) -> float | None:
    """Return shadow length as a multiple of object height."""
    if elevation_deg <= 0:
        return None
    clamp_elev = max(5.0, elevation_deg)
    return 1.0 / math.tan(math.radians(clamp_elev))


def shadow_direction_deg(azimuth_deg: float) -> float:
    """Return the compass bearing that shadows point toward."""
    return (azimuth_deg + 180.0) % 360.0

