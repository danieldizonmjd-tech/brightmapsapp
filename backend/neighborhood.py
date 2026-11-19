"""Neighborhood intelligence — Census ACS demographics, Walk Score, POI density."""
import asyncio
import logging
import math
import os
from collections import Counter
from typing import Optional

import httpx
from cachetools import TTLCache

from backend.bike_infra import fetch_bike_infrastructure
from backend.config import OVERPASS_URL
from backend.spatial_queries import count_pois_postgis, should_use_postgis_for_point
from backend.places_service import fetch_places_nearby
from backend.safety import fetch_crime_incidents
from backend.transit import (
    fetch_marta_train_arrivals,
    fetch_transit_nearby,
    marta_realtime_configured,
)
from backend.redis_store import RedisBackedTTLCache

logger = logging.getLogger("brightmaps.neighborhood")

# ── Configuration ──────────────────────────────────────────────────

CENSUS_BASE = "https://api.census.gov/data/2022/acs/acs5"
CENSUS_API_KEY = os.getenv("CENSUS_API_KEY", "")

# Census variable codes (ACS 5-Year)
CENSUS_VARS = {
    # Demographics
    "B01003_001E": "total_population",
    "B01002_001E": "median_age",
    "B19013_001E": "median_household_income",
    "B25077_001E": "median_home_value",
    "B25064_001E": "median_gross_rent",
    # Education (bachelor's+)
    "B15003_022E": "edu_bachelors",
    "B15003_023E": "edu_masters",
    "B15003_024E": "edu_professional",
    "B15003_025E": "edu_doctorate",
    "B15003_001E": "edu_total",
    # Housing tenure
    "B25003_001E": "housing_total",
    "B25003_002E": "housing_owner",
    "B25003_003E": "housing_renter",
    # Vacancy
    "B25002_001E": "units_total",
    "B25002_003E": "units_vacant",
    # Commute mode
    "B08301_001E": "commute_total",
    "B08301_003E": "commute_drove",
    "B08301_010E": "commute_transit",
    "B08301_018E": "commute_bike",
    "B08301_019E": "commute_walk",
    "B08301_021E": "commute_wfh",
    # Employment
    "B23025_003E": "labor_force",
    "B23025_005E": "unemployed",
    # Vehicles
    "B25044_001E": "vehicle_hh_total",
    "B25044_003E": "vehicle_hh_none",
}

_CENSUS_VAR_LIST = ",".join(CENSUS_VARS.keys())

# ── Caches ─────────────────────────────────────────────────────────

_census_cache: TTLCache = RedisBackedTTLCache(
    maxsize=500,
    ttl=86400,
    namespace="neighborhood_census",
)  # 24h
_walkscore_cache: TTLCache = RedisBackedTTLCache(
    maxsize=500,
    ttl=86400,
    namespace="neighborhood_walkscore",
)
_poi_density_cache: TTLCache = RedisBackedTTLCache(
    maxsize=200,
    ttl=3600,
    namespace="neighborhood_poi_density",
)
_local_vibe_cache: TTLCache = RedisBackedTTLCache(
    maxsize=240,
    ttl=600,
    namespace="neighborhood_local_vibe",
)
_local_vibe_spots_cache: TTLCache = RedisBackedTTLCache(
    maxsize=240,
    ttl=900,
    namespace="neighborhood_local_vibe_spots",
)

_ATLANTA_SERVICE_BOUNDS = {
    "south": 33.35,
    "west": -84.75,
    "north": 34.15,
    "east": -83.95,
}

_POI_LABELS = {
    "restaurant": "Restaurants",
    "cafe": "Cafes",
    "park": "Parks",
    "pharmacy": "Pharmacies",
    "grocery_or_supermarket": "Groceries",
    "transit_station": "Transit",
    "gym": "Fitness",
    "library": "Libraries",
    "school": "Schools",
    "hospital": "Hospitals",
}

_BIKE_INFRA_WEIGHTS = {
    "protected_lane": 18.0,
    "bike_trail": 16.0,
    "bike_lane": 12.0,
    "bike_path": 10.0,
    "shared_path": 7.0,
    "shared_lane": 4.5,
}

_LOCAL_VIBE_SPOT_CATEGORIES = (
    {
        "key": "coffee",
        "label": "Coffee",
        "eyebrow": "Slow starts and quick resets",
        "place_type": "cafe",
        "radius_m": 1600,
        "keyword": "coffee espresso roaster",
    },
    {
        "key": "restaurants",
        "label": "Restaurants",
        "eyebrow": "Dinner plans and easy lunches",
        "place_type": "restaurant",
        "radius_m": 1900,
        "keyword": "restaurant lunch dinner",
    },
    {
        "key": "grocery",
        "label": "Grocery",
        "eyebrow": "Useful everyday anchors",
        "place_type": "grocery_or_supermarket",
        "radius_m": 2200,
        "keyword": "",
    },
    {
        "key": "parks",
        "label": "Parks",
        "eyebrow": "Green breathing room",
        "place_type": "park",
        "radius_m": 2500,
        "keyword": "park greenspace",
    },
    {
        "key": "nature",
        "label": "Nature",
        "eyebrow": "Trail-ish escapes and quiet edges",
        "place_type": "park",
        "radius_m": 3600,
        "keyword": "nature preserve trail botanical arboretum",
    },
    {
        "key": "shopping",
        "label": "Shopping",
        "eyebrow": "Boutiques, errands, and browse time",
        "place_type": "shopping_mall",
        "radius_m": 2600,
        "keyword": "shopping market boutique",
    },
    {
        "key": "library",
        "label": "Library",
        "eyebrow": "Quiet public space",
        "place_type": "library",
        "radius_m": 3000,
        "keyword": "",
    },
    {
        "key": "bakery",
        "label": "Bakery",
        "eyebrow": "Pastry detours worth the walk",
        "place_type": "bakery",
        "radius_m": 1800,
        "keyword": "",
    },
)


def _clip(value: float, low: float = 0.0, high: float = 100.0) -> float:
    try:
        numeric = float(value)
    except (TypeError, ValueError):
        return low
    if math.isnan(numeric):
        return low
    return max(low, min(high, numeric))


def _bbox_for_radius(lat: float, lng: float, radius_m: float = 900.0) -> tuple[float, float, float, float]:
    lat_delta = radius_m / 111_320.0
    lng_scale = max(0.2, math.cos(math.radians(lat)))
    lng_delta = radius_m / (111_320.0 * lng_scale)
    return lat - lat_delta, lng - lng_delta, lat + lat_delta, lng + lng_delta


def _in_atlanta_service_area(lat: float, lng: float) -> bool:
    return (
        _ATLANTA_SERVICE_BOUNDS["south"] <= lat <= _ATLANTA_SERVICE_BOUNDS["north"]
        and _ATLANTA_SERVICE_BOUNDS["west"] <= lng <= _ATLANTA_SERVICE_BOUNDS["east"]
    )


def _parse_wait_minutes(waiting_time: str | None) -> int:
    raw = str(waiting_time or "").strip().upper()
    if not raw:
        return 999
    if "ARR" in raw or "BRD" in raw or "BOARD" in raw:
        return 0
    digits = "".join(ch for ch in raw if ch.isdigit())
    return int(digits) if digits else 999


def _top_poi_categories(categories: dict, limit: int = 4) -> list[dict]:
    ranked = sorted(
        (
            (key, int(value or 0))
            for key, value in (categories or {}).items()
            if int(value or 0) > 0
        ),
        key=lambda item: item[1],
        reverse=True,
    )
    return [
        {
            "key": key,
            "label": _POI_LABELS.get(key, key.replace("_", " ").title()),
            "count": count,
        }
        for key, count in ranked[:limit]
    ]


def _density_label(total: int) -> str:
    if total >= 55:
        return "High-energy amenity mix"
    if total >= 28:
        return "Lively daily essentials"
    if total >= 14:
        return "Moderate neighborhood mix"
    return "Quieter local fabric"


def _bike_score_label(score: float) -> str:
    if score >= 80:
        return "Excellent bike support"
    if score >= 65:
        return "Strong bike support"
    if score >= 45:
        return "Mixed bike support"
    return "Emerging bike support"


def _safety_band(score: float) -> str:
    if score >= 82:
        return "Calmer right now"
    if score >= 65:
        return "Generally steady"
    if score >= 45:
        return "Mixed safety pressure"
    return "Use extra caution"


def _walkability_band(score: float) -> str:
    if score >= 88:
        return "Highly walkable"
    if score >= 72:
        return "Walkable"
    if score >= 55:
        return "Mixed walkability"
    return "Spread out"


def _energy_band(score: float) -> str:
    if score >= 80:
        return "Lively"
    if score >= 62:
        return "Active"
    if score >= 46:
        return "Steady"
    return "Quiet-leaning"


def _transit_band(stop_count: int, live_count: int) -> str:
    if live_count > 0:
        return "Rail nearby"
    if stop_count >= 4:
        return "Transit supportive"
    if stop_count >= 1:
        return "Some transit"
    return "Transit light"


def _spot_prompt(categories: list[dict]) -> str:
    labels = [category["label"].lower() for category in categories if category.get("items")]
    if not labels:
        return "Spot coverage is still thin here, so BrightMaps is leaning on the area read first."
    if len(labels) == 1:
        return f"If you only make one stop, start with {labels[0]}."
    if len(labels) == 2:
        return f"This area plays nicely as a {labels[0]} + {labels[1]} loop."
    return f"A {labels[0]}, {labels[1]}, and {labels[2]} run is the easiest way to enjoy this pocket."


def _distance_label(distance_m: int | None) -> str:
    if distance_m is None:
        return "within the area"
    if distance_m <= 350:
        return "a very short walk away"
    if distance_m <= 900:
        return "an easy walk away"
    if distance_m <= 1800:
        return "worth a longer stroll"
    return "better as a short hop"


def _price_label(price_level: int | None) -> str | None:
    if price_level is None:
        return None
    if price_level <= 0:
        return None
    return "$" * int(price_level)


def _rank_recommended_place(place: dict) -> float:
    rating = float(place.get("rating") or 0)
    reviews = int(place.get("user_ratings_total") or 0)
    distance_m = int(place.get("distance_m") or 9999)
    open_bonus = 3.8 if place.get("is_open") is True else 0.0
    return round((rating * 20.0) + min(reviews, 500) * 0.045 + open_bonus - min(distance_m, 3200) / 260.0, 2)


def _spot_note(category_key: str, place: dict) -> str:
    open_now = place.get("is_open") is True
    close_read = _distance_label(place.get("distance_m"))
    if category_key == "coffee":
        return f"Good for a caffeine reset and laptop hour, {close_read}." if open_now else f"A strong coffee detour, {close_read}."
    if category_key == "restaurants":
        return f"A reliable stop for a meal on foot, {close_read}."
    if category_key == "grocery":
        return f"Useful for real-life errands instead of destination-only wandering, {close_read}."
    if category_key == "parks":
        return f"Easy green-space relief when you need a breather, {close_read}."
    if category_key == "nature":
        return f"One of the more scenic outdoor resets nearby, {close_read}."
    if category_key == "shopping":
        return f"Works for browse time and practical pickups, {close_read}."
    if category_key == "library":
        return f"A calmer public-space option, {close_read}."
    if category_key == "bakery":
        return f"Best used as a pastry break or light treat, {close_read}."
    return f"Worth checking out, {close_read}."


def _pills_for_snapshot(
    walk: float,
    energy_score: float,
    safety: dict,
    stop_count: int,
    live_count: int,
    top_poi: list[dict],
) -> list[str]:
    pills = [_walkability_band(walk), _energy_band(energy_score), _transit_band(stop_count, live_count)]
    safety_score = safety.get("score")
    if safety_score is None:
        pills.append("Safety coverage limited")
    elif float(safety_score) >= 78:
        pills.append("Calmer feel")
    elif float(safety_score) >= 60:
        pills.append("Normal city awareness")
    elif float(safety_score) >= 45:
        pills.append("Watch busier blocks")
    else:
        pills.append("Higher crime pressure")

    if top_poi:
        lead = top_poi[0]["label"]
        pills.append(f"{lead}-rich")

    deduped = []
    seen = set()
    for pill in pills:
        if pill in seen:
            continue
        seen.add(pill)
        deduped.append(pill)
    return deduped[:5]


def _build_best_for(
    walk: float,
    top_poi: list[dict],
    park_count: int,
    transit_stops: list[dict],
    live_arrivals: list[dict],
    bike_score: float,
) -> list[str]:
    ideas = []
    lead_category = top_poi[0]["key"] if top_poi else None
    if walk >= 72:
        ideas.append("errands on foot")
    if lead_category in {"cafe", "restaurant"}:
        ideas.append("coffee-to-dinner wandering")
    if lead_category == "grocery_or_supermarket":
        ideas.append("practical neighborhood runs")
    if park_count >= 2:
        ideas.append("park breaks between stops")
    if live_arrivals or len(transit_stops) >= 4:
        ideas.append("car-light day plans")
    if bike_score >= 68:
        ideas.append("bike-and-walk combos")
    if not ideas:
        ideas.append("destination walks more than all-day roaming")
    return ideas[:4]


def _build_watch_fors(walk: float, safety: dict, transit_stops: list[dict], poi_total: int) -> list[str]:
    notes = []
    safety_score = safety.get("score")
    if safety_score is None:
        notes.append("Live crime comparisons do not cover this area yet.")
    elif float(safety_score) < 50:
        notes.append("Quieter blocks after dark deserve extra caution here.")
    elif float(safety_score) < 65:
        notes.append("Stick with brighter, busier edges if you are walking late.")

    if walk < 60:
        notes.append("Stops feel more spread out than they first appear.")
    if len(transit_stops) == 0:
        notes.append("Transit does not do much of the lifting here.")
    if poi_total < 12:
        notes.append("The best stops are more scattered than clustered.")
    return notes[:3]


def _snapshot_story(
    walk: float,
    energy_score: float,
    top_poi: list[dict],
    transit_stops: list[dict],
    live_arrivals: list[dict],
) -> str:
    lead = top_poi[0]["label"].lower() if top_poi else "everyday spots"
    if walk >= 80 and energy_score >= 72:
        return f"This pocket feels made for short, layered walks, with {lead} close enough to string together naturally."
    if walk >= 70:
        return f"This area is genuinely walkable for daily life, and {lead} help keep the street rhythm active."
    if energy_score >= 68:
        return f"This area has enough activity to stay interesting, but you will feel the gaps between anchors more than in the urban core."
    if live_arrivals or transit_stops:
        return "This area works best as a practical stop-and-go pocket rather than an all-afternoon wandering district."
    return "This area feels quieter and more destination-based than roam-first."


def _walkability_story(walk: float, poi_total: int, top_poi: list[dict]) -> str:
    lead = top_poi[0]["label"].lower() if top_poi else "daily essentials"
    if walk >= 88:
        return f"You can comfortably stack coffee, meals, and errands on foot here; {lead} are tightly packed."
    if walk >= 72:
        return f"This area is walkable in the real-life sense: the main needs are nearby, even if not every block feels equally rich."
    if walk >= 55:
        return f"Walking works here, but it is more anchor-to-anchor than seamless wandering. The strongest draw is {lead}."
    return "Walking can still be pleasant here, but plan around specific stops instead of expecting a dense sidewalk ecosystem."


def _transit_story(transit_stops: list[dict], live_arrivals: list[dict], transit_pct: float) -> str:
    if live_arrivals:
        return f"Transit is part of the rhythm here: BrightMaps matched {len(live_arrivals)} live rail departures nearby."
    if len(transit_stops) >= 4 or transit_pct >= 10:
        return "Transit is supportive here, even if it does not dominate the whole experience."
    if transit_stops:
        return "There is some transit nearby, but walking is still doing most of the work."
    return "Transit is not the headline here, so this area reads more local and self-contained."


def _safety_story(safety: dict) -> str:
    if safety.get("score") is None:
        return "BrightMaps does not have live crime comparisons for this area yet, so this read leans on mobility and land-use signals instead."

    safety_score = float(safety.get("score") or 0)
    if safety_score >= 78:
        return "This area currently looks calmer than the busier Atlanta core, though normal city awareness still matters after dark."
    if safety_score >= 60:
        return "This area feels generally steady right now, without one strong danger signal overpowering the rest of the experience."
    if safety_score >= 45:
        return "This area has above-average crime pressure in the current Atlanta snapshot, so brighter blocks are the smarter bet."
    return "Crime pressure reads high in the current Atlanta snapshot. I would treat this as more move-through than linger-after-dark."


def _compose_narrative(
    walk: float,
    poi_total: int,
    top_poi: list[dict],
    transit_stops: list[dict],
    live_arrivals: list[dict],
    safety: dict,
    park_count: int,
    bike_score: float,
    energy_score: float,
    transit_pct: float,
) -> dict:
    return {
        "snapshot": _snapshot_story(walk, energy_score, top_poi, transit_stops, live_arrivals),
        "walkability": _walkability_story(walk, poi_total, top_poi),
        "transit": _transit_story(transit_stops, live_arrivals, transit_pct),
        "safety": _safety_story(safety),
        "best_for": _build_best_for(walk, top_poi, park_count, transit_stops, live_arrivals, bike_score),
        "watch_fors": _build_watch_fors(walk, safety, transit_stops, poi_total),
    }


def _build_bike_snapshot(census: dict, walkscore: dict, bike_geojson: dict | None) -> dict:
    counts: Counter = Counter()
    for feature in (bike_geojson or {}).get("features", []):
        props = feature.get("properties", {})
        infra_type = props.get("infra_type")
        if infra_type:
            counts[infra_type] += 1

    weighted_presence = _clip(
        sum(count * _BIKE_INFRA_WEIGHTS.get(kind, 4.0) for kind, count in counts.items())
    )
    commute_bike_pct = float(census.get("commute", {}).get("bike_pct") or 0)
    walk = float(walkscore.get("walk_score", 0))
    score = round(_clip((walk * 0.22) + (commute_bike_pct * 4.6) + (weighted_presence * 0.58)), 1)

    return {
        "score": score,
        "label": _bike_score_label(score),
        "commute_bike_pct": round(commute_bike_pct, 1),
        "feature_count": int(sum(counts.values())),
        "weighted_presence": round(weighted_presence, 1),
        "infrastructure": dict(counts),
    }


def _build_safety_snapshot(incidents: list[dict] | None, covered: bool) -> dict:
    if not covered:
        return {
            "available": False,
            "score": None,
            "band": "Limited coverage",
            "incident_count": None,
            "severity": {},
            "note": "BrightMaps' live incident feed is Atlanta-only right now.",
        }

    counts: Counter = Counter(inc.get("severity", "low") for inc in (incidents or []))
    weighted = (counts.get("high", 0) * 3.0) + (counts.get("medium", 0) * 1.5) + (counts.get("low", 0) * 0.5)
    score = round(_clip(100.0 - min(78.0, weighted * 4.0)), 1)

    note = (
        "The Atlanta incident snapshot returned no nearby issues in this view."
        if not incidents
        else f"{len(incidents)} recent Atlanta incidents appeared in this local snapshot."
    )

    return {
        "available": True,
        "score": score,
        "band": _safety_band(score),
        "incident_count": len(incidents or []),
        "severity": {
            "high": counts.get("high", 0),
            "medium": counts.get("medium", 0),
            "low": counts.get("low", 0),
        },
        "note": note,
    }


def _match_live_arrivals(stops: list[dict], arrivals: list[dict]) -> list[dict]:
    rail_stops = []
    for stop in stops:
        if "rail" not in str(stop.get("type", "")):
            continue
        normalized = str(stop.get("name", "")).upper().replace(" STATION", "").strip()
        if normalized:
            rail_stops.append((normalized, stop))

    if not rail_stops or not arrivals:
        return []

    matched = []
    seen = set()
    for arrival in arrivals:
        station = str(arrival.get("STATION") or "").upper().replace(" STATION", "").strip()
        if not station:
            continue
        stop_match = next(
            (stop for normalized, stop in rail_stops if station in normalized or normalized in station),
            None,
        )
        if stop_match is None:
            continue

        line = str(arrival.get("LINE") or "").upper()
        direction = str(arrival.get("DIRECTION") or "").title()
        wait_text = str(arrival.get("WAITING_TIME") or "Soon")
        key = (station, line, direction, wait_text)
        if key in seen:
            continue
        seen.add(key)

        matched.append({
            "station": stop_match.get("name") or station.title(),
            "line": line or "Rail",
            "direction": direction,
            "wait_text": wait_text,
            "wait_minutes": _parse_wait_minutes(wait_text),
            "destination": str(arrival.get("DESTINATION") or "").title(),
            "distance_m": stop_match.get("distance_m"),
        })

    matched.sort(key=lambda item: (item["wait_minutes"], item.get("distance_m") or 9999))
    return matched[:6]


async def _await_default(task, default, label: str):
    if task is None:
        return default
    try:
        return await task
    except Exception as exc:
        logger.warning("Local Vibe %s fetch failed: %s", label, exc)
        return default


async def fetch_local_vibe_spots(lat: float, lng: float) -> dict:
    """Curated nearby places for the Local Vibe sheet."""
    cache_key = f"local-vibe-spots:{round(lat, 4)},{round(lng, 4)}"
    cached = _local_vibe_spots_cache.get(cache_key)
    if cached is not None:
        return cached

    tasks = {
        category["key"]: asyncio.create_task(
            fetch_places_nearby(
                lat,
                lng,
                radius=category["radius_m"],
                place_type=category["place_type"],
                keyword=category["keyword"],
                max_results=12,
            )
        )
        for category in _LOCAL_VIBE_SPOT_CATEGORIES
    }

    categories = []
    flattened = []
    for category in _LOCAL_VIBE_SPOT_CATEGORIES:
        raw_places = await _await_default(tasks.get(category["key"]), [], f"{category['key']} places")
        unique_places = []
        seen_place_ids = set()
        for place in raw_places:
            place_id = place.get("place_id")
            if not place_id or place_id in seen_place_ids:
                continue
            seen_place_ids.add(place_id)
            unique_places.append(place)

        ranked_items = []
        for place in unique_places:
            score = _rank_recommended_place(place)
            ranked_items.append({
                "place_id": place.get("place_id"),
                "name": place.get("name"),
                "rating": place.get("rating"),
                "user_ratings_total": place.get("user_ratings_total", 0),
                "vicinity": place.get("vicinity"),
                "lat": place.get("lat"),
                "lng": place.get("lng"),
                "distance_m": place.get("distance_m"),
                "distance_label": _distance_label(place.get("distance_m")),
                "is_open": place.get("is_open"),
                "price_level": place.get("price_level"),
                "price_label": _price_label(place.get("price_level")),
                "category_key": category["key"],
                "category_label": category["label"],
                "note": _spot_note(category["key"], place),
                "rank_score": score,
            })

        ranked_items.sort(
            key=lambda item: (
                -float(item.get("rank_score") or 0),
                -(float(item.get("rating") or 0)),
                -(int(item.get("user_ratings_total") or 0)),
                int(item.get("distance_m") or 999999),
            )
        )
        top_items = ranked_items[:4]
        if not top_items:
            continue

        category_payload = {
            "key": category["key"],
            "label": category["label"],
            "eyebrow": category["eyebrow"],
            "items": top_items,
        }
        categories.append(category_payload)
        flattened.extend(top_items[:2])

    featured = []
    seen_featured = set()
    for item in sorted(flattened, key=lambda place: (-float(place.get("rank_score") or 0), int(place.get("distance_m") or 999999))):
        place_id = item.get("place_id")
        if not place_id or place_id in seen_featured:
            continue
        seen_featured.add(place_id)
        featured.append(item)
        if len(featured) >= 5:
            break

    result = {
        "prompt": _spot_prompt(categories),
        "categories": categories,
        "featured": featured,
    }
    _local_vibe_spots_cache[cache_key] = result
    return result


async def fetch_local_vibe_snapshot(lat: float, lng: float) -> dict:
    """Aggregate BrightMaps and legacy Insite signals into one area snapshot."""
    cache_key = f"local-vibe:{round(lat, 4)},{round(lng, 4)}"
    cached = _local_vibe_cache.get(cache_key)
    if cached is not None:
        return cached

    south, west, north, east = _bbox_for_radius(lat, lng, 900.0)
    in_atlanta_service_area = _in_atlanta_service_area(lat, lng)

    zcta_task = asyncio.create_task(get_zcta_for_coords(lat, lng))
    walkscore_task = asyncio.create_task(fetch_walkscore(lat, lng))
    poi_task = asyncio.create_task(fetch_poi_density(lat, lng, 700))
    transit_task = asyncio.create_task(fetch_transit_nearby(lat, lng, 1400))
    bike_task = asyncio.create_task(fetch_bike_infrastructure(south, west, north, east))
    safety_task = (
        asyncio.create_task(fetch_crime_incidents(south, west, north, east))
        if in_atlanta_service_area
        else None
    )
    marta_task = (
        asyncio.create_task(fetch_marta_train_arrivals())
        if in_atlanta_service_area and marta_realtime_configured()
        else None
    )

    zcta = await _await_default(zcta_task, None, "zcta")
    census_task = asyncio.create_task(fetch_census_by_zcta(zcta)) if zcta else None

    walkscore, poi, transit, bike_geojson = await asyncio.gather(
        _await_default(walkscore_task, {"walk_score": 0, "description": "N/A", "poi_counts": {}}, "walkscore"),
        _await_default(poi_task, {"total": 0, "categories": {}}, "poi density"),
        _await_default(transit_task, {"stops": []}, "transit nearby"),
        _await_default(bike_task, {"type": "FeatureCollection", "features": []}, "bike infrastructure"),
    )
    census = await _await_default(census_task, {}, "census") if census_task else {}
    incidents = await _await_default(safety_task, [], "safety snapshot") if safety_task else None
    marta_arrivals = await _await_default(marta_task, [], "MARTA realtime") if marta_task else []

    vibe = compute_neighborhood_vibe(census, walkscore)
    bike = _build_bike_snapshot(census, walkscore, bike_geojson)
    safety = _build_safety_snapshot(incidents, in_atlanta_service_area)

    commute = census.get("commute", {})
    housing = census.get("housing", {})
    vehicles = census.get("vehicles", {})
    poi_categories = poi.get("categories", {})
    top_poi = _top_poi_categories(poi_categories)
    poi_total = int(poi.get("total", 0) or 0)
    transit_stops = (transit or {}).get("stops", [])
    live_arrivals = _match_live_arrivals(transit_stops, marta_arrivals or [])
    walk = float(walkscore.get("walk_score", 0))
    transit_pct = float(commute.get("transit_pct", 0))
    walk_pct = float(commute.get("walk_pct", 0))
    no_car_pct = float(vehicles.get("no_vehicle_pct", 0))
    pulse = float(vibe.get("pulse_score", 50))
    park_count = int((poi_categories or {}).get("park", 0) or 0)

    movement_score = round(
        _clip((walk * 0.5) + (transit_pct * 1.25) + (walk_pct * 1.05) + (no_car_pct * 1.1) + min(18.0, len(transit_stops) * 2.2)),
        1,
    )
    energy_score = round(
        _clip((pulse * 0.58) + min(32.0, poi_total * 1.35) + min(12.0, len(live_arrivals) * 2.8)),
        1,
    )
    if safety.get("score") is not None:
        comfort_score = round(
            _clip((walk * 0.38) + (float(safety["score"]) * 0.34) + min(15.0, park_count * 6.0) + (float(housing.get("owner_pct", 0)) * 0.08)),
            1,
        )
    else:
        comfort_score = round(
            _clip((walk * 0.46) + min(15.0, park_count * 6.0) + (float(housing.get("owner_pct", 0)) * 0.14) + (walk_pct * 0.9)),
            1,
        )
    if safety.get("score") is not None:
        livability_score = round(
            _clip(
                (movement_score * 0.28)
                + (comfort_score * 0.22)
                + (energy_score * 0.16)
                + (bike["score"] * 0.16)
                + (float(safety["score"]) * 0.18)
            ),
            1,
        )
    else:
        livability_score = round(
            _clip((movement_score * 0.34) + (comfort_score * 0.28) + (energy_score * 0.2) + (bike["score"] * 0.18)),
            1,
        )

    extra_tags = []
    if bike["score"] >= 70:
        extra_tags.append("Bike-Ready")
    if poi_total >= 32:
        extra_tags.append("Amenity Dense")
    if live_arrivals:
        extra_tags.append("Live Rail Service")
    if safety.get("score") is not None and float(safety["score"]) >= 80:
        extra_tags.append("Calmer Feel")
    if top_poi and top_poi[0]["key"] in {"cafe", "restaurant"}:
        extra_tags.append("Cafe Spillover")

    tags = []
    seen_tags = set()
    for tag in [*(vibe.get("tags") or []), *extra_tags]:
        if not tag or tag in seen_tags:
            continue
        seen_tags.add(tag)
        tags.append(tag)

    if energy_score >= 78 and movement_score >= 72:
        headline = "Transit-rich urban rhythm"
    elif comfort_score >= 72 and walk >= 70:
        headline = "Easygoing walkable pocket"
    elif bike["score"] >= 70 and movement_score >= 65:
        headline = "Active, car-light local fabric"
    elif walk >= 70:
        headline = "Everyday errands work on foot"
    else:
        headline = "Mixed local fabric with useful anchors"

    if live_arrivals:
        transit_phrase = f"{len(live_arrivals)} live rail departures are nearby"
    elif transit_stops:
        transit_phrase = f"{len(transit_stops)} transit stops sit within a short walk"
    else:
        transit_phrase = "nearby transit is lighter here"

    if safety.get("score") is not None:
        safety_phrase = safety["band"].lower()
    else:
        safety_phrase = "live safety coverage is limited outside Atlanta"

    subhead = f"{walkscore.get('description', 'Walkability is mixed')}. {_density_label(poi_total)}, {transit_phrase}, and {safety_phrase}."
    narrative = _compose_narrative(
        walk,
        poi_total,
        top_poi,
        transit_stops,
        live_arrivals,
        safety,
        park_count,
        float(bike["score"]),
        energy_score,
        transit_pct,
    )
    pills = _pills_for_snapshot(walk, energy_score, safety, len(transit_stops), len(live_arrivals), top_poi)

    transit_note = (
        "Live MARTA departures matched nearby rail stations."
        if live_arrivals
        else "MARTA live departures are unavailable outside metro Atlanta."
        if not in_atlanta_service_area
        else "Live MARTA departures are not available right now."
        if not marta_realtime_configured()
        else "No live MARTA departures matched the nearest stations right now."
    )

    coverage_notes = []
    if not in_atlanta_service_area:
        coverage_notes.append("Atlanta-only transit and safety feeds are limited for this area.")
    if not census:
        coverage_notes.append("Census context is lighter here until BrightMaps resolves the nearest ZIP area.")

    result = {
        "location": {
            "lat": round(lat, 6),
            "lng": round(lng, 6),
            "zcta": zcta,
            "in_atlanta_service_area": in_atlanta_service_area,
        },
        "summary": {
            "headline": headline,
            "subhead": subhead,
            "tags": tags[:8],
            "pills": pills,
            "pulse_score": round(pulse, 1),
            "livability_score": livability_score,
            "movement_score": movement_score,
            "energy_score": energy_score,
            "comfort_score": comfort_score,
            "safety_score": safety.get("score"),
            "bike_score": bike["score"],
        },
        "narrative": narrative,
        "walkability": walkscore,
        "bikeability": bike,
        "vibe": vibe,
        "context": {
            "population": census.get("population"),
            "median_age": census.get("median_age"),
            "median_income": census.get("median_income"),
            "median_rent": census.get("median_rent"),
            "college_degree_pct": census.get("education", {}).get("college_degree_pct"),
            "owner_pct": housing.get("owner_pct"),
            "renter_pct": housing.get("renter_pct"),
            "no_vehicle_pct": no_car_pct,
            "commute": commute,
        },
        "vitality": {
            "poi_total": poi_total,
            "density_label": _density_label(poi_total),
            "top_categories": top_poi,
        },
        "transit": {
            "nearby_count": len(transit_stops),
            "nearest_stop": transit_stops[0] if transit_stops else None,
            "stops": transit_stops[:5],
            "live_arrivals": live_arrivals,
            "note": transit_note,
        },
        "safety": safety,
        "sources": {
            "census": bool(census),
            "walkscore": True,
            "poi_density": True,
            "transit_nearby": True,
            "bike_infra": bike.get("feature_count", 0) > 0,
            "marta_live": bool(live_arrivals),
            "marta_configured": marta_realtime_configured(),
            "coverage_notes": coverage_notes,
        },
    }

    _local_vibe_cache[cache_key] = result
    return result


# ── Census ZCTA lookup ─────────────────────────────────────────────

def _zcta_from_coords(lat: float, lng: float) -> Optional[str]:
    """Approximate ZCTA from coordinates using Census geocoder."""
    # This is a simple reverse-geocode approach
    # In production, use the FCC Block API or a local ZCTA shapefile
    return None


async def fetch_census_by_zcta(zcta: str) -> dict:
    """Fetch Census ACS 5-Year data for a ZIP Code Tabulation Area."""
    cache_key = f"census:{zcta}"
    cached = _census_cache.get(cache_key)
    if cached is not None:
        return cached

    url = CENSUS_BASE
    params = {
        "get": _CENSUS_VAR_LIST,
        "for": f"zip code tabulation area:{zcta}",
        "key": CENSUS_API_KEY,
    }

    try:
        async with httpx.AsyncClient() as client:
            resp = await client.get(url, params=params, timeout=15)
            resp.raise_for_status()
            data = resp.json()
    except Exception as e:
        logger.warning("Census API error for ZCTA %s: %s", zcta, e)
        return {}

    if not data or len(data) < 2:
        return {}

    headers = data[0]
    values = data[1]
    raw = {}
    for i, h in enumerate(headers):
        if h in CENSUS_VARS:
            try:
                raw[CENSUS_VARS[h]] = float(values[i]) if values[i] is not None else None
            except (ValueError, TypeError):
                raw[CENSUS_VARS[h]] = None

    result = _transform_census(raw)
    _census_cache[cache_key] = result
    return result


def _transform_census(raw: dict) -> dict:
    """Transform raw Census variables into a clean neighborhood profile."""

    def _safe(key):
        v = raw.get(key)
        return v if v is not None and v >= 0 else 0

    def _pct(num_key, denom_key):
        n = _safe(num_key)
        d = _safe(denom_key)
        return round(n / d * 100, 1) if d > 0 else 0.0

    edu_advanced = _safe("edu_bachelors") + _safe("edu_masters") + _safe("edu_professional") + _safe("edu_doctorate")

    return {
        "population": int(_safe("total_population")),
        "median_age": round(_safe("median_age"), 1),
        "median_income": int(_safe("median_household_income")),
        "median_home_value": int(_safe("median_home_value")),
        "median_rent": int(_safe("median_gross_rent")),
        "education": {
            "college_degree_pct": _pct("edu_bachelors", "edu_total") + _pct("edu_masters", "edu_total") + _pct("edu_professional", "edu_total") + _pct("edu_doctorate", "edu_total"),
            "advanced_degrees": int(edu_advanced),
        },
        "housing": {
            "owner_pct": _pct("housing_owner", "housing_total"),
            "renter_pct": _pct("housing_renter", "housing_total"),
            "vacancy_pct": _pct("units_vacant", "units_total"),
        },
        "commute": {
            "drive_pct": _pct("commute_drove", "commute_total"),
            "transit_pct": _pct("commute_transit", "commute_total"),
            "bike_pct": _pct("commute_bike", "commute_total"),
            "walk_pct": _pct("commute_walk", "commute_total"),
            "wfh_pct": _pct("commute_wfh", "commute_total"),
        },
        "employment": {
            "labor_force": int(_safe("labor_force")),
            "unemployment_pct": _pct("unemployed", "labor_force"),
        },
        "vehicles": {
            "no_vehicle_pct": _pct("vehicle_hh_none", "vehicle_hh_total"),
        },
    }


# ── Walk Score ─────────────────────────────────────────────────────

# Overpass tag queries for walkability categories + weights
_WALKSCORE_CATEGORIES = {
    "grocery_or_supermarket": {
        "weight": 1.5,
        "tags": '["shop"~"supermarket|greengrocer|convenience"]',
    },
    "restaurant": {
        "weight": 1.0,
        "tags": '["amenity"="restaurant"]',
    },
    "cafe": {
        "weight": 0.8,
        "tags": '["amenity"="cafe"]',
    },
    "park": {
        "weight": 1.2,
        "tags": '["leisure"="park"]',
    },
    "pharmacy": {
        "weight": 1.0,
        "tags": '["amenity"="pharmacy"]',
    },
    "library": {
        "weight": 0.7,
        "tags": '["amenity"="library"]',
    },
    "transit_station": {
        "weight": 1.5,
        "tags": '["public_transport"~"stop_position|platform|station"]',
    },
    "gym": {
        "weight": 0.6,
        "tags": '["leisure"~"fitness_centre|sports_centre"]',
    },
    "convenience_store": {
        "weight": 0.8,
        "tags": '["shop"="convenience"]',
    },
}


async def _overpass_count(lat: float, lng: float, radius: int, tags: str) -> int:
    """Count OSM elements matching tags within radius via Overpass."""
    city = should_use_postgis_for_point(lat, lng)
    if city:
        return await count_pois_postgis(city, lat, lng, radius, tags)

    query = f"""
[out:json][timeout:8];
(
  node(around:{radius},{lat},{lng}){tags};
  way(around:{radius},{lat},{lng}){tags};
);
out count;
"""
    try:
        async with httpx.AsyncClient() as client:
            resp = await client.post(OVERPASS_URL, data={"data": query}, timeout=10)
            resp.raise_for_status()
            data = resp.json()
            elements = data.get("elements", [])
            # "out count" returns a single element with tags.total
            if elements and "tags" in elements[0]:
                return int(elements[0]["tags"].get("total", 0))
            return len(elements)
    except Exception:
        return 0


async def fetch_walkscore(lat: float, lng: float, address: str = "") -> dict:
    """
    Compute walkability scores based on nearby POI density.
    Uses Overpass API (OSM) to calculate a walkability proxy — completely free.
    """
    # WalkScore only covers the US
    if not (18.0 <= lat <= 72.0 and -180.0 <= lng <= -66.0):
        return {}
    cache_key = f"ws:{round(lat, 4)},{round(lng, 4)}"
    cached = _walkscore_cache.get(cache_key)
    if cached is not None:
        return cached

    total_weight = sum(c["weight"] for c in _WALKSCORE_CATEGORIES.values())
    total_score = 0.0
    details = {}

    import asyncio
    tasks = {}
    for cat, cfg in _WALKSCORE_CATEGORIES.items():
        tasks[cat] = _overpass_count(lat, lng, 800, cfg["tags"])

    results = await asyncio.gather(*tasks.values(), return_exceptions=True)
    for (cat, cfg), result in zip(_WALKSCORE_CATEGORIES.items(), results):
        count = result if isinstance(result, int) else 0
        cat_score = min(count / 3.0, 1.0) * cfg["weight"] * 100 / total_weight
        total_score += cat_score
        details[cat] = count

    walk_score = min(100, round(total_score))
    description = (
        "Walker's Paradise" if walk_score >= 90
        else "Very Walkable" if walk_score >= 70
        else "Somewhat Walkable" if walk_score >= 50
        else "Car-Dependent" if walk_score >= 25
        else "Almost All Errands Require a Car"
    )

    result = {
        "walk_score": walk_score,
        "description": description,
        "poi_counts": details,
    }
    _walkscore_cache[cache_key] = result
    return result


# ── POI Density ────────────────────────────────────────────────────

_POI_DENSITY_TAGS = {
    "restaurant": '["amenity"="restaurant"]',
    "cafe": '["amenity"="cafe"]',
    "park": '["leisure"="park"]',
    "pharmacy": '["amenity"="pharmacy"]',
    "grocery_or_supermarket": '["shop"~"supermarket|greengrocer"]',
    "transit_station": '["public_transport"~"stop_position|platform|station"]',
    "gym": '["leisure"~"fitness_centre|sports_centre"]',
    "library": '["amenity"="library"]',
    "school": '["amenity"="school"]',
    "hospital": '["amenity"="hospital"]',
}


async def fetch_poi_density(lat: float, lng: float, radius: int = 500) -> dict:
    """Count nearby POIs by category using Overpass API (OSM) for a density heatmap."""
    cache_key = f"poi:{round(lat, 3)},{round(lng, 3)}:{radius}"
    cached = _poi_density_cache.get(cache_key)
    if cached is not None:
        return cached

    import asyncio
    tasks = {}
    for cat, tags in _POI_DENSITY_TAGS.items():
        tasks[cat] = _overpass_count(lat, lng, radius, tags)

    results = await asyncio.gather(*tasks.values(), return_exceptions=True)
    counts = {}
    total = 0
    for (cat, _), result in zip(_POI_DENSITY_TAGS.items(), results):
        count = result if isinstance(result, int) else 0
        counts[cat] = count
        total += count

    result = {"total": total, "categories": counts}
    _poi_density_cache[cache_key] = result
    return result


# ── Neighborhood Vibe Scoring (from Insite) ────────────────────────

def compute_neighborhood_vibe(census: dict, walkscore: dict) -> dict:
    """
    Compute a neighborhood 'vibe' scoring and tagging system.
    Adapted from Insite's neighborhood-vibe.js scoring engine.
    """
    tags = []
    pulse = 50  # base pulse score (0-100 momentum indicator)

    income = census.get("median_income", 0)
    home_val = census.get("median_home_value", 0)
    rent = census.get("median_rent", 0)
    pop = census.get("population", 0)
    walk = walkscore.get("walk_score", 0)
    commute = census.get("commute", {})
    housing = census.get("housing", {})
    edu = census.get("education", {})
    vehicles = census.get("vehicles", {})

    # Walkability tags
    if walk >= 85:
        tags.append("Walker's Paradise")
        pulse += 10
    elif walk >= 70:
        tags.append("Very Walkable")
        pulse += 5

    # Transit-oriented
    transit_pct = commute.get("transit_pct", 0)
    if transit_pct >= 15:
        tags.append("Transit Hub")
        pulse += 8
    elif transit_pct >= 8:
        tags.append("Transit-Friendly")
        pulse += 3

    # Bike-friendly
    bike_pct = commute.get("bike_pct", 0)
    if bike_pct >= 5:
        tags.append("Cyclist-Friendly")
        pulse += 5
    
    # Walk-commuters
    walk_pct = commute.get("walk_pct", 0)
    if walk_pct >= 8:
        tags.append("Pedestrian-Oriented")
        pulse += 7

    # Car-light
    no_car = vehicles.get("no_vehicle_pct", 0)
    if no_car >= 20:
        tags.append("Car-Free Friendly")
        pulse += 5

    # Urban density
    if pop >= 15000:
        tags.append("Urban Core")
        pulse += 3
    elif pop >= 8000:
        tags.append("Urban Village")

    # Educated
    college_pct = edu.get("college_degree_pct", 0)
    if college_pct >= 50:
        tags.append("Highly Educated")
        pulse += 3

    # Housing character
    renter_pct = housing.get("renter_pct", 0)
    if renter_pct >= 65:
        tags.append("Renter Community")
    elif housing.get("owner_pct", 0) >= 70:
        tags.append("Homeowner Haven")

    # Affordability
    if home_val > 0 and income > 0:
        ratio = home_val / income
        if ratio <= 3.5:
            tags.append("Affordable")
            pulse += 5
        elif ratio >= 8:
            tags.append("Luxury Market")
            pulse -= 3

    # Rent affordability
    if rent > 0 and income > 0:
        rent_ratio = (rent * 12) / income
        if rent_ratio >= 0.4:
            tags.append("Rent-Burdened Area")

    # Remote work
    wfh_pct = commute.get("wfh_pct", 0)
    if wfh_pct >= 20:
        tags.append("Remote Work Hub")
        pulse += 3

    pulse = max(0, min(100, pulse))

    return {
        "pulse_score": pulse,
        "tags": tags[:6],  # max 6 tags
        "walkability": walkscore.get("walk_score", 0),
        "walkability_desc": walkscore.get("description", ""),
    }


# ── ZCTA Reverse Geocode via FCC ──────────────────────────────────

async def get_zcta_for_coords(lat: float, lng: float) -> Optional[str]:
    """Get ZIP/ZCTA for a lat/lng using FCC Block API (free, no key)."""
    # Guard: Census ZCTA API only covers the contiguous US
    US_BOUNDS = {"south": 18.0, "north": 71.9, "west": -179.9, "east": -66.9}
    if not (US_BOUNDS["south"] <= lat <= US_BOUNDS["north"] and US_BOUNDS["west"] <= lng <= US_BOUNDS["east"]):
        return None
    url = "https://geo.fcc.gov/api/census/block/find"
    params = {
        "latitude": lat,
        "longitude": lng,
        "showall": "false",
        "format": "json",
    }
    try:
        async with httpx.AsyncClient() as client:
            resp = await client.get(url, params=params, timeout=8)
            resp.raise_for_status()
            data = resp.json()
            # FCC returns FIPS codes; we get the block FIPS and extract state+county
            block = data.get("Block", {})
            fips = block.get("FIPS", "")
            # Unfortunately FCC doesn't return ZCTA directly.
            # Use the Census geocoder instead:
            return await _census_geocode_zcta(lat, lng)
    except Exception as e:
        logger.warning("FCC API error: %s", e)
        return None


async def _census_geocode_zcta(lat: float, lng: float) -> Optional[str]:
    """Reverse geocode lat/lng to ZCTA via Census geocoder."""
    url = "https://geocoding.geo.census.gov/geocoder/geographies/coordinates"
    params = {
        "x": lng,
        "y": lat,
        "benchmark": "Public_AR_Current",
        "vintage": "Current_Current",
        "layers": "2020 Census ZIP Code Tabulation Areas",
        "format": "json",
    }
    try:
        async with httpx.AsyncClient() as client:
            resp = await client.get(url, params=params, timeout=12)
            resp.raise_for_status()
            data = resp.json()
            geographies = data.get("result", {}).get("geographies", {})
            zctas = geographies.get("2020 Census ZIP Code Tabulation Areas", [])
            if zctas:
                return zctas[0].get("GEOID", None)
    except Exception as e:
        logger.warning("Census geocoder error: %s", e)
    return None
