"""Route classification orchestration for BrightMaps route badges."""
from __future__ import annotations

import asyncio
import hashlib
import logging
import math
from datetime import datetime, timezone
from typing import Any, Awaitable, Callable, Optional

from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncSession

from backend.models.classification_models import (
    CanopyWalkTier,
    ClassificationKey,
    RouteClassification,
    RouteClassificationResult,
    TravelMode,
)
from backend.redis_store import async_get_json, async_set_json
from backend.services.route_classifier import (
    check_ada_accessible,
    classify_canopy_walk,
    classify_designated_trail,
    classify_greenest,
    classify_heritage_culture,
    classify_low_traffic,
    classify_most_direct,
    classify_mostly_flat,
    classify_passes_through_park,
    classify_paved_all_the_way,
    classify_protected_from_traffic,
    classify_shade_optimized,
    classify_waterfront,
)

log = logging.getLogger("brightmaps.route_classification")

PEDESTRIAN = TravelMode.PEDESTRIAN.value
CYCLIST = TravelMode.CYCLIST.value
CLASSIFICATION_CACHE_TTL_S = 86400
TIME_SENSITIVE_CACHE_TTL_S = 900
_DB_CLASSIFIER_SEMAPHORE = asyncio.Semaphore(4)


def canonical_mode(mode: str | TravelMode | None) -> TravelMode:
    raw = mode.value if isinstance(mode, TravelMode) else str(mode or "").strip().lower()
    if raw in {"cycling", "bicycling", "bike", "cyclist"}:
        return TravelMode.CYCLIST
    return TravelMode.PEDESTRIAN


def parse_departure_time(departure_time: str | datetime | None) -> datetime | None:
    if departure_time is None:
        return datetime.now(timezone.utc)
    if isinstance(departure_time, datetime):
        return departure_time if departure_time.tzinfo else departure_time.replace(tzinfo=timezone.utc)
    try:
        value = departure_time.strip()
        if not value:
            return datetime.now(timezone.utc)
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
        return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)
    except Exception:
        log.warning("Unable to parse departure_time for classification: %r", departure_time)
        return datetime.now(timezone.utc)


def route_polyline_to_wkt(polyline: list[list[float]] | None) -> str | None:
    coords: list[str] = []
    for coord in polyline or []:
        if len(coord) < 2:
            continue
        try:
            lon = float(coord[0])
            lat = float(coord[1])
        except (TypeError, ValueError):
            continue
        if -180 <= lon <= 180 and -90 <= lat <= 90:
            coords.append(f"{lon:.7f} {lat:.7f}")
    if len(coords) < 2:
        return None
    return f"LINESTRING({', '.join(coords)})"


def classification_cache_key(
    route_wkt: str,
    mode: str | TravelMode,
    departure_time: str | datetime | None,
    city_slug: str,
) -> str:
    geom_hash = hashlib.md5(route_wkt.encode("utf-8")).hexdigest()[:12]
    parsed_departure = parse_departure_time(departure_time)
    canonical = canonical_mode(mode).value
    if parsed_departure:
        bucket = parsed_departure.astimezone(timezone.utc).replace(
            minute=0 if parsed_departure.minute < 30 else 30,
            second=0,
            microsecond=0,
        )
        time_key = bucket.strftime("%Y%m%d%H%M")
    else:
        time_key = "nodep"
    return f"classify:{city_slug}:{canonical}:{geom_hash}:{time_key}"


def default_route_classification_fields() -> dict[str, Any]:
    return {
        "classifications": [],
        "ada_accessible": False,
        "ada_data_complete": False,
        "classification_degraded": False,
    }


def classification_result_to_route_fields(result: RouteClassificationResult) -> dict[str, Any]:
    return {
        "classifications": [_classification_to_dict(item) for item in result.classifications],
        "ada_accessible": bool(result.ada_accessible),
        "ada_data_complete": bool(result.ada_data_complete),
        "classification_degraded": bool(result.classification_degraded),
    }


def _classification_to_dict(item: RouteClassification) -> dict[str, Any]:
    return {
        "key": item.key.value,
        "confidence": round(float(item.confidence), 3),
        "display_label": item.display_label,
        "display_sublabel": item.display_sublabel,
        "display_priority": item.display_priority,
        "badge_color_hex": item.badge_color_hex,
        "badge_icon": item.badge_icon,
        "is_time_sensitive": item.is_time_sensitive,
        "valid_for_departure_time": item.valid_for_departure_time.isoformat()
        if item.valid_for_departure_time
        else None,
        "enrichment_label": item.enrichment_label,
        "canopy_tier": item.canopy_tier.value if item.canopy_tier else None,
        "shade_type": item.shade_type,
        "mode": item.mode.value,
    }


async def classify_route_fields(
    *,
    route_id: str,
    polyline: list[list[float]],
    route_length_m: float,
    elevation_gain_m: float,
    max_grade_pct: float,
    mode: str | TravelMode,
    city_slug: str | None,
    departure_time: str | datetime | None,
    all_routes_in_set: Optional[list[dict[str, Any]]] = None,
    existing_shade_pct: float | None = None,
) -> dict[str, Any]:
    route_wkt = route_polyline_to_wkt(polyline)
    if not route_wkt or not city_slug:
        return default_route_classification_fields()

    canonical = canonical_mode(mode)
    departure_dt = parse_departure_time(departure_time)
    cache_key = classification_cache_key(route_wkt, canonical, departure_dt, city_slug)
    cached = await async_get_json("route_classifications", cache_key)
    if isinstance(cached, dict):
        fields = default_route_classification_fields()
        fields.update(cached)
        return fields

    result = await classify_route(
        route_id=route_id,
        route_geometry_wkt=route_wkt,
        route_length_m=route_length_m,
        elevation_gain_m=elevation_gain_m,
        max_grade_pct=max_grade_pct,
        mode=canonical.value,
        city_slug=city_slug,
        departure_time=departure_dt,
        all_routes_in_set=all_routes_in_set,
        db=None,
        existing_shade_pct=existing_shade_pct,
    )
    fields = classification_result_to_route_fields(result)
    ttl = TIME_SENSITIVE_CACHE_TTL_S if departure_dt else CLASSIFICATION_CACHE_TTL_S
    await async_set_json("route_classifications", cache_key, fields, ttl)
    return fields


async def classify_route(
    *,
    route_id: str,
    route_geometry_wkt: str,
    route_length_m: float,
    elevation_gain_m: float,
    max_grade_pct: float,
    mode: str | TravelMode,
    city_slug: str,
    departure_time: str | datetime | None,
    all_routes_in_set: Optional[list[dict[str, Any]]],
    db: AsyncSession | None,
    existing_shade_pct: float | None = None,
) -> RouteClassificationResult:
    departure_dt = parse_departure_time(departure_time)
    canonical = canonical_mode(mode)
    mode_value = canonical.value
    departure_hour = departure_dt.hour if departure_dt else None
    low_coverage = False
    fail_count = 0

    try:
        coverage = await _check_osm_coverage(route_geometry_wkt, city_slug, db)
        low_coverage = coverage < 0.80
    except Exception:
        fail_count += 1
        log.exception("OSM coverage check failed")

    buffer_m = 30.0 if route_length_m > 10000 else 15.0
    tasks = [
        _run_db_classifier(classify_greenest, route_geometry_wkt, city_slug, db=db),
        _run_db_classifier(
            classify_designated_trail,
            route_geometry_wkt,
            city_slug,
            mode_value,
            route_length_m,
            db=db,
        ),
        _run_db_classifier(
            classify_low_traffic,
            route_geometry_wkt,
            city_slug,
            mode_value,
            departure_hour,
            db=db,
        ),
        _run_db_classifier(classify_passes_through_park, route_geometry_wkt, city_slug, route_length_m, db=db),
        _run_db_classifier(classify_canopy_walk, route_geometry_wkt, city_slug, mode_value, db=db, buffer_m=buffer_m),
        _run_db_classifier(
            classify_shade_optimized,
            route_geometry_wkt,
            city_slug,
            mode_value,
            departure_dt,
            db=db,
            existing_shade_pct=existing_shade_pct,
        ),
        classify_mostly_flat(elevation_gain_m, max_grade_pct, route_length_m, mode_value),
        _run_db_classifier(classify_paved_all_the_way, route_geometry_wkt, city_slug, route_length_m, db=db),
        _run_db_classifier(
            classify_protected_from_traffic,
            route_geometry_wkt,
            city_slug,
            mode_value,
            route_length_m,
            db=db,
        ),
        _run_db_classifier(classify_waterfront, route_geometry_wkt, city_slug, route_length_m, db=db),
        _run_db_classifier(classify_heritage_culture, route_geometry_wkt, city_slug, mode_value, db=db),
        _run_db_classifier(
            check_ada_accessible,
            route_geometry_wkt,
            city_slug,
            elevation_gain_m,
            max_grade_pct,
            db=db,
        ),
    ]
    results = await asyncio.gather(*tasks, return_exceptions=True)
    fail_count += sum(1 for item in results if isinstance(item, Exception))

    (
        greenest_result,
        trail_result,
        low_traffic_result,
        park_result,
        canopy_result,
        shade_result,
        flat_result,
        paved_result,
        protected_result,
        waterfront_result,
        heritage_result,
        ada_result,
    ) = [_default_for_result(index, item) for index, item in enumerate(results)]

    greenest_score, greenest_canopy_pct = greenest_result
    trail_confidence = float(trail_result)
    low_traffic_confidence = float(low_traffic_result)
    park_confidence, park_name, park_type = park_result
    canopy_confidence, avg_canopy_pct, shade_type_canopy = canopy_result
    shade_confidence, shade_pct, shade_type = shade_result
    flat_confidence = float(flat_result)
    paved_confidence = float(paved_result)
    protected_confidence = float(protected_result)
    waterfront_confidence, water_name = waterfront_result
    heritage_confidence, heritage_count = heritage_result
    ada_accessible, ada_data_complete = ada_result

    most_direct_confidence = await _most_direct_confidence(
        route_id=route_id,
        route_length_m=route_length_m,
        route_geometry_wkt=route_geometry_wkt,
        all_routes_in_set=all_routes_in_set,
    )

    thresholds = _thresholds_for_mode(mode_value)
    raw: dict[ClassificationKey, float] = {
        ClassificationKey.MOST_DIRECT: most_direct_confidence,
        ClassificationKey.GREENEST: float(greenest_score),
        ClassificationKey.DESIGNATED_TRAIL: trail_confidence,
        ClassificationKey.LOW_TRAFFIC: low_traffic_confidence,
        ClassificationKey.PASSES_THROUGH_PARK: float(park_confidence),
        ClassificationKey.CANOPY_WALK: canopy_confidence,
        ClassificationKey.SHADE_OPTIMIZED: shade_confidence,
        ClassificationKey.MOSTLY_FLAT: flat_confidence,
        ClassificationKey.PAVED_ALL_THE_WAY: paved_confidence,
        ClassificationKey.PROTECTED_FROM_TRAFFIC: protected_confidence,
        ClassificationKey.WATERFRONT: float(waterfront_confidence),
        ClassificationKey.HERITAGE_CULTURE: float(heritage_confidence),
    }

    if raw[ClassificationKey.PROTECTED_FROM_TRAFFIC] >= thresholds[ClassificationKey.PROTECTED_FROM_TRAFFIC]:
        raw[ClassificationKey.LOW_TRAFFIC] = 0.0
    if raw[ClassificationKey.CANOPY_WALK] >= thresholds[ClassificationKey.CANOPY_WALK]:
        raw[ClassificationKey.GREENEST] = 0.0

    classifications: list[RouteClassification] = []
    for key, confidence in raw.items():
        if confidence < thresholds[key]:
            continue
        rc = _build_classification(
            key=key,
            confidence=confidence,
            mode=canonical,
            park_name=park_name,
            park_type=park_type,
            water_name=water_name,
            greenest_canopy_pct=greenest_canopy_pct,
            avg_canopy_pct=avg_canopy_pct,
            canopy_shade_type=shade_type_canopy,
            shade_pct=shade_pct,
            shade_type=shade_type,
            heritage_count=int(heritage_count or 0),
            elevation_gain_m=elevation_gain_m,
            departure_dt=departure_dt,
        )
        if rc:
            classifications.append(rc)

    classifications.sort(key=lambda item: item.display_priority)
    return RouteClassificationResult(
        route_id=route_id,
        mode=canonical,
        classifications=classifications,
        ada_accessible=bool(ada_accessible),
        ada_data_complete=bool(ada_data_complete),
        classified_at=datetime.now(timezone.utc),
        departure_time_used=departure_dt,
        low_osm_coverage_warning=low_coverage,
        classification_degraded=fail_count >= 3,
    )


async def _run_db_classifier(
    func: Callable[..., Awaitable[Any]],
    *args: Any,
    db: AsyncSession | None,
    **kwargs: Any,
) -> Any:
    session_factory = _session_factory()
    if session_factory is None:
        return await func(*args, db, **kwargs)
    async with _DB_CLASSIFIER_SEMAPHORE:
        async with session_factory() as session:
            return await func(*args, session, **kwargs)


def _session_factory() -> Any | None:
    try:
        from backend.db import AsyncSessionLocal

        return AsyncSessionLocal
    except Exception:
        return None


async def _check_osm_coverage(route_wkt: str, city_slug: str, db: AsyncSession | None) -> float:
    sql = text(
        """
        WITH route AS (
            SELECT ST_GeomFromText(:wkt, 4326) AS geom
        ),
        coverage AS (
            SELECT COALESCE(
                SUM(ST_Length(
                    ST_Intersection(
                        w.geom,
                        ST_Buffer((SELECT geom FROM route)::geography, 20)::geometry
                    )::geography
                )),
                0
            ) AS covered_m
            FROM osm_ways w
            WHERE w.city = :city
              AND ST_DWithin(w.geom::geography, (SELECT geom::geography FROM route), 20)
        )
        SELECT COALESCE(
            covered_m / NULLIF(ST_Length((SELECT geom::geography FROM route)), 0),
            0
        ) AS coverage_ratio
        FROM coverage
        """
    )
    if db is not None:
        row = (await db.execute(sql, {"wkt": route_wkt, "city": city_slug})).fetchone()
        return min(float(_row_value(row, "coverage_ratio", 0.0) or 0.0), 1.0)

    session_factory = _session_factory()
    if session_factory is None:
        return 0.0
    async with session_factory() as session:
        row = (await session.execute(sql, {"wkt": route_wkt, "city": city_slug})).fetchone()
        return min(float(_row_value(row, "coverage_ratio", 0.0) or 0.0), 1.0)


def _row_value(row: Any, key: str, default: Any = None) -> Any:
    mapping = getattr(row, "_mapping", None)
    if mapping is not None and key in mapping:
        return mapping[key]
    return getattr(row, key, default)


def _default_for_result(index: int, value: Any) -> Any:
    if not isinstance(value, Exception):
        return value
    log.warning("Route classifier task %s failed: %s", index, value)
    defaults = {
        0: (0.0, 0.0),
        1: 0.0,
        2: 0.0,
        3: (0.0, None, None),
        4: (0.0, 0.0, "none"),
        5: (0.0, 0.0, "none"),
        6: 0.0,
        7: 0.0,
        8: 0.0,
        9: (0.0, None),
        10: (0.0, 0),
        11: (False, False),
    }
    return defaults[index]


async def _most_direct_confidence(
    *,
    route_id: str,
    route_length_m: float,
    route_geometry_wkt: str,
    all_routes_in_set: Optional[list[dict[str, Any]]],
) -> float:
    if not all_routes_in_set:
        return 0.0
    current = next((item for item in all_routes_in_set if item.get("route_id") == route_id), None)
    if not current:
        current = all_routes_in_set[0]
    durations = [float(item.get("estimated_time_s") or item.get("duration_s") or 0) for item in all_routes_in_set]
    durations = [value for value in durations if value > 0]
    if not durations:
        return 0.0
    straight_line = float(current.get("straight_line_distance_m") or 0)
    origin = current.get("origin")
    destination = current.get("destination")
    if straight_line <= 0 and origin and destination:
        straight_line = _haversine_pair(origin, destination)
    if straight_line <= 0:
        straight_line = _straight_line_from_wkt(route_geometry_wkt)
    estimated_time_s = float(current.get("estimated_time_s") or current.get("duration_s") or min(durations))
    return await classify_most_direct(
        route_distance_m=route_length_m,
        straight_line_distance_m=straight_line,
        estimated_time_s=estimated_time_s,
        min_time_in_set_s=min(durations),
        turn_count=int(current.get("turn_count") or 0),
    )


def _haversine_pair(origin: Any, destination: Any) -> float:
    try:
        if isinstance(origin, dict):
            lat1, lon1 = float(origin["lat"]), float(origin.get("lng", origin.get("lon")))
        else:
            lat1, lon1 = float(origin[0]), float(origin[1])
        if isinstance(destination, dict):
            lat2, lon2 = float(destination["lat"]), float(destination.get("lng", destination.get("lon")))
        else:
            lat2, lon2 = float(destination[0]), float(destination[1])
    except Exception:
        return 0.0
    return _haversine_m(lat1, lon1, lat2, lon2)


def _straight_line_from_wkt(route_wkt: str) -> float:
    try:
        raw = route_wkt.removeprefix("LINESTRING(").removesuffix(")")
        coords = [part.strip().split() for part in raw.split(",")]
        if len(coords) < 2:
            return 0.0
        lon1, lat1 = map(float, coords[0][:2])
        lon2, lat2 = map(float, coords[-1][:2])
        return _haversine_m(lat1, lon1, lat2, lon2)
    except Exception:
        return 0.0


def _haversine_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    radius_m = 6371000.0
    p1 = math.radians(lat1)
    p2 = math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return radius_m * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def _thresholds_for_mode(mode_value: str) -> dict[ClassificationKey, float]:
    return {
        ClassificationKey.MOST_DIRECT: 0.99,
        ClassificationKey.GREENEST: 0.35,
        ClassificationKey.DESIGNATED_TRAIL: 0.65,
        ClassificationKey.LOW_TRAFFIC: 0.50,
        ClassificationKey.PASSES_THROUGH_PARK: 0.40,
        ClassificationKey.CANOPY_WALK: 0.60 if mode_value == PEDESTRIAN else 0.50,
        ClassificationKey.SHADE_OPTIMIZED: 0.65 if mode_value == PEDESTRIAN else 0.60,
        ClassificationKey.MOSTLY_FLAT: 0.99,
        ClassificationKey.PAVED_ALL_THE_WAY: 0.99,
        ClassificationKey.PROTECTED_FROM_TRAFFIC: 0.50,
        ClassificationKey.WATERFRONT: 0.45,
        ClassificationKey.HERITAGE_CULTURE: 0.40,
    }


def _priority(key: ClassificationKey, mode: TravelMode) -> int:
    walking = {
        ClassificationKey.SHADE_OPTIMIZED: 1,
        ClassificationKey.CANOPY_WALK: 2,
        ClassificationKey.DESIGNATED_TRAIL: 3,
        ClassificationKey.PASSES_THROUGH_PARK: 4,
        ClassificationKey.PROTECTED_FROM_TRAFFIC: 5,
        ClassificationKey.LOW_TRAFFIC: 6,
        ClassificationKey.MOST_DIRECT: 7,
        ClassificationKey.MOSTLY_FLAT: 8,
        ClassificationKey.GREENEST: 9,
        ClassificationKey.WATERFRONT: 10,
        ClassificationKey.PAVED_ALL_THE_WAY: 11,
        ClassificationKey.HERITAGE_CULTURE: 12,
    }
    cycling = {
        ClassificationKey.SHADE_OPTIMIZED: 1,
        ClassificationKey.PROTECTED_FROM_TRAFFIC: 2,
        ClassificationKey.DESIGNATED_TRAIL: 3,
        ClassificationKey.PAVED_ALL_THE_WAY: 4,
        ClassificationKey.LOW_TRAFFIC: 5,
        ClassificationKey.MOSTLY_FLAT: 6,
        ClassificationKey.CANOPY_WALK: 7,
        ClassificationKey.PASSES_THROUGH_PARK: 8,
        ClassificationKey.MOST_DIRECT: 9,
        ClassificationKey.GREENEST: 10,
        ClassificationKey.WATERFRONT: 11,
        ClassificationKey.HERITAGE_CULTURE: 12,
    }
    return (cycling if mode == TravelMode.CYCLIST else walking)[key]


def _build_classification(
    *,
    key: ClassificationKey,
    confidence: float,
    mode: TravelMode,
    park_name: str | None,
    park_type: str | None,
    water_name: str | None,
    greenest_canopy_pct: float,
    avg_canopy_pct: float,
    canopy_shade_type: str,
    shade_pct: float,
    shade_type: str,
    heritage_count: int,
    elevation_gain_m: float,
    departure_dt: datetime | None,
) -> RouteClassification | None:
    priority = _priority(key, mode)
    is_cyclist = mode == TravelMode.CYCLIST
    label = ""
    sublabel: str | None = None
    color = "#1A6E3A"
    icon = "leaf.fill"
    time_sensitive = False
    enrichment: str | None = None
    canopy_tier: CanopyWalkTier | None = None
    item_shade_type: str | None = None

    if key == ClassificationKey.MOST_DIRECT:
        label = "Most Direct"
        sublabel = "Shortest path to your destination"
        color = "#185FA5"
        icon = "arrow.right"
    elif key == ClassificationKey.GREENEST:
        label = "Greenest Route"
        sublabel = f"{greenest_canopy_pct:.0f}% tree canopy coverage"
        color = "#1A6E3A"
        icon = "leaf.fill"
    elif key == ClassificationKey.DESIGNATED_TRAIL:
        label = "Bike Trail" if is_cyclist else "Designated Trail"
        sublabel = "Designated cycling infrastructure" if is_cyclist else "Dedicated footpath, away from traffic"
        color = "#0F6E56"
        icon = "bicycle" if is_cyclist else "figure.walk"
    elif key == ClassificationKey.LOW_TRAFFIC:
        label = "Low Traffic"
        sublabel = "Quiet streets and calm roads"
        color = "#185FA5"
        icon = "speaker.slash.fill"
    elif key == ClassificationKey.PASSES_THROUGH_PARK:
        clean_park_name = (park_name or "").strip()
        if not clean_park_name:
            return None
        label = f"Passes through {clean_park_name}"
        sublabel = f"Through {park_type or 'green space'} - away from streets"
        color = "#1A6E3A"
        icon = "tree.fill"
        enrichment = clean_park_name
    elif key == ClassificationKey.CANOPY_WALK:
        canopy_tier = _canopy_tier(avg_canopy_pct)
        if canopy_tier is None:
            return None
        label = _canopy_tier_label(canopy_tier)
        sublabel = f"{avg_canopy_pct:.0f}% tree canopy overhead"
        color = {
            CanopyWalkTier.BRONZE: "#8B6914",
            CanopyWalkTier.SILVER: "#1A6E3A",
            CanopyWalkTier.GOLD: "#D4A843",
        }[canopy_tier]
        icon = "sparkles" if canopy_tier == CanopyWalkTier.GOLD else "tree.fill"
        item_shade_type = canopy_shade_type
    elif key == ClassificationKey.SHADE_OPTIMIZED:
        if departure_dt is None:
            return None
        label = "Shade Optimized"
        sublabel = f"{shade_pct:.0f}% shaded at your departure time"
        color = "#1C3A2B"
        icon = "cloud.sun.fill"
        time_sensitive = True
        item_shade_type = shade_type
    elif key == ClassificationKey.MOSTLY_FLAT:
        label = "Mostly Flat"
        sublabel = f"Less than {max(elevation_gain_m, 0):.0f}m elevation change"
        color = "#378ADD"
        icon = "arrow.right"
    elif key == ClassificationKey.PAVED_ALL_THE_WAY:
        label = "Paved All the Way"
        sublabel = "Smooth surface throughout"
        color = "#534AB7"
        icon = "road.lanes"
    elif key == ClassificationKey.PROTECTED_FROM_TRAFFIC:
        label = "Protected from Traffic"
        sublabel = "Physically separated from vehicles"
        color = "#0F6E56"
        icon = "shield.fill"
    elif key == ClassificationKey.WATERFRONT:
        clean_water_name = (water_name or "").strip()
        label = f"Along the {clean_water_name}" if clean_water_name else "Waterfront Route"
        sublabel = "Scenic water views along the way"
        color = "#185FA5"
        icon = "water.waves"
        enrichment = clean_water_name or None
    elif key == ClassificationKey.HERITAGE_CULTURE:
        label = "Heritage & Culture"
        sublabel = f"{heritage_count} historic sites nearby"
        color = "#BA7517"
        icon = "building.columns.fill"

    return RouteClassification(
        key=key,
        confidence=max(0.0, min(float(confidence), 1.0)),
        display_label=label,
        display_sublabel=sublabel,
        display_priority=priority,
        badge_color_hex=color,
        badge_icon=icon,
        is_time_sensitive=time_sensitive,
        valid_for_departure_time=departure_dt if time_sensitive else None,
        enrichment_label=enrichment,
        canopy_tier=canopy_tier,
        shade_type=item_shade_type,
        mode=mode,
    )


def _canopy_tier(avg_canopy_pct: float) -> CanopyWalkTier | None:
    if avg_canopy_pct >= 80:
        return CanopyWalkTier.GOLD
    if avg_canopy_pct >= 60:
        return CanopyWalkTier.SILVER
    if avg_canopy_pct >= 40:
        return CanopyWalkTier.BRONZE
    return None


def _canopy_tier_label(tier: CanopyWalkTier) -> str:
    if tier == CanopyWalkTier.GOLD:
        return "Canopy Walk ✦✦"
    if tier == CanopyWalkTier.SILVER:
        return "Canopy Walk ✦"
    return "Canopy Walk"
