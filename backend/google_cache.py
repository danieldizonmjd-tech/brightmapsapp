"""Redis-backed cache for Google Maps API calls."""
from __future__ import annotations

import hashlib
import json
import logging
import threading
from typing import Any, Optional

from backend.redis_store import sync_clear_namespace, sync_delete, sync_get_json, sync_set_json

logger = logging.getLogger("brightmaps.google_cache")

CACHE_PREFIX = "google_api:"

CACHE_TTLS = {
    "places_autocomplete": 86400,
    "places_details": 86400 * 7,
    "places_nearby": 3600,
    "places_text_search": 3600,
    "places_reviews": 86400 * 7,
    "directions": 300,
    "directions_transit": 120,
    "geocoding": 86400 * 30,
    "reverse_geocoding": 86400 * 30,
    "default": 900,
}

_stats_lock = threading.Lock()
_stats = {"hits": 0, "misses": 0, "evictions": 0, "errors": 0}


def cache_stats() -> dict:
    with _stats_lock:
        total = _stats["hits"] + _stats["misses"]
        rate = round(_stats["hits"] / max(total, 1) * 100, 1)
        return {**_stats, "total": total, "hit_rate_pct": rate, "backend": "redis"}


def make_cache_key(category: str, **params) -> str:
    """Generate a deterministic cache key from category + sorted params."""
    filtered = {k: v for k, v in sorted(params.items()) if v is not None}
    raw = f"{category}:{json.dumps(filtered, sort_keys=True, default=str)}"
    return hashlib.sha256(raw.encode()).hexdigest()


def _redis_namespace(category: str) -> str:
    return f"{CACHE_PREFIX}{category}"


def _entry_key(category: str, positional_key: Any | None, params: dict[str, Any]) -> str:
    if positional_key is not None:
        if params:
            raise TypeError("cache key may be positional or keyword params, not both")
        return make_cache_key(category, key=positional_key)
    return make_cache_key(category, **params)


def cache_get(category: str, *args: Any, **params) -> Optional[Any]:
    """Retrieve a cached response from Redis. Returns None on miss."""
    if len(args) > 1:
        raise TypeError("cache_get() accepts at most one positional cache key")
    key = _entry_key(category, args[0] if args else None, params)
    try:
        cached = sync_get_json(_redis_namespace(category), key)
    except Exception as exc:
        logger.warning("Cache read error: %s", exc)
        with _stats_lock:
            _stats["errors"] += 1
        return None

    with _stats_lock:
        if cached is None:
            _stats["misses"] += 1
        else:
            _stats["hits"] += 1
    return cached


def cache_set(category: str, *args: Any, **params) -> None:
    """Store a response in Redis using the category TTL."""
    if len(args) == 1:
        positional_key = None
        data = args[0]
    elif len(args) == 2:
        positional_key = args[0]
        data = args[1]
    else:
        raise TypeError("cache_set() expects data or cache key plus data")
    key = _entry_key(category, positional_key, params)
    ttl = CACHE_TTLS.get(category, CACHE_TTLS["default"])
    try:
        sync_set_json(_redis_namespace(category), key, data, ttl)
    except Exception as exc:
        logger.warning("Cache write error: %s", exc)
        with _stats_lock:
            _stats["errors"] += 1


def cache_invalidate(category: str, **params) -> None:
    """Remove a specific cache entry."""
    key = make_cache_key(category, **params)
    try:
        sync_delete(_redis_namespace(category), key)
    except Exception as exc:
        logger.warning("Cache invalidate error: %s", exc)
        with _stats_lock:
            _stats["errors"] += 1


def cache_purge_expired() -> int:
    """Redis handles expiry natively via TTL, so there is nothing to purge."""
    return 0


def cache_clear_category(category: str) -> int:
    """Clear all cache entries for a specific category namespace."""
    try:
        return sync_clear_namespace(_redis_namespace(category))
    except Exception as exc:
        logger.warning("Cache clear error: %s", exc)
        with _stats_lock:
            _stats["errors"] += 1
        return 0


def cache_size() -> dict:
    """Return cache metadata without scanning Redis in the request path."""
    return {
        "backend": "redis",
        "total_entries": None,
        "by_category": {},
        "disk_bytes": 0,
        "disk_mb": 0,
    }
