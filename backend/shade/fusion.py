"""Fusion of building-shadow and canopy shade coverage estimates."""

from __future__ import annotations

from dataclasses import dataclass


CANOPY_DENSITY_MODIFIER = 0.85


@dataclass
class SegmentShadeResult:
    total_shade_percent: float
    building_shade_fraction: float
    canopy_shade_fraction: float
    shade_source: str
    confidence: float


def fuse_shade(
    building_shade_fraction: float,
    canopy_shade_fraction: float,
    building_data_confidence: float,
    canopy_data_confidence: float,
) -> SegmentShadeResult:
    """Fuse independent shade source fractions with a union formula."""
    building_shade_fraction = max(0.0, min(1.0, building_shade_fraction))
    canopy_shade_fraction = max(0.0, min(1.0, canopy_shade_fraction))
    building_data_confidence = max(0.0, min(1.0, building_data_confidence))
    canopy_data_confidence = max(0.0, min(1.0, canopy_data_confidence))

    effective_canopy = canopy_shade_fraction * CANOPY_DENSITY_MODIFIER
    total_fraction = (
        building_shade_fraction
        + effective_canopy
        - (building_shade_fraction * effective_canopy)
    )
    total_fraction = max(0.0, min(1.0, total_fraction))

    if building_shade_fraction > 0.5 and effective_canopy > 0.5:
        shade_source = "mixed"
    elif building_shade_fraction >= effective_canopy and building_shade_fraction > 0.15:
        shade_source = "building"
    elif effective_canopy > building_shade_fraction and effective_canopy > 0.15:
        shade_source = "canopy"
    else:
        shade_source = "none"

    if building_shade_fraction > 0 and effective_canopy > 0:
        confidence = (
            building_data_confidence * building_shade_fraction
            + canopy_data_confidence * effective_canopy
        ) / (building_shade_fraction + effective_canopy)
    elif building_shade_fraction > 0:
        confidence = building_data_confidence
    elif effective_canopy > 0:
        confidence = canopy_data_confidence
    else:
        confidence = 1.0

    return SegmentShadeResult(
        total_shade_percent=round(total_fraction * 100.0, 1),
        building_shade_fraction=building_shade_fraction,
        canopy_shade_fraction=canopy_shade_fraction,
        shade_source=shade_source,
        confidence=round(confidence, 3),
    )

