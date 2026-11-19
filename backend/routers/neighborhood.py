"""Neighborhood intelligence endpoints — demographics, walkability, vibe scoring."""
import logging

from fastapi import APIRouter, HTTPException, Request

from backend.deps import limiter
from backend.neighborhood import (
    compute_neighborhood_vibe,
    fetch_census_by_zcta,
    fetch_local_vibe_snapshot,
    fetch_local_vibe_spots,
    fetch_poi_density,
    fetch_walkscore,
    get_zcta_for_coords,
)

router = APIRouter()
logger = logging.getLogger("brightmaps.neighborhood_router")


@router.get("/neighborhood/profile")
@limiter.limit("30/minute")
async def get_neighborhood_profile(request: Request, lat: float, lng: float):
    """Get a full neighborhood intelligence profile for a lat/lng."""
    zcta = await get_zcta_for_coords(lat, lng)
    if not zcta:
        walkscore = await fetch_walkscore(lat, lng)
        return {
            "zcta": None,
            "census": {},
            "walkability": walkscore,
            "vibe": compute_neighborhood_vibe({}, walkscore),
        }

    census = await fetch_census_by_zcta(zcta)
    walkscore = await fetch_walkscore(lat, lng)
    vibe = compute_neighborhood_vibe(census, walkscore)

    return {
        "zcta": zcta,
        "census": census,
        "walkability": walkscore,
        "vibe": vibe,
    }


@router.get("/neighborhood/census")
@limiter.limit("20/minute")
async def get_census_data(request: Request, zcta: str):
    """Get Census ACS data for a specific ZCTA (ZIP code)."""
    if not zcta or len(zcta) != 5 or not zcta.isdigit():
        raise HTTPException(400, "Invalid ZCTA. Must be a 5-digit ZIP code.")

    data = await fetch_census_by_zcta(zcta)
    if not data:
        raise HTTPException(404, "No Census data found for this ZCTA.")

    return data


@router.get("/neighborhood/walkscore")
@limiter.limit("20/minute")
async def get_walkscore(request: Request, lat: float, lng: float):
    """Get walkability score for a location."""
    return await fetch_walkscore(lat, lng)


@router.get("/neighborhood/poi-density")
@limiter.limit("20/minute")
async def get_poi_density(request: Request, lat: float, lng: float, radius: int = 500):
    """Get POI density counts by category around a point."""
    if radius > 2000:
        raise HTTPException(400, "Radius too large. Max 2000m.")

    return await fetch_poi_density(lat, lng, radius)


@router.get("/neighborhood/vibe")
@limiter.limit("20/minute")
async def get_neighborhood_vibe(request: Request, lat: float, lng: float):
    """Get neighborhood vibe scoring and tags for a location."""
    zcta = await get_zcta_for_coords(lat, lng)
    census = await fetch_census_by_zcta(zcta) if zcta else {}
    walkscore = await fetch_walkscore(lat, lng)
    return compute_neighborhood_vibe(census, walkscore)


@router.get("/neighborhood/local-vibe")
@limiter.limit("20/minute")
async def get_local_vibe(request: Request, lat: float, lng: float):
    """Aggregate Local Vibe snapshot for the requested point."""
    return await fetch_local_vibe_snapshot(lat, lng)


@router.get("/neighborhood/local-vibe/spots")
@limiter.limit("20/minute")
async def get_local_vibe_spots(request: Request, lat: float, lng: float):
    """Curated nearby places for the Local Vibe experience."""
    return await fetch_local_vibe_spots(lat, lng)


@router.get("/neighborhood/insite-scorecard")
@limiter.limit("20/minute")
async def get_insite_scorecard(request: Request, lat: float, lng: float):
    """Integrated scorecard for dashboard-style neighborhood intelligence."""
    zcta = await get_zcta_for_coords(lat, lng)
    census = await fetch_census_by_zcta(zcta) if zcta else {}
    walkscore = await fetch_walkscore(lat, lng)
    vibe = compute_neighborhood_vibe(census, walkscore)
    poi = await fetch_poi_density(lat, lng, 700)

    commute = census.get("commute", {})
    housing = census.get("housing", {})
    employment = census.get("employment", {})
    vehicles = census.get("vehicles", {})

    walk = float(walkscore.get("walk_score", 0))
    transit = float(commute.get("transit_pct", 0))
    bike = float(commute.get("bike_pct", 0))
    foot = float(commute.get("walk_pct", 0))
    pulse = float(vibe.get("pulse_score", 0))
    unemployment = float(employment.get("unemployment_pct", 0))
    no_car = float(vehicles.get("no_vehicle_pct", 0))
    renter = float(housing.get("renter_pct", 0))
    poi_total = float(poi.get("total", 0))

    def _clip(v: float) -> float:
        return max(0.0, min(100.0, v))

    movement_score = _clip((walk * 0.54) + (transit * 1.25) + (bike * 1.45) + (foot * 0.9))
    car_light_score = _clip((no_car * 2.2) + (bike * 1.5) + (foot * 1.2))
    vitality_score = _clip((pulse * 0.7) + min(35.0, poi_total * 1.2))
    stability_score = _clip(100.0 - (unemployment * 3.0) - (max(0.0, renter - 60.0) * 0.25))

    opportunity_score = round(_clip((movement_score * 0.35) + (vitality_score * 0.35) + (stability_score * 0.3)), 1)

    return {
        "zcta": zcta,
        "census": census,
        "walkability": walkscore,
        "vibe": vibe,
        "poi_density": poi,
        "insite_scores": {
            "opportunity": opportunity_score,
            "movement": round(movement_score, 1),
            "car_light_living": round(car_light_score, 1),
            "vitality": round(vitality_score, 1),
            "stability": round(stability_score, 1),
        },
    }
