"""Air Quality Index scoring for pedestrian routes using OpenAQ v3 API."""
import logging
import math
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import List, Optional, Tuple

import httpx
from cachetools import TTLCache

from backend.api_tracker import APIProvider, track
from backend.redis_store import async_get_json, async_set_json

logger = logging.getLogger("brightmaps.aqi")

# ── Configuration ──────────────────────────────────────────────────
OPENAQ_BASE_URL = "https://api.openaq.org/v3"
AQI_CACHE_TTL = 900  # 15 minutes — AQI doesn't change rapidly
MAX_STATION_RADIUS_M = 20000  # 20km max search radius
DEFAULT_STATION_RADIUS_M = 10000  # 10km default


# ── Caching ────────────────────────────────────────────────────────
_aqi_cache: TTLCache = TTLCache(maxsize=100, ttl=AQI_CACHE_TTL)


def _cache_key(lat: float, lng: float) -> str:
    """Round coordinates to ~1km grid for cache key."""
    return f"{round(lat, 2)},{round(lng, 2)}"


# ── Data Models ────────────────────────────────────────────────────

@dataclass
class AQIEstimate:
    """Air quality estimate for a location."""
    aqi: int                        # EPA AQI value (0-500)
    pm25: float                     # PM2.5 concentration (μg/m³)
    pm10: Optional[float]           # PM10 if available
    o3: Optional[float]             # Ozone if available
    aqi_score: float                # 0.0 = hazardous, 1.0 = good
    aqi_label: str                  # "Good", "Moderate", etc.
    pedestrian_risk_label: str      # Account for breathing harder while walking
    confidence: float               # 0.0-1.0, based on station proximity/count
    data_age_minutes: int           # How old the measurement is
    stations_used: int = 0          # Number of stations used for interpolation
    nearest_station_km: float = 0.0 # Distance to nearest station


# ── EPA AQI Breakpoints ────────────────────────────────────────────
# PM2.5 AQI breakpoints (μg/m³ for 24-hour average)
PM25_BREAKPOINTS = [
    (0.0, 12.0, 0, 50),       # Good
    (12.1, 35.4, 51, 100),    # Moderate
    (35.5, 55.4, 101, 150),   # Unhealthy for Sensitive Groups
    (55.5, 150.4, 151, 200),  # Unhealthy
    (150.5, 250.4, 201, 300), # Very Unhealthy
    (250.5, 500.4, 301, 500), # Hazardous
]

# PM10 AQI breakpoints (μg/m³)
PM10_BREAKPOINTS = [
    (0, 54, 0, 50),
    (55, 154, 51, 100),
    (155, 254, 101, 150),
    (255, 354, 151, 200),
    (355, 424, 201, 300),
    (425, 604, 301, 500),
]

# O3 AQI breakpoints (ppb, 8-hour average)
O3_BREAKPOINTS = [
    (0, 54, 0, 50),
    (55, 70, 51, 100),
    (71, 85, 101, 150),
    (86, 105, 151, 200),
    (106, 200, 201, 300),
]

AQI_LABELS = {
    (0, 50): "Good",
    (51, 100): "Moderate",
    (101, 150): "Unhealthy for Sensitive Groups",
    (151, 200): "Unhealthy",
    (201, 300): "Very Unhealthy",
    (301, 500): "Hazardous",
}


def _calculate_aqi_component(concentration: float, breakpoints: list) -> int:
    """Calculate AQI for a single pollutant using EPA breakpoint formula."""
    for c_low, c_high, i_low, i_high in breakpoints:
        if c_low <= concentration <= c_high:
            aqi = ((i_high - i_low) / (c_high - c_low)) * (concentration - c_low) + i_low
            return int(round(aqi))
    # Above highest breakpoint
    return 500


def _aqi_to_score(aqi: int) -> float:
    """Convert EPA AQI (0-500) to score (0.0-1.0, higher is better)."""
    if aqi <= 50:
        return 1.0
    elif aqi <= 100:
        return 0.8
    elif aqi <= 150:
        return 0.6
    elif aqi <= 200:
        return 0.4
    elif aqi <= 300:
        return 0.2
    else:
        return 0.0


def _get_aqi_label(aqi: int) -> str:
    """Get EPA category label for AQI value."""
    for (low, high), label in AQI_LABELS.items():
        if low <= aqi <= high:
            return label
    return "Hazardous"


def pedestrian_aqi_label(aqi: int) -> str:
    """
    Generate pedestrian-specific AQI warning.
    
    Walkers breathe 2-3x more air than sedentary people, so we shift
    warning thresholds one level more conservative.
    """
    if aqi <= 50:
        return "Good for walking"
    elif aqi <= 80:  # Shifted down from 100
        return "Acceptable for walking"
    elif aqi <= 120:  # Shifted down from 150
        return "Consider limiting walk duration"
    elif aqi <= 150:
        return "Sensitive groups should avoid extended walks"
    else:
        return "Unhealthy for walking - consider alternatives"


def _haversine_km(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    """Calculate distance between two points in kilometers."""
    R = 6371  # Earth's radius in km
    phi1, phi2 = math.radians(lat1), math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlam = math.radians(lng2 - lng1)
    a = math.sin(dphi / 2) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(dlam / 2) ** 2
    return R * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))


# ── OSM Micro-Environment Queries ──────────────────────────────────

async def _fetch_osm_context(lat: float, lng: float) -> dict:
    """
    Query OSM Overpass for micro-environment features near a point.
    Returns context that may affect local air quality.
    """
    from backend.config import OVERPASS_URL
    from backend.spatial_queries import fetch_aqi_context_postgis, should_use_postgis_for_point
    
    # Query in a 200m radius
    radius = 200
    query = f"""
    [out:json][timeout:5];
    (
      way["highway"="motorway"](around:{radius},{lat},{lng});
      way["highway"="trunk"](around:{radius},{lat},{lng});
      way["landuse"="industrial"](around:{radius},{lat},{lng});
      way["leisure"="park"](around:{radius},{lat},{lng});
      node["leisure"="park"](around:{radius},{lat},{lng});
      way["natural"="wood"](around:{radius},{lat},{lng});
      way["landuse"="forest"](around:{radius},{lat},{lng});
    );
    out count;
    """
    
    context = {
        "near_motorway": False,
        "near_industrial": False,
        "in_park_or_forest": False,
    }

    city = should_use_postgis_for_point(lat, lng)
    if city:
        return await fetch_aqi_context_postgis(city, lat, lng, radius_m=radius)

    try:
        track(APIProvider.OPENAQ, tier="system")
        async with httpx.AsyncClient() as client:
            resp = await client.post(
                OVERPASS_URL,
                data={"data": query},
                timeout=5,
            )
            if resp.status_code == 200:
                data = resp.json()
                tags = data.get("elements", [])
                
                # Parse counts from Overpass count output
                for elem in tags:
                    tags_dict = elem.get("tags", {})
                    if "highway" in tags_dict:
                        hw = tags_dict["highway"]
                        if hw in ("motorway", "trunk"):
                            context["near_motorway"] = True
                    if tags_dict.get("landuse") == "industrial":
                        context["near_industrial"] = True
                    if tags_dict.get("leisure") == "park" or \
                       tags_dict.get("natural") == "wood" or \
                       tags_dict.get("landuse") == "forest":
                        context["in_park_or_forest"] = True
    except Exception as e:
        logger.debug("OSM context fetch failed: %s", e)
    
    return context


def _apply_micro_environment_adjustment(aqi: int, context: dict) -> int:
    """
    Adjust interpolated AQI based on micro-environment context.
    
    - Near motorway: +10 AQI (vehicle emissions)
    - In park/forest with trees: -5 AQI (air filtration)
    - Near industrial area: +15 AQI (industrial emissions)
    """
    adjusted = aqi
    
    if context.get("near_motorway"):
        adjusted += 10
        logger.debug("AQI +10 for motorway proximity")
    
    if context.get("near_industrial"):
        adjusted += 15
        logger.debug("AQI +15 for industrial proximity")
    
    if context.get("in_park_or_forest"):
        adjusted -= 5
        logger.debug("AQI -5 for park/forest")
    
    # Clamp to valid AQI range
    return max(0, min(500, adjusted))


# ── OpenAQ v3 API Integration ──────────────────────────────────────

async def _fetch_openaq_stations(
    lat: float,
    lng: float,
    radius_m: int = DEFAULT_STATION_RADIUS_M,
) -> List[dict]:
    """
    Fetch nearby air quality monitoring stations from OpenAQ v3.
    
    Returns list of station data with latest measurements.
    """
    url = f"{OPENAQ_BASE_URL}/locations"
    params = {
        "coordinates": f"{lat},{lng}",
        "radius": radius_m,
        "limit": 10,
        "order_by": "distance",
    }
    
    try:
        async with httpx.AsyncClient() as client:
            resp = await client.get(url, params=params, timeout=15)
            
            if resp.status_code == 429:
                logger.warning("OpenAQ rate limit hit")
                return []
            
            resp.raise_for_status()
            data = resp.json()
            
            return data.get("results", [])
    except httpx.TimeoutException:
        logger.warning("OpenAQ request timed out")
        return []
    except Exception as e:
        logger.warning("OpenAQ fetch error: %s", e)
        return []


async def _fetch_station_measurements(location_id: int) -> dict:
    """Fetch latest measurements for a specific station."""
    url = f"{OPENAQ_BASE_URL}/locations/{location_id}/latest"
    
    try:
        track(APIProvider.OPENAQ, tier="system")
        async with httpx.AsyncClient() as client:
            resp = await client.get(url, timeout=10)
            resp.raise_for_status()
            data = resp.json()
            return data.get("results", [{}])[0] if data.get("results") else {}
    except Exception as e:
        logger.debug("Failed to fetch measurements for station %d: %s", location_id, e)
        return {}


def _extract_measurements(station: dict) -> Tuple[Optional[float], Optional[float], Optional[float], Optional[datetime]]:
    """
    Extract PM2.5, PM10, O3 from station data.
    
    Returns (pm25, pm10, o3, last_updated).
    """
    pm25 = None
    pm10 = None
    o3 = None
    last_updated = None
    
    # OpenAQ v3 structure: station has 'sensors' with 'parameter' and 'latest'
    sensors = station.get("sensors", [])
    
    for sensor in sensors:
        param = sensor.get("parameter", {})
        param_name = param.get("name", "").lower()
        latest = sensor.get("latest", {})
        value = latest.get("value")
        
        if value is None:
            continue
        
        # Track latest timestamp
        ts_str = latest.get("datetime", {}).get("utc")
        if ts_str:
            try:
                ts = datetime.fromisoformat(ts_str.replace("Z", "+00:00"))
                if last_updated is None or ts > last_updated:
                    last_updated = ts
            except ValueError:
                pass
        
        if param_name in ("pm25", "pm2.5"):
            pm25 = float(value)
        elif param_name == "pm10":
            pm10 = float(value)
        elif param_name in ("o3", "ozone"):
            o3 = float(value)
    
    return pm25, pm10, o3, last_updated


def _interpolate_aqi(
    target_lat: float,
    target_lng: float,
    stations: List[dict],
) -> Tuple[int, float, Optional[float], Optional[float], float, int, float]:
    """
    Interpolate AQI from multiple stations using inverse-distance weighting.
    
    Returns (aqi, pm25, pm10, o3, confidence, data_age_minutes, nearest_km).
    """
    valid_stations = []
    
    for station in stations:
        coords = station.get("coordinates", {})
        slat = coords.get("latitude")
        slng = coords.get("longitude")
        
        if slat is None or slng is None:
            continue
        
        pm25, pm10, o3, last_updated = _extract_measurements(station)
        
        if pm25 is None:
            # PM2.5 is required for AQI calculation
            continue
        
        dist_km = _haversine_km(target_lat, target_lng, slat, slng)
        
        # Calculate data age
        age_minutes = 60  # Default assumption
        if last_updated:
            age = datetime.now(timezone.utc) - last_updated
            age_minutes = int(age.total_seconds() / 60)
        
        valid_stations.append({
            "lat": slat,
            "lng": slng,
            "pm25": pm25,
            "pm10": pm10,
            "o3": o3,
            "dist_km": dist_km,
            "age_minutes": age_minutes,
        })
    
    if not valid_stations:
        return 0, 0.0, None, None, 0.0, 0, 0.0
    
    # Sort by distance
    valid_stations.sort(key=lambda s: s["dist_km"])
    nearest_km = valid_stations[0]["dist_km"]
    
    # If only one station, use it directly
    if len(valid_stations) == 1:
        s = valid_stations[0]
        aqi = _calculate_aqi_component(s["pm25"], PM25_BREAKPOINTS)
        # Confidence decreases with distance
        confidence = max(0.3, 1.0 - (s["dist_km"] / MAX_STATION_RADIUS_M) * 1.5)
        return aqi, s["pm25"], s["pm10"], s["o3"], confidence, s["age_minutes"], nearest_km
    
    # Inverse-distance weighting for multiple stations
    total_weight = 0.0
    weighted_pm25 = 0.0
    weighted_pm10 = 0.0
    weighted_o3 = 0.0
    pm10_count = 0
    o3_count = 0
    max_age = 0
    
    for s in valid_stations[:5]:  # Use at most 5 nearest stations
        # Avoid division by zero; use minimum distance of 0.1 km
        dist = max(s["dist_km"], 0.1)
        weight = 1.0 / (dist ** 2)  # Inverse square weighting
        
        total_weight += weight
        weighted_pm25 += s["pm25"] * weight
        
        if s["pm10"] is not None:
            weighted_pm10 += s["pm10"] * weight
            pm10_count += 1
        
        if s["o3"] is not None:
            weighted_o3 += s["o3"] * weight
            o3_count += 1
        
        max_age = max(max_age, s["age_minutes"])
    
    # Calculate weighted averages
    pm25 = weighted_pm25 / total_weight
    pm10 = (weighted_pm10 / total_weight) if pm10_count > 0 else None
    o3 = (weighted_o3 / total_weight) if o3_count > 0 else None
    
    # Calculate AQI (use max of available pollutants per EPA guidance)
    aqi_pm25 = _calculate_aqi_component(pm25, PM25_BREAKPOINTS)
    aqi = aqi_pm25
    
    if pm10 is not None:
        aqi_pm10 = _calculate_aqi_component(pm10, PM10_BREAKPOINTS)
        aqi = max(aqi, aqi_pm10)
    
    if o3 is not None:
        aqi_o3 = _calculate_aqi_component(o3, O3_BREAKPOINTS)
        aqi = max(aqi, aqi_o3)
    
    # Confidence based on station count and nearest distance
    station_factor = min(1.0, len(valid_stations) / 3)  # Max confidence at 3+ stations
    distance_factor = max(0.3, 1.0 - (nearest_km / MAX_STATION_RADIUS_M))
    confidence = station_factor * distance_factor
    
    return aqi, pm25, pm10, o3, confidence, max_age, nearest_km


# ── Main AQI Scorer Class ──────────────────────────────────────────

class AQIScorer:
    """Score air quality for locations and routes."""
    
    async def score_location(
        self,
        lat: float,
        lng: float,
        include_micro_env: bool = True,
    ) -> AQIEstimate:
        """
        Get AQI estimate for a specific location.
        
        Args:
            lat: Latitude
            lng: Longitude
            include_micro_env: Whether to apply OSM micro-environment adjustments
        
        Returns:
            AQIEstimate with AQI value, scores, and labels
        """
        cache_key = _cache_key(lat, lng)
        cached = _aqi_cache.get(cache_key)
        if cached is not None:
            track(APIProvider.CACHE_HIT, tier="system")
            return cached
        redis_cached = await async_get_json("aqi_scorer", cache_key)
        if isinstance(redis_cached, dict):
            try:
                estimate = AQIEstimate(**redis_cached)
                _aqi_cache[cache_key] = estimate
                track(APIProvider.CACHE_HIT, tier="system")
                return estimate
            except TypeError:
                pass
        
        # Fetch stations from OpenAQ
        stations = await _fetch_openaq_stations(lat, lng)
        
        if not stations:
            # Try wider radius
            stations = await _fetch_openaq_stations(lat, lng, radius_m=MAX_STATION_RADIUS_M)
        
        if not stations:
            # No stations found — return fallback
            logger.info("No AQI stations within %dkm of %.3f,%.3f", 
                       MAX_STATION_RADIUS_M / 1000, lat, lng)
            return self._fallback_estimate()
        
        # Interpolate AQI from stations
        aqi, pm25, pm10, o3, confidence, data_age, nearest_km = _interpolate_aqi(
            lat, lng, stations
        )
        
        if pm25 == 0.0 and confidence == 0.0:
            # No valid measurements found
            return self._fallback_estimate()
        
        # Apply micro-environment adjustments
        if include_micro_env:
            context = await _fetch_osm_context(lat, lng)
            aqi = _apply_micro_environment_adjustment(aqi, context)
        
        estimate = AQIEstimate(
            aqi=aqi,
            pm25=round(pm25, 1),
            pm10=round(pm10, 1) if pm10 is not None else None,
            o3=round(o3, 1) if o3 is not None else None,
            aqi_score=_aqi_to_score(aqi),
            aqi_label=_get_aqi_label(aqi),
            pedestrian_risk_label=pedestrian_aqi_label(aqi),
            confidence=round(confidence, 2),
            data_age_minutes=data_age,
            stations_used=len(stations),
            nearest_station_km=round(nearest_km, 1),
        )
        
        _aqi_cache[cache_key] = estimate
        await async_set_json("aqi_scorer", cache_key, estimate.__dict__, AQI_CACHE_TTL)
        return estimate
    
    def _fallback_estimate(self) -> AQIEstimate:
        """Return fallback estimate when no stations are available."""
        return AQIEstimate(
            aqi=55,  # Assume moderate
            pm25=15.0,  # Mid-moderate range
            pm10=None,
            o3=None,
            aqi_score=0.7,
            aqi_label="Moderate (estimated)",
            pedestrian_risk_label="Acceptable for walking (estimated)",
            confidence=0.3,
            data_age_minutes=0,
            stations_used=0,
            nearest_station_km=0.0,
        )
    
    async def score_route(
        self,
        route_coords: List[List[float]],
        sample_interval: int = 5,
    ) -> dict:
        """
        Score air quality along an entire route.
        
        Args:
            route_coords: List of [lng, lat] coordinates
            sample_interval: Sample every Nth point (reduces API calls)
        
        Returns:
            dict with avg_aqi, avg_score, warnings, and segment data
        """
        if not route_coords or len(route_coords) < 2:
            fallback = self._fallback_estimate()
            return {
                "avg_aqi": fallback.aqi,
                "avg_aqi_score": fallback.aqi_score,
                "aqi_label": fallback.aqi_label,
                "pedestrian_label": fallback.pedestrian_risk_label,
                "confidence": fallback.confidence,
                "warnings": ["No route coordinates provided"],
                "segments": [],
            }
        
        # Sample points along route
        sampled = route_coords[::sample_interval]
        if len(sampled) < 2:
            sampled = [route_coords[0], route_coords[-1]]
        
        # Get AQI at each sampled point
        estimates: List[AQIEstimate] = []
        for coord in sampled:
            lng, lat = coord[0], coord[1]
            estimate = await self.score_location(lat, lng, include_micro_env=True)
            estimates.append(estimate)
        
        if not estimates:
            fallback = self._fallback_estimate()
            return {
                "avg_aqi": fallback.aqi,
                "avg_aqi_score": fallback.aqi_score,
                "aqi_label": fallback.aqi_label,
                "pedestrian_label": fallback.pedestrian_risk_label,
                "confidence": fallback.confidence,
                "warnings": ["Could not fetch AQI data for route"],
                "segments": [],
            }
        
        # Calculate averages
        avg_aqi = sum(e.aqi for e in estimates) / len(estimates)
        avg_score = sum(e.aqi_score for e in estimates) / len(estimates)
        min_confidence = min(e.confidence for e in estimates)
        max_aqi = max(e.aqi for e in estimates)
        
        # Generate warnings
        warnings = []
        if max_aqi > 150:
            warnings.append(f"Route passes through area with AQI {max_aqi} (Unhealthy)")
        elif max_aqi > 100:
            warnings.append(f"Route has elevated AQI ({max_aqi}) in some segments")
        
        if min_confidence < 0.5:
            warnings.append("Limited air quality monitoring coverage along route")
        
        # Build segment data
        segments = []
        for i, (coord, est) in enumerate(zip(sampled, estimates)):
            segments.append({
                "lng": coord[0],
                "lat": coord[1],
                "aqi": est.aqi,
                "aqi_score": est.aqi_score,
                "label": est.aqi_label,
            })
        
        return {
            "avg_aqi": round(avg_aqi),
            "avg_aqi_score": round(avg_score, 2),
            "aqi_label": _get_aqi_label(round(avg_aqi)),
            "pedestrian_label": pedestrian_aqi_label(round(avg_aqi)),
            "confidence": round(min_confidence, 2),
            "warnings": warnings,
            "segments": segments,
            "max_aqi": max_aqi,
            "stations_checked": sum(e.stations_used for e in estimates),
        }


# ── Module-Level Scorer Instance ───────────────────────────────────
_scorer = AQIScorer()


async def score_location(lat: float, lng: float) -> AQIEstimate:
    """Convenience function for location scoring."""
    return await _scorer.score_location(lat, lng)


async def score_route(route_coords: List[List[float]]) -> dict:
    """Convenience function for route scoring."""
    return await _scorer.score_route(route_coords)
