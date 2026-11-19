"""User favorites — saved trips and places."""
import logging
from typing import Optional

from fastapi import APIRouter, Header, HTTPException, Request
from pydantic import BaseModel
from sqlalchemy import text

from backend.db import AsyncSessionLocal
from backend.deps import limiter, require_user

router = APIRouter()
logger = logging.getLogger("brightmaps.favorites")


class SavedRouteCreate(BaseModel):
    name: str
    origin_name: Optional[str] = None
    dest_name: Optional[str] = None
    distance_m: Optional[float] = None
    duration_minutes: Optional[int] = None
    shade_pct: Optional[float] = None
    comfort_score: Optional[float] = None
    geometry_json: Optional[str] = None


class FavoritePlaceCreate(BaseModel):
    place_id: str
    name: str
    address: Optional[str] = None
    lat: Optional[float] = None
    lng: Optional[float] = None
    category: Optional[str] = None


@router.post("/user/favorites/routes")
@limiter.limit("60/minute")
async def save_route(
    body: SavedRouteCreate,
    request: Request,
    authorization: Optional[str] = Header(default=None),
) -> dict:
    user, _ = await require_user(authorization)

    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """
                INSERT INTO saved_trips
                    (user_id, name, origin_name, dest_name, distance_m,
                     duration_minutes, shade_pct, comfort_score, geometry_json)
                VALUES (:user_id, :name, :origin_name, :dest_name, :distance_m,
                        :duration_minutes, :shade_pct, :comfort_score, :geometry_json)
                RETURNING id
                """
            ),
            {
                "user_id": user["id"],
                "name": body.name,
                "origin_name": body.origin_name,
                "dest_name": body.dest_name,
                "distance_m": body.distance_m,
                "duration_minutes": body.duration_minutes,
                "shade_pct": body.shade_pct,
                "comfort_score": body.comfort_score,
                "geometry_json": body.geometry_json,
            },
        )
        row_id = result.scalar_one()
        await session.commit()

    return {"id": row_id, "name": body.name}


@router.get("/user/favorites/routes")
@limiter.limit("60/minute")
async def list_routes(
    request: Request,
    authorization: Optional[str] = Header(default=None),
) -> dict:
    user, _ = await require_user(authorization)

    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text("SELECT * FROM saved_trips WHERE user_id = :user_id ORDER BY created_at DESC"),
            {"user_id": user["id"]},
        )
        rows = result.mappings().all()

    return {"routes": [dict(r) for r in rows]}


@router.delete("/user/favorites/routes/{route_id}")
@limiter.limit("60/minute")
async def delete_route(
    route_id: int,
    request: Request,
    authorization: Optional[str] = Header(default=None),
) -> dict:
    user, _ = await require_user(authorization)

    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text("SELECT user_id FROM saved_trips WHERE id = :route_id"),
            {"route_id": route_id},
        )
        row = result.mappings().first()
        if not row:
            raise HTTPException(404, "Route not found.")
        if int(row["user_id"]) != int(user["id"]):
            raise HTTPException(403, "Not your route.")
        await session.execute(
            text("DELETE FROM saved_trips WHERE id = :route_id"),
            {"route_id": route_id},
        )
        await session.commit()

    return {"deleted": route_id}


@router.post("/user/favorites/places")
@limiter.limit("60/minute")
async def save_place(
    body: FavoritePlaceCreate,
    request: Request,
    authorization: Optional[str] = Header(default=None),
) -> dict:
    user, _ = await require_user(authorization)

    async with AsyncSessionLocal() as session:
        await session.execute(
            text(
                """
                INSERT INTO favorite_places
                    (user_id, place_id, name, address, lat, lng, category)
                VALUES (:user_id, :place_id, :name, :address, :lat, :lng, :category)
                ON CONFLICT (user_id, place_id) DO NOTHING
                """
            ),
            {
                "user_id": user["id"],
                "place_id": body.place_id,
                "name": body.name,
                "address": body.address,
                "lat": body.lat,
                "lng": body.lng,
                "category": body.category,
            },
        )
        await session.commit()
        result = await session.execute(
            text("SELECT id FROM favorite_places WHERE user_id = :user_id AND place_id = :place_id"),
            {"user_id": user["id"], "place_id": body.place_id},
        )
        row = result.mappings().first()

    return {"id": row["id"] if row else None, "place_id": body.place_id, "name": body.name}


@router.get("/user/favorites/places")
@limiter.limit("60/minute")
async def list_places(
    request: Request,
    authorization: Optional[str] = Header(default=None),
) -> dict:
    user, _ = await require_user(authorization)

    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text("SELECT * FROM favorite_places WHERE user_id = :user_id ORDER BY created_at DESC"),
            {"user_id": user["id"]},
        )
        rows = result.mappings().all()

    return {"places": [dict(r) for r in rows]}


@router.delete("/user/favorites/places/{place_id_param}")
@limiter.limit("60/minute")
async def delete_place(
    place_id_param: str,
    request: Request,
    authorization: Optional[str] = Header(default=None),
) -> dict:
    user, _ = await require_user(authorization)

    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text("SELECT id FROM favorite_places WHERE user_id = :user_id AND place_id = :place_id"),
            {"user_id": user["id"], "place_id": place_id_param},
        )
        row = result.mappings().first()
        if not row:
            raise HTTPException(404, "Place not found.")
        await session.execute(
            text("DELETE FROM favorite_places WHERE user_id = :user_id AND place_id = :place_id"),
            {"user_id": user["id"], "place_id": place_id_param},
        )
        await session.commit()

    return {"deleted": place_id_param}
