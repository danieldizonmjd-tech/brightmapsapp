"""Cost-controlled Google Places (New) and reverse-geocode helpers."""
from __future__ import annotations

import asyncio
import copy
import logging
import math
from collections import Counter, defaultdict
from datetime import date
from enum import Enum
from typing import Any, Awaitable, Callable
from urllib.parse import quote

import httpx
from cachetools import TTLCache

from backend.config import GOOGLE_MAPS_API_KEY, PLACES_MOCK_MODE
from backend.api_tracker import APIProvider, track as track_api
from backend.field_mask_policy import PlaceDetailContext, get_field_mask
from backend.google_cache import cache_get as disk_cache_get
from backend.google_cache import cache_set as disk_cache_set
from backend.http_clients import get_google_places_client

logger = logging.getLogger("brightmaps.places_service")


class FieldMaskPolicy(str, Enum):
    BASIC = "basic"
    ENRICHED = "enriched"


_AUTOCOMPLETE_CACHE: TTLCache[str, list[dict[str, Any]]] = TTLCache(maxsize=512, ttl=30)
_DETAILS_CACHE: TTLCache[str, dict[str, Any]] = TTLCache(maxsize=512, ttl=24 * 60 * 60)
_NEARBY_CACHE: TTLCache[str, list[dict[str, Any]]] = TTLCache(maxsize=512, ttl=5 * 60)
_REVERSE_CACHE: TTLCache[str, dict[str, Any]] = TTLCache(maxsize=1024, ttl=10)
_REVIEWS_CACHE: TTLCache[str, dict[str, Any]] = TTLCache(maxsize=512, ttl=6 * 60 * 60)
_TEXT_SEARCH_CACHE: TTLCache[str, list[dict[str, Any]]] = TTLCache(maxsize=256, ttl=5 * 60)

_INFLIGHT_LOCKS: dict[str, asyncio.Lock] = {}
_USAGE_COUNTERS: defaultdict[str, Counter[str]] = defaultdict(Counter)

_PRICING_USD = {
    "autocomplete": 0.00283,
    "details": 0.0200,
    "nearby": 0.0320,
    "text_search": 0.0320,
    "reverse_geocode": 0.0050,
    "reviews": 0.0,
}

_DISK_CACHE_NAMESPACE = {
    "autocomplete": "places_autocomplete",
    "details": "places_details",
    "nearby": "places_nearby",
    "text_search": "places_text_search",
    "reviews": "places_reviews",
    "reverse": "reverse_geocoding",
}

_AUTOCOMPLETE_FIELD_MASK = (
    "suggestions.placePrediction.placeId,"
    "suggestions.placePrediction.text,"
    "suggestions.placePrediction.structuredFormat,"
    "suggestions.placePrediction.types"
)
_NEARBY_FIELD_MASK = "places.id,places.displayName,places.location,places.types,places.formattedAddress,places.shortFormattedAddress"
_TEXT_SEARCH_FIELD_MASK = "places.id,places.displayName,places.formattedAddress,places.shortFormattedAddress,places.location,places.types"
_DETAIL_FIELD_MASKS = {
    FieldMaskPolicy.BASIC: get_field_mask(PlaceDetailContext.SEARCH_CARD.value),
    FieldMaskPolicy.ENRICHED: get_field_mask(PlaceDetailContext.PLACE_DETAIL_SCREEN.value),
}
_REVERSE_FIELD_MASK = "results.formattedAddress,results.addressComponents"

_FIXTURE_PLACES: list[dict[str, Any]] = []  # Atlanta fixture data removed; mock mode now returns empty

_PLACE_TYPE_ALIASES: dict[str, list[str]] = {
    "food": ["restaurant"],
    "restaurant": ["restaurant"],
    "coffee": ["cafe"],
    "cafe": ["cafe"],
    "gas_station": ["gas_station"],
    "grocery_or_supermarket": ["supermarket"],
    "supermarket": ["supermarket"],
    "pharmacy": ["pharmacy"],
    "bank": ["bank"],
    "parking": ["parking"],
    "transit_station": ["transit_station", "subway_station", "bus_station", "train_station", "light_rail_station"],
    "hotel": ["lodging"],
    "gym": ["gym"],
    "park": ["park"],
    "hospital": ["hospital"],
    "library": ["library"],
    "bar": ["bar"],
    "bakery": ["bakery"],
    "shopping_mall": ["shopping_mall"],
    "book_store": ["book_store"],
    "museum": ["museum"],
    "art_gallery": ["art_gallery"],
    "tourist_attraction": ["tourist_attraction"],
    "place": ["restaurant", "park", "cafe"],
}

VALID_PLACE_TYPES = set(_PLACE_TYPE_ALIASES.keys())

# Maps an exact (stripped, lowercased) query string to Google Places primary types.
# Exact-match only — no substring/token logic to avoid false positives.
_KEYWORD_TO_AUTOCOMPLETE_TYPES: dict[str, list[str]] = {
    # Food & drink — generic
    "food":             ["restaurant", "cafe", "meal_takeaway", "bakery"],
    "eat":              ["restaurant", "cafe", "meal_takeaway"],
    "eats":             ["restaurant", "cafe", "meal_takeaway"],
    "eating":           ["restaurant", "cafe"],
    "restaurant":       ["restaurant"],
    "restaurants":      ["restaurant"],
    "dinner":           ["restaurant"],
    "lunch":            ["restaurant", "cafe"],
    "breakfast":        ["cafe", "bakery", "restaurant"],
    "brunch":           ["restaurant", "cafe"],
    "fast food":        ["restaurant", "meal_takeaway"],
    "takeout":          ["meal_takeaway"],
    "takeaway":         ["meal_takeaway"],
    "delivery":         ["meal_delivery", "meal_takeaway"],
    # Cuisine types → restaurant
    "pizza":            ["restaurant"],
    "burger":           ["restaurant"],
    "burgers":          ["restaurant"],
    "tacos":            ["restaurant"],
    "sushi":            ["restaurant"],
    "ramen":            ["restaurant"],
    "chinese":          ["restaurant"],
    "thai":             ["restaurant"],
    "italian":          ["restaurant"],
    "mexican":          ["restaurant"],
    "japanese":         ["restaurant"],
    "indian":           ["restaurant"],
    "korean":           ["restaurant"],
    "vietnamese":       ["restaurant"],
    "mediterranean":    ["restaurant"],
    "american":         ["restaurant"],
    "bbq":              ["restaurant"],
    "barbeque":         ["restaurant"],
    "seafood":          ["restaurant"],
    "steakhouse":       ["restaurant"],
    "steak":            ["restaurant"],
    "wings":            ["restaurant"],
    "sandwiches":       ["restaurant", "meal_takeaway"],
    "sandwich":         ["restaurant", "meal_takeaway"],
    "salad":            ["restaurant"],
    "vegan":            ["restaurant"],
    "vegetarian":       ["restaurant"],
    # Coffee & cafes
    "coffee":           ["cafe"],
    "cafe":             ["cafe"],
    "cafes":            ["cafe"],
    "coffee shop":      ["cafe"],
    "starbucks":        ["cafe"],
    "espresso":         ["cafe"],
    "latte":            ["cafe"],
    "tea":              ["cafe"],
    "boba":             ["cafe"],
    "bubble tea":       ["cafe"],
    "bakery":           ["bakery"],
    "bakeries":         ["bakery"],
    "pastry":           ["bakery"],
    "donut":            ["bakery"],
    "donuts":           ["bakery"],
    # Drinks & nightlife
    "bar":              ["bar"],
    "bars":             ["bar"],
    "pub":              ["bar"],
    "pubs":             ["bar"],
    "drinks":           ["bar"],
    "beer":             ["bar"],
    "wine":             ["bar"],
    "cocktail":         ["bar"],
    "cocktails":        ["bar"],
    "night club":       ["night_club"],
    "nightclub":        ["night_club"],
    "club":             ["night_club"],
    # Groceries & pharmacy
    "grocery":          ["supermarket"],
    "groceries":        ["supermarket"],
    "supermarket":      ["supermarket"],
    "walmart":          ["supermarket"],
    "target":           ["department_store"],
    "pharmacy":         ["pharmacy"],
    "drugstore":        ["pharmacy"],
    "drug store":       ["pharmacy"],
    "cvs":              ["pharmacy"],
    "walgreens":        ["pharmacy"],
    "convenience":      ["convenience_store"],
    "convenience store": ["convenience_store"],
    # Health & medical
    "hospital":         ["hospital"],
    "doctor":           ["doctor"],
    "doctors":          ["doctor"],
    "urgent care":      ["doctor"],
    "clinic":           ["doctor"],
    "dentist":          ["dentist"],
    "dental":           ["dentist"],
    "vet":              ["veterinary_care"],
    "veterinarian":     ["veterinary_care"],
    # Services
    "bank":             ["bank"],
    "atm":              ["atm"],
    "laundry":          ["laundry"],
    "laundromat":       ["laundry"],
    "dry cleaning":     ["laundry"],
    "hair":             ["hair_care"],
    "haircut":          ["hair_care"],
    "salon":            ["beauty_salon"],
    "spa":              ["spa"],
    "nail":             ["beauty_salon"],
    "barbershop":       ["hair_care"],
    "locksmith":        ["locksmith"],
    "post office":      ["post_office"],
    "mail":             ["post_office"],
    # Fitness & recreation
    "gym":              ["gym"],
    "fitness":          ["gym"],
    "workout":          ["gym"],
    "yoga":             ["gym"],
    "pilates":          ["gym"],
    "park":             ["park"],
    "parks":            ["park"],
    "playground":       ["park"],
    "museum":           ["museum"],
    "art":              ["art_gallery"],
    "art gallery":      ["art_gallery"],
    "zoo":              ["zoo"],
    "movie":            ["movie_theater"],
    "movies":           ["movie_theater"],
    "theater":          ["movie_theater"],
    "cinema":           ["movie_theater"],
    "bowling":          ["bowling_alley"],
    "casino":           ["casino"],
    # Transport
    "parking":          ["parking"],
    "parking lot":      ["parking"],
    "transit":          ["transit_station"],
    "subway":           ["subway_station"],
    "bus stop":         ["bus_station"],
    "gas":              ["gas_station"],
    "gas station":      ["gas_station"],
    "fuel":             ["gas_station"],
    # Lodging
    "hotel":            ["lodging"],
    "hotels":           ["lodging"],
    "motel":            ["lodging"],
    "airbnb":           ["lodging"],
    "hostel":           ["lodging"],
    # Education & culture
    "library":          ["library"],
    "school":           ["school"],
    "university":       ["university"],
    "church":           ["church"],
    "mosque":           ["mosque"],
    "temple":           ["hindu_temple"],
    # Shopping
    "shopping":         ["shopping_mall"],
    "mall":             ["shopping_mall"],
    "clothing":         ["clothing_store"],
    "clothes":          ["clothing_store"],
    "shoes":            ["shoe_store"],
    "electronics":      ["electronics_store"],
    "hardware":         ["hardware_store"],
    "bike shop":        ["bicycle_store"],
    "bicycle":          ["bicycle_store"],
    "bike store":       ["bicycle_store"],
    "books":            ["book_store"],
    "bookstore":        ["book_store"],
    "book store":       ["book_store"],
    "pet store":        ["pet_store"],
    "pets":             ["pet_store"],
    "flowers":          ["florist"],
    "florist":          ["florist"],
}

# Supported Google Places primary types for includedPrimaryTypes.
# Validated before sending to prevent 400 errors; capped at 5 per request.
_VALID_AUTOCOMPLETE_PRIMARY_TYPES: frozenset[str] = frozenset({
    "accounting", "airport", "amusement_park", "aquarium", "art_gallery", "atm",
    "bakery", "bank", "bar", "beauty_salon", "bicycle_store", "book_store",
    "bowling_alley", "bus_station", "cafe", "campground", "car_dealer", "car_rental",
    "car_repair", "car_wash", "casino", "cemetery", "church", "city_hall",
    "clothing_store", "convenience_store", "courthouse", "dentist", "department_store",
    "doctor", "drugstore", "electrician", "electronics_store", "embassy",
    "fire_station", "florist", "funeral_home", "furniture_store", "gas_station",
    "grocery_store", "gym", "hair_care", "hardware_store", "hindu_temple",
    "home_goods_store", "hospital", "insurance_agency", "jewelry_store", "laundry",
    "lawyer", "library", "light_rail_station", "liquor_store",
    "local_government_office", "locksmith", "lodging", "meal_delivery",
    "meal_takeaway", "mosque", "movie_rental", "movie_theater", "moving_company",
    "museum", "night_club", "painter", "park", "parking", "pet_store", "pharmacy",
    "physiotherapist", "plumber", "police", "post_office", "primary_school",
    "real_estate_agency", "restaurant", "roofing_contractor", "rv_park", "school",
    "secondary_school", "shoe_store", "shopping_mall", "spa", "stadium", "storage",
    "store", "subway_station", "supermarket", "synagogue", "taxi_stand",
    "tourist_attraction", "train_station", "transit_station", "travel_agency",
    "university", "veterinary_care", "zoo",
})


def cache_key(namespace: str, **parts: Any) -> str:
    normalized: list[str] = [namespace]
    for key in sorted(parts):
        value = parts[key]
        if isinstance(value, float):
            normalized.append(f"{key}={value:.6f}".rstrip("0").rstrip("."))
        else:
            normalized.append(f"{key}={value}")
    return "|".join(normalized)


def usage_summary() -> dict[str, Any]:
    today_key = date.today().isoformat()
    today_counts = _USAGE_COUNTERS[today_key]
    estimated_cost = sum(today_counts.get(name, 0) * price for name, price in _PRICING_USD.items())
    return {
        "today": {
            "autocomplete": today_counts.get("autocomplete", 0),
            "details": today_counts.get("details", 0),
            "nearby": today_counts.get("nearby", 0),
            "text_search": today_counts.get("text_search", 0),
            "reverse_geocode": today_counts.get("reverse_geocode", 0),
            "reviews": today_counts.get("reviews", 0),
            "cache_hits": today_counts.get("cache_hits", 0),
            "cache_misses": today_counts.get("cache_misses", 0),
            "estimated_cost_usd": round(estimated_cost, 3),
        }
    }


def _count_usage(metric: str) -> None:
    today_key = date.today().isoformat()
    _USAGE_COUNTERS[today_key][metric] += 1


def _round_coordinate(value: float, decimals: int) -> float:
    factor = 10**decimals
    return round(value * factor) / factor


def _cache_hit(namespace: str, key: str, tier: str = "system") -> None:
    _count_usage("cache_hits")
    track_api(APIProvider.CACHE_HIT, tier=tier)
    logger.info("%s CACHE HIT %s", namespace.upper(), key)


def _cache_miss(namespace: str, key: str) -> None:
    _count_usage("cache_misses")
    logger.info("%s CACHE MISS %s", namespace.upper(), key)


def _record_google_call(
    endpoint: str,
    tier: str = "system",
    policy: FieldMaskPolicy | None = None,
) -> None:
    _count_usage(endpoint)
    provider_map = {
        "autocomplete": APIProvider.GOOGLE_PLACES_AUTOCOMPLETE,
        "nearby": APIProvider.GOOGLE_PLACES_NEARBY,
        "text_search": APIProvider.GOOGLE_PLACES_TEXT_SEARCH,
        "reverse_geocode": APIProvider.GOOGLE_GEOCODE,
        "reviews": APIProvider.GOOGLE_PLACES_DETAILS_ATMOSPHERE,
    }
    if endpoint == "details":
        provider = (
            APIProvider.GOOGLE_PLACES_DETAILS_ATMOSPHERE
            if policy == FieldMaskPolicy.ENRICHED
            else APIProvider.GOOGLE_PLACES_DETAILS_BASIC
        )
    else:
        provider = provider_map.get(endpoint)
    if provider is not None:
        track_api(provider, tier=tier)


def _get_lock(key: str) -> asyncio.Lock:
    lock = _INFLIGHT_LOCKS.get(key)
    if lock is None:
        lock = asyncio.Lock()
        _INFLIGHT_LOCKS[key] = lock
    return lock


async def _resolve_cached(
    namespace: str,
    key: str,
    cache: TTLCache[str, Any],
    loader: Callable[[], Awaitable[Any]],
    *,
    tier: str = "system",
) -> Any:
    cached = cache.get(key)
    if cached is not None:
        _cache_hit(namespace, key, tier=tier)
        return copy.deepcopy(cached)

    disk_namespace = _DISK_CACHE_NAMESPACE.get(namespace)
    if disk_namespace:
        disk_cached = disk_cache_get(disk_namespace, key=key)
        if disk_cached is not None:
            _cache_hit(f"{namespace}:disk", key, tier=tier)
            cache[key] = copy.deepcopy(disk_cached)
            return copy.deepcopy(disk_cached)

    _cache_miss(namespace, key)
    async with _get_lock(f"{namespace}:{key}"):
        cached = cache.get(key)
        if cached is not None:
            _cache_hit(namespace, key, tier=tier)
            return copy.deepcopy(cached)

        if disk_namespace:
            disk_cached = disk_cache_get(disk_namespace, key=key)
            if disk_cached is not None:
                _cache_hit(f"{namespace}:disk", key, tier=tier)
                cache[key] = copy.deepcopy(disk_cached)
                return copy.deepcopy(disk_cached)

        value = await loader()
        cache[key] = value
        if disk_namespace:
            disk_cache_set(disk_namespace, value, key=key)
        return copy.deepcopy(value)


def _headers(field_mask: str) -> dict[str, str]:
    return {
        "X-Goog-Api-Key": GOOGLE_MAPS_API_KEY,
        "X-Goog-FieldMask": field_mask,
        "Content-Type": "application/json",
    }


def _ensure_google_places_configured() -> None:
    if not GOOGLE_MAPS_API_KEY and not PLACES_MOCK_MODE:
        raise RuntimeError("GOOGLE_MAPS_API_KEY is required when PLACES_MOCK_MODE is disabled.")


def _haversine_m(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    radius = 6_371_000.0
    phi1 = math.radians(lat1)
    phi2 = math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlambda = math.radians(lng2 - lng1)
    a = math.sin(dphi / 2) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(dlambda / 2) ** 2
    return radius * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def _infer_category(types: list[str]) -> str:
    type_map = {
        "restaurant": "restaurant",
        "cafe": "cafe",
        "bar": "bar",
        "bakery": "bakery",
        "meal_takeaway": "fast_food",
        "park": "park",
        "transit_station": "transit",
        "light_rail_station": "transit",
        "subway_station": "transit",
        "bus_station": "transit",
        "train_station": "train",
        "shopping_mall": "mall",
        "supermarket": "grocery",
        "grocery_store": "grocery",
        "convenience_store": "convenience",
        "lodging": "hotel",
        "hospital": "medical",
        "doctor": "doctor",
        "dentist": "dentist",
        "pharmacy": "pharmacy",
        "library": "library",
        "school": "school",
        "university": "university",
        "gym": "fitness",
        "museum": "museum",
        "art_gallery": "gallery",
        "tourist_attraction": "attraction",
        "gas_station": "gas_station",
        "bank": "bank",
        "atm": "atm",
        "parking": "parking",
        "airport": "airport",
    }
    for place_type in types:
        if place_type in type_map:
            return type_map[place_type]
    return "place"


def _extract_place_id(payload: dict[str, Any]) -> str:
    return payload.get("id") or str(payload.get("name", "")).split("/")[-1]


def _extract_display_name(payload: dict[str, Any]) -> str:
    display_name = payload.get("displayName")
    if isinstance(display_name, dict):
        return display_name.get("text", "")
    return ""


def _extract_opening_hours(payload: dict[str, Any]) -> tuple[bool | None, list[str]]:
    opening = payload.get("currentOpeningHours") or {}
    open_now = opening.get("openNow")
    weekday = opening.get("weekdayDescriptions") or []
    return open_now, weekday


def _normalize_photo_names(payload: dict[str, Any]) -> list[str]:
    photo_names: list[str] = []
    for photo in payload.get("photos", [])[:6]:
        name = photo.get("name")
        if name:
            photo_names.append(name)
    return photo_names


def _normalize_price_level(value: Any) -> int | None:
    if isinstance(value, int):
        return value
    if not isinstance(value, str):
        return None
    mapping = {
        "PRICE_LEVEL_FREE": 0,
        "PRICE_LEVEL_INEXPENSIVE": 1,
        "PRICE_LEVEL_MODERATE": 2,
        "PRICE_LEVEL_EXPENSIVE": 3,
        "PRICE_LEVEL_VERY_EXPENSIVE": 4,
    }
    return mapping.get(value)


def _normalize_place_detail(payload: dict[str, Any], origin_lat: float, origin_lng: float) -> dict[str, Any]:
    location = payload.get("location") or {}
    place_id = _extract_place_id(payload)
    lat = location.get("latitude", origin_lat)
    lng = location.get("longitude", origin_lng)
    types = payload.get("types", [])
    is_open, weekday_text = _extract_opening_hours(payload)
    result = {
        "place_id": place_id,
        "name": _extract_display_name(payload),
        "address": payload.get("formattedAddress", ""),
        "formatted_address": payload.get("formattedAddress", ""),
        "lat": lat,
        "lng": lng,
        "types": types,
        "category": _infer_category(types),
        "rating": payload.get("rating"),
        "user_ratings_total": payload.get("userRatingCount", 0),
        "phone": payload.get("nationalPhoneNumber") or payload.get("internationalPhoneNumber"),
        "website": payload.get("websiteUri"),
        "price_level": _normalize_price_level(payload.get("priceLevel")),
        "is_open": is_open,
        "weekday_text": weekday_text,
        "photo_refs": [],
        "distance_m": (
            round(_haversine_m(origin_lat, origin_lng, lat, lng))
            if origin_lat and origin_lng
            else None
        ),
    }
    return result


def _normalize_nearby_place(payload: dict[str, Any], origin_lat: float, origin_lng: float) -> dict[str, Any] | None:
    location = payload.get("location") or {}
    lat = location.get("latitude")
    lng = location.get("longitude")
    if lat is None or lng is None:
        return None
    types = payload.get("types", [])
    address = (
        payload.get("shortFormattedAddress")
        or payload.get("formattedAddress")
        or ""
    )
    return {
        "place_id": _extract_place_id(payload),
        "name": _extract_display_name(payload),
        "address": address,
        "rating": None,
        "user_ratings_total": 0,
        "vicinity": address,
        "lat": lat,
        "lng": lng,
        "distance_m": round(_haversine_m(origin_lat, origin_lng, lat, lng)),
        "is_open": None,
        "photo_ref": None,
        "types": types,
        "category": _infer_category(types),
        "price_level": None,
    }


def _street_label_from_components(components: list[dict[str, Any]]) -> str:
    street_number = ""
    route = ""
    neighborhood = ""
    for component in components:
        component_types = set(component.get("types", []))
        name = component.get("longText") or component.get("long_name") or ""
        if "street_number" in component_types:
            street_number = name
        elif "route" in component_types:
            route = name
        elif not neighborhood and ("neighborhood" in component_types or "sublocality" in component_types):
            neighborhood = name
    if street_number and route:
        return f"{street_number} {route}"
    if route:
        return route
    return neighborhood


def _fixture_places(query: str = "", place_type: str | None = None, lat: float = 33.749, lng: float = -84.388) -> list[dict[str, Any]]:
    lowered = query.strip().lower()
    wanted_types = set(_PLACE_TYPE_ALIASES.get(place_type or "place", []))
    results: list[dict[str, Any]] = []
    for fixture in _FIXTURE_PLACES:
        haystack = " ".join(
            [fixture["name"], fixture["address"], fixture["category"], *fixture["types"]]
        ).lower()
        if lowered and lowered not in haystack:
            continue
        if wanted_types and not wanted_types.intersection(fixture["types"]) and place_type not in ("place", None):
            continue
        normalized = copy.deepcopy(fixture)
        normalized["distance_m"] = round(_haversine_m(lat, lng, fixture["lat"], fixture["lng"]))
        results.append(normalized)
    results.sort(key=lambda item: item.get("distance_m", 999999))
    return results


def _mock_autocomplete(query: str) -> list[dict[str, Any]]:
    return [
        {
            "place_id": fixture["place_id"],
            "name": fixture["name"],
            "address": fixture["address"],
            "description": f'{fixture["name"]}, {fixture["address"]}',
            "types": fixture["types"],
            "category": fixture["category"],
            "lat": None,
            "lng": None,
            "distance_m": None,
        }
        for fixture in _fixture_places(query=query)
    ][:8]


def _mock_place_detail(place_id: str, origin_lat: float, origin_lng: float) -> dict[str, Any] | None:
    for fixture in _FIXTURE_PLACES:
        if fixture["place_id"] != place_id:
            continue
        distance_m = round(_haversine_m(origin_lat, origin_lng, fixture["lat"], fixture["lng"])) if origin_lat and origin_lng else None
        return {
            "place_id": fixture["place_id"],
            "name": fixture["name"],
            "address": fixture["address"],
            "formatted_address": fixture["formatted_address"],
            "lat": fixture["lat"],
            "lng": fixture["lng"],
            "rating": fixture["rating"],
            "user_ratings_total": fixture["user_ratings_total"],
            "is_open": fixture["is_open"],
            "weekday_text": fixture["weekday_text"],
            "types": fixture["types"],
            "category": fixture["category"],
            "price_level": 2,
            "photo_refs": [],
            "distance_m": distance_m,
        }
    return None


def _mock_reviews(place_id: str) -> dict[str, Any]:
    return {"place_id": place_id, "photo_refs": [], "reviews": []}


def _mock_reverse_geocode(lat: float, lng: float) -> dict[str, Any]:
    closest = min(_FIXTURE_PLACES, key=lambda place: _haversine_m(lat, lng, place["lat"], place["lng"]))
    return {
        "formatted_address": closest["formatted_address"],
        "street_address": closest["name"],
        "address_components": [
            {"types": ["route"], "longText": closest["name"]},
            {"types": ["locality"], "longText": "Atlanta"},
        ],
    }


async def fetch_places_autocomplete(
    query: str,
    lat: float,
    lng: float,
    radius: int = 10_000,
    session_token: str | None = None,
    included_types: list[str] | None = None,
    tier: str = "system",
) -> list[dict[str, Any]]:
    if not query or len(query.strip()) < 2:
        return []

    rounded_lat = _round_coordinate(lat, 3)
    rounded_lng = _round_coordinate(lng, 3)
    q = query.strip()

    # Resolve effective place types: explicit caller > exact keyword match > none.
    # Only exact matches are used — prefix/substring matching caused false positives
    # (e.g. "publix".startswith("pub") → bar filter, hiding grocery stores).
    effective_types = included_types
    if effective_types is None:
        q_lower = q.lower()
        effective_types = _KEYWORD_TO_AUTOCOMPLETE_TYPES.get(q_lower)
    # Validate against supported primary types and cap at Google's limit of 5.
    if effective_types:
        effective_types = [t for t in effective_types if t in _VALID_AUTOCOMPLETE_PRIMARY_TYPES][:5]

    sorted_types_key = ",".join(sorted(effective_types or []))
    key = cache_key(
        "autocomplete",
        query=q.lower(),
        lat=rounded_lat,
        lng=rounded_lng,
        radius=radius,
        types=sorted_types_key,
    )

    async def loader() -> list[dict[str, Any]]:
        if PLACES_MOCK_MODE:
            return _mock_autocomplete(q)

        _ensure_google_places_configured()
        # Use locationBias (soft preference) rather than locationRestriction (hard
        # boundary) so results are biased toward the user but never silently excluded
        # when a relevant place lies just outside the radius. Honor the caller's
        # radius (with a 15 km floor) instead of forcing 50 km — the old 50 km floor
        # made results metro-wide rather than local. languageCode/regionCode keep
        # results in the user's locale.
        body: dict[str, Any] = {
            "input": q,
            "languageCode": "en",
            "regionCode": "US",
            "locationBias": {
                "circle": {
                    "center": {"latitude": lat, "longitude": lng},
                    "radius": min(50_000.0, max(float(radius), 15_000.0)),
                }
            },
        }
        if effective_types:
            body["includedPrimaryTypes"] = effective_types
        if session_token:
            body["sessionToken"] = session_token

        _record_google_call("autocomplete", tier=tier)
        response = await get_google_places_client().post(
            "https://places.googleapis.com/v1/places:autocomplete",
            headers=_headers(_AUTOCOMPLETE_FIELD_MASK),
            json=body,
        )
        response.raise_for_status()
        payload = response.json()

        suggestions = payload.get("suggestions", [])
        results: list[dict[str, Any]] = []
        for suggestion in suggestions:
            prediction = suggestion.get("placePrediction") or {}
            place_id = prediction.get("placeId")
            if not place_id:
                continue
            structured = prediction.get("structuredFormat") or {}
            main_text = (structured.get("mainText") or {}).get("text") or (prediction.get("text") or {}).get("text") or ""
            secondary_text = (structured.get("secondaryText") or {}).get("text") or ""
            types = prediction.get("types") or []
            results.append(
                {
                    "place_id": place_id,
                    "name": main_text,
                    "address": secondary_text,
                    "description": ((prediction.get("text") or {}).get("text") or main_text),
                    "types": types,
                    "category": _infer_category(types),
                    "lat": None,
                    "lng": None,
                    "distance_m": None,
                }
            )
        return results

    return await _resolve_cached("autocomplete", key, _AUTOCOMPLETE_CACHE, loader, tier=tier)


async def fetch_places_nearby(
    lat: float,
    lng: float,
    *,
    radius: int = 1_500,
    place_type: str = "restaurant",
    keyword: str = "",
    max_results: int = 20,
    tier: str = "system",
) -> list[dict[str, Any]]:
    del keyword  # Nearby billing control uses structured types, not text expansion.

    if place_type not in VALID_PLACE_TYPES:
        raise ValueError(f"Invalid place type: {place_type}")
    if radius > 20_000:
        raise ValueError("Radius too large. Max 20000m.")

    rounded_lat = _round_coordinate(lat, 2)
    rounded_lng = _round_coordinate(lng, 2)
    key = cache_key(
        "nearby",
        lat=rounded_lat,
        lng=rounded_lng,
        radius=radius,
        place_type=place_type,
    )

    async def loader() -> list[dict[str, Any]]:
        if PLACES_MOCK_MODE:
            return _fixture_places(place_type=place_type, lat=lat, lng=lng)[:max_results]

        _ensure_google_places_configured()
        included_types = _PLACE_TYPE_ALIASES[place_type]
        body = {
            "includedTypes": included_types,
            "maxResultCount": min(max_results, 20),
            "locationRestriction": {
                "circle": {
                    "center": {"latitude": lat, "longitude": lng},
                    "radius": float(radius),
                }
            },
            "rankPreference": "DISTANCE",
        }

        _record_google_call("nearby", tier=tier)
        response = await get_google_places_client().post(
            "https://places.googleapis.com/v1/places:searchNearby",
            headers=_headers(_NEARBY_FIELD_MASK),
            json=body,
        )
        response.raise_for_status()
        payload = response.json()

        results: list[dict[str, Any]] = []
        for place in payload.get("places", []):
            normalized = _normalize_nearby_place(place, lat, lng)
            if normalized:
                results.append(normalized)
        results.sort(key=lambda item: item.get("distance_m", 999999))
        return results[:max_results]

    return await _resolve_cached("nearby", key, _NEARBY_CACHE, loader, tier=tier)


async def fetch_place_detail(
    place_id: str,
    origin_lat: float = 0,
    origin_lng: float = 0,
    *,
    policy: FieldMaskPolicy = FieldMaskPolicy.BASIC,
    session_token: str | None = None,
    tier: str = "system",
) -> dict[str, Any] | None:
    if not place_id:
        return None

    key = cache_key("details", place_id=place_id, policy=policy.value)

    async def loader() -> dict[str, Any] | None:
        if PLACES_MOCK_MODE:
            return _mock_place_detail(place_id, origin_lat, origin_lng)

        _ensure_google_places_configured()
        encoded_place_id = quote(place_id, safe="")
        params: dict[str, str] = {}
        if session_token:
            params["sessionToken"] = session_token

        _record_google_call("details", tier=tier, policy=policy)
        async with httpx.AsyncClient(timeout=8.0) as client:
            response = await client.get(
                f"https://places.googleapis.com/v1/places/{encoded_place_id}",
                headers=_headers(_DETAIL_FIELD_MASKS[policy]),
                params=params,
            )
            if response.status_code == 404:
                return None
            response.raise_for_status()
            payload = response.json()

        return _normalize_place_detail(payload, origin_lat, origin_lng)

    return await _resolve_cached("details", key, _DETAILS_CACHE, loader, tier=tier)


async def fetch_place_reviews(place_id: str) -> dict[str, Any]:
    return {"place_id": place_id or "", "photo_refs": [], "reviews": []}


async def fetch_reverse_geocode(lat: float, lng: float, tier: str = "system") -> dict[str, Any]:
    rounded_lat = _round_coordinate(lat, 4)
    rounded_lng = _round_coordinate(lng, 4)
    key = cache_key("reverse", lat=rounded_lat, lng=rounded_lng)

    async def loader() -> dict[str, Any]:
        if PLACES_MOCK_MODE:
            return _mock_reverse_geocode(lat, lng)

        _ensure_google_places_configured()
        _record_google_call("reverse_geocode", tier=tier)
        async with httpx.AsyncClient(timeout=6.0) as client:
            response = await client.get(
                f"https://geocode.googleapis.com/v4beta/geocode/location/{lat},{lng}",
                headers=_headers(_REVERSE_FIELD_MASK),
            )
            response.raise_for_status()
            payload = response.json()

        results = payload.get("results") or []
        if not results:
            return {
                "formatted_address": "",
                "street_address": "",
                "address_components": [],
            }
        best = results[0]
        components = best.get("addressComponents") or []
        return {
            "formatted_address": best.get("formattedAddress", ""),
            "street_address": _street_label_from_components(components),
            "address_components": components,
        }

    return await _resolve_cached("reverse", key, _REVERSE_CACHE, loader, tier=tier)


async def fetch_places_text_search(
    query: str,
    lat: float,
    lng: float,
    radius: int = 5_000,
    max_results: int = 20,
    tier: str = "system",
) -> list[dict[str, Any]]:
    """Distance-ranked text search via Google Places searchText API.

    Results are ordered by proximity to (lat, lng) so chains like "Starbucks"
    return the nearest location first.  Cached for 5 minutes per (query, area).
    """
    if not query or len(query.strip()) < 2:
        return []

    rounded_lat = _round_coordinate(lat, 3)
    rounded_lng = _round_coordinate(lng, 3)
    q = query.strip()

    key = cache_key(
        "text_search",
        query=q.lower(),
        lat=rounded_lat,
        lng=rounded_lng,
        radius=min(radius, 20_000),
    )

    async def loader() -> list[dict[str, Any]]:
        if PLACES_MOCK_MODE:
            return await fetch_places_autocomplete(q, lat, lng, radius=radius, tier=tier)

        _ensure_google_places_configured()
        body: dict[str, Any] = {
            "textQuery": q,
            "locationBias": {
                "circle": {
                    "center": {"latitude": lat, "longitude": lng},
                    "radius": max(float(radius), 20_000.0),
                }
            },
            # Google rejects DISTANCE together with locationBias. Keep the bias
            # for ordinary names/addresses, then distance-sort the coordinates
            # locally below. pageSize is the current replacement for the
            # deprecated maxResultCount field.
            "pageSize": min(max_results, 20),
        }

        _record_google_call("text_search", tier=tier)
        response = await get_google_places_client().post(
            "https://places.googleapis.com/v1/places:searchText",
            headers=_headers(_TEXT_SEARCH_FIELD_MASK),
            json=body,
        )
        response.raise_for_status()
        payload = response.json()

        places = payload.get("places", [])
        results: list[dict[str, Any]] = []
        for p in places:
            display_name = (p.get("displayName") or {}).get("text") or ""
            address = p.get("shortFormattedAddress") or p.get("formattedAddress") or ""
            loc = p.get("location") or {}
            place_id = p.get("id") or ""
            types = p.get("types") or []
            distance_m = _haversine_m(lat, lng, loc.get("latitude"), loc.get("longitude")) if (
                loc.get("latitude") is not None and loc.get("longitude") is not None
            ) else None
            results.append(
                {
                    "place_id": place_id,
                    "name": display_name,
                    "address": address,
                    "description": f"{display_name}, {address}" if address else display_name,
                    "types": types,
                    "category": _infer_category(types),
                    "lat": loc.get("latitude"),
                    "lng": loc.get("longitude"),
                    "distance_m": distance_m,
                }
            )
        return sorted(
            results,
            key=lambda place: place["distance_m"] if place["distance_m"] is not None else float("inf"),
        )[:max_results]

    return await _resolve_cached("text_search", key, _TEXT_SEARCH_CACHE, loader, tier=tier)
