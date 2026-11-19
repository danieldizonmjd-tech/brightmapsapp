"""
Unified caching layer for BrightMaps/WalkMaps backend.

This module provides a centralized cache management system with namespace support,
consistent key generation, and monitoring capabilities.

Performance targets:
- Shadow fetch: < 800ms (with cache: < 50ms)
- Route scoring: < 2s first request (with cache: < 200ms)
- OSM queries: < 500ms (with cache: < 20ms)
"""

from __future__ import annotations

import hashlib
import json
import logging
import time
from functools import wraps
from typing import Any, Callable, Optional, TypeVar

from cachetools import TTLCache

from backend.redis_store import sync_clear_namespace, sync_delete, sync_get_json, sync_set_json

logger = logging.getLogger("brightmaps.cache")

F = TypeVar("F", bound=Callable[..., Any])


class BrightMapsCache:
    """
    Unified caching layer with namespace support.
    
    Provides consistent cache management across the application with:
    - Namespace isolation for different data types
    - Configurable TTL and size per namespace
    - Consistent key generation
    - Cache statistics for monitoring
    - Decorator support for easy integration
    """

    def __init__(self) -> None:
        self._caches: dict[str, TTLCache] = {}
        self._cache_configs: dict[str, dict[str, int]] = {
            "shadows": {"maxsize": 100, "ttl": 900},       # 15 min
            "buildings": {"maxsize": 200, "ttl": 3600},    # 1 hour
            "trees": {"maxsize": 200, "ttl": 3600},        # 1 hour
            "routes": {"maxsize": 50, "ttl": 300},         # 5 min
            "osm_queries": {"maxsize": 500, "ttl": 3600},  # 1 hour
            "aqi": {"maxsize": 100, "ttl": 900},           # 15 min
            "crime": {"maxsize": 50, "ttl": 1800},         # 30 min
            "transit": {"maxsize": 50, "ttl": 3600},       # 1 hour
            "landmarks": {"maxsize": 500, "ttl": 3600},    # 1 hour
            "places": {"maxsize": 400, "ttl": 900},        # 15 min
            "elevation": {"maxsize": 100, "ttl": 600},     # 10 min
            "bike_infra": {"maxsize": 50, "ttl": 3600},    # 1 hour
            "sidewalks": {"maxsize": 50, "ttl": 3600},     # 1 hour
            "neighborhood": {"maxsize": 240, "ttl": 600},  # 10 min
            "scooters": {"maxsize": 100, "ttl": 60},       # 1 min
        }
        self._hits: dict[str, int] = {}
        self._misses: dict[str, int] = {}

    def _get_cache(self, namespace: str) -> TTLCache:
        """Get or create the TTLCache for a namespace."""
        if namespace not in self._caches:
            config = self._cache_configs.get(
                namespace, {"maxsize": 100, "ttl": 600}
            )
            self._caches[namespace] = TTLCache(
                maxsize=config["maxsize"], ttl=config["ttl"]
            )
            self._hits[namespace] = 0
            self._misses[namespace] = 0
        return self._caches[namespace]

    def get(self, namespace: str, key: str) -> Optional[Any]:
        """
        Get a value from the cache.
        
        Args:
            namespace: Cache namespace (e.g., 'shadows', 'buildings')
            key: Cache key
            
        Returns:
            Cached value or None if not found/expired
        """
        cache = self._get_cache(namespace)
        value = cache.get(key)
        if value is not None:
            self._hits[namespace] = self._hits.get(namespace, 0) + 1
            logger.debug("Cache hit: %s:%s", namespace, key[:32])
            return value

        redis_value = sync_get_json(namespace, key)
        if redis_value is not None:
            cache[key] = redis_value
            self._hits[namespace] = self._hits.get(namespace, 0) + 1
            logger.debug("Redis cache hit: %s:%s", namespace, key[:32])
            return redis_value

        self._misses[namespace] = self._misses.get(namespace, 0) + 1
        logger.debug("Cache miss: %s:%s", namespace, key[:32])
        return None

    def set(self, namespace: str, key: str, value: Any) -> None:
        """
        Set a value in the cache.
        
        Args:
            namespace: Cache namespace
            key: Cache key
            value: Value to cache
        """
        cache = self._get_cache(namespace)
        cache[key] = value
        ttl = int(getattr(cache, "ttl", self._cache_configs.get(namespace, {}).get("ttl", 600)))
        sync_set_json(namespace, key, value, ttl)
        logger.debug("Cache set: %s:%s", namespace, key[:32])

    def delete(self, namespace: str, key: str) -> bool:
        """
        Delete a value from the cache.
        
        Args:
            namespace: Cache namespace
            key: Cache key
            
        Returns:
            True if key was deleted, False if not found
        """
        cache = self._get_cache(namespace)
        if key in cache:
            del cache[key]
            sync_delete(namespace, key)
            return True
        return sync_delete(namespace, key)

    def clear_namespace(self, namespace: str) -> int:
        """
        Clear all entries in a namespace.
        
        Args:
            namespace: Cache namespace to clear
            
        Returns:
            Number of entries cleared
        """
        if namespace in self._caches:
            count = len(self._caches[namespace])
            self._caches[namespace].clear()
            count += sync_clear_namespace(namespace)
            logger.info("Cleared %d entries from namespace: %s", count, namespace)
            return count
        return sync_clear_namespace(namespace)

    def clear_all(self) -> int:
        """
        Clear all caches.
        
        Returns:
            Total number of entries cleared
        """
        total = sum(len(c) for c in self._caches.values())
        for namespace, namespace_cache in self._caches.items():
            namespace_cache.clear()
            total += sync_clear_namespace(namespace)
        logger.info("Cleared all caches: %d total entries", total)
        return total

    @staticmethod
    def cache_key(*args: Any, **kwargs: Any) -> str:
        """
        Generate a consistent cache key from arguments.
        
        Handles various types including floats (rounded for consistency),
        dicts, lists, and primitives.
        
        Args:
            *args: Positional arguments to include in key
            **kwargs: Keyword arguments to include in key
            
        Returns:
            MD5 hash string of the serialized arguments
        """

        def normalize(val: Any) -> Any:
            if isinstance(val, float):
                return round(val, 6)
            elif isinstance(val, dict):
                return {k: normalize(v) for k, v in sorted(val.items())}
            elif isinstance(val, (list, tuple)):
                return [normalize(v) for v in val]
            return val

        normalized_args = [normalize(a) for a in args]
        normalized_kwargs = normalize(kwargs)
        key_data = json.dumps(
            {"args": normalized_args, "kwargs": normalized_kwargs},
            sort_keys=True,
            default=str,
        )
        return hashlib.md5(key_data.encode()).hexdigest()

    def cached(
        self,
        namespace: str,
        key_fn: Optional[Callable[..., str]] = None,
        ttl_override: Optional[int] = None,
    ) -> Callable[[F], F]:
        """
        Decorator for caching function results.
        
        Args:
            namespace: Cache namespace to use
            key_fn: Optional function to generate cache key from args.
                   If None, uses cache_key(*args, **kwargs)
            ttl_override: Optional TTL override for this function's cache entries
            
        Returns:
            Decorated function
            
        Example:
            @cache.cached("shadows", key_fn=lambda bbox, dt: f"{bbox}_{dt.hour}")
            def compute_shadows(bbox, dt):
                ...
        """

        def decorator(func: F) -> F:
            @wraps(func)
            def wrapper(*args: Any, **kwargs: Any) -> Any:
                if key_fn:
                    key = key_fn(*args, **kwargs)
                else:
                    key = self.cache_key(*args, **kwargs)

                cached_value = self.get(namespace, key)
                if cached_value is not None:
                    return cached_value

                result = func(*args, **kwargs)
                self.set(namespace, key, result)
                return result

            @wraps(func)
            async def async_wrapper(*args: Any, **kwargs: Any) -> Any:
                if key_fn:
                    key = key_fn(*args, **kwargs)
                else:
                    key = self.cache_key(*args, **kwargs)

                cached_value = self.get(namespace, key)
                if cached_value is not None:
                    return cached_value

                result = await func(*args, **kwargs)
                self.set(namespace, key, result)
                return result

            import asyncio
            if asyncio.iscoroutinefunction(func):
                return async_wrapper  # type: ignore
            return wrapper  # type: ignore

        return decorator

    def get_stats(self) -> dict[str, Any]:
        """
        Get cache statistics for monitoring.
        
        Returns:
            Dict with per-namespace stats including size, maxsize, ttl,
            hits, misses, and hit ratio
        """
        stats: dict[str, Any] = {"namespaces": {}, "totals": {}}
        total_size = 0
        total_hits = 0
        total_misses = 0

        for namespace, cache in self._caches.items():
            hits = self._hits.get(namespace, 0)
            misses = self._misses.get(namespace, 0)
            total = hits + misses
            hit_ratio = hits / total if total > 0 else 0.0

            stats["namespaces"][namespace] = {
                "size": len(cache),
                "maxsize": cache.maxsize,
                "ttl": cache.ttl,
                "hits": hits,
                "misses": misses,
                "hit_ratio": round(hit_ratio, 3),
            }
            total_size += len(cache)
            total_hits += hits
            total_misses += misses

        total_requests = total_hits + total_misses
        stats["totals"] = {
            "total_size": total_size,
            "total_hits": total_hits,
            "total_misses": total_misses,
            "overall_hit_ratio": round(
                total_hits / total_requests if total_requests > 0 else 0.0, 3
            ),
        }
        return stats


def cache_bbox_result(
    namespace: str, precision: int = 3
) -> Callable[[F], F]:
    """
    Decorator for functions that take bbox and return spatial data.
    
    Generates cache keys based on rounded bbox coordinates.
    
    Args:
        namespace: Cache namespace to use
        precision: Decimal precision for coordinate rounding (default 3 = ~100m)
        
    Example:
        @cache_bbox_result("buildings")
        async def fetch_buildings(south, west, north, east):
            ...
    """

    def decorator(func: F) -> F:
        @wraps(func)
        async def async_wrapper(
            south: float, west: float, north: float, east: float, *args: Any, **kwargs: Any
        ) -> Any:
            key = (
                f"{round(south, precision)},{round(west, precision)},"
                f"{round(north, precision)},{round(east, precision)}"
            )
            if args or kwargs:
                key += "_" + cache.cache_key(*args, **kwargs)

            cached = cache.get(namespace, key)
            if cached is not None:
                return cached

            result = await func(south, west, north, east, *args, **kwargs)
            cache.set(namespace, key, result)
            return result

        @wraps(func)
        def sync_wrapper(
            south: float, west: float, north: float, east: float, *args: Any, **kwargs: Any
        ) -> Any:
            key = (
                f"{round(south, precision)},{round(west, precision)},"
                f"{round(north, precision)},{round(east, precision)}"
            )
            if args or kwargs:
                key += "_" + cache.cache_key(*args, **kwargs)

            cached = cache.get(namespace, key)
            if cached is not None:
                return cached

            result = func(south, west, north, east, *args, **kwargs)
            cache.set(namespace, key, result)
            return result

        import asyncio
        if asyncio.iscoroutinefunction(func):
            return async_wrapper  # type: ignore
        return sync_wrapper  # type: ignore

    return decorator


def invalidate_area(lat: float, lng: float, radius_m: float = 1000) -> int:
    """
    Invalidate cache entries for an area (when data updates).
    
    This is a heuristic invalidation that clears entries from spatial
    namespaces. For precise invalidation, track specific keys.
    
    Args:
        lat: Center latitude
        lng: Center longitude
        radius_m: Radius in meters (default 1000)
        
    Returns:
        Number of namespaces cleared
    """
    spatial_namespaces = [
        "shadows",
        "buildings",
        "trees",
        "crime",
        "landmarks",
        "bike_infra",
        "sidewalks",
    ]
    cleared = 0
    for ns in spatial_namespaces:
        if cache.clear_namespace(ns) > 0:
            cleared += 1
    logger.info(
        "Invalidated area (%.4f, %.4f, %.0fm): %d namespaces",
        lat, lng, radius_m, cleared,
    )
    return cleared


# Global singleton instance
cache = BrightMapsCache()
