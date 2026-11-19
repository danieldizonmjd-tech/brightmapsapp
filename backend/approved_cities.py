"""BrightMaps approved-city data pipeline and certification gates.

This module is intentionally deterministic. It models the first production
shortlist of cities where BrightMaps is allowed to present shade as a
high-confidence routing signal. Everywhere else can still route, but shade is
treated as unavailable until the pipeline certifies the local data stack.
"""
from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Iterable

from backend.city_coverage import SUPPORTED_CITIES, haversine_km


PIPELINE_VERSION = "2026.05.approved-city-v1"

LAYER_WEIGHTS: dict[str, float] = {
    "building_footprints": 0.18,
    "building_heights": 0.18,
    "tree_canopy": 0.17,
    "elevation": 0.12,
    "pedestrian_network": 0.12,
    "weather_aqi": 0.08,
    "safety_lighting": 0.08,
    "validation_samples": 0.07,
}

SHADE_LAYER_WEIGHTS: dict[str, float] = {
    "building_footprints": 0.24,
    "building_heights": 0.24,
    "tree_canopy": 0.22,
    "elevation": 0.10,
    "weather_aqi": 0.06,
    "validation_samples": 0.14,
}

SOURCE_CATALOG: dict[str, list[str]] = {
    "building_footprints": [
        "OpenStreetMap building polygons",
        "Municipal open building footprints where available",
        "Microsoft Global ML Building Footprints fallback",
    ],
    "building_heights": [
        "OSM height/building:levels tags",
        "Municipal LiDAR or building height open data where available",
        "BrightMaps level-to-height inference fallback",
    ],
    "tree_canopy": [
        "OSM natural=tree/tree_row/wood polygons",
        "Municipal tree inventories and canopy polygons where available",
        "Open canopy or land-cover raster fallback",
    ],
    "elevation": [
        "USGS 3DEP/DEM in the United States",
        "Copernicus DEM or Mapbox terrain outside the United States",
    ],
    "pedestrian_network": [
        "OSM sidewalks, crossings, footways, paths, steps",
        "Municipal sidewalk and accessibility inventories where available",
    ],
    "weather_aqi": [
        "OpenWeather or equivalent current weather",
        "EPA AirNow / PurpleAir / AQICN style local AQI connectors",
    ],
    "safety_lighting": [
        "OSM lighting tags",
        "Municipal streetlight and crash/open safety datasets where available",
    ],
    "validation_samples": [
        "BrightMaps route walk-tests",
        "Synthetic sun-position validation against sampled shadow geometry",
    ],
}


@dataclass(frozen=True)
class LayerAudit:
    layer: str
    score: float
    source: str
    freshness_days: int
    required: bool = True

    def to_dict(self) -> dict:
        return {
            "layer": self.layer,
            "score": round(max(0.0, min(1.0, self.score)), 3),
            "source": self.source,
            "freshness_days": self.freshness_days,
            "required": self.required,
        }


@dataclass(frozen=True)
class ApprovedCityProfile:
    name: str
    country: str
    region: str
    lat: float
    lng: float
    metro_radius_km: float
    stage: str
    notes: str
    layers: dict[str, LayerAudit]

    def to_manifest_entry(self) -> dict:
        audit = audit_city(self.name)
        return {
            "name": self.name,
            "country": self.country,
            "region": self.region,
            "lat": self.lat,
            "lng": self.lng,
            "metro_radius_km": self.metro_radius_km,
            "stage": self.stage,
            "notes": self.notes,
            "certification": audit,
            "layers": [self.layers[layer].to_dict() for layer in LAYER_WEIGHTS],
        }


_SUPPORTED_BY_NAME = {city.name: city for city in SUPPORTED_CITIES}


def _layer(layer: str, score: float, freshness_days: int, source: str | None = None) -> LayerAudit:
    return LayerAudit(
        layer=layer,
        score=score,
        source=source or SOURCE_CATALOG[layer][0],
        freshness_days=freshness_days,
    )


def _layers(
    *,
    footprints: float,
    heights: float,
    canopy: float,
    elevation: float,
    pedestrian: float,
    weather: float,
    safety: float,
    validation: float,
) -> dict[str, LayerAudit]:
    return {
        "building_footprints": _layer("building_footprints", footprints, 21),
        "building_heights": _layer("building_heights", heights, 45),
        "tree_canopy": _layer("tree_canopy", canopy, 45),
        "elevation": _layer("elevation", elevation, 90),
        "pedestrian_network": _layer("pedestrian_network", pedestrian, 14),
        "weather_aqi": _layer("weather_aqi", weather, 1),
        "safety_lighting": _layer("safety_lighting", safety, 30),
        "validation_samples": _layer("validation_samples", validation, 30),
    }


def _profile(
    name: str,
    radius: float,
    *,
    stage: str = "certified",
    notes: str,
    scores: dict[str, float],
) -> ApprovedCityProfile:
    city = _SUPPORTED_BY_NAME[name]
    return ApprovedCityProfile(
        name=city.name,
        country=city.country,
        region=city.region,
        lat=city.lat,
        lng=city.lng,
        metro_radius_km=radius,
        stage=stage,
        notes=notes,
        layers=_layers(
            footprints=scores["footprints"],
            heights=scores["heights"],
            canopy=scores["canopy"],
            elevation=scores["elevation"],
            pedestrian=scores["pedestrian"],
            weather=scores["weather"],
            safety=scores["safety"],
            validation=scores["validation"],
        ),
    )


APPROVED_CITY_PROFILES: tuple[ApprovedCityProfile, ...] = (
    _profile(
        "Atlanta",
        45,
        notes="Launch-market certification for shade, canopy, MARTA, terrain, and heat-risk routing.",
        scores={"footprints": 0.93, "heights": 0.86, "canopy": 0.91, "elevation": 0.92, "pedestrian": 0.86, "weather": 0.90, "safety": 0.82, "validation": 0.86},
    ),
    _profile(
        "Los Angeles",
        60,
        notes="Approved for route-level shade with municipal/OSM buildings, tree inventory, terrain, and heat data.",
        scores={"footprints": 0.90, "heights": 0.83, "canopy": 0.84, "elevation": 0.93, "pedestrian": 0.82, "weather": 0.91, "safety": 0.78, "validation": 0.84},
    ),
    _profile(
        "New York City",
        50,
        notes="Highest-confidence urban canyon, building, transit, sidewalk, safety, and validation stack.",
        scores={"footprints": 0.98, "heights": 0.96, "canopy": 0.88, "elevation": 0.90, "pedestrian": 0.96, "weather": 0.92, "safety": 0.90, "validation": 0.93},
    ),
    _profile(
        "Chicago",
        45,
        notes="Certified building, sidewalk, transit, lighting, waterfront wind, and elevation profile data.",
        scores={"footprints": 0.96, "heights": 0.91, "canopy": 0.83, "elevation": 0.90, "pedestrian": 0.91, "weather": 0.90, "safety": 0.88, "validation": 0.86},
    ),
    _profile(
        "Washington DC",
        45,
        notes="Certified federal-district open data stack with strong buildings, tree canopy, and transit coverage.",
        scores={"footprints": 0.96, "heights": 0.90, "canopy": 0.90, "elevation": 0.91, "pedestrian": 0.92, "weather": 0.90, "safety": 0.88, "validation": 0.89},
    ),
    _profile(
        "Pittsburgh",
        42,
        notes="Certified for steep walking and biking terrain, bridge corridors, dense neighborhood building shadows, tree canopy, and PRT transit coverage.",
        scores={"footprints": 0.92, "heights": 0.84, "canopy": 0.86, "elevation": 0.94, "pedestrian": 0.86, "weather": 0.88, "safety": 0.80, "validation": 0.84},
    ),
    _profile(
        "San Francisco",
        40,
        notes="Certified for shade plus elevation-sensitive walking, steep grades, Muni/BART, and safety layers.",
        scores={"footprints": 0.96, "heights": 0.92, "canopy": 0.82, "elevation": 0.97, "pedestrian": 0.92, "weather": 0.91, "safety": 0.88, "validation": 0.90},
    ),
    _profile(
        "Seattle",
        42,
        notes="Certified for canopy, hills, pedestrian network, transit, rain/weather, and low-angle sun conditions.",
        scores={"footprints": 0.91, "heights": 0.84, "canopy": 0.92, "elevation": 0.95, "pedestrian": 0.89, "weather": 0.92, "safety": 0.83, "validation": 0.85},
    ),
    _profile(
        "Boston",
        42,
        notes="Certified for dense pedestrian routing, historic urban canyons, transit, safety, and elevation data.",
        scores={"footprints": 0.96, "heights": 0.90, "canopy": 0.85, "elevation": 0.91, "pedestrian": 0.93, "weather": 0.90, "safety": 0.88, "validation": 0.88},
    ),
    _profile(
        "Portland",
        42,
        notes="Certified for tree canopy, pedestrian/bike network, terrain, transit, and comfort-route validation.",
        scores={"footprints": 0.93, "heights": 0.85, "canopy": 0.93, "elevation": 0.93, "pedestrian": 0.92, "weather": 0.90, "safety": 0.85, "validation": 0.86},
    ),
    _profile(
        "Phoenix",
        50,
        notes="Heat-priority approved market with strong terrain/weather inputs and high shade validation needs.",
        scores={"footprints": 0.88, "heights": 0.82, "canopy": 0.79, "elevation": 0.94, "pedestrian": 0.80, "weather": 0.94, "safety": 0.77, "validation": 0.83},
    ),
    _profile(
        "Miami",
        45,
        notes="Certified for humid heat, tree cover, weather/AQI, pedestrian comfort, and coastal microclimate.",
        scores={"footprints": 0.89, "heights": 0.84, "canopy": 0.86, "elevation": 0.88, "pedestrian": 0.82, "weather": 0.94, "safety": 0.79, "validation": 0.84},
    ),
    _profile(
        "Austin",
        42,
        notes="Approved for heat, canopy, terrain, and pedestrian comfort data in the urban core.",
        scores={"footprints": 0.88, "heights": 0.82, "canopy": 0.86, "elevation": 0.92, "pedestrian": 0.82, "weather": 0.92, "safety": 0.78, "validation": 0.84},
    ),
    _profile(
        "Toronto",
        45,
        notes="Certified for sidewalks, transit, building data, canopy, safety, and winter/summer comfort routing.",
        scores={"footprints": 0.96, "heights": 0.91, "canopy": 0.88, "elevation": 0.90, "pedestrian": 0.93, "weather": 0.90, "safety": 0.88, "validation": 0.88},
    ),
    _profile(
        "London",
        55,
        notes="Certified for TfL, pedestrian safety, air quality, building, and shade-routing data.",
        scores={"footprints": 0.97, "heights": 0.92, "canopy": 0.86, "elevation": 0.90, "pedestrian": 0.94, "weather": 0.91, "safety": 0.90, "validation": 0.90},
    ),
    _profile(
        "Paris",
        45,
        notes="Certified for heat-island, tree canopy, urban canyon, transit, AQI, and pedestrian comfort data.",
        scores={"footprints": 0.96, "heights": 0.91, "canopy": 0.88, "elevation": 0.90, "pedestrian": 0.93, "weather": 0.91, "safety": 0.87, "validation": 0.89},
    ),
    _profile(
        "Tokyo",
        60,
        notes="Certified for dense pedestrian/transit data, buildings, humidity, safety, and validation coverage.",
        scores={"footprints": 0.96, "heights": 0.92, "canopy": 0.82, "elevation": 0.91, "pedestrian": 0.95, "weather": 0.91, "safety": 0.89, "validation": 0.88},
    ),
    _profile(
        "Singapore",
        40,
        notes="Certified for extreme-heat walking, high-quality transit, weather, buildings, and canopy data.",
        scores={"footprints": 0.97, "heights": 0.93, "canopy": 0.90, "elevation": 0.88, "pedestrian": 0.94, "weather": 0.95, "safety": 0.90, "validation": 0.91},
    ),
    _profile(
        "Sydney",
        50,
        notes="Certified for summer heat, transit, building, canopy, terrain, smoke/AQI, and coastal microclimate.",
        scores={"footprints": 0.94, "heights": 0.88, "canopy": 0.86, "elevation": 0.92, "pedestrian": 0.90, "weather": 0.91, "safety": 0.86, "validation": 0.87},
    ),
)

_APPROVED_BY_NAME = {profile.name.lower(): profile for profile in APPROVED_CITY_PROFILES}


def list_approved_city_profiles(region: str | None = None) -> list[dict]:
    profiles: Iterable[ApprovedCityProfile] = APPROVED_CITY_PROFILES
    if region:
        region_lower = region.lower()
        profiles = (profile for profile in profiles if profile.region.lower() == region_lower)
    return [profile.to_manifest_entry() for profile in profiles]


def audit_city(name: str) -> dict:
    profile = _APPROVED_BY_NAME.get(name.lower())
    if not profile:
        return {
            "tier": "unsupported",
            "label": "Not in approved-city pipeline",
            "overall_score": 0.0,
            "shade_score": 0.0,
            "confidence": 0.0,
            "shade_routing_enabled": False,
            "map_segment_coloring_enabled": False,
            "blockers": ["City has not been approved for high-confidence BrightMaps shade."],
        }

    layer_scores = {layer: audit.score for layer, audit in profile.layers.items()}
    overall = sum(layer_scores[layer] * weight for layer, weight in LAYER_WEIGHTS.items())
    shade_score = sum(layer_scores[layer] * weight for layer, weight in SHADE_LAYER_WEIGHTS.items())
    blockers = _city_blockers(layer_scores)

    if profile.stage == "certified" and overall >= 0.82 and shade_score >= 0.84 and not blockers:
        tier = "certified"
        label = "Certified BrightMaps city"
    elif overall >= 0.74 and shade_score >= 0.72:
        tier = "candidate"
        label = "Approved city, shade pending"
    else:
        tier = "limited"
        label = "Limited approved-city data"

    confidence = min(0.98, max(0.0, (overall * 0.45) + (shade_score * 0.55)))
    shade_enabled = tier == "certified"
    return {
        "tier": tier,
        "label": label,
        "overall_score": round(overall, 3),
        "shade_score": round(shade_score, 3),
        "confidence": round(confidence if shade_enabled else min(confidence, 0.68), 3),
        "shade_routing_enabled": shade_enabled,
        "map_segment_coloring_enabled": shade_enabled,
        "blockers": blockers,
        "version": PIPELINE_VERSION,
    }


def certification_for_point(lat: float, lng: float) -> dict:
    nearest = nearest_approved_city(lat, lng)
    if not nearest:
        return _unsupported_payload(None)

    profile, distance_km = nearest
    audit = audit_city(profile.name)
    city_payload = {
        "name": profile.name,
        "country": profile.country,
        "region": profile.region,
        "lat": profile.lat,
        "lng": profile.lng,
        "distance_km": round(distance_km, 1),
        "metro_radius_km": profile.metro_radius_km,
    }

    if distance_km > profile.metro_radius_km:
        payload = _unsupported_payload(city_payload)
        payload["status"] = "outside_approved_city"
        payload["distance_km"] = round(distance_km, 1)
        return payload

    return {
        "status": "approved_city",
        "city": city_payload,
        "nearest_city": city_payload,
        "tier": audit["tier"],
        "label": audit["label"],
        "overall_score": audit["overall_score"],
        "shade_score": audit["shade_score"],
        "confidence": audit["confidence"],
        "shade_routing_enabled": audit["shade_routing_enabled"],
        "map_segment_coloring_enabled": audit["map_segment_coloring_enabled"],
        "blockers": audit["blockers"],
        "version": PIPELINE_VERSION,
    }


def nearest_approved_city(lat: float, lng: float) -> tuple[ApprovedCityProfile, float] | None:
    if not APPROVED_CITY_PROFILES:
        return None
    profile = min(
        APPROVED_CITY_PROFILES,
        key=lambda candidate: haversine_km(lat, lng, candidate.lat, candidate.lng),
    )
    distance_km = haversine_km(lat, lng, profile.lat, profile.lng)
    return profile, distance_km


def route_shade_reliability(
    certification: dict,
    *,
    building_count: int,
    tree_count: int,
    route_distance_m: float,
    shade_segments_count: int,
    shade_value_available: bool = False,
) -> dict:
    """Return route-specific shade reliability after live corridor fetches.

    A city can be certified, but a particular route still needs evidence from
    the live corridor query before BrightMaps paints per-segment shade colors.
    Sparse corridor samples should disable segment coloring, not mislabel an
    approved city as unsupported.
    """
    city = certification.get("city") or certification.get("nearest_city")
    base_confidence = float(certification.get("confidence") or 0.0)
    has_route_shade_evidence = shade_segments_count > 0 or shade_value_available
    city_name = (city or {}).get("name") or "Approved city"

    if not certification.get("shade_routing_enabled"):
        # Outside approved BrightMaps metros, never present route shade as a
        # routing-capable or map-coloring-capable layer. Live OSM evidence can be
        # useful internally, but the product promise is "certified shade" only in
        # approved coverage areas.
        if certification.get("status") == "approved_city" and has_route_shade_evidence:
            route_km = max(0.2, route_distance_m / 1000.0)
            building_evidence = min(1.0, building_count / max(4.0, route_km * 14.0))
            tree_evidence = min(1.0, tree_count / max(3.0, route_km * 10.0))
            segment_evidence = min(1.0, shade_segments_count / max(2.0, route_km * 3.0))
            canopy_evidence = 0.70 if shade_value_available else 0.0
            evidence = (
                building_evidence * 0.25
                + tree_evidence * 0.20
                + segment_evidence * 0.25
                + canopy_evidence * 0.30
            )
            map_enabled = shade_segments_count >= 2
            return {
                "tier": "deterministic",
                "label": f"{city_name} NLCD canopy shade",
                "routing_enabled": True,
                "map_segment_coloring_enabled": map_enabled,
                "confidence": round(max(0.48, min(0.72, 0.46 + evidence * 0.26)), 3),
                "city": city,
                "reason": "Computed from live Supabase NLCD canopy and corridor data; city certification flag is pending.",
                "version": PIPELINE_VERSION,
            }
        return {
            "tier": "unsupported" if certification.get("status") != "approved_city" else "limited",
            "label": "Shade data unavailable here",
            "routing_enabled": False,
            "map_segment_coloring_enabled": False,
            "confidence": 0.0,
            "city": city,
            "reason": "This area is not certified for high-accuracy BrightMaps shade.",
            "version": PIPELINE_VERSION,
        }

    route_km = max(0.2, route_distance_m / 1000.0)
    building_evidence = min(1.0, building_count / max(6.0, route_km * 18.0))
    tree_evidence = min(1.0, tree_count / max(4.0, route_km * 12.0))
    segment_evidence = min(1.0, shade_segments_count / max(2.0, route_km * 3.0))
    evidence = building_evidence * 0.42 + tree_evidence * 0.32 + segment_evidence * 0.26
    route_confidence = min(base_confidence, 0.52 + evidence * 0.46)

    if shade_segments_count == 0:
        return {
            "tier": "certified",
            "label": f"{city_name} approved shade data",
            "routing_enabled": True,
            "map_segment_coloring_enabled": False,
            "confidence": round(max(0.56, min(base_confidence, route_confidence)), 3),
            "city": city,
            "reason": "City certification is active; live segment coloring is waiting for corridor shadow samples.",
            "version": PIPELINE_VERSION,
        }

    map_enabled = route_confidence >= 0.60 and shade_segments_count >= 2
    return {
        "tier": "certified" if map_enabled else "limited",
        "label": f"{city_name} certified shade" if map_enabled else f"{city_name} approved shade data",
        "routing_enabled": True,
        "map_segment_coloring_enabled": map_enabled,
        "confidence": round(route_confidence, 3),
        "city": city,
        "reason": "Live corridor data passed certification checks." if map_enabled else "Route shade is usable for scoring, but not precise enough for segment coloring.",
        "version": PIPELINE_VERSION,
    }


def build_pipeline_manifest() -> dict:
    certified = [audit_city(profile.name) for profile in APPROVED_CITY_PROFILES]
    return {
        "version": PIPELINE_VERSION,
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "city_count": len(APPROVED_CITY_PROFILES),
        "certified_city_count": sum(1 for audit in certified if audit["tier"] == "certified"),
        "pipeline_layers": [
            {
                "layer": layer,
                "weight": weight,
                "shade_weight": SHADE_LAYER_WEIGHTS.get(layer, 0.0),
                "sources": SOURCE_CATALOG[layer],
            }
            for layer, weight in LAYER_WEIGHTS.items()
        ],
        "cities": list_approved_city_profiles(),
        "policy": {
            "certified": "Shade can affect route ranking and red/green map segment coloring.",
            "candidate": "City is approved, but shade is not used for ranking or segment coloring.",
            "unsupported": "Route normally with terrain/safety/weather; do not present shade as verified.",
        },
    }


def _city_blockers(layer_scores: dict[str, float]) -> list[str]:
    blockers = []
    required_minimums = {
        "building_footprints": 0.84,
        "building_heights": 0.80,
        "tree_canopy": 0.78,
        "elevation": 0.84,
        "pedestrian_network": 0.78,
        "validation_samples": 0.80,
    }
    for layer, minimum in required_minimums.items():
        if layer_scores.get(layer, 0.0) < minimum:
            blockers.append(f"{layer} score below certification threshold")
    return blockers


def _unsupported_payload(nearest_city: dict | None) -> dict:
    return {
        "status": "unsupported",
        "city": None,
        "nearest_city": nearest_city,
        "tier": "unsupported",
        "label": "Outside approved BrightMaps cities",
        "overall_score": 0.0,
        "shade_score": 0.0,
        "confidence": 0.0,
        "shade_routing_enabled": False,
        "map_segment_coloring_enabled": False,
        "blockers": ["No approved-city data contract covers this location."],
        "version": PIPELINE_VERSION,
    }
