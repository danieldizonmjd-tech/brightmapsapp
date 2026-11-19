"""Route feedback endpoints — replaces iOS UserDefaults-only storage."""
import logging
from typing import List, Optional

from fastapi import APIRouter, Header, HTTPException, Request
from pydantic import BaseModel, Field
from sqlalchemy import text

from backend.db import AsyncSessionLocal
from backend.deps import limiter, require_user

logger = logging.getLogger("brightmaps.feedback")
router = APIRouter()


class FeedbackIn(BaseModel):
    route_id: Optional[str] = None
    rating: int = Field(ge=1, le=5)
    comfort_dimension: Optional[str] = None
    lat: Optional[float] = None
    lng: Optional[float] = None
    note: Optional[str] = None


class FeedbackOut(BaseModel):
    id: int
    route_id: Optional[str]
    rating: int
    comfort_dimension: Optional[str]
    lat: Optional[float]
    lng: Optional[float]
    note: Optional[str]
    created_at: str


@router.post("/feedback", response_model=FeedbackOut)
@limiter.limit("30/minute")
async def create_feedback(
    request: Request,
    body: FeedbackIn,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    user, _ = await require_user(authorization)
    user_id = str(user.get("id"))
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """
            INSERT INTO route_feedback
              (user_id, route_id, rating, comfort_dimension, lat, lng, note)
            VALUES (:user_id, :route_id, :rating, :comfort_dimension, :lat, :lng, :note)
            RETURNING id
            """,
            ),
            {
                "user_id": user_id,
                "route_id": body.route_id,
                "rating": body.rating,
                "comfort_dimension": body.comfort_dimension,
                "lat": body.lat,
                "lng": body.lng,
                "note": body.note,
            },
        )
        new_id = result.scalar_one()
        await session.commit()
        result = await session.execute(
            text(
                """
            SELECT id, route_id, rating, comfort_dimension, lat, lng, note, created_at
            FROM route_feedback WHERE id = :id
            """,
            ),
            {"id": new_id},
        )
        row = result.fetchone()
    return FeedbackOut(
        id=row[0],
        route_id=row[1],
        rating=row[2],
        comfort_dimension=row[3],
        lat=row[4],
        lng=row[5],
        note=row[6],
        created_at=str(row[7]),
    )


@router.get("/feedback/me", response_model=List[FeedbackOut])
@limiter.limit("60/minute")
async def my_feedback(
    request: Request,
    limit: int = 200,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    user, _ = await require_user(authorization)
    user_id = str(user.get("id"))
    limit = max(1, min(limit, 500))
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """
            SELECT id, route_id, rating, comfort_dimension, lat, lng, note, created_at
            FROM route_feedback
            WHERE user_id = :user_id
            ORDER BY created_at DESC
            LIMIT :limit
            """,
            ),
            {"user_id": user_id, "limit": limit},
        )
        rows = result.fetchall()
    return [
        FeedbackOut(
            id=r[0], route_id=r[1], rating=r[2], comfort_dimension=r[3],
            lat=r[4], lng=r[5], note=r[6], created_at=str(r[7]),
        )
        for r in rows
    ]
