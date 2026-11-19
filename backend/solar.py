"""Solar position calculations using pysolar.

This module provides accurate solar position calculations using pysolar, which
implements the NREL Solar Position Algorithm (SPA). It supports:
- Sun position (azimuth, elevation) for any location and time
- Shadow length and direction calculations
- Sun intensity estimation with atmospheric effects
- Sunrise/sunset times
- Caching for performance
"""
import logging
import math
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from functools import lru_cache
from typing import Optional, Tuple

from cachetools import TTLCache
from pysolar.solar import get_altitude, get_azimuth

from backend.redis_store import RedisBackedTTLCache

logger = logging.getLogger("brightmaps.solar")

# Cache solar positions for 60 seconds (sun moves ~0.25°/min)
_solar_cache: TTLCache = RedisBackedTTLCache(maxsize=500, ttl=60, namespace="solar")


@dataclass(frozen=True)
class SunPosition:
    """Immutable sun position data."""
    azimuth: float          # degrees, 0=N, 90=E, 180=S, 270=W
    elevation: float        # degrees above horizon (negative = below)
    intensity: float        # 0.0-1.0, solar intensity factor
    is_daylight: bool       # True if sun is above horizon
    time: datetime


class SolarPositionCalculator:
    """
    Calculates solar position with caching and atmospheric effects.
    
    Uses pysolar (NREL SPA implementation) for accurate sun positions.
    Adds intensity calculations based on elevation angle and atmospheric
    effects for more realistic shade scoring.
    
    Example:
        calc = SolarPositionCalculator(33.749, -84.388)
        pos = calc.get_position(datetime.now(timezone.utc))
        print(f"Sun at {pos.elevation}° elevation, intensity {pos.intensity:.2f}")
    """
    
    # Minimum elevation for useful daylight (civil twilight starts at -6°)
    CIVIL_TWILIGHT_ANGLE = -6.0
    
    # Atmospheric extinction coefficient (typical clear day)
    # Higher values = more atmospheric absorption
    EXTINCTION_COEFF = 0.12
    
    def __init__(self, lat: float, lng: float):
        """
        Initialize calculator for a specific location.
        
        Args:
            lat: Latitude in degrees (-90 to 90)
            lng: Longitude in degrees (-180 to 180)
        """
        self.lat = lat
        self.lng = lng
        # Validate coordinates
        if not -90 <= lat <= 90:
            raise ValueError(f"Invalid latitude: {lat}")
        if not -180 <= lng <= 180:
            raise ValueError(f"Invalid longitude: {lng}")
    
    def _cache_key(self, dt: datetime) -> str:
        """Generate cache key rounded to 15-second buckets."""
        ts = int(dt.timestamp() // 15)
        return f"{self.lat:.4f},{self.lng:.4f},{ts}"
    
    def get_position(self, dt: Optional[datetime] = None) -> SunPosition:
        """
        Get sun position for the configured location at the given time.
        
        Args:
            dt: Datetime (timezone-aware). Defaults to current UTC time.
            
        Returns:
            SunPosition with azimuth, elevation, intensity, and daylight flag.
        """
        if dt is None:
            dt = datetime.now(timezone.utc)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        
        cache_key = self._cache_key(dt)
        cached = _solar_cache.get(cache_key)
        if cached is not None:
            return cached
        
        elevation = float(get_altitude(self.lat, self.lng, dt))
        azimuth = float(get_azimuth(self.lat, self.lng, dt) % 360)
        
        intensity = self._calculate_intensity(elevation)
        is_daylight = bool(elevation > self.CIVIL_TWILIGHT_ANGLE)
        
        position = SunPosition(
            azimuth=azimuth,
            elevation=elevation,
            intensity=intensity,
            is_daylight=is_daylight,
            time=dt,
        )
        
        _solar_cache[cache_key] = position
        return position
    
    def _calculate_intensity(self, elevation: float) -> float:
        """
        Calculate solar intensity factor (0.0-1.0) based on elevation.
        
        Accounts for:
        - Zero intensity when sun is below horizon
        - Reduced intensity at low angles due to longer atmospheric path
        - Near-full intensity when sun is high
        
        Args:
            elevation: Sun elevation in degrees above horizon
            
        Returns:
            Intensity factor from 0.0 (no sun) to 1.0 (full intensity)
        """
        if elevation <= 0:
            return 0.0
        
        if elevation >= 90:
            return 1.0
        
        # Air mass calculation (Kasten-Young 1989)
        # AM = 1 / (sin(h) + 0.50572 * (h + 6.07995)^-1.6364)
        # where h is elevation in degrees
        elevation_rad = math.radians(elevation)
        sin_h = math.sin(elevation_rad)
        
        # Simplified air mass for practical purposes
        if elevation > 10:
            air_mass = 1.0 / sin_h
        else:
            # More accurate formula for low angles
            air_mass = 1.0 / (sin_h + 0.50572 * (elevation + 6.07995) ** -1.6364)
        
        # Clamp air mass to reasonable values (1 at zenith, ~38 at horizon)
        air_mass = min(air_mass, 40.0)
        
        # Apply atmospheric extinction using Beer-Lambert law
        # I = I0 * exp(-k * AM)
        intensity = math.exp(-self.EXTINCTION_COEFF * air_mass)
        
        # Apply additional reduction for very low angles (haze, dust at horizon)
        if elevation < 15:
            # Gradual reduction factor from 15° down to 0°
            low_angle_factor = elevation / 15.0
            intensity *= (0.3 + 0.7 * low_angle_factor)
        
        return max(0.0, min(1.0, intensity))
    
    def get_sunrise_sunset(self, date: datetime) -> Tuple[Optional[datetime], Optional[datetime]]:
        """
        Get sunrise and sunset times for a given date.
        
        Uses binary search to find the times when sun crosses the horizon.
        
        Args:
            date: Date for which to calculate (time portion is ignored)
            
        Returns:
            Tuple of (sunrise, sunset) datetimes in UTC.
            Returns (None, None) for polar day/night conditions.
        """
        if date.tzinfo is None:
            date = date.replace(tzinfo=timezone.utc)
        
        # Start at midnight UTC for the given date
        start = date.replace(hour=0, minute=0, second=0, microsecond=0)
        
        # Sample elevation throughout the day
        elevations = []
        for hour in range(25):  # 0 to 24 inclusive
            dt = start + timedelta(hours=hour)
            elev = get_altitude(self.lat, self.lng, dt)
            elevations.append((dt, elev))
        
        sunrise = None
        sunset = None
        
        # Find zero crossings
        for i in range(len(elevations) - 1):
            dt1, e1 = elevations[i]
            dt2, e2 = elevations[i + 1]
            
            if e1 <= 0 < e2:  # Sunrise
                # Linear interpolation to find crossing time
                frac = -e1 / (e2 - e1) if (e2 - e1) != 0 else 0.5
                sunrise = dt1 + timedelta(hours=frac)
            elif e1 >= 0 > e2:  # Sunset
                frac = e1 / (e1 - e2) if (e1 - e2) != 0 else 0.5
                sunset = dt1 + timedelta(hours=frac)
        
        return sunrise, sunset
    
    def is_polar_day(self, date: datetime) -> bool:
        """Check if location experiences 24-hour daylight (midnight sun)."""
        sunrise, sunset = self.get_sunrise_sunset(date)
        if sunrise is None and sunset is None:
            # No sunrise/sunset — check if sun is up
            noon = date.replace(hour=12, minute=0, second=0, tzinfo=timezone.utc)
            return get_altitude(self.lat, self.lng, noon) > 0
        return False
    
    def is_polar_night(self, date: datetime) -> bool:
        """Check if location experiences 24-hour darkness."""
        sunrise, sunset = self.get_sunrise_sunset(date)
        if sunrise is None and sunset is None:
            noon = date.replace(hour=12, minute=0, second=0, tzinfo=timezone.utc)
            return get_altitude(self.lat, self.lng, noon) <= 0
        return False


# ── Legacy API (backward compatibility) ─────────────────────────────────────


def get_sun_position(lat: float, lng: float, dt: datetime) -> dict:
    """
    Get sun position (azimuth and elevation) for a given location and time.

    Returns:
        dict with 'azimuth' (degrees, 0=N, 90=E, 180=S, 270=W),
        'elevation' (degrees above horizon, negative = below),
        'intensity' (0.0-1.0), and 'is_daylight' (bool).
    """
    calc = SolarPositionCalculator(lat, lng)
    pos = calc.get_position(dt)
    
    return {
        "azimuth": pos.azimuth,
        "elevation": pos.elevation,
        "intensity": pos.intensity,
        "is_daylight": pos.is_daylight,
        "time": pos.time.isoformat(),
    }


def get_shadow_length(building_height: float, sun_elevation: float) -> float:
    """
    Calculate shadow length from a building given sun elevation angle.

    Args:
        building_height: height in meters
        sun_elevation: sun elevation in degrees above horizon

    Returns:
        Shadow length in meters. Returns 0 if sun is below horizon or at zenith.
    """
    if sun_elevation <= 0:
        return 0.0  # Sun below horizon — no direct shadow (or infinitely long)
    if sun_elevation >= 90:
        return 0.0  # Sun directly overhead

    return building_height / math.tan(math.radians(sun_elevation))


def get_shadow_direction(sun_azimuth: float) -> float:
    """
    Get shadow direction (bearing in degrees) — opposite to sun azimuth.

    Args:
        sun_azimuth: geographic azimuth of sun in degrees (0=N, 90=E)

    Returns:
        Bearing in degrees where the shadow falls.
    """
    return (sun_azimuth + 180) % 360


def get_sun_intensity(lat: float, lng: float, dt: datetime) -> float:
    """
    Get solar intensity factor (0.0-1.0) for a location and time.
    
    Higher values indicate stronger direct sunlight. Useful for
    determining how important shade is at a given time.
    
    Args:
        lat, lng: Location coordinates
        dt: Datetime (timezone-aware preferred)
        
    Returns:
        Intensity from 0.0 (night/very low sun) to 1.0 (sun overhead)
    """
    calc = SolarPositionCalculator(lat, lng)
    pos = calc.get_position(dt)
    return pos.intensity


def is_daylight(lat: float, lng: float, dt: datetime) -> bool:
    """
    Check if it's daylight (sun above civil twilight threshold).
    
    Args:
        lat, lng: Location coordinates
        dt: Datetime to check
        
    Returns:
        True if sun is above -6° elevation (civil twilight)
    """
    calc = SolarPositionCalculator(lat, lng)
    pos = calc.get_position(dt)
    return pos.is_daylight
