"""Auth, billing, and user-state endpoints."""
import logging
import os
import time
from typing import Optional

from fastapi import APIRouter, HTTPException, Header, Request, Response
from pydantic import BaseModel, Field
import httpx
import jwt

logger = logging.getLogger("brightmaps.auth")

from backend.deps import (
    limiter,
    AuthRequest,
    AppleAuthRequest,
    BillingPayRequest,
    FirebaseExchangeRequest,
    UserStateRequest,
    create_access_token,
    require_user,
)
from backend.accounts import (
    create_session,
    create_refresh_token,
    delete_account,
    revoke_session,
    revoke_refresh_tokens_for_user,
    get_user_by_refresh_token,
    get_access_status,
    record_one_time_payment,
    record_pro_entitlement,
    save_user_state,
    upsert_provider_identity,
)
from backend.apple_auth import verify_apple_id_token
from backend.apple_iap import (
    apply_apple_server_notification,
    decode_apple_server_notification,
    verify_storekit_transaction,
)

router = APIRouter()


class RefreshRequest(BaseModel):
    refresh_token: str = Field(min_length=20)


class EntitlementVerifyRequest(BaseModel):
    signed_transaction: str = Field(min_length=100, max_length=16_384)


def _apple_client_id() -> Optional[str]:
    return (os.getenv("APPLE_CLIENT_ID") or "").strip() or None


def _apple_client_secret() -> Optional[str]:
    explicit = (
        os.getenv("APPLE_CLIENT_SECRET")
        or os.getenv("APPLE_REVOKE_CLIENT_SECRET")
        or ""
    ).strip()
    if explicit:
        return explicit

    client_id = _apple_client_id()
    team_id = (os.getenv("APPLE_TEAM_ID") or "").strip()
    key_id = (os.getenv("APPLE_KEY_ID") or "").strip()
    private_key = (os.getenv("APPLE_PRIVATE_KEY") or "").replace("\\n", "\n").strip()
    if not client_id or not team_id or not key_id or not private_key:
        return None

    now = int(time.time())
    return jwt.encode(
        {
            "iss": team_id,
            "iat": now,
            "exp": now + 60 * 60 * 24 * 180,
            "aud": "https://appleid.apple.com",
            "sub": client_id,
        },
        private_key,
        algorithm="ES256",
        headers={"kid": key_id},
    )


async def _exchange_apple_authorization_code(authorization_code: Optional[str]) -> Optional[str]:
    code = (authorization_code or "").strip()
    client_id = _apple_client_id()
    client_secret = _apple_client_secret()
    if not code or not client_id or not client_secret:
        return None

    try:
        async with httpx.AsyncClient(timeout=10) as client:
            response = await client.post(
                "https://appleid.apple.com/auth/token",
                data={
                    "client_id": client_id,
                    "client_secret": client_secret,
                    "code": code,
                    "grant_type": "authorization_code",
                },
            )
        if response.status_code >= 400:
            logger.warning(
                "Apple authorization-code exchange failed: status=%s body=%s",
                response.status_code,
                response.text[:240],
            )
            return None
        payload = response.json()
        refresh_token = str(payload.get("refresh_token") or "").strip()
        return refresh_token or None
    except Exception as exc:
        logger.warning("Apple authorization-code exchange skipped: %s", exc)
        return None


def _auth_payload(user: dict, token: str):
    access = get_access_status(user)
    return {
        "token": token,
        "user": {
            "id": user["id"],
            "email": user["email"],
            "created_at": user["created_at"],
        },
        "access": access,
    }


async def _v1_auth_payload(user: dict):
    return {
        "access_token": create_access_token(user),
        "refresh_token": await create_refresh_token(int(user["id"])),
        "user_id": str(user["id"]),
        "provider": user.get("provider") or "password",
        "email": user.get("email"),
        "display_name": user.get("display_name"),
        # StoreKit is the entitlement authority. Account state must never
        # resurrect an expired subscription.
        "is_pro": False,
    }


@router.post("/auth/register")
async def register(req: AuthRequest):
    """Disabled 2026-07-10: BrightMaps is Apple Sign In only (CLAUDE.md
    3.3) — email/password auth was legacy-web-dashboard-only, confirmed
    unused by the shipping iOS app (FavoritesAPI.swift defines this call
    but nothing invokes it), and flagged in a pre-submission security audit
    as unnecessary reachable attack surface. Left as a 410 (matching the
    existing billing_pay_once pattern below) rather than removed outright,
    so this is a one-line revert if something unexpected depended on it.
    """
    del req
    raise HTTPException(410, "Email/password registration is disabled. Use Sign in with Apple.")


@router.post("/auth/login")
async def login(req: AuthRequest):
    """Disabled 2026-07-10 — see register() above."""
    del req
    raise HTTPException(410, "Email/password login is disabled. Use Sign in with Apple.")


@router.post("/auth/firebase")
async def firebase_exchange(req: FirebaseExchangeRequest):
    """Disabled 2026-07-10 — see register() above (same rationale applies
    to the Firebase-backed Google/Microsoft/Apple-via-Firebase exchange)."""
    del req
    raise HTTPException(410, "Firebase auth is disabled. Use Sign in with Apple.")


@router.post("/auth/apple")
@limiter.limit("10/minute")
async def apple_sign_in(request: Request, req: AppleAuthRequest):
    try:
        claims = verify_apple_id_token(req.identity_token, req.raw_nonce)
    except ValueError as exc:
        logger.warning("Apple Sign In token verification failed: %s", exc)
        raise HTTPException(401, str(exc)) from exc

    apple_sub = claims.get("sub", "").strip()
    if not apple_sub:
        raise HTTPException(401, "Apple identity token missing user identifier.")

    # Apple only returns email on first sign-in; fall back to client-supplied value.
    email = (claims.get("email") or req.email or "").strip().lower()
    apple_refresh_token = await _exchange_apple_authorization_code(req.authorization_code)

    try:
        user = await upsert_provider_identity(
            provider="apple",
            provider_sub=apple_sub,
            email=email or None,
            display_name=req.full_name,
            apple_refresh_token=apple_refresh_token,
        )
    except ValueError as exc:
        logger.warning("Apple user provisioning failed for sub=%s: %s", apple_sub, exc)
        raise HTTPException(400, str(exc)) from exc

    token = await create_session(user["id"])
    logger.info("Apple user authenticated: id=%d", user["id"])
    return _auth_payload(user, token)


@router.post("/v1/auth/apple")
@limiter.limit("10/minute")
async def v1_apple_sign_in(request: Request, req: AppleAuthRequest):
    try:
        claims = verify_apple_id_token(req.identity_token, req.raw_nonce)
    except ValueError as exc:
        logger.warning("Apple Sign In token verification failed: %s", exc)
        raise HTTPException(401, str(exc)) from exc

    apple_sub = str(claims.get("sub") or "").strip()
    if not apple_sub:
        raise HTTPException(401, "Apple identity token missing user identifier.")

    email = (claims.get("email") or req.email or "").strip().lower() or None
    apple_refresh_token = await _exchange_apple_authorization_code(req.authorization_code)
    try:
        user = await upsert_provider_identity(
            provider="apple",
            provider_sub=apple_sub,
            email=email,
            display_name=req.full_name,
            apple_refresh_token=apple_refresh_token,
        )
    except ValueError as exc:
        logger.warning("Apple v1 user provisioning failed for sub=%s: %s", apple_sub, exc)
        raise HTTPException(400, str(exc)) from exc

    logger.info("Apple v1 user authenticated: id=%d", user["id"])
    return await _v1_auth_payload(user)


@router.post("/v1/auth/refresh")
@limiter.limit("10/minute")
async def v1_refresh(request: Request, req: RefreshRequest):
    user = await get_user_by_refresh_token(req.refresh_token)
    if not user:
        raise HTTPException(401, "Refresh token expired or invalid. Please sign in again.")
    return {
        "access_token": create_access_token(user),
        "user_id": str(user["id"]),
        "is_pro": False,
    }


@router.post("/v1/auth/signout")
@limiter.limit("20/minute")
async def v1_signout(request: Request, authorization: Optional[str] = Header(default=None, alias="Authorization")):
    user, token = await require_user(authorization)
    if token and token.count(".") != 2:
        await revoke_session(token)
    if int(user["id"]) > 0:
        await revoke_refresh_tokens_for_user(int(user["id"]))
    return {"ok": True}


@router.post("/v1/entitlements/verify")
@limiter.limit("10/minute")
async def v1_verify_entitlement(
    request: Request,
    req: EntitlementVerifyRequest,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
    x_device_id: Optional[str] = Header(default=None, alias="X-Device-ID"),
):
    try:
        entitlement = await verify_storekit_transaction(req.signed_transaction)
    except ValueError as exc:
        raise HTTPException(401, "StoreKit transaction could not be verified.") from exc
    if not entitlement["active"]:
        raise HTTPException(402, "BrightMaps Pro subscription is not active.")

    updated = None
    if authorization:
        user, _ = await require_user(authorization)
        if int(user["id"]) > 0:
            updated = await record_pro_entitlement(
                int(user["id"]),
                transaction_id=entitlement["transaction_id"],
                original_transaction_id=entitlement["original_transaction_id"],
            )
    elif not x_device_id:
        raise HTTPException(401, "Authentication or device identity required.")
    return {
        "ok": True,
        "user_id": str(updated["id"]) if updated else None,
        "is_pro": True,
        "product_id": entitlement["product_id"],
        "expires_at_ms": entitlement["expires_at_ms"],
    }


@router.post("/v1/apple/notifications")
async def v1_apple_server_notification(request: Request):
    """Receives App Store Server Notifications V2 (configure this URL in App
    Store Connect → App Information → App Store Server Notifications, for
    both the Production and Sandbox URLs). Apple authenticates itself via the
    JWS signature on the payload, not a bearer token or shared secret, so
    trust is entirely gated on decode_apple_server_notification's cert-chain
    verification below — an invalid signature is rejected before anything
    else runs.
    """
    body = await request.json()
    signed_payload = body.get("signedPayload") if isinstance(body, dict) else None
    if not signed_payload:
        raise HTTPException(400, "Missing signedPayload")

    try:
        notification = await decode_apple_server_notification(signed_payload)
    except ValueError as exc:
        raise HTTPException(400, "Invalid notification signature") from exc

    logger.info(
        "Apple server notification received: type=%s subtype=%s original_transaction_id=%s environment=%s",
        notification.get("notification_type"),
        notification.get("subtype"),
        notification.get("original_transaction_id"),
        notification.get("environment"),
    )
    await apply_apple_server_notification(notification)
    return {"ok": True}


@router.post("/auth/logout")
@limiter.limit("20/minute")
async def logout(request: Request, authorization: Optional[str] = Header(default=None, alias="Authorization")):
    _, token = await require_user(authorization)
    await revoke_session(token)
    return {"ok": True}


@router.get("/auth/me")
async def me(authorization: Optional[str] = Header(default=None, alias="Authorization")):
    user, _ = await require_user(authorization)
    access = get_access_status(user)
    return {
        "user": {
            "id": user["id"],
            "email": user["email"],
            "created_at": user["created_at"],
        },
        "access": access,
    }


@router.get("/billing/status")
async def billing_status(authorization: Optional[str] = Header(default=None, alias="Authorization")):
    user, _ = await require_user(authorization)
    access = get_access_status(user)
    return {
        "access": access,
        "payment_amount_cents": user.get("payment_amount_cents", 0),
    }


@router.post("/billing/pay-once")
async def billing_pay_once(
    req: BillingPayRequest,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    del req, authorization
    raise HTTPException(410, "Legacy billing is disabled. Use Apple in-app purchase.")


# ── User State Sync ──────────────────────────────────────────────

@router.get("/user/state")
async def get_user_state(authorization: Optional[str] = Header(default=None, alias="Authorization")):
    user, _ = await require_user(authorization)
    return {
        "prefs": user.get("prefs", {}),
        "recent_trips": user.get("recent_trips", []),
    }


@router.put("/user/state")
async def put_user_state(
    req: UserStateRequest,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    user, _ = await require_user(authorization)
    if user["id"] is None or int(user["id"]) < 0:
        return {"ok": True, "prefs": req.prefs, "recent_trips": req.recent_trips}
    updated = await save_user_state(user["id"], req.prefs, req.recent_trips)
    return {
        "ok": True,
        "prefs": updated.get("prefs", {}),
        "recent_trips": updated.get("recent_trips", []),
    }


# MARK: — Endpoint: DELETE /api/v1/account (Apple guideline 5.1.1(v))
@router.delete("/v1/account", status_code=204)
@limiter.limit("5/minute")
async def delete_current_account(
    request: Request,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    """Permanently delete the authenticated user's account and all data.

    Required by Apple App Store guideline 5.1.1(v). Returns 204 No Content on
    success. Guest/dev bypass identities (negative ids) have no server-side row
    to delete, so they return success immediately.
    """
    user, token = await require_user(authorization)
    user_id = user.get("id")
    if user_id is None or int(user_id) < 0:
        return Response(status_code=204)

    # Best-effort Sign in with Apple token revocation (see _revoke_apple_token
    # for the honest limitation). Never blocks deletion — server-side data is
    # fully deleted regardless.
    if user.get("provider") == "apple":
        try:
            await _revoke_apple_token(user)
        except Exception as exc:  # never block deletion on revocation
            logger.warning("Apple token revocation skipped for user_id=%s: %s", user_id, exc)

    await delete_account(int(user_id))
    return Response(status_code=204)


async def _revoke_apple_token(user: dict) -> None:
    """Revoke a Sign in with Apple token via Apple's revocation endpoint.

    Apple's /auth/revoke requires a refresh/access token plus the app's client
    secret. Sign-in stores the refresh token when Apple returns one.
    """
    refresh_token = user.get("apple_refresh_token")
    client_id = _apple_client_id()
    client_secret = _apple_client_secret()
    if not refresh_token or not client_id or not client_secret:
        logger.info(
            "Apple token revocation skipped (refresh_token stored=%s, creds set=%s).",
            bool(refresh_token),
            bool(client_id and client_secret),
        )
        return
    async with httpx.AsyncClient(timeout=10) as client:
        response = await client.post(
            "https://appleid.apple.com/auth/revoke",
            data={
                "client_id": client_id,
                "client_secret": client_secret,
                "token": refresh_token,
                "token_type_hint": "refresh_token",
            },
        )
    if response.status_code >= 400:
        raise RuntimeError(f"Apple token revocation failed: {response.status_code} {response.text[:240]}")
