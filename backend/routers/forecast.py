"""Daily walking forecast — hourly comfort scores for a location."""
import asyncio
import logging
from datetime import datetime
from statistics import median

import httpx
from cachetools import TTLCache
from fastapi import APIRouter, Query, Request

from backend.api_tracker import APIProvider, track
from backend.buildings import fetch_buildings_corridor
from backend.deps import limiter
from backend.google_environment import fetch_google_air_quality
from backend.redis_store import RedisBackedTTLCache
from backend.shadow import get_hourly_shade_forecast
from backend.trees import fetch_tree_canopy_corridor

router = APIRouter()
logger = logging.getLogger("brightmaps.forecast")

_forecast_cache: TTLCache = RedisBackedTTLCache(
    maxsize=200,
    ttl=1800,
    namespace="forecast",
)

_OPEN_METEO_URL = "https://api.open-meteo.com/v1/forecast"


# ── Helpers ────────────────────────────────────────────────────────

def _hour_label(h: int) -> str:
    if h == 0:
        return "12 AM"
    if h < 12:
        return f"{h} AM"
    if h == 12:
        return "12 PM"
    return f"{h - 12} PM"


def _comfort_score(temp_f: float, uv_index: float, precip_prob: int, cloud_cover: int, wind_mph: float) -> int:
    score = 100
    # Temperature penalty (ideal 65-78°F)
    if temp_f > 90:
        score -= 30
    elif temp_f > 82:
        score -= 18
    elif temp_f > 78:
        score -= 8
    elif temp_f < 30:
        score -= 35
    elif temp_f < 45:
        score -= 20
    elif temp_f < 55:
        score -= 8
    # UV penalty
    if uv_index >= 11:
        score -= 28
    elif uv_index >= 8:
        score -= 20
    elif uv_index >= 6:
        score -= 12
    elif uv_index >= 3:
        score -= 5
    # Rain penalty
    if precip_prob >= 70:
        score -= 30
    elif precip_prob >= 40:
        score -= 15
    elif precip_prob >= 20:
        score -= 5
    # Cloud cover: slight bonus (shade proxy)
    if 40 <= cloud_cover <= 75:
        score += 8
    elif cloud_cover > 75 and precip_prob < 20:
        score += 4
    # Wind penalty
    if wind_mph > 25:
        score -= 12
    elif wind_mph > 15:
        score -= 6
    return max(0, min(100, score))


def _comfort_label(score: int) -> str:
    if score >= 85:
        return "Excellent"
    if score >= 70:
        return "Good"
    if score >= 55:
        return "Fair"
    if score >= 35:
        return "Challenging"
    return "Poor"


def _shade_estimate(cloud_cover: int, hour: int) -> float:
    if hour < 6 or hour >= 20:
        return 0.9
    return round(0.2 + cloud_cover * 0.005, 2)


def _find_best_windows(hours: list[dict]) -> list[dict]:
    windows = []
    i = 0
    while i < len(hours):
        if hours[i]["comfort_score"] >= 65:
            j = i
            while j < len(hours) and hours[j]["comfort_score"] >= 65:
                j += 1
            if j - i >= 2:
                window_hours = hours[i:j]
                avg = int(sum(h["comfort_score"] for h in window_hours) / len(window_hours))
                start_h = hours[i]["hour"]
                end_h = hours[j - 1]["hour"]
                if start_h < 12:
                    label = "Morning window"
                elif start_h < 17:
                    label = "Afternoon window"
                else:
                    label = "Evening window"
                windows.append({
                    "from_hour": start_h,
                    "to_hour": end_h,
                    "avg_comfort": avg,
                    "label": label,
                    "from_label": _hour_label(start_h),
                    "to_label": _hour_label(end_h),
                })
            i = j
        else:
            i += 1
    return windows[:3]


def _weather_symbol(weather_code: int, hour: int) -> str:
    if weather_code in {0, 1}:
        return "sun.max.fill" if 6 <= hour < 19 else "moon.stars.fill"
    if weather_code in {2, 3}:
        return "cloud.sun.fill" if 6 <= hour < 19 else "cloud.moon.fill"
    if weather_code in {45, 48}:
        return "cloud.fog.fill"
    if weather_code in {51, 53, 55, 56, 57, 61, 63, 65, 66, 67, 80, 81, 82}:
        return "cloud.rain.fill"
    if weather_code in {71, 73, 75, 77, 85, 86}:
        return "cloud.snow.fill"
    if weather_code in {95, 96, 99}:
        return "cloud.bolt.rain.fill"
    return "cloud.sun.fill"


def _wind_direction_label(degrees: float | None) -> str:
    if degrees is None:
        return "Calm"
    directions = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
    index = int((degrees + 22.5) // 45) % 8
    return directions[index]


def _bounded(value: float, low: float = 0.0, high: float = 100.0) -> int:
    return int(max(low, min(high, round(value))))


def _mode_weighted_scores(
    *,
    temp_f: float,
    feels_f: float,
    humidity_pct: float,
    wind_mph: float,
    uv_index: int,
    aqi: int,
    pollen_count: int,
    shade_percent: float,
    precip_prob: int,
) -> dict[str, int]:
    heat_penalty = max(0.0, feels_f - 78.0) * 1.15 + max(0.0, feels_f - 92.0) * 1.8
    cold_penalty = max(0.0, 48.0 - temp_f) * 0.9
    humidity_penalty = max(0.0, humidity_pct - 62.0) * 0.18
    uv_penalty = max(0, uv_index - 2) * 2.8
    aqi_penalty = max(0, aqi - 50) * 0.22
    pollen_penalty = max(0, pollen_count - 2) * 5.5
    rain_penalty = precip_prob * 0.24
    shade_bonus = min(12.0, shade_percent * 0.12)
    low_shade_heat_penalty = max(0.0, 55.0 - shade_percent) * 0.12 if feels_f >= 84 else 0.0

    walk = (
        92.0
        - heat_penalty
        - cold_penalty
        - humidity_penalty
        - uv_penalty
        - aqi_penalty
        - pollen_penalty
        - rain_penalty
        - low_shade_heat_penalty
        + shade_bonus
    )

    bike_wind_penalty = max(0.0, wind_mph - 8.0) * 1.7 + max(0.0, wind_mph - 18.0) * 1.8
    bike = (
        92.0
        - heat_penalty * 0.72
        - cold_penalty * 0.65
        - humidity_penalty * 0.55
        - uv_penalty * 0.55
        - aqi_penalty
        - pollen_penalty * 0.65
        - rain_penalty * 0.9
        - bike_wind_penalty
        + shade_bonus * 0.45
    )

    return {"walk": _bounded(walk), "bike": _bounded(bike)}


def _forecast_summary(score: int) -> tuple[str, str]:
    if score >= 78:
        return "Good time to walk now", "Conditions are friendly, with enough comfort margin for an easy outing."
    if score >= 60:
        return "A manageable time to head out", "A few conditions need attention, but the route should still feel reasonable."
    return "Pick your timing carefully", "Comfort is limited right now, so a better window may feel noticeably easier."


def _window_summary(score: int, start_hour: int) -> str:
    if score >= 82:
        return "Best mix of shade, air, and temperature"
    if start_hour < 12:
        return "Cooler morning conditions"
    if start_hour >= 18:
        return "Evening temperatures ease up"
    return "Usable window with a few comfort tradeoffs"


def _derive_windows(hours: list[dict], mode: str = "walk") -> list[dict]:
    windows: list[dict] = []
    for threshold in (75, 65, 55):
        i = 0
        while i < len(hours):
            score = hours[i]["mode_scores"].get(mode, hours[i]["comfort_score"])
            if score < threshold:
                i += 1
                continue
            start = i
            while i + 1 < len(hours) and hours[i + 1]["mode_scores"].get(mode, hours[i + 1]["comfort_score"]) >= threshold:
                i += 1
            block = hours[start : i + 1]
            if len(block) >= 2:
                block_score = int(round(sum(h["mode_scores"].get(mode, h["comfort_score"]) for h in block) / len(block)))
                windows.append({
                    "start_hour": block[0]["hour"],
                    "end_hour": block[-1]["hour"] + 1,
                    "score": block_score,
                    "summary": _window_summary(block_score, block[0]["hour"]),
                })
            i += 1
        if windows:
            break

    if not windows:
        for hour in sorted(hours, key=lambda h: h["mode_scores"].get(mode, h["comfort_score"]), reverse=True)[:3]:
            score = hour["mode_scores"].get(mode, hour["comfort_score"])
            windows.append({
                "start_hour": hour["hour"],
                "end_hour": min(21, hour["hour"] + 1),
                "score": score,
                "summary": "Best short window available",
            })
    return sorted(windows, key=lambda w: w["score"], reverse=True)[:3]


def _active_alert(hours: list[dict]) -> str | None:
    if not hours:
        return None
    peak_feels = max(hours, key=lambda h: h["feels_like"])
    peak_uv = max(hours, key=lambda h: h["uv_index"])
    peak_aqi = max(hours, key=lambda h: h["aqi"])
    peak_pollen = max(hours, key=lambda h: h["pollen_count"])
    min_shade = min(hours, key=lambda h: h["shade_percent"])
    rainiest = max(hours, key=lambda h: h.get("precip_probability", 0))

    if peak_feels["feels_like"] >= 94:
        return (
            f"Heat advisory around {_hour_label(peak_feels['hour'])}. "
            f"Feels-like peaks at {round(peak_feels['feels_like'])}°F. "
            f"Route shade drops to {round(min_shade['shade_percent'])}%. Walk before noon or after 6 PM."
        )
    if rainiest.get("precip_probability", 0) >= 65:
        return f"Rain is likely near {_hour_label(rainiest['hour'])}. Pick a drier window or bring a jacket."
    if peak_uv["uv_index"] >= 8:
        return f"UV is high near {_hour_label(peak_uv['hour'])}. Choose shade or plan for earlier in the day."
    if peak_aqi["aqi"] > 100:
        return f"Air quality dips near {_hour_label(peak_aqi['hour'])}. A shorter or greener route may feel better."
    if peak_pollen["pollen_count"] >= 4:
        return f"Pollen is elevated today. If you're sensitive, the calmer windows will feel easier."
    return None


def _build_week(
    hourly_rows: list[dict],
    daily: dict,
) -> list[dict]:
    dates = daily.get("time", [])[:7]
    highs = daily.get("temperature_2m_max", [])[:7]
    lows = daily.get("temperature_2m_min", [])[:7]
    codes = daily.get("weathercode", [])[:7]
    week: list[dict] = []
    rows_by_day: dict[str, list[dict]] = {}
    for row in hourly_rows:
        time_value = row.get("time", "")
        day_key = time_value[:10]
        if 10 <= row.get("hour", 0) <= 18:
            rows_by_day.setdefault(day_key, []).append(row)

    for index, day in enumerate(dates):
        daytime = rows_by_day.get(day, [])
        if daytime:
            score = int(round(median(h["mode_scores"].get("walk", h["comfort_score"]) for h in daytime)))
        else:
            score = 65
        hi = float(highs[index]) if index < len(highs) and highs[index] is not None else 72.0
        lo = float(lows[index]) if index < len(lows) and lows[index] is not None else 58.0
        code = int(codes[index]) if index < len(codes) and codes[index] is not None else 1
        week.append({
            "date": day,
            "hi_temp": round(hi, 1),
            "lo_temp": round(lo, 1),
            "weather_symbol": _weather_symbol(code, 12),
            "median_comfort_score": score,
        })
    return week


def _normalize_lng_lat(coords: list) -> list[tuple[float, float]]:
    normalized: list[tuple[float, float]] = []
    for coord in coords:
        if not isinstance(coord, (list, tuple)) or len(coord) < 2:
            continue
        first = float(coord[0])
        second = float(coord[1])
        # Route caches normally store [lng, lat]. If a caller gives [lat, lng],
        # correct it before sending the route through the shade engine.
        if abs(first) <= 90 and abs(second) > 90:
            first, second = second, first
        normalized.append((first, second))
    return normalized


async def _route_coords_from_cache(route_id: str | None) -> list[tuple[float, float]]:
    if not route_id:
        return []
    try:
        from backend.routers.routing import _redis_backed_get, _route_envelope_cache

        payload = await _redis_backed_get(_route_envelope_cache, "route_envelopes", route_id)
    except Exception as exc:
        logger.debug("Route cache lookup failed for walking forecast %s: %s", route_id, exc)
        return []
    if not payload:
        return []

    ranked = payload.get("ranked_route") or {}
    entry = payload.get("entry") or {}
    coords = ranked.get("polyline") or entry.get("polyline") or entry.get("geometry") or []
    return _normalize_lng_lat(coords)


async def _route_shade_by_hour(route_id: str | None, day_key: str) -> dict[int, float]:
    coords = await _route_coords_from_cache(route_id)
    if len(coords) < 2:
        return {}

    lngs = [c[0] for c in coords]
    lats = [c[1] for c in coords]
    center_lat = sum(lats) / len(lats)
    center_lng = sum(lngs) / len(lngs)

    try:
        buildings, trees = await asyncio.wait_for(
            asyncio.gather(
                fetch_buildings_corridor([coords], buffer_m=120.0),
                fetch_tree_canopy_corridor([coords], buffer_m=120.0),
            ),
            # Route-specific shade improves the forecast but is not required
            # to render it; the cloud/solar estimate below is the fallback.
            # Keep slow GIS providers out of the first-load critical path.
            timeout=1.25,
        )
        forecast_date = datetime.fromisoformat(f"{day_key}T12:00:00+00:00")
        hourly = get_hourly_shade_forecast(
            coords,
            forecast_date,
            center_lat,
            center_lng,
            buildings,
            trees,
        )
    except Exception as exc:
        logger.warning("Route shade forecast fallback for %s: %s", route_id, exc)
        return {}

    return {
        int(row["hour"]): float(row["shade_pct"])
        for row in hourly
        if "hour" in row and "shade_pct" in row
    }


# ── Endpoint ───────────────────────────────────────────────────────

@router.get("/v1/forecast/walking")
@limiter.limit("30/minute")
async def walking_forecast_v1(
    request: Request,
    lat: float = Query(..., ge=-90, le=90),
    lng: float = Query(..., ge=-180, le=180),
    route_id: str | None = Query(default=None),
) -> dict:
    """Return the BrightMaps walking/biking forecast sheet payload."""
    cache_key = f"v1:{round(lat, 4)},{round(lng, 4)}:{route_id or 'none'}"
    if cache_key in _forecast_cache:
        track(APIProvider.CACHE_HIT, tier="system")
        return _forecast_cache[cache_key]

    params = {
        "latitude": lat,
        "longitude": lng,
        "hourly": (
            "temperature_2m,apparent_temperature,relative_humidity_2m,"
            "uv_index,precipitation_probability,cloudcover,wind_speed_10m,"
            "wind_direction_10m,weathercode"
        ),
        "daily": "temperature_2m_max,temperature_2m_min,weathercode",
        "temperature_unit": "fahrenheit",
        "wind_speed_unit": "mph",
        "forecast_days": 7,
        "timezone": "auto",
    }

    track(APIProvider.WEATHER, tier="system")
    track(APIProvider.UV_INDEX, tier="system")
    aqi_task = asyncio.create_task(fetch_google_air_quality(lat, lng))
    async with httpx.AsyncClient(timeout=10.0) as client:
        resp = await client.get(_OPEN_METEO_URL, params=params)
        resp.raise_for_status()
        data = resp.json()

    hourly = data.get("hourly", {})
    times = hourly.get("time", [])
    first_day = times[0][:10] if times else datetime.utcnow().date().isoformat()
    route_shade_result, google_aqi_result = await asyncio.gather(
        _route_shade_by_hour(route_id, first_day),
        asyncio.wait_for(aqi_task, timeout=1.5),
        return_exceptions=True,
    )
    route_shade_by_hour = (
        route_shade_result if isinstance(route_shade_result, dict) else {}
    )
    google_aqi = (
        google_aqi_result if isinstance(google_aqi_result, dict) else None
    )
    live_aqi = int(google_aqi["aqi"]) if google_aqi else 0

    def value(name: str, index: int, default: float = 0.0) -> float:
        values = hourly.get(name, [])
        if index >= len(values) or values[index] is None:
            return default
        return float(values[index])

    all_hour_rows: list[dict] = []
    today_hours: list[dict] = []
    for index, time_value in enumerate(times):
        try:
            hour = int(time_value[11:13])
        except (TypeError, ValueError, IndexError):
            hour = index % 24

        temp_f = value("temperature_2m", index, 70.0)
        feels_f = value("apparent_temperature", index, temp_f)
        humidity = value("relative_humidity_2m", index, 50.0)
        uv = int(round(value("uv_index", index, 0.0)))
        precip = int(round(value("precipitation_probability", index, 0.0)))
        cloud = int(round(value("cloudcover", index, 35.0)))
        wind = value("wind_speed_10m", index, 0.0)
        wind_degrees_values = hourly.get("wind_direction_10m", [])
        wind_degrees = (
            float(wind_degrees_values[index])
            if index < len(wind_degrees_values) and wind_degrees_values[index] is not None
            else None
        )
        weather_code = int(round(value("weathercode", index, 1.0)))

        # Route shade comes from pre-computed geometry in production. This endpoint
        # uses the cloud/solar proxy when no route-specific shade strip is available.
        shade_percent = route_shade_by_hour.get(
            hour,
            max(8.0, min(92.0, _shade_estimate(cloud, hour) * 100.0)),
        )
        aqi = live_aqi
        pollen_count = 2
        mode_scores = _mode_weighted_scores(
            temp_f=temp_f,
            feels_f=feels_f,
            humidity_pct=humidity,
            wind_mph=wind,
            uv_index=uv,
            aqi=aqi,
            pollen_count=pollen_count,
            shade_percent=shade_percent,
            precip_prob=precip,
        )
        row = {
            "time": time_value,
            "hour": hour,
            "temp": round(temp_f, 1),
            "feels_like": round(feels_f, 1),
            "humidity": round(humidity, 1),
            "wind_speed": round(wind, 1),
            "wind_direction": _wind_direction_label(wind_degrees),
            "uv_index": uv,
            "aqi": aqi,
            "pollen_count": pollen_count,
            "shade_percent": round(shade_percent, 1),
            "weather_symbol": _weather_symbol(weather_code, hour),
            "comfort_score": mode_scores["walk"],
            "mode_scores": mode_scores,
            "precip_probability": precip,
        }
        all_hour_rows.append(row)
        if time_value.startswith(first_day) and 6 <= hour <= 21:
            today_hours.append(row)

    if not today_hours:
        today_hours = all_hour_rows[:16]

    current_hour = datetime.now().hour
    current_row = next((h for h in today_hours if h["hour"] == current_hour), today_hours[0])
    headline, subline = _forecast_summary(current_row["comfort_score"])
    windows = _derive_windows(today_hours, mode="walk")
    week = _build_week(all_hour_rows, data.get("daily", {}))

    result = {
        "location_name": "Current area",
        "headline": headline,
        "subline": subline,
        "hours": today_hours,
        "windows": windows,
        "week": week,
        "active_alert": _active_alert(today_hours),
    }
    _forecast_cache[cache_key] = result
    return result


@router.get("/forecast/walking")
@limiter.limit("30/minute")
async def walking_forecast(
    request: Request,
    lat: float = Query(..., ge=-90, le=90),
    lng: float = Query(..., ge=-180, le=180),
) -> dict:
    """Return hourly walking comfort forecast for the given location (today)."""
    cache_key = f"{round(lat, 3)},{round(lng, 3)}"
    if cache_key in _forecast_cache:
        track(APIProvider.CACHE_HIT, tier="system")
        return _forecast_cache[cache_key]

    params = {
        "latitude": lat,
        "longitude": lng,
        "hourly": "temperature_2m,apparent_temperature,uv_index,precipitation_probability,cloudcover,wind_speed_10m,weathercode",
        "temperature_unit": "fahrenheit",
        "wind_speed_unit": "mph",
        "forecast_days": 1,
        "timezone": "auto",
    }

    track(APIProvider.WEATHER, tier="system")
    track(APIProvider.UV_INDEX, tier="system")
    async with httpx.AsyncClient(timeout=10.0) as client:
        resp = await client.get(_OPEN_METEO_URL, params=params)
        resp.raise_for_status()
        data = resp.json()

    hourly = data["hourly"]
    times = hourly["time"]
    temps = hourly["temperature_2m"]
    feels = hourly["apparent_temperature"]
    uvs = hourly["uv_index"]
    precips = hourly["precipitation_probability"]
    clouds = hourly["cloudcover"]
    winds = hourly["wind_speed_10m"]
    wcodes = hourly["weathercode"]

    hours_list = []
    for i in range(24):
        h = i  # index 0–23 matches hour 0–23 for single forecast day
        # Parse actual hour from time string (e.g. "2026-04-17T06:00")
        time_str = times[i] if i < len(times) else f"T{i:02d}:00"
        try:
            h = int(time_str[11:13])
        except (IndexError, ValueError):
            h = i

        temp_f = float(temps[i]) if temps[i] is not None else 70.0
        feels_f = float(feels[i]) if feels[i] is not None else temp_f
        uv = float(uvs[i]) if uvs[i] is not None else 0.0
        precip = int(precips[i]) if precips[i] is not None else 0
        cloud = int(clouds[i]) if clouds[i] is not None else 0
        wind = float(winds[i]) if winds[i] is not None else 0.0
        wcode = int(wcodes[i]) if wcodes[i] is not None else 0

        score = _comfort_score(temp_f, uv, precip, cloud, wind)
        hours_list.append({
            "time": time_str,
            "hour": h,
            "hour_label": _hour_label(h),
            "temp_f": round(temp_f, 1),
            "feels_like_f": round(feels_f, 1),
            "uv_index": round(uv, 1),
            "precip_prob": precip,
            "cloud_cover": cloud,
            "wind_mph": round(wind, 1),
            "weather_code": wcode,
            "comfort_score": score,
            "comfort_label": _comfort_label(score),
            "shade_estimate": _shade_estimate(cloud, h),
        })

    best_windows = _find_best_windows(hours_list)

    scores = [h["comfort_score"] for h in hours_list]
    avg_score = int(sum(scores) / len(scores))
    best_hour_idx = scores.index(max(scores))
    worst_hour_idx = scores.index(min(scores))

    result = {
        "generated_at": datetime.utcnow().isoformat(),
        "location": {"lat": lat, "lng": lng},
        "hours": hours_list,
        "best_windows": best_windows,
        "day_summary": {
            "overall_comfort": _comfort_label(avg_score),
            "best_hour": hours_list[best_hour_idx]["hour"],
            "best_comfort": max(scores),
            "worst_hour": hours_list[worst_hour_idx]["hour"],
            "max_temp_f": max(h["temp_f"] for h in hours_list),
            "max_uv": max(h["uv_index"] for h in hours_list),
            "any_rain": any(h["precip_prob"] > 40 for h in hours_list),
            "sunrise_hour": 6,
            "sunset_hour": 20,
        },
    }

    _forecast_cache[cache_key] = result
    return result
