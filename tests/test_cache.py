"""
Tests for the unified caching layer and database module.

Tests cache operations, TTL expiration, key generation,
and database CRUD operations.
"""

from __future__ import annotations

import asyncio
import time
from pathlib import Path
from unittest.mock import patch

import pytest

from backend.cache import BrightMapsCache, cache, cache_bbox_result, invalidate_area
from backend.db import (
    DB_PATH,
    cleanup_expired,
    get_building_height,
    get_building_heights_bulk,
    get_db,
    get_db_stats,
    get_route_score,
    get_shade_forecast,
    init_db,
    log_route,
    set_building_height,
    set_route_score,
    set_shade_forecast,
)


# ── Cache Tests ────────────────────────────────────────────────────


class TestBrightMapsCache:
    """Tests for BrightMapsCache class."""

    def setup_method(self) -> None:
        """Create a fresh cache instance for each test."""
        self.cache = BrightMapsCache()

    def test_get_miss_returns_none(self) -> None:
        """Cache miss should return None."""
        result = self.cache.get("shadows", "nonexistent_key")
        assert result is None

    def test_set_and_get(self) -> None:
        """Basic set and get should work."""
        self.cache.set("shadows", "test_key", {"data": [1, 2, 3]})
        result = self.cache.get("shadows", "test_key")
        assert result == {"data": [1, 2, 3]}

    def test_namespace_isolation(self) -> None:
        """Values in different namespaces should be isolated."""
        self.cache.set("shadows", "key1", "shadow_value")
        self.cache.set("buildings", "key1", "building_value")

        assert self.cache.get("shadows", "key1") == "shadow_value"
        assert self.cache.get("buildings", "key1") == "building_value"

    def test_delete(self) -> None:
        """Delete should remove a key."""
        self.cache.set("shadows", "to_delete", "value")
        assert self.cache.get("shadows", "to_delete") == "value"

        result = self.cache.delete("shadows", "to_delete")
        assert result is True
        assert self.cache.get("shadows", "to_delete") is None

    def test_delete_nonexistent(self) -> None:
        """Delete of nonexistent key should return False."""
        result = self.cache.delete("shadows", "nonexistent")
        assert result is False

    def test_clear_namespace(self) -> None:
        """Clear namespace should remove all keys in that namespace."""
        self.cache.set("shadows", "key1", "v1")
        self.cache.set("shadows", "key2", "v2")
        self.cache.set("buildings", "key1", "v3")

        cleared = self.cache.clear_namespace("shadows")
        assert cleared == 2
        assert self.cache.get("shadows", "key1") is None
        assert self.cache.get("shadows", "key2") is None
        assert self.cache.get("buildings", "key1") == "v3"

    def test_clear_all(self) -> None:
        """Clear all should remove all entries from all namespaces."""
        self.cache.set("shadows", "key1", "v1")
        self.cache.set("buildings", "key1", "v2")
        self.cache.set("trees", "key1", "v3")

        cleared = self.cache.clear_all()
        assert cleared == 3
        assert self.cache.get("shadows", "key1") is None
        assert self.cache.get("buildings", "key1") is None
        assert self.cache.get("trees", "key1") is None


class TestCacheKey:
    """Tests for cache key generation."""

    def test_cache_key_simple(self) -> None:
        """Simple arguments should produce consistent keys."""
        key1 = BrightMapsCache.cache_key("arg1", 123, True)
        key2 = BrightMapsCache.cache_key("arg1", 123, True)
        assert key1 == key2
        assert len(key1) == 32  # MD5 hex length

    def test_cache_key_different_args(self) -> None:
        """Different arguments should produce different keys."""
        key1 = BrightMapsCache.cache_key("arg1", 123)
        key2 = BrightMapsCache.cache_key("arg1", 124)
        assert key1 != key2

    def test_cache_key_float_rounding(self) -> None:
        """Floats should be rounded for consistency (6 decimal places)."""
        # 6 decimal places = ~0.1m precision, good for coordinates
        key1 = BrightMapsCache.cache_key(33.7491234, -84.3881234)
        key2 = BrightMapsCache.cache_key(33.7491234, -84.3881234)
        assert key1 == key2
        
        # Very close values (within 0.0000001) should produce same key
        key3 = BrightMapsCache.cache_key(33.74912340001, -84.38812340001)
        assert key1 == key3

    def test_cache_key_dict_order(self) -> None:
        """Dict key order should not affect cache key."""
        key1 = BrightMapsCache.cache_key({"a": 1, "b": 2})
        key2 = BrightMapsCache.cache_key({"b": 2, "a": 1})
        assert key1 == key2

    def test_cache_key_kwargs(self) -> None:
        """Kwargs should be included in key."""
        key1 = BrightMapsCache.cache_key("arg1", mode="pedestrian")
        key2 = BrightMapsCache.cache_key("arg1", mode="cyclist")
        assert key1 != key2


class TestCachedDecorator:
    """Tests for @cached decorator."""

    def setup_method(self) -> None:
        self.cache = BrightMapsCache()
        self.call_count = 0

    def test_cached_sync_function(self) -> None:
        """Sync function should be cached."""

        @self.cache.cached("shadows")
        def expensive_computation(x: int, y: int) -> int:
            self.call_count += 1
            return x + y

        result1 = expensive_computation(1, 2)
        result2 = expensive_computation(1, 2)
        result3 = expensive_computation(1, 3)

        assert result1 == 3
        assert result2 == 3
        assert result3 == 4
        assert self.call_count == 2  # Called twice (1,2) and (1,3)

    def test_cached_async_function(self) -> None:
        """Async function should be cached."""

        @self.cache.cached("shadows")
        async def async_computation(x: int) -> int:
            self.call_count += 1
            return x * 2

        result1 = asyncio.run(async_computation(5))
        result2 = asyncio.run(async_computation(5))

        assert result1 == 10
        assert result2 == 10
        assert self.call_count == 1

    def test_cached_with_custom_key_fn(self) -> None:
        """Custom key function should be used."""

        @self.cache.cached("shadows", key_fn=lambda x, y: f"{x}_{y}")
        def with_custom_key(x: int, y: int) -> int:
            self.call_count += 1
            return x + y

        result1 = with_custom_key(1, 2)
        result2 = with_custom_key(1, 2)

        assert result1 == 3
        assert result2 == 3
        assert self.call_count == 1


class TestCacheBboxDecorator:
    """Tests for @cache_bbox_result decorator."""

    def test_bbox_caching(self) -> None:
        """Bbox results should be cached."""
        call_count = 0

        @cache_bbox_result("buildings")
        async def fetch_buildings(s: float, w: float, n: float, e: float) -> list:
            nonlocal call_count
            call_count += 1
            return [{"id": 1}]

        result1 = asyncio.run(fetch_buildings(33.74, -84.39, 33.76, -84.37))
        result2 = asyncio.run(fetch_buildings(33.74, -84.39, 33.76, -84.37))

        assert result1 == [{"id": 1}]
        assert result2 == [{"id": 1}]
        assert call_count == 1


class TestCacheStats:
    """Tests for cache statistics."""

    def test_stats_structure(self) -> None:
        """Stats should have correct structure."""
        c = BrightMapsCache()
        c.set("shadows", "k1", "v1")
        c.get("shadows", "k1")  # hit
        c.get("shadows", "k2")  # miss

        stats = c.get_stats()

        assert "namespaces" in stats
        assert "totals" in stats
        assert stats["namespaces"]["shadows"]["size"] == 1
        assert stats["namespaces"]["shadows"]["hits"] == 1
        assert stats["namespaces"]["shadows"]["misses"] == 1
        assert stats["namespaces"]["shadows"]["hit_ratio"] == 0.5

    def test_stats_totals(self) -> None:
        """Totals should aggregate across namespaces."""
        c = BrightMapsCache()
        c.set("shadows", "k1", "v1")
        c.set("buildings", "k1", "v2")
        c.get("shadows", "k1")
        c.get("buildings", "k1")

        stats = c.get_stats()

        assert stats["totals"]["total_size"] == 2
        assert stats["totals"]["total_hits"] == 2
        assert stats["totals"]["total_misses"] == 0


class TestInvalidateArea:
    """Tests for area invalidation."""

    def test_invalidate_area_clears_spatial_caches(self) -> None:
        """Invalidate area should clear spatial namespaces."""
        cache.set("shadows", "k1", "v1")
        cache.set("buildings", "k2", "v2")

        cleared = invalidate_area(33.749, -84.388)

        assert cleared >= 2
        assert cache.get("shadows", "k1") is None
        assert cache.get("buildings", "k2") is None


# ── Database Tests ─────────────────────────────────────────────────


class TestDatabase:
    """Tests for database operations."""

    @pytest.fixture(autouse=True)
    def setup_test_db(self, tmp_path: Path) -> None:
        """Use a temporary database for each test."""
        test_db = tmp_path / "test.db"
        with patch("backend.db.DB_PATH", test_db):
            init_db()
            yield

    def test_init_db_creates_tables(self, tmp_path: Path) -> None:
        """init_db should create all required tables."""
        test_db = tmp_path / "test2.db"
        with patch("backend.db.DB_PATH", test_db):
            init_db()
            with get_db() as conn:
                cursor = conn.execute(
                    "SELECT name FROM sqlite_master WHERE type='table'"
                )
                tables = {row["name"] for row in cursor.fetchall()}

            assert "building_heights" in tables
            assert "shade_forecasts" in tables
            assert "route_scores" in tables
            assert "user_preferences" in tables
            assert "route_history" in tables


class TestBuildingHeights:
    """Tests for building height operations."""

    @pytest.fixture(autouse=True)
    def setup_test_db(self, tmp_path: Path) -> None:
        test_db = tmp_path / "test.db"
        with patch("backend.db.DB_PATH", test_db):
            init_db()
            yield

    def test_set_and_get_building_height(self, tmp_path: Path) -> None:
        """Should store and retrieve building height."""
        test_db = tmp_path / "test.db"
        with patch("backend.db.DB_PATH", test_db):
            set_building_height("way/123456", 25.5, "osm", 0.9)
            result = get_building_height("way/123456")

            assert result is not None
            assert result["height_m"] == 25.5
            assert result["source"] == "osm"
            assert result["confidence"] == 0.9

    def test_get_nonexistent_building(self, tmp_path: Path) -> None:
        """Should return None for nonexistent building."""
        test_db = tmp_path / "test.db"
        with patch("backend.db.DB_PATH", test_db):
            result = get_building_height("way/999999")
            assert result is None

    def test_get_building_heights_bulk(self, tmp_path: Path) -> None:
        """Should retrieve multiple building heights."""
        test_db = tmp_path / "test.db"
        with patch("backend.db.DB_PATH", test_db):
            set_building_height("way/1", 10.0, "osm")
            set_building_height("way/2", 20.0, "lidar")
            set_building_height("way/3", 30.0, "estimated")

            results = get_building_heights_bulk(["way/1", "way/2", "way/4"])

            assert len(results) == 2
            assert results["way/1"]["height_m"] == 10.0
            assert results["way/2"]["height_m"] == 20.0
            assert "way/4" not in results


class TestShadeForecasts:
    """Tests for shade forecast operations."""

    @pytest.fixture(autouse=True)
    def setup_test_db(self, tmp_path: Path) -> None:
        test_db = tmp_path / "test.db"
        with patch("backend.db.DB_PATH", test_db):
            init_db()
            yield

    def test_set_and_get_shade_forecast(self, tmp_path: Path) -> None:
        """Should store and retrieve shade forecast."""
        test_db = tmp_path / "test.db"
        with patch("backend.db.DB_PATH", test_db):
            forecast = [0.1 * i for i in range(24)]
            set_shade_forecast("seg_123", "2025-01-15", forecast)

            result = get_shade_forecast("seg_123", "2025-01-15")

            assert result is not None
            assert len(result) == 24
            assert result[0] == 0.0
            assert result[10] == pytest.approx(1.0)

    def test_get_nonexistent_forecast(self, tmp_path: Path) -> None:
        """Should return None for nonexistent forecast."""
        test_db = tmp_path / "test.db"
        with patch("backend.db.DB_PATH", test_db):
            result = get_shade_forecast("nonexistent", "2025-01-15")
            assert result is None


class TestRouteScores:
    """Tests for route score operations."""

    @pytest.fixture(autouse=True)
    def setup_test_db(self, tmp_path: Path) -> None:
        test_db = tmp_path / "test.db"
        with patch("backend.db.DB_PATH", test_db):
            init_db()
            yield

    def test_set_and_get_route_score(self, tmp_path: Path) -> None:
        """Should store and retrieve route scores."""
        test_db = tmp_path / "test.db"
        with patch("backend.db.DB_PATH", test_db):
            scores = {"shade": 0.8, "safety": 0.9, "overall": 0.85}
            set_route_score(
                "hash123",
                (33.749, -84.388),
                (33.760, -84.370),
                "pedestrian",
                scores,
            )

            result = get_route_score("hash123")

            assert result is not None
            assert result["scores"]["shade"] == 0.8
            assert result["scores"]["overall"] == 0.85

    def test_get_nonexistent_route_score(self, tmp_path: Path) -> None:
        """Should return None for nonexistent route."""
        test_db = tmp_path / "test.db"
        with patch("backend.db.DB_PATH", test_db):
            result = get_route_score("nonexistent")
            assert result is None


class TestRouteHistory:
    """Tests for route history logging."""

    @pytest.fixture(autouse=True)
    def setup_test_db(self, tmp_path: Path) -> None:
        test_db = tmp_path / "test.db"
        with patch("backend.db.DB_PATH", test_db):
            init_db()
            yield

    def test_log_route(self, tmp_path: Path) -> None:
        """Should log a route request."""
        test_db = tmp_path / "test.db"
        with patch("backend.db.DB_PATH", test_db):
            row_id = log_route(
                (33.749, -84.388),
                (33.760, -84.370),
                "pedestrian",
                user_id="user123",
                comfort_score=85.5,
            )

            assert row_id > 0

            with get_db() as conn:
                cursor = conn.execute(
                    "SELECT * FROM route_history WHERE id = ?", (row_id,)
                )
                row = cursor.fetchone()

            assert row is not None
            assert row["user_id"] == "user123"
            assert row["mode"] == "pedestrian"
            assert row["comfort_score"] == 85.5


class TestDatabaseStats:
    """Tests for database statistics."""

    @pytest.fixture(autouse=True)
    def setup_test_db(self, tmp_path: Path) -> None:
        test_db = tmp_path / "test.db"
        with patch("backend.db.DB_PATH", test_db):
            init_db()
            yield

    def test_get_db_stats(self, tmp_path: Path) -> None:
        """Should return database statistics."""
        test_db = tmp_path / "test.db"
        with patch("backend.db.DB_PATH", test_db):
            set_building_height("way/1", 10.0, "osm")
            set_building_height("way/2", 20.0, "osm")

            stats = get_db_stats()

            assert "file_size_mb" in stats
            assert "tables" in stats
            assert stats["tables"]["building_heights"] == 2
