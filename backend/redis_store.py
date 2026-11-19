"""Shared Redis/Upstash cache helpers.

Redis is used as a cross-process L2 cache. Existing in-memory caches remain the
fast L1 path, and these helpers fail closed so local development keeps working
when Redis is not configured or temporarily unreachable.
"""
from __future__ import annotations

import json
import logging
import os
from typing import Any
from urllib.parse import quote, urlparse

from dotenv import load_dotenv
from cachetools import TTLCache

logger = logging.getLogger("brightmaps.redis")

load_dotenv()

_SYNC_CLIENT: Any | None = None
_ASYNC_CLIENT: Any | None = None


def redis_is_configured() -> bool:
    return _redis_url() is not None


def _redis_url() -> str | None:
    url = os.getenv("REDIS_URL") or os.getenv("UPSTASH_REDIS_URL")
    if url:
        if url.startswith("redis://") and "upstash.io" in url:
            return "rediss://" + url.removeprefix("redis://")
        return url

    rest_url = os.getenv("UPSTASH_REDIS_REST_URL")
    token = os.getenv("UPSTASH_REDIS_REST_TOKEN")
    if not rest_url or not token:
        return None

    host = urlparse(rest_url).hostname
    if not host:
        return None
    return f"rediss://default:{quote(token, safe='')}@{host}:6379"


def _key(namespace: str, key: str) -> str:
    prefix = os.getenv("REDIS_KEY_PREFIX", "brightmaps")
    return f"{prefix}:{namespace}:{key}"


def _json_dumps(value: Any) -> str:
    if hasattr(value, "model_dump"):
        value = value.model_dump(mode="json")
    return json.dumps(_json_ready(value), separators=(",", ":"))


def _json_ready(value: Any) -> Any:
    if hasattr(value, "model_dump"):
        return _json_ready(value.model_dump(mode="json"))
    if value is None or isinstance(value, (str, int, float, bool)):
        return value
    if isinstance(value, (list, tuple)):
        return [_json_ready(item) for item in value]
    if isinstance(value, dict):
        return {str(key): _json_ready(item) for key, item in value.items()}
    if hasattr(value, "isoformat"):
        return value.isoformat()
    raise TypeError(f"{type(value).__name__} is not JSON-cacheable")


def _json_loads(raw: str | bytes | None) -> Any | None:
    if raw is None:
        return None
    if isinstance(raw, bytes):
        raw = raw.decode("utf-8")
    return json.loads(raw)


def get_sync_redis() -> Any | None:
    global _SYNC_CLIENT
    if _SYNC_CLIENT is not None:
        return _SYNC_CLIENT

    url = _redis_url()
    if not url:
        return None

    try:
        import redis

        _SYNC_CLIENT = redis.Redis.from_url(
            url,
            decode_responses=True,
            socket_connect_timeout=2,
            socket_timeout=2,
            health_check_interval=30,
        )
        return _SYNC_CLIENT
    except Exception:
        logger.debug("Redis sync client unavailable", exc_info=True)
        return None


async def get_async_redis() -> Any | None:
    global _ASYNC_CLIENT
    if _ASYNC_CLIENT is not None:
        return _ASYNC_CLIENT

    url = _redis_url()
    if not url:
        return None

    try:
        import redis.asyncio as aioredis

        _ASYNC_CLIENT = aioredis.from_url(
            url,
            decode_responses=True,
            socket_connect_timeout=2,
            socket_timeout=2,
            health_check_interval=30,
        )
        return _ASYNC_CLIENT
    except Exception:
        logger.debug("Redis async client unavailable", exc_info=True)
        return None


def sync_get_json(namespace: str, key: str) -> Any | None:
    client = get_sync_redis()
    if client is None:
        return None
    try:
        return _json_loads(client.get(_key(namespace, key)))
    except Exception:
        logger.debug("Redis get failed for %s:%s", namespace, key[:32], exc_info=True)
        return None


def sync_set_json(namespace: str, key: str, value: Any, ttl_seconds: int) -> bool:
    client = get_sync_redis()
    if client is None:
        return False
    try:
        client.setex(_key(namespace, key), ttl_seconds, _json_dumps(value))
        return True
    except Exception:
        logger.debug("Redis set failed for %s:%s", namespace, key[:32], exc_info=True)
        return False


def sync_delete(namespace: str, key: str) -> bool:
    client = get_sync_redis()
    if client is None:
        return False
    try:
        return bool(client.delete(_key(namespace, key)))
    except Exception:
        logger.debug("Redis delete failed for %s:%s", namespace, key[:32], exc_info=True)
        return False


def sync_clear_namespace(namespace: str) -> int:
    client = get_sync_redis()
    if client is None:
        return 0
    pattern = _key(namespace, "*")
    deleted = 0
    try:
        for key in client.scan_iter(match=pattern, count=200):
            deleted += int(client.delete(key))
    except Exception:
        logger.debug("Redis namespace clear failed for %s", namespace, exc_info=True)
    return deleted


async def async_get_json(namespace: str, key: str) -> Any | None:
    client = await get_async_redis()
    if client is None:
        return None
    try:
        return _json_loads(await client.get(_key(namespace, key)))
    except Exception:
        logger.debug("Redis async get failed for %s:%s", namespace, key[:32], exc_info=True)
        return None


async def async_set_json(namespace: str, key: str, value: Any, ttl_seconds: int) -> bool:
    client = await get_async_redis()
    if client is None:
        return False
    try:
        await client.setex(_key(namespace, key), ttl_seconds, _json_dumps(value))
        return True
    except Exception:
        logger.debug("Redis async set failed for %s:%s", namespace, key[:32], exc_info=True)
        return False


async def async_get_text_key(key: str) -> str | None:
    client = await get_async_redis()
    if client is None:
        return None
    try:
        value = await client.get(key)
        return value if isinstance(value, str) else None
    except Exception:
        logger.debug("Redis async raw get failed for %s", key[:48], exc_info=True)
        return None


async def async_set_text_key(key: str, value: str, ttl_seconds: int) -> bool:
    client = await get_async_redis()
    if client is None:
        return False
    try:
        await client.setex(key, ttl_seconds, value)
        return True
    except Exception:
        logger.debug("Redis async raw set failed for %s", key[:48], exc_info=True)
        return False


async def close_redis_clients() -> None:
    global _SYNC_CLIENT, _ASYNC_CLIENT
    sync_client = _SYNC_CLIENT
    async_client = _ASYNC_CLIENT
    _SYNC_CLIENT = None
    _ASYNC_CLIENT = None

    if sync_client is not None:
        try:
            sync_client.close()
        except Exception:
            pass

    if async_client is not None:
        try:
            await async_client.aclose()
        except Exception:
            pass


class RedisBackedTTLCache(TTLCache):
    """TTLCache with Redis read-through/write-through for JSON-safe values."""

    def __init__(self, *args: Any, namespace: str, **kwargs: Any) -> None:
        super().__init__(*args, **kwargs)
        self.redis_namespace = namespace

    def __contains__(self, key: object) -> bool:
        if super().__contains__(key):
            return True
        redis_value = sync_get_json(self.redis_namespace, str(key))
        if redis_value is None:
            return False
        try:
            super().__setitem__(key, redis_value)
        except Exception:
            return False
        return True

    def __getitem__(self, key: Any) -> Any:
        try:
            return super().__getitem__(key)
        except KeyError:
            redis_value = sync_get_json(self.redis_namespace, str(key))
            if redis_value is None:
                raise
            super().__setitem__(key, redis_value)
            return redis_value

    def __setitem__(self, key: Any, value: Any) -> None:
        super().__setitem__(key, value)
        sync_set_json(self.redis_namespace, str(key), value, int(self.ttl))

    def get(self, key: Any, default: Any = None) -> Any:
        value = super().get(key, default)
        if value is not default:
            return value
        redis_value = sync_get_json(self.redis_namespace, str(key))
        if redis_value is None:
            return default
        try:
            super().__setitem__(key, redis_value)
        except Exception:
            return default
        return redis_value

    def pop(self, key: Any, default: Any = None) -> Any:
        sync_delete(self.redis_namespace, str(key))
        return super().pop(key, default)

    def clear(self) -> None:
        sync_clear_namespace(self.redis_namespace)
        super().clear()
