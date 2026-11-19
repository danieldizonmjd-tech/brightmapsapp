"""Route classification models for BrightMaps route badges."""
from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime
from enum import Enum
from typing import Optional


class ClassificationKey(str, Enum):
    MOST_DIRECT = "most_direct"
    GREENEST = "greenest"
    DESIGNATED_TRAIL = "designated_trail"
    LOW_TRAFFIC = "low_traffic"
    PASSES_THROUGH_PARK = "passes_through_park"
    CANOPY_WALK = "canopy_walk"
    SHADE_OPTIMIZED = "shade_optimized"
    MOSTLY_FLAT = "mostly_flat"
    PAVED_ALL_THE_WAY = "paved_all_the_way"
    PROTECTED_FROM_TRAFFIC = "protected_from_traffic"
    WATERFRONT = "waterfront"
    HERITAGE_CULTURE = "heritage_culture"


class TravelMode(str, Enum):
    PEDESTRIAN = "pedestrian"
    CYCLIST = "cyclist"


class CanopyWalkTier(str, Enum):
    BRONZE = "bronze"
    SILVER = "silver"
    GOLD = "gold"


@dataclass
class RouteClassification:
    key: ClassificationKey
    confidence: float
    display_label: str
    display_sublabel: Optional[str]
    display_priority: int
    badge_color_hex: str
    badge_icon: str
    is_time_sensitive: bool
    valid_for_departure_time: Optional[datetime] = None
    enrichment_label: Optional[str] = None
    canopy_tier: Optional[CanopyWalkTier] = None
    shade_type: Optional[str] = None
    mode: TravelMode = TravelMode.PEDESTRIAN


@dataclass
class RouteClassificationResult:
    route_id: str
    mode: TravelMode
    classifications: list[RouteClassification]
    ada_accessible: bool
    ada_data_complete: bool
    classified_at: datetime
    departure_time_used: Optional[datetime]
    low_osm_coverage_warning: bool = False
    classification_degraded: bool = False
