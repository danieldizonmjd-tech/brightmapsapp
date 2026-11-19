"""
Unit tests for backend.green_scorer.

Tests cover:
- Scoring logic with mock data
- Label generation for all score ranges
- Overpass query construction (via corridor poly string)
- Tree canopy percentage calculation
- Park proximity factor calculation
- Bonus/penalty computation
- Full route scoring
"""

from __future__ import annotations

import pytest
from unittest.mock import AsyncMock, patch, MagicMock

from backend.green_scorer import (
    GreenEstimate,
    GreenScorer,
    compute_green_score,
    green_to_label,
    compute_tree_canopy_pct,
    compute_park_proximity_factor,
    compute_street_bonuses,
    compute_penalties,
    fetch_green_features_corridor,
    score_route_green,
    _sample_route_points,
    _distance_metres,
    _cache_key_from_coords,
)


# ---------------------------------------------------------------------------
# Test Data Fixtures
# ---------------------------------------------------------------------------

# Sample route through Atlanta (Midtown to Piedmont Park area)
SAMPLE_ROUTE_COORDS = [
    [-84.385, 33.784],  # Start: Midtown
    [-84.383, 33.786],
    [-84.380, 33.788],
    [-84.377, 33.790],
    [-84.374, 33.792],  # End: Near Piedmont Park
]

# Simple short route
SHORT_ROUTE_COORDS = [
    [-84.385, 33.784],
    [-84.383, 33.786],
]

# Mock tree data
MOCK_TREES = [
    {"type": "tree", "lat": 33.785, "lng": -84.384, "radius": 4.0},
    {"type": "tree", "lat": 33.787, "lng": -84.381, "radius": 5.0},
    {"type": "tree", "lat": 33.789, "lng": -84.378, "radius": 4.0},
    {"type": "tree_row", "coords": [[-84.380, 33.788], [-84.378, 33.790]], "width": 6.0},
]

# Mock park data
MOCK_PARKS = [
    {
        "type": "park",
        "coords": [[-84.375, 33.790], [-84.370, 33.790], [-84.370, 33.795], [-84.375, 33.795]],
        "center": (-84.3725, 33.7925),
    },
]

# Mock street info
MOCK_STREET_INFO = [
    {"highway": "residential", "tree_lined": True, "surface": "asphalt", "center": (-84.383, 33.786)},
    {"highway": "pedestrian", "tree_lined": False, "surface": "paved", "center": (-84.380, 33.788)},
]

# Mock grass areas
MOCK_GRASS_AREAS = [
    {"type": "grass", "coords": [[-84.382, 33.786], [-84.381, 33.786], [-84.381, 33.787]], "center": (-84.3815, 33.7865)},
]

# Mock penalties
MOCK_PENALTIES = [
    {"type": "industrial", "coords": [[-84.390, 33.780], [-84.388, 33.780], [-84.388, 33.782]], "center": (-84.389, 33.781)},
]


# ---------------------------------------------------------------------------
# Label Generation Tests
# ---------------------------------------------------------------------------

class TestGreenToLabel:
    """Test the green_to_label function for all score ranges."""

    def test_tree_lined_paradise(self):
        assert green_to_label(0.85) == "Tree-Lined Paradise"
        assert green_to_label(0.80) == "Tree-Lined Paradise"
        assert green_to_label(1.0) == "Tree-Lined Paradise"

    def test_leafy_route(self):
        assert green_to_label(0.75) == "Leafy Route"
        assert green_to_label(0.60) == "Leafy Route"
        assert green_to_label(0.79) == "Leafy Route"

    def test_some_greenery(self):
        assert green_to_label(0.55) == "Some Greenery"
        assert green_to_label(0.40) == "Some Greenery"
        assert green_to_label(0.59) == "Some Greenery"

    def test_urban(self):
        assert green_to_label(0.35) == "Urban"
        assert green_to_label(0.20) == "Urban"
        assert green_to_label(0.39) == "Urban"

    def test_concrete_jungle(self):
        assert green_to_label(0.15) == "Concrete Jungle"
        assert green_to_label(0.0) == "Concrete Jungle"
        assert green_to_label(0.19) == "Concrete Jungle"


# ---------------------------------------------------------------------------
# Compute Green Score Tests
# ---------------------------------------------------------------------------

class TestComputeGreenScore:
    """Test the composite green score calculation."""

    def test_all_zeros_returns_zero(self):
        score = compute_green_score(
            tree_canopy_pct=0.0,
            park_proximity_factor=0.0,
            green_bonuses=0.0,
            penalties=0.0,
        )
        assert score == 0.0

    def test_full_canopy_and_park_gives_high_score(self):
        score = compute_green_score(
            tree_canopy_pct=100.0,
            park_proximity_factor=1.0,
            green_bonuses=0.2,
            penalties=0.0,
        )
        assert score >= 0.8
        assert score <= 1.0

    def test_score_clamped_to_unit_range(self):
        # Even with extreme bonuses
        score = compute_green_score(
            tree_canopy_pct=100.0,
            park_proximity_factor=1.0,
            green_bonuses=0.5,
            penalties=0.0,
        )
        assert 0.0 <= score <= 1.0

        # With extreme penalties
        score = compute_green_score(
            tree_canopy_pct=0.0,
            park_proximity_factor=0.0,
            green_bonuses=0.0,
            penalties=0.5,
        )
        assert score == 0.0

    def test_penalties_reduce_score(self):
        base_score = compute_green_score(
            tree_canopy_pct=50.0,
            park_proximity_factor=0.5,
            green_bonuses=0.0,
            penalties=0.0,
        )
        penalized_score = compute_green_score(
            tree_canopy_pct=50.0,
            park_proximity_factor=0.5,
            green_bonuses=0.0,
            penalties=0.3,
        )
        assert penalized_score < base_score

    def test_bonuses_increase_score(self):
        base_score = compute_green_score(
            tree_canopy_pct=30.0,
            park_proximity_factor=0.3,
            green_bonuses=0.0,
            penalties=0.0,
        )
        bonus_score = compute_green_score(
            tree_canopy_pct=30.0,
            park_proximity_factor=0.3,
            green_bonuses=0.3,
            penalties=0.0,
        )
        assert bonus_score > base_score

    def test_canopy_weight_is_50_percent(self):
        # 100% canopy should contribute 0.5 to base
        score = compute_green_score(
            tree_canopy_pct=100.0,
            park_proximity_factor=0.0,
            green_bonuses=0.0,
            penalties=0.0,
        )
        assert abs(score - 0.5) < 0.01

    def test_park_proximity_weight_is_30_percent(self):
        # Full park proximity should contribute 0.3 to base
        score = compute_green_score(
            tree_canopy_pct=0.0,
            park_proximity_factor=1.0,
            green_bonuses=0.0,
            penalties=0.0,
        )
        assert abs(score - 0.3) < 0.01


# ---------------------------------------------------------------------------
# Tree Canopy Percentage Tests
# ---------------------------------------------------------------------------

class TestComputeTreeCanopyPct:
    """Test tree canopy percentage calculation."""

    def test_empty_trees_returns_zero(self):
        pct, count = compute_tree_canopy_pct(SHORT_ROUTE_COORDS, [])
        assert pct == 0.0
        assert count == 0

    def test_empty_coords_returns_zero(self):
        pct, count = compute_tree_canopy_pct([], MOCK_TREES)
        assert pct == 0.0
        assert count == 0

    def test_trees_near_route_increase_canopy(self):
        # Trees very close to route points
        close_trees = [
            {"type": "tree", "lat": 33.784, "lng": -84.385, "radius": 10.0},  # Right on first point
        ]
        pct, count = compute_tree_canopy_pct(SHORT_ROUTE_COORDS, close_trees)
        assert pct > 0
        assert count > 0

    def test_distant_trees_no_canopy(self):
        # Trees far from route
        far_trees = [
            {"type": "tree", "lat": 34.0, "lng": -84.0, "radius": 5.0},
        ]
        pct, count = compute_tree_canopy_pct(SHORT_ROUTE_COORDS, far_trees)
        assert pct == 0.0
        assert count == 0

    def test_tree_row_contributes_to_canopy(self):
        # Tree row along route
        tree_row = [
            {"type": "tree_row", "coords": [[-84.385, 33.784], [-84.383, 33.786]], "width": 10.0},
        ]
        pct, count = compute_tree_canopy_pct(SHORT_ROUTE_COORDS, tree_row)
        assert pct > 0

    def test_percentage_capped_at_100(self):
        # Many trees everywhere
        dense_trees = [
            {"type": "tree", "lat": 33.784 + i * 0.001, "lng": -84.385 + i * 0.001, "radius": 50.0}
            for i in range(20)
        ]
        pct, count = compute_tree_canopy_pct(SHORT_ROUTE_COORDS, dense_trees)
        assert pct <= 100.0


# ---------------------------------------------------------------------------
# Park Proximity Factor Tests
# ---------------------------------------------------------------------------

class TestComputeParkProximityFactor:
    """Test park proximity factor calculation."""

    def test_no_parks_returns_zero_factor(self):
        factor, dist, passes = compute_park_proximity_factor(SHORT_ROUTE_COORDS, [])
        assert factor == 0.0
        assert dist == float("inf")
        assert passes is False

    def test_no_coords_returns_zero_factor(self):
        factor, dist, passes = compute_park_proximity_factor([], MOCK_PARKS)
        assert factor == 0.0

    def test_route_through_park_returns_high_factor(self):
        # Route that goes through the park (park center is at -84.3725, 33.7925)
        # Park bounds: [-84.375, 33.790] to [-84.370, 33.795]
        through_park_coords = [
            [-84.3725, 33.7925],  # At park center
            [-84.3720, 33.7930],  # Inside park bounds
        ]
        factor, dist, passes = compute_park_proximity_factor(through_park_coords, MOCK_PARKS)
        assert factor >= 0.7
        assert dist < 50

    def test_route_near_park_returns_medium_factor(self):
        # Route close to park but not through it
        near_park_coords = [
            [-84.376, 33.789],
            [-84.375, 33.790],
        ]
        factor, dist, passes = compute_park_proximity_factor(near_park_coords, MOCK_PARKS)
        assert factor > 0

    def test_distant_route_returns_zero_factor(self):
        # Route far from park
        far_coords = [
            [-84.400, 33.750],
            [-84.401, 33.751],
        ]
        factor, dist, passes = compute_park_proximity_factor(far_coords, MOCK_PARKS)
        assert factor == 0.0


# ---------------------------------------------------------------------------
# Street Bonuses Tests
# ---------------------------------------------------------------------------

class TestComputeStreetBonuses:
    """Test street attribute bonuses calculation."""

    def test_no_street_info_returns_zero(self):
        bonuses, sources = compute_street_bonuses(SHORT_ROUTE_COORDS, [], [])
        assert bonuses == 0.0
        assert sources == []

    def test_tree_lined_street_gives_bonus(self):
        tree_lined = [{"highway": "residential", "tree_lined": True, "surface": "asphalt", "center": (-84.384, 33.785)}]
        bonuses, sources = compute_street_bonuses(SHORT_ROUTE_COORDS, tree_lined, [])
        assert bonuses >= 0.2
        assert "tree-lined boulevard" in sources

    def test_pedestrian_street_gives_bonus(self):
        pedestrian = [{"highway": "pedestrian", "tree_lined": False, "surface": "paved", "center": (-84.384, 33.785)}]
        bonuses, sources = compute_street_bonuses(SHORT_ROUTE_COORDS, pedestrian, [])
        assert bonuses >= 0.1
        assert "pedestrian street" in sources

    def test_grass_surface_gives_bonus(self):
        grass_surface = [{"highway": "path", "tree_lined": False, "surface": "grass", "center": (-84.384, 33.785)}]
        bonuses, sources = compute_street_bonuses(SHORT_ROUTE_COORDS, grass_surface, [])
        assert bonuses >= 0.15
        assert "natural surface" in sources

    def test_grass_areas_give_small_bonus(self):
        bonuses, sources = compute_street_bonuses(SHORT_ROUTE_COORDS, [], MOCK_GRASS_AREAS)
        assert bonuses >= 0.05
        assert "grass areas nearby" in sources

    def test_combined_bonuses_capped(self):
        # All bonuses combined
        all_features = [
            {"highway": "pedestrian", "tree_lined": True, "surface": "grass", "center": (-84.384, 33.785)},
        ]
        bonuses, sources = compute_street_bonuses(SHORT_ROUTE_COORDS, all_features, MOCK_GRASS_AREAS)
        assert bonuses <= 0.5


# ---------------------------------------------------------------------------
# Penalties Tests
# ---------------------------------------------------------------------------

class TestComputePenalties:
    """Test penalty calculation for industrial/commercial areas."""

    def test_no_penalties_returns_zero(self):
        penalty, sources = compute_penalties(SHORT_ROUTE_COORDS, [])
        assert penalty == 0.0
        assert sources == []

    def test_industrial_zone_near_route_gives_penalty(self):
        # Route near industrial area
        near_industrial = [
            [-84.389, 33.781],
            [-84.388, 33.782],
        ]
        penalty, sources = compute_penalties(near_industrial, MOCK_PENALTIES)
        assert penalty >= 0.2
        assert "industrial zone" in sources

    def test_distant_penalties_no_effect(self):
        # Route far from penalty areas
        far_coords = [
            [-84.350, 33.800],
            [-84.351, 33.801],
        ]
        penalty, sources = compute_penalties(far_coords, MOCK_PENALTIES)
        assert penalty == 0.0

    def test_motorway_gives_penalty(self):
        motorway_penalty = [
            {"type": "motorway", "coords": [[-84.385, 33.784], [-84.384, 33.785]], "center": (-84.3845, 33.7845)},
        ]
        near_motorway = [
            [-84.3845, 33.7845],
        ]
        penalty, sources = compute_penalties(near_motorway, motorway_penalty)
        assert penalty >= 0.15
        assert "near motorway" in sources

    def test_commercial_gives_penalty(self):
        commercial_penalty = [
            {"type": "commercial", "coords": [[-84.385, 33.784], [-84.384, 33.785]], "center": (-84.3845, 33.7845)},
        ]
        near_commercial = [
            [-84.3845, 33.7845],
        ]
        penalty, sources = compute_penalties(near_commercial, commercial_penalty)
        assert penalty >= 0.1
        assert "commercial strip" in sources

    def test_combined_penalties_capped(self):
        all_penalties = [
            {"type": "industrial", "coords": [], "center": (-84.385, 33.784)},
            {"type": "commercial", "coords": [], "center": (-84.385, 33.784)},
            {"type": "motorway", "coords": [], "center": (-84.385, 33.784)},
        ]
        at_penalties = [[-84.385, 33.784]]
        penalty, sources = compute_penalties(at_penalties, all_penalties)
        assert penalty <= 0.5


# ---------------------------------------------------------------------------
# Sample Route Points Tests
# ---------------------------------------------------------------------------

class TestSampleRoutePoints:
    """Test route point sampling."""

    def test_short_route_returns_original(self):
        single = [[-84.385, 33.784]]
        sampled = _sample_route_points(single)
        assert sampled == single

    def test_always_includes_endpoints(self):
        sampled = _sample_route_points(SAMPLE_ROUTE_COORDS, interval_m=50.0)
        assert sampled[0] == SAMPLE_ROUTE_COORDS[0]
        assert sampled[-1] == SAMPLE_ROUTE_COORDS[-1]

    def test_samples_at_interval(self):
        # Long route should have intermediate samples
        long_route = [
            [-84.385, 33.784],
            [-84.370, 33.800],  # ~2km away
        ]
        sampled = _sample_route_points(long_route, interval_m=100.0)
        assert len(sampled) >= 2


# ---------------------------------------------------------------------------
# Distance Calculation Tests
# ---------------------------------------------------------------------------

class TestDistanceMetres:
    """Test Haversine distance calculation."""

    def test_same_point_returns_zero(self):
        dist = _distance_metres(33.784, -84.385, 33.784, -84.385)
        assert dist == 0.0

    def test_known_distance(self):
        # Approximately 111 km per degree of latitude
        dist = _distance_metres(33.0, -84.0, 34.0, -84.0)
        assert 110000 < dist < 112000

    def test_short_distance_accurate(self):
        # ~100m distance
        dist = _distance_metres(33.784, -84.385, 33.785, -84.385)
        assert 100 < dist < 120


# ---------------------------------------------------------------------------
# Cache Key Tests
# ---------------------------------------------------------------------------

class TestCacheKey:
    """Test cache key generation."""

    def test_same_coords_same_key(self):
        key1 = _cache_key_from_coords(SHORT_ROUTE_COORDS)
        key2 = _cache_key_from_coords(SHORT_ROUTE_COORDS)
        assert key1 == key2

    def test_different_coords_different_key(self):
        key1 = _cache_key_from_coords(SHORT_ROUTE_COORDS)
        key2 = _cache_key_from_coords(SAMPLE_ROUTE_COORDS)
        assert key1 != key2

    def test_similar_coords_same_key_after_rounding(self):
        # Coords that round to same values
        coords1 = [[-84.3851, 33.7841]]
        coords2 = [[-84.3852, 33.7842]]
        key1 = _cache_key_from_coords(coords1)
        key2 = _cache_key_from_coords(coords2)
        assert key1 == key2


# ---------------------------------------------------------------------------
# GreenScorer Class Tests
# ---------------------------------------------------------------------------

class TestGreenScorer:
    """Test the GreenScorer class."""

    @pytest.fixture
    def scorer(self):
        return GreenScorer()

    @pytest.mark.asyncio
    async def test_score_segment_empty_coords(self, scorer):
        result = await scorer.score_segment({"coords": []})
        assert isinstance(result, GreenEstimate)
        assert result.green_score == 0.0
        assert result.green_label == "Unknown"

    @pytest.mark.asyncio
    async def test_score_segment_with_mock_data(self, scorer):
        """Test segment scoring with pre-loaded mock data."""
        segment_data = {
            "coords": SHORT_ROUTE_COORDS,
            "trees": MOCK_TREES,
            "green_features": {
                "parks": MOCK_PARKS,
                "grass_areas": MOCK_GRASS_AREAS,
                "street_info": MOCK_STREET_INFO,
                "penalties": [],
            },
        }
        result = await scorer.score_segment(segment_data)
        assert isinstance(result, GreenEstimate)
        assert 0.0 <= result.green_score <= 1.0
        assert result.green_label in [
            "Tree-Lined Paradise",
            "Leafy Route",
            "Some Greenery",
            "Urban",
            "Concrete Jungle",
        ]

    @pytest.mark.asyncio
    async def test_score_route_returns_dict(self, scorer):
        """Test full route scoring returns expected structure."""
        with patch("backend.green_scorer.fetch_tree_canopy_corridor", new_callable=AsyncMock) as mock_trees, \
             patch("backend.green_scorer.fetch_green_features_corridor", new_callable=AsyncMock) as mock_green:
            mock_trees.return_value = MOCK_TREES
            mock_green.return_value = {
                "parks": MOCK_PARKS,
                "grass_areas": MOCK_GRASS_AREAS,
                "street_info": MOCK_STREET_INFO,
                "penalties": [],
            }

            result = await scorer.score_route(SAMPLE_ROUTE_COORDS)

            assert "green_score" in result
            assert "canopy_pct" in result
            assert "label" in result
            assert "park_proximity_m" in result
            assert "sources" in result
            assert "highlights" in result
            assert "stats" in result

    @pytest.mark.asyncio
    async def test_score_route_empty_coords(self, scorer):
        result = await scorer.score_route([])
        assert result["green_score"] == 0.0
        assert result["label"] == "Unknown"

    @pytest.mark.asyncio
    async def test_score_route_single_coord(self, scorer):
        result = await scorer.score_route([[-84.385, 33.784]])
        assert result["green_score"] == 0.0
        assert result["label"] == "Unknown"


# ---------------------------------------------------------------------------
# Integration-style Tests (with mocked Overpass)
# ---------------------------------------------------------------------------

class TestScoreRouteGreen:
    """Test the convenience function score_route_green."""

    @pytest.mark.asyncio
    async def test_score_route_green_mocked(self):
        """Test full scoring with mocked external calls."""
        with patch("backend.green_scorer.fetch_tree_canopy_corridor", new_callable=AsyncMock) as mock_trees, \
             patch("backend.green_scorer.fetch_green_features_corridor", new_callable=AsyncMock) as mock_green:
            mock_trees.return_value = MOCK_TREES
            mock_green.return_value = {
                "parks": MOCK_PARKS,
                "grass_areas": MOCK_GRASS_AREAS,
                "street_info": MOCK_STREET_INFO,
                "penalties": [],
            }

            result = await score_route_green(SAMPLE_ROUTE_COORDS)

            assert 0.0 <= result["green_score"] <= 1.0
            assert result["label"] in [
                "Tree-Lined Paradise",
                "Leafy Route",
                "Some Greenery",
                "Urban",
                "Concrete Jungle",
            ]
            mock_trees.assert_called_once()
            mock_green.assert_called_once()


# ---------------------------------------------------------------------------
# Overpass Query Construction Tests
# ---------------------------------------------------------------------------

class TestFetchGreenFeaturesCorridor:
    """Test Overpass query construction and caching."""

    @pytest.mark.asyncio
    async def test_empty_polylines_returns_empty(self):
        result = await fetch_green_features_corridor([])
        assert result == {
            "parks": [],
            "grass_areas": [],
            "trees": [],
            "street_info": [],
            "penalties": [],
        }

    @pytest.mark.asyncio
    async def test_caching_works(self):
        """Test that repeated calls use cache."""
        with patch("backend.green_scorer._run_overpass_query", new_callable=AsyncMock) as mock_query:
            mock_query.return_value = {"elements": []}

            # Clear cache first
            from backend.green_scorer import _green_cache
            _green_cache.clear()

            # First call should hit Overpass
            await fetch_green_features_corridor([SHORT_ROUTE_COORDS])
            assert mock_query.call_count == 1

            # Second call should use cache
            await fetch_green_features_corridor([SHORT_ROUTE_COORDS])
            assert mock_query.call_count == 1  # Still 1, cache hit


# ---------------------------------------------------------------------------
# GreenEstimate Dataclass Tests
# ---------------------------------------------------------------------------

class TestGreenEstimate:
    """Test the GreenEstimate dataclass."""

    def test_dataclass_creation(self):
        estimate = GreenEstimate(
            green_score=0.75,
            tree_canopy_pct=45.0,
            park_proximity_m=50.0,
            green_label="Leafy Route",
            green_sources=["street trees", "adjacent park"],
        )
        assert estimate.green_score == 0.75
        assert estimate.tree_canopy_pct == 45.0
        assert estimate.park_proximity_m == 50.0
        assert estimate.green_label == "Leafy Route"
        assert len(estimate.green_sources) == 2

    def test_default_sources_empty_list(self):
        estimate = GreenEstimate(
            green_score=0.5,
            tree_canopy_pct=30.0,
            park_proximity_m=100.0,
            green_label="Some Greenery",
        )
        assert estimate.green_sources == []


# ---------------------------------------------------------------------------
# Edge Cases
# ---------------------------------------------------------------------------

class TestEdgeCases:
    """Test edge cases and boundary conditions."""

    def test_extreme_coordinates(self):
        # Very high precision coordinates
        coords = [[-84.385123456789, 33.784123456789]]
        key = _cache_key_from_coords(coords)
        assert len(key) == 16  # MD5 truncated to 16 chars

    def test_negative_park_distance_handling(self):
        # When no parks found, distance should be -1 in output
        factor, dist, passes = compute_park_proximity_factor(SHORT_ROUTE_COORDS, [])
        assert dist == float("inf")

    def test_zero_radius_tree(self):
        # Tree with zero radius
        trees = [{"type": "tree", "lat": 33.784, "lng": -84.385, "radius": 0.0}]
        pct, count = compute_tree_canopy_pct(SHORT_ROUTE_COORDS, trees)
        # Should still potentially count if within canopy_radius_m (default 10m)
        assert pct >= 0.0

    @pytest.mark.asyncio
    async def test_scorer_handles_network_failure(self):
        """Test that scorer handles Overpass failures gracefully."""
        with patch("backend.green_scorer._run_overpass_query", new_callable=AsyncMock) as mock_query:
            mock_query.return_value = None  # Simulate failure

            from backend.green_scorer import _green_cache
            _green_cache.clear()

            result = await fetch_green_features_corridor([SHORT_ROUTE_COORDS])
            assert result == {
                "parks": [],
                "grass_areas": [],
                "trees": [],
                "street_info": [],
                "penalties": [],
            }
