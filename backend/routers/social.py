"""Social features — incidents, collections, ratings, Walk With Me."""
import json
import logging
import math
import secrets
from datetime import datetime, timedelta, timezone
from typing import List, Optional

from fastapi import APIRouter, HTTPException, Header, Query, Request
from pydantic import BaseModel, Field
from sqlalchemy import text

from backend.db import AsyncSessionLocal
from backend.deps import limiter, require_user

router = APIRouter()
logger = logging.getLogger("brightmaps.social")

VALID_CATEGORIES = {"unsafe_area", "poor_lighting", "blocked_path", "harassment", "construction", "other"}
VALID_SEVERITIES = {"low", "medium", "high"}
VALID_TARGET_TYPES = {"route_segment", "area", "poi"}
INCIDENT_TTL_HOURS = 24


def _utc_now_iso() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%S+00:00")


def _haversine_km(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    R = 6371.0
    phi1, phi2 = math.radians(lat1), math.radians(lat2)
    dphi = math.radians(lat2 - lat1)
    dlam = math.radians(lng2 - lng1)
    a = math.sin(dphi / 2) ** 2 + math.cos(phi1) * math.cos(phi2) * math.sin(dlam / 2) ** 2
    return R * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))


# ── Pydantic Models ──────────────────────────────────────────────

class IncidentCreate(BaseModel):
    lat: float
    lng: float
    category: str
    description: Optional[str] = None
    severity: str = "medium"

class CollectionCreate(BaseModel):
    name: str
    description: Optional[str] = None
    is_public: bool = False

class PlaceAdd(BaseModel):
    place_id: Optional[str] = None
    name: str
    lat: float
    lng: float
    address: Optional[str] = None
    note: Optional[str] = None

class RatingCreate(BaseModel):
    target_type: str
    target_id: str
    safety: Optional[int] = Field(default=None, ge=1, le=5)
    comfort: Optional[int] = Field(default=None, ge=1, le=5)
    vibe: Optional[int] = Field(default=None, ge=1, le=5)
    comment: Optional[str] = None

class WalkStart(BaseModel):
    emergency_contacts: List[str] = Field(default_factory=list)

class WalkUpdate(BaseModel):
    lat: float
    lng: float


# ═══════════════════════════════════════════════════════════════════
#  INCIDENT REPORTS
# ═══════════════════════════════════════════════════════════════════

@router.post("/social/incidents")
@limiter.limit("20/minute")
async def create_incident(
    request: Request,
    body: IncidentCreate,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    user, _ = await require_user(authorization)
    if body.category not in VALID_CATEGORIES:
        raise HTTPException(400, f"Invalid category. Allowed: {', '.join(sorted(VALID_CATEGORIES))}")
    if body.severity not in VALID_SEVERITIES:
        raise HTTPException(400, f"Invalid severity. Allowed: {', '.join(sorted(VALID_SEVERITIES))}")

    now = _utc_now_iso()
    expires = (datetime.now(timezone.utc) + timedelta(hours=INCIDENT_TTL_HOURS)).strftime(
        "%Y-%m-%dT%H:%M:%S+00:00"
    )

    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """INSERT INTO incident_reports
               (user_id, lat, lng, category, description, severity, created_at, expires_at)
               VALUES (:user_id, :lat, :lng, :category, :description, :severity, :created_at, :expires_at)
               RETURNING id"""
            ),
            {
                "user_id": user["id"],
                "lat": body.lat,
                "lng": body.lng,
                "category": body.category,
                "description": body.description,
                "severity": body.severity,
                "created_at": now,
                "expires_at": expires,
            },
        )
        report_id = result.scalar_one()
        await session.commit()

    return {
        "id": report_id,
        "user_id": user["id"],
        "lat": body.lat,
        "lng": body.lng,
        "category": body.category,
        "description": body.description,
        "severity": body.severity,
        "created_at": now,
        "expires_at": expires,
        "upvotes": 0,
        "active": 1,
    }


@router.get("/social/incidents")
async def get_incidents(
    lat: float = Query(...),
    lng: float = Query(...),
    radius_km: float = Query(default=2, le=50),
):
    cutoff = (datetime.now(timezone.utc) - timedelta(hours=INCIDENT_TTL_HOURS)).strftime(
        "%Y-%m-%dT%H:%M:%S+00:00"
    )
    # Rough bounding box filter before haversine
    delta_lat = radius_km / 111.0
    delta_lng = radius_km / (111.0 * max(math.cos(math.radians(lat)), 0.01))

    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """SELECT * FROM incident_reports
               WHERE active = 1 AND created_at >= :cutoff
                 AND lat BETWEEN :south AND :north
                 AND lng BETWEEN :west AND :east
               ORDER BY created_at DESC""",
            ),
            {
                "cutoff": cutoff,
                "south": lat - delta_lat,
                "north": lat + delta_lat,
                "west": lng - delta_lng,
                "east": lng + delta_lng,
            },
        )
        rows = result.mappings().all()

    incidents = []
    for r in rows:
        if _haversine_km(lat, lng, r["lat"], r["lng"]) <= radius_km:
            incidents.append({
                "id": r["id"],
                "lat": r["lat"],
                "lng": r["lng"],
                "category": r["category"],
                "description": r["description"],
                "severity": r["severity"],
                "created_at": r["created_at"],
                "expires_at": r["expires_at"],
                "upvotes": r["upvotes"],
            })

    return {"incidents": incidents}


@router.post("/social/incidents/{incident_id}/upvote")
@limiter.limit("30/minute")
async def upvote_incident(
    request: Request,
    incident_id: int,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    user, _ = await require_user(authorization)
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text("SELECT id FROM incident_reports WHERE id = :incident_id AND active = 1"),
            {"incident_id": incident_id},
        )
        row = result.mappings().first()
        if not row:
            raise HTTPException(404, "Incident not found.")
        result = await session.execute(
            text("SELECT 1 FROM incident_upvotes WHERE incident_id = :incident_id AND user_id = :user_id"),
            {"incident_id": incident_id, "user_id": user["id"]},
        )
        existing = result.first()
        if existing:
            raise HTTPException(409, "Already upvoted.")
        await session.execute(
            text("INSERT INTO incident_upvotes (incident_id, user_id) VALUES (:incident_id, :user_id)"),
            {"incident_id": incident_id, "user_id": user["id"]},
        )
        await session.execute(
            text("UPDATE incident_reports SET upvotes = upvotes + 1 WHERE id = :incident_id"),
            {"incident_id": incident_id},
        )
        await session.commit()
        result = await session.execute(
            text("SELECT upvotes FROM incident_reports WHERE id = :incident_id"),
            {"incident_id": incident_id},
        )
        updated = result.mappings().first()
    return {"id": incident_id, "upvotes": updated["upvotes"]}


@router.delete("/social/incidents/{incident_id}")
async def delete_incident(
    incident_id: int,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    user, _ = await require_user(authorization)
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text("SELECT user_id FROM incident_reports WHERE id = :incident_id"),
            {"incident_id": incident_id},
        )
        row = result.mappings().first()
        if not row:
            raise HTTPException(404, "Incident not found.")
        if row["user_id"] != user["id"]:
            raise HTTPException(403, "You can only delete your own incidents.")
        await session.execute(
            text("DELETE FROM incident_reports WHERE id = :incident_id"),
            {"incident_id": incident_id},
        )
        await session.commit()
    return {"ok": True}


# ═══════════════════════════════════════════════════════════════════
#  COLLECTIONS / SAVED PLACES
# ═══════════════════════════════════════════════════════════════════

@router.post("/social/collections")
@limiter.limit("20/minute")
async def create_collection(
    request: Request,
    body: CollectionCreate,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    user, _ = await require_user(authorization)
    share_token = secrets.token_urlsafe(16) if body.is_public else None

    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """INSERT INTO collections (user_id, name, description, is_public, share_token)
               VALUES (:user_id, :name, :description, :is_public, :share_token)
               RETURNING id"""
            ),
            {
                "user_id": user["id"],
                "name": body.name,
                "description": body.description,
                "is_public": int(body.is_public),
                "share_token": share_token,
            },
        )
        coll_id = result.scalar_one()
        await session.commit()

    return {
        "id": coll_id,
        "user_id": user["id"],
        "name": body.name,
        "description": body.description,
        "is_public": body.is_public,
        "share_token": share_token,
    }


@router.get("/social/collections")
async def list_collections(
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    user, _ = await require_user(authorization)
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text("SELECT * FROM collections WHERE user_id = :user_id ORDER BY created_at DESC"),
            {"user_id": user["id"]},
        )
        rows = result.mappings().all()

    return {
        "collections": [
            {
                "id": r["id"],
                "name": r["name"],
                "description": r["description"],
                "is_public": bool(r["is_public"]),
                "share_token": r["share_token"],
                "created_at": r["created_at"],
            }
            for r in rows
        ]
    }


@router.get("/social/collections/shared/{token}")
async def get_shared_collection(token: str):
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text("SELECT * FROM collections WHERE share_token = :token AND is_public = 1"),
            {"token": token},
        )
        coll = result.mappings().first()
        if not coll:
            raise HTTPException(404, "Collection not found or not public.")
        result = await session.execute(
            text("SELECT * FROM saved_places WHERE collection_id = :collection_id ORDER BY created_at"),
            {"collection_id": coll["id"]},
        )
        places = result.mappings().all()

    return {
        "id": coll["id"],
        "name": coll["name"],
        "description": coll["description"],
        "is_public": True,
        "places": [
            {
                "id": p["id"],
                "place_id": p["place_id"],
                "name": p["name"],
                "lat": p["lat"],
                "lng": p["lng"],
                "address": p["address"],
                "note": p["note"],
                "created_at": p["created_at"],
            }
            for p in places
        ],
    }


@router.get("/social/collections/{collection_id}")
async def get_collection(
    collection_id: int,
    share_token: Optional[str] = Query(default=None),
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text("SELECT * FROM collections WHERE id = :collection_id"),
            {"collection_id": collection_id},
        )
        coll = result.mappings().first()
        if not coll:
            raise HTTPException(404, "Collection not found.")

        # Access check: owner OR public with valid share_token
        is_owner = False
        if authorization:
            try:
                user, _ = await require_user(authorization)
                is_owner = user["id"] == coll["user_id"]
            except HTTPException:
                pass

        if not is_owner:
            if not (coll["is_public"] and share_token and share_token == coll["share_token"]):
                raise HTTPException(403, "Access denied.")

        result = await session.execute(
            text("SELECT * FROM saved_places WHERE collection_id = :collection_id ORDER BY created_at"),
            {"collection_id": collection_id},
        )
        places = result.mappings().all()

    return {
        "id": coll["id"],
        "name": coll["name"],
        "description": coll["description"],
        "is_public": bool(coll["is_public"]),
        "share_token": coll["share_token"],
        "places": [
            {
                "id": p["id"],
                "place_id": p["place_id"],
                "name": p["name"],
                "lat": p["lat"],
                "lng": p["lng"],
                "address": p["address"],
                "note": p["note"],
                "created_at": p["created_at"],
            }
            for p in places
        ],
    }


@router.post("/social/collections/{collection_id}/places")
@limiter.limit("30/minute")
async def add_place(
    request: Request,
    collection_id: int,
    body: PlaceAdd,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    user, _ = await require_user(authorization)
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text("SELECT * FROM collections WHERE id = :collection_id"),
            {"collection_id": collection_id},
        )
        coll = result.mappings().first()
        if not coll:
            raise HTTPException(404, "Collection not found.")
        if coll["user_id"] != user["id"]:
            raise HTTPException(403, "Only the owner can add places.")

        result = await session.execute(
            text(
                """INSERT INTO saved_places (collection_id, place_id, name, lat, lng, address, note)
               VALUES (:collection_id, :place_id, :name, :lat, :lng, :address, :note)
               RETURNING id"""
            ),
            {
                "collection_id": collection_id,
                "place_id": body.place_id,
                "name": body.name,
                "lat": body.lat,
                "lng": body.lng,
                "address": body.address,
                "note": body.note,
            },
        )
        place_id = result.scalar_one()
        await session.commit()

    return {
        "id": place_id,
        "collection_id": collection_id,
        "place_id": body.place_id,
        "name": body.name,
        "lat": body.lat,
        "lng": body.lng,
        "address": body.address,
        "note": body.note,
    }


@router.delete("/social/collections/{collection_id}/places/{place_row_id}")
async def remove_place(
    collection_id: int,
    place_row_id: int,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    user, _ = await require_user(authorization)
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text("SELECT * FROM collections WHERE id = :collection_id"),
            {"collection_id": collection_id},
        )
        coll = result.mappings().first()
        if not coll:
            raise HTTPException(404, "Collection not found.")
        if coll["user_id"] != user["id"]:
            raise HTTPException(403, "Only the owner can remove places.")
        result = await session.execute(
            text("DELETE FROM saved_places WHERE id = :place_row_id AND collection_id = :collection_id"),
            {"place_row_id": place_row_id, "collection_id": collection_id},
        )
        await session.commit()
        if result.rowcount == 0:
            raise HTTPException(404, "Place not found in collection.")
    return {"ok": True}


# ═══════════════════════════════════════════════════════════════════
#  RATINGS
# ═══════════════════════════════════════════════════════════════════

@router.post("/social/ratings")
@limiter.limit("20/minute")
async def submit_rating(
    request: Request,
    body: RatingCreate,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    user, _ = await require_user(authorization)
    if body.target_type not in VALID_TARGET_TYPES:
        raise HTTPException(400, f"Invalid target_type. Allowed: {', '.join(sorted(VALID_TARGET_TYPES))}")
    if body.safety is None and body.comfort is None and body.vibe is None:
        raise HTTPException(400, "At least one rating dimension (safety, comfort, vibe) is required.")

    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """INSERT INTO ratings (user_id, target_type, target_id, safety, comfort, vibe, comment)
               VALUES (:user_id, :target_type, :target_id, :safety, :comfort, :vibe, :comment)
               RETURNING id"""
            ),
            {
                "user_id": user["id"],
                "target_type": body.target_type,
                "target_id": body.target_id,
                "safety": body.safety,
                "comfort": body.comfort,
                "vibe": body.vibe,
                "comment": body.comment,
            },
        )
        rating_id = result.scalar_one()
        await session.commit()

    return {
        "id": rating_id,
        "user_id": user["id"],
        "target_type": body.target_type,
        "target_id": body.target_id,
        "safety": body.safety,
        "comfort": body.comfort,
        "vibe": body.vibe,
        "comment": body.comment,
    }


@router.get("/social/ratings/aggregate")
async def get_aggregate_ratings(
    target_type: str = Query(...),
    target_id: str = Query(...),
):
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """SELECT
                 COUNT(*) as count,
                 AVG(safety) as avg_safety,
                 AVG(comfort) as avg_comfort,
                 AVG(vibe) as avg_vibe
               FROM ratings
               WHERE target_type = :target_type AND target_id = :target_id"""
            ),
            {"target_type": target_type, "target_id": target_id},
        )
        row = result.mappings().first()

    return {
        "target_type": target_type,
        "target_id": target_id,
        "count": row["count"],
        "avg_safety": round(row["avg_safety"], 2) if row["avg_safety"] else None,
        "avg_comfort": round(row["avg_comfort"], 2) if row["avg_comfort"] else None,
        "avg_vibe": round(row["avg_vibe"], 2) if row["avg_vibe"] else None,
    }


@router.get("/social/ratings/area")
async def get_area_ratings(
    south: float = Query(...),
    west: float = Query(...),
    north: float = Query(...),
    east: float = Query(...),
    grid_size: int = Query(default=10, ge=2, le=50),
):
    lat_step = (north - south) / grid_size
    lng_step = (east - west) / grid_size

    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """SELECT target_id, AVG(safety) as avg_safety, AVG(comfort) as avg_comfort,
                      AVG(vibe) as avg_vibe, COUNT(*) as count
               FROM ratings
               WHERE target_type = 'area'
               GROUP BY target_id"""
            ),
        )
        rows = result.mappings().all()

    # Build grid — target_id encodes "lat,lng" grid-cell center
    grid = [[None] * grid_size for _ in range(grid_size)]
    for r in rows:
        try:
            parts = r["target_id"].split(",")
            t_lat, t_lng = float(parts[0]), float(parts[1])
        except (ValueError, IndexError):
            continue
        if not (south <= t_lat <= north and west <= t_lng <= east):
            continue
        row_idx = min(int((t_lat - south) / lat_step), grid_size - 1) if lat_step > 0 else 0
        col_idx = min(int((t_lng - west) / lng_step), grid_size - 1) if lng_step > 0 else 0
        cell = grid[row_idx][col_idx]
        if cell is None:
            grid[row_idx][col_idx] = {
                "avg_safety": round(r["avg_safety"], 2) if r["avg_safety"] else None,
                "avg_comfort": round(r["avg_comfort"], 2) if r["avg_comfort"] else None,
                "avg_vibe": round(r["avg_vibe"], 2) if r["avg_vibe"] else None,
                "count": r["count"],
            }

    return {
        "grid": grid,
        "grid_size": grid_size,
        "bounds": {"south": south, "west": west, "north": north, "east": east},
    }


# ═══════════════════════════════════════════════════════════════════
#  WALK WITH ME
# ═══════════════════════════════════════════════════════════════════

@router.post("/social/walkwithme/start")
@limiter.limit("10/minute")
async def walk_start(
    request: Request,
    body: WalkStart,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    user, _ = await require_user(authorization)
    share_token = secrets.token_urlsafe(20)

    async with AsyncSessionLocal() as session:
        # Deactivate any existing active sessions for this user
        await session.execute(
            text("UPDATE walk_sessions SET active = 0 WHERE user_id = :user_id AND active = 1"),
            {"user_id": user["id"]},
        )
        await session.execute(
            text(
                """INSERT INTO walk_sessions (user_id, share_token, emergency_contacts)
               VALUES (:user_id, :share_token, :emergency_contacts)"""
            ),
            {
                "user_id": user["id"],
                "share_token": share_token,
                "emergency_contacts": json.dumps(body.emergency_contacts),
            },
        )
        await session.commit()

    return {
        "share_token": share_token,
        "share_url": f"/walkwithme/{share_token}",
    }


@router.put("/social/walkwithme/update")
@limiter.limit("60/minute")
async def walk_update(
    request: Request,
    body: WalkUpdate,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    user, _ = await require_user(authorization)
    now = _utc_now_iso()

    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """UPDATE walk_sessions SET lat = :lat, lng = :lng, updated_at = :updated_at
               WHERE user_id = :user_id AND active IN (1, 2)"""
            ),
            {"lat": body.lat, "lng": body.lng, "updated_at": now, "user_id": user["id"]},
        )
        await session.commit()
        if result.rowcount == 0:
            raise HTTPException(404, "No active walk session found.")

    return {"ok": True, "lat": body.lat, "lng": body.lng, "updated_at": now}


@router.get("/social/walkwithme/{token}")
async def walk_get(token: str):
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text("SELECT lat, lng, updated_at, active FROM walk_sessions WHERE share_token = :token"),
            {"token": token},
        )
        row = result.mappings().first()

    if not row:
        raise HTTPException(404, "Walk session not found.")

    return {
        "lat": row["lat"],
        "lng": row["lng"],
        "updated_at": row["updated_at"],
        "active": bool(row["active"]),
    }


@router.post("/social/walkwithme/sos")
@limiter.limit("5/minute")
async def walk_sos(
    request: Request,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    user, _ = await require_user(authorization)
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text("SELECT id, emergency_contacts FROM walk_sessions WHERE user_id = :user_id AND active = 1"),
            {"user_id": user["id"]},
        )
        row = result.mappings().first()
        if not row:
            raise HTTPException(404, "No active walk session found.")
        await session.execute(
            text("UPDATE walk_sessions SET active = 2 WHERE id = :id"),
            {"id": row["id"]},
        )
        await session.commit()

    contacts = []
    try:
        contacts = json.loads(row["emergency_contacts"] or "[]")
    except json.JSONDecodeError:
        contacts = []

    return {"sos": True, "emergency_contacts": contacts}


@router.delete("/social/walkwithme/stop")
async def walk_stop(
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    user, _ = await require_user(authorization)
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text("UPDATE walk_sessions SET active = 0 WHERE user_id = :user_id AND active IN (1, 2)"),
            {"user_id": user["id"]},
        )
        await session.commit()
        if result.rowcount == 0:
            raise HTTPException(404, "No active walk session found.")
    return {"ok": True}
