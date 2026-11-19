"""Shared dependencies — auth helpers, request models, rate limiter."""
import logging
import hmac
import os
from datetime import datetime, timedelta, timezone
from enum import Enum
from uuid import UUID
from typing import List, Literal, Optional

import jwt
from fastapi import HTTPException, Request
from pydantic import BaseModel, Field
from slowapi import Limiter
from slowapi.util import get_remote_address

from backend.accounts import get_user_by_id, get_user_by_session, get_access_status
from backend.apple_iap import verify_storekit_transaction

logger = logging.getLogger("brightmaps.api")
limiter = Limiter(key_func=get_remote_address, default_limits=["120/minute"])


async def check_rate_limit(key: str, limit: int, window_s: int) -> None:
    """Best-effort Redis fixed-window rate limit for endpoints where the
    @limiter.limit(...) decorator isn't an option (see the shade-polyline
    endpoint: that decorator broke FastAPI's request-body parsing entirely).
    Called directly from inside a route body instead — plain Redis INCR/EXPIRE,
    no route-signature involvement, so it can't reproduce that bug.

    Fails open: if Redis is unavailable, allow the request rather than block
    real traffic over a cache blip. Redis is already treated as best-effort
    infrastructure everywhere else in this codebase (see redis_store.py).
    """
    from backend.redis_store import get_async_redis

    redis = await get_async_redis()
    if redis is None:
        return
    full_key = f"ratelimit:{key}"
    try:
        count = await redis.incr(full_key)
        if count == 1:
            await redis.expire(full_key, window_s)
    except Exception:
        logger.debug("Rate limit check failed, allowing request", exc_info=True)
        return
    if count > limit:
        raise HTTPException(status_code=429, detail="Too many requests — please slow down.")


def rate_limited(limit: int, window_s: int = 60):
    """FastAPI dependency factory wrapping check_rate_limit(), keyed by
    endpoint path + client IP so different routes (and different endpoints
    using the same limit value) never share a counter. Use as:

        @router.get("/pollen/forecast")
        async def pollen_forecast(..., _: None = Depends(rate_limited(30))):

    Deliberately not a decorator — see check_rate_limit()'s docstring for why.
    """
    async def _dependency(request: Request) -> None:
        ip = request.client.host if request.client else "unknown"
        key = f"{request.url.path}:ip:{ip}"
        await check_rate_limit(key, limit=limit, window_s=window_s)

    return _dependency


async def require_admin_key(x_admin_key: Optional[str] = None) -> None:
    expected = os.getenv("BRIGHTMAPS_ADMIN_API_KEY", "").strip()
    provided = (x_admin_key or "").strip()
    if not expected or not hmac.compare_digest(provided, expected):
        raise HTTPException(404, "Not found")


class UserTier(str, Enum):
    FREE = "free"
    PAID = "paid"


class EffectiveTier(str, Enum):
    FREE = "free"
    PRO = "pro"


async def get_user_tier(request: Request) -> UserTier:
    tier = await get_effective_tier(request)
    return UserTier.PAID if tier == EffectiveTier.PRO else UserTier.FREE


async def get_effective_tier(request: Request) -> EffectiveTier:
    signed_transaction = request.headers.get("X-App-Store-Transaction", "").strip()
    if signed_transaction:
        try:
            entitlement = await verify_storekit_transaction(signed_transaction)
            if entitlement["active"]:
                return EffectiveTier.PRO
        except ValueError:
            logger.warning("Rejected invalid StoreKit entitlement from %s", request.client.host if request.client else "unknown")

    # Fall back to the authenticated account's own Pro status. Covers a
    # signed-in user on a new/reinstalled device whose local StoreKit
    # entitlement hasn't resynced yet — without this, they can see Pro
    # unlocked client-side (account-derived) while every backend request
    # silently downgrades to free tier for lack of a fresh signed transaction.
    token = _extract_bearer_token(request.headers.get("Authorization"))
    if token and token.count(".") == 2:
        try:
            payload = jwt.decode(token, JWT_SECRET, algorithms=[JWT_ALGORITHM])
            if payload.get("is_pro"):
                return EffectiveTier.PRO
        except jwt.InvalidTokenError:
            pass

    return EffectiveTier.FREE


# ── Request Models ─────────────────────────────────────────────────

_VALID_ROUTE_PRIORITIES = {"fastest", "safest", "scenic", "easiest", "accessible"}

class ShadedRouteRequest(BaseModel):
    start_lat: float = Field(ge=-90, le=90)
    start_lng: float = Field(ge=-180, le=180)
    end_lat: float = Field(ge=-90, le=90)
    end_lng: float = Field(ge=-180, le=180)
    departure_time: Optional[str] = None  # ISO8601, defaults to now
    shade_preference: float = Field(default=0.5, ge=0, le=1)
    safety_preference: float = Field(default=0.5, ge=0, le=1)
    max_grade_percent: Optional[float] = Field(default=None, ge=1, le=40)
    max_elevation_gain_ft: Optional[float] = Field(default=None, ge=0, le=5000)
    avoid_busy_intersections: bool = False
    avoid_gravel: bool = False
    avoid_steep_grades: bool = False
    rest_stops_enabled: bool = False
    rest_stop_interval_minutes: int = Field(default=15, ge=5, le=120)
    mode: Literal["pedestrian", "cyclist"] = Field(default="pedestrian")
    bike_type: Literal["pedal", "electric", "scooter"] = Field(default="pedal")
    include_transit: bool = False
    route_priority: str = Field(default="fastest")

    @classmethod
    def __get_validators__(cls):
        yield from super().__get_validators__()

    def model_post_init(self, __context) -> None:
        if self.route_priority not in _VALID_ROUTE_PRIORITIES:
            self.route_priority = "fastest"


class SafetyScoreRequest(BaseModel):
    """Request body for /api/safety-score endpoint."""
    route_coords: List[List[float]] = Field(
        ...,
        description="List of [lng, lat] coordinate pairs defining the route",
        min_length=2,
    )
    time: Optional[str] = Field(
        default=None,
        description="ISO8601 timestamp for time-aware scoring (lighting, crime patterns)",
    )
    safety_preference: float = Field(
        default=0.5,
        ge=0,
        le=1,
        description="Weight for safety scoring (0-1)",
    )


class AuthRequest(BaseModel):
    email: str
    password: str


class AppleAuthRequest(BaseModel):
    identity_token: str = Field(min_length=20)
    raw_nonce: Optional[str] = None
    authorization_code: Optional[str] = None
    device_id: Optional[str] = None
    email: Optional[str] = None        # Only present on first sign-in
    full_name: Optional[str] = None    # Only present on first sign-in


class FirebaseExchangeRequest(BaseModel):
    id_token: str = Field(min_length=20)


class BillingPayRequest(BaseModel):
    card_last4: str = Field(min_length=4, max_length=4)
    cardholder_name: str = Field(min_length=2, max_length=100)


class UserStateRequest(BaseModel):
    prefs: dict = Field(default_factory=dict)
    recent_trips: list = Field(default_factory=list)


# ── Auth Helpers ───────────────────────────────────────────────────

_DEV_BYPASS_TOKEN = "dev-bypass"
_DEV_BYPASS_ENABLED = os.getenv("WALKMAPS_ENABLE_DEV_BYPASS", "").strip() == "1"
if _DEV_BYPASS_ENABLED and (os.getenv("RAILWAY_ENVIRONMENT") or os.getenv("RAILWAY_PROJECT_ID")):
    # Defense in depth: WALKMAPS_ENABLE_DEV_BYPASS=1 makes require_user() accept
    # a hardcoded "Bearer dev-bypass" token as a full, never-expiring auth
    # bypass (see require_user below) — never acceptable on Railway, even if
    # this env var were ever set there by mistake (e.g. copied from a local
    # .env into the wrong environment).
    raise RuntimeError("WALKMAPS_ENABLE_DEV_BYPASS must not be set in production")
JWT_SECRET = os.getenv("BRIGHTMAPS_JWT_SECRET") or os.getenv("JWT_SECRET")
if not JWT_SECRET:
    if os.getenv("RAILWAY_ENVIRONMENT") or os.getenv("RAILWAY_PROJECT_ID"):
        raise RuntimeError("BRIGHTMAPS_JWT_SECRET is required in production")
    JWT_SECRET = "dev-insecure-brightmaps-secret"
JWT_ALGORITHM = "HS256"
ACCESS_TOKEN_DAYS = int(os.getenv("ACCESS_TOKEN_DAYS", "30"))

_DEV_USER: dict = {
    "id": -1,  # Use -1 to avoid clash with real users
    "email": "dev@localhost",
    "created_at": "2024-01-01T00:00:00+00:00",
    "trial_ends_at": "2099-12-31T00:00:00+00:00",
    "paid_at": None,
    "payment_amount_cents": 0,
    "prefs": {},
    "recent_trips": [],
}

_GUEST_USER: dict = {
    "id": -2,
    "email": "Guest User",
    "created_at": "2024-01-01T00:00:00+00:00",
    "trial_ends_at": "2099-12-31T00:00:00+00:00",
    "paid_at": None,
    "payment_amount_cents": 0,
    "prefs": {},
    "recent_trips": [],
}


def _extract_bearer_token(authorization: Optional[str]) -> Optional[str]:
    if not authorization:
        return None
    parts = authorization.split(" ", 1)
    if len(parts) != 2 or parts[0].lower() != "bearer":
        return None
    return parts[1].strip() or None


def create_access_token(user: dict) -> str:
    now = datetime.now(timezone.utc)
    payload = {
        "user_id": str(user["id"]),
        "provider": user.get("provider") or "password",
        "is_pro": bool(user.get("is_pro")),
        "iat": int(now.timestamp()),
        "exp": now + timedelta(days=ACCESS_TOKEN_DAYS),
    }
    return jwt.encode(payload, JWT_SECRET, algorithm=JWT_ALGORITHM)


async def _user_from_access_token(token: str) -> Optional[dict]:
    # Legacy opaque session tokens do not have JWT separators; let those fall through.
    if token.count(".") != 2:
        return None
    try:
        payload = jwt.decode(token, JWT_SECRET, algorithms=[JWT_ALGORITHM])
    except jwt.ExpiredSignatureError as exc:
        raise HTTPException(401, "Session expired. Please sign in again.") from exc
    except jwt.InvalidTokenError:
        return None

    raw_user_id = str(payload.get("user_id") or "").strip()
    if not raw_user_id:
        return None
    try:
        user_id = int(raw_user_id)
    except ValueError:
        return None
    return await get_user_by_id(user_id)


async def require_user(authorization: Optional[str]):
    token = _extract_bearer_token(authorization)
    if token == _DEV_BYPASS_TOKEN and _DEV_BYPASS_ENABLED:
        return _DEV_USER, _DEV_BYPASS_TOKEN
    if not token:
        raise HTTPException(401, "Authentication required.")
    jwt_user = await _user_from_access_token(token)
    if jwt_user:
        return jwt_user, token
    user = await get_user_by_session(token)
    if not user:
        raise HTTPException(401, "Session expired or invalid. Please sign in again.")
    return user, token


async def require_access(authorization: Optional[str]):
    user, token = await require_user(authorization)
    access = get_access_status(user)
    if not access["has_access"]:
        raise HTTPException(402, "Trial ended. Complete one-time $5 payment to continue.")
    return user, token, access


async def require_user_or_device(
    authorization: Optional[str],
    device_id: Optional[str],
) -> tuple[Optional[dict], Optional[str], str]:
    token = _extract_bearer_token(authorization)
    if token:
        user, session_token = await require_user(authorization)
        return user, session_token, "user"

    raw_device_id = (device_id or "").strip()
    if not raw_device_id:
        raise HTTPException(401, "Authentication or device identity required.")

    try:
        UUID(raw_device_id)
    except ValueError as exc:
        raise HTTPException(400, "Invalid device identity.") from exc

    return None, raw_device_id, "guest"
