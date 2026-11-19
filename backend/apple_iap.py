"""Server-side verification for StoreKit 2 signed transactions."""
from __future__ import annotations

import asyncio
import hashlib
import os
import time
from functools import lru_cache

import httpx
from appstoreserverlibrary.models.Environment import Environment
from appstoreserverlibrary.signed_data_verifier import SignedDataVerifier


APPLE_ROOT_CA_G3_URL = "https://www.apple.com/certificateauthority/AppleRootCA-G3.cer"
PRO_PRODUCT_IDS = {
    "com.brightmaps.app.monthly.pro",
    "com.brightmaps.app.annual.pro",
}
# Notifications that mean the subscription should grant/extend Pro access.
GRANTING_NOTIFICATION_TYPES = {"SUBSCRIBED", "DID_RENEW"}
# Notifications that mean Pro access should be revoked. DID_FAIL_TO_RENEW is
# intentionally excluded — a failed renewal can still be in Apple's billing
# grace period, which EXPIRED / GRACE_PERIOD_EXPIRED supersede once it ends.
REVOKING_NOTIFICATION_TYPES = {"EXPIRED", "GRACE_PERIOD_EXPIRED", "REVOKE", "REFUND"}
_VERIFICATION_CACHE: dict[str, tuple[float, dict]] = {}


@lru_cache(maxsize=1)
def _apple_root_certificate() -> bytes:
    response = httpx.get(APPLE_ROOT_CA_G3_URL, timeout=10.0)
    response.raise_for_status()
    return response.content


def _build_verifier(environment: Environment) -> SignedDataVerifier:
    bundle_id = (os.getenv("APPLE_BUNDLE_ID") or "com.brightmaps.app").strip()
    return SignedDataVerifier(
        [_apple_root_certificate()],
        False,
        environment,
        bundle_id,
        int(os.getenv("APPLE_APP_ID") or "0"),
    )


def _verify_sync(signed_transaction: str) -> dict:
    last_error: Exception | None = None

    for environment in (Environment.PRODUCTION, Environment.SANDBOX):
        try:
            verifier = _build_verifier(environment)
            transaction = verifier.verify_and_decode_signed_transaction(signed_transaction)
            expires_ms = int(transaction.expiresDate or 0)
            active = (
                transaction.productId in PRO_PRODUCT_IDS
                and transaction.revocationDate is None
                and expires_ms > int(time.time() * 1000)
            )
            return {
                "active": active,
                "transaction_id": transaction.transactionId,
                "original_transaction_id": transaction.originalTransactionId,
                "product_id": transaction.productId,
                "expires_at_ms": expires_ms,
                "environment": environment.value,
            }
        except Exception as exc:
            last_error = exc

    raise ValueError("StoreKit transaction verification failed") from last_error


def _decode_notification_sync(signed_payload: str) -> dict:
    last_error: Exception | None = None

    for environment in (Environment.PRODUCTION, Environment.SANDBOX):
        try:
            verifier = _build_verifier(environment)
            payload = verifier.verify_and_decode_notification(signed_payload)
            notification_type = (
                payload.notificationType.value if payload.notificationType else payload.rawNotificationType
            )
            subtype = payload.subtype.value if payload.subtype else None

            transaction_id = None
            original_transaction_id = None
            product_id = None
            if payload.data and payload.data.signedTransactionInfo:
                transaction = verifier.verify_and_decode_signed_transaction(payload.data.signedTransactionInfo)
                transaction_id = transaction.transactionId
                original_transaction_id = transaction.originalTransactionId
                product_id = transaction.productId

            return {
                "notification_type": notification_type,
                "subtype": subtype,
                "transaction_id": transaction_id,
                "original_transaction_id": original_transaction_id,
                "product_id": product_id,
                "environment": environment.value,
            }
        except Exception as exc:
            last_error = exc

    raise ValueError("App Store server notification verification failed") from last_error


async def verify_storekit_transaction(signed_transaction: str) -> dict:
    value = signed_transaction.strip()
    if not value or len(value) > 16_384:
        raise ValueError("Invalid StoreKit transaction")
    cache_key = hashlib.sha256(value.encode("utf-8")).hexdigest()
    now = time.time()
    cached = _VERIFICATION_CACHE.get(cache_key)
    if cached and cached[0] > now:
        return cached[1]
    try:
        result = await asyncio.to_thread(_verify_sync, value)
    except Exception as exc:
        raise ValueError("StoreKit transaction verification failed") from exc
    expiry_s = float(result["expires_at_ms"]) / 1000.0
    _VERIFICATION_CACHE[cache_key] = (min(expiry_s, now + 300.0), result)
    if len(_VERIFICATION_CACHE) > 2_000:
        expired = [key for key, (expires, _) in _VERIFICATION_CACHE.items() if expires <= now]
        for key in expired or list(_VERIFICATION_CACHE)[:500]:
            _VERIFICATION_CACHE.pop(key, None)
    return result


async def decode_apple_server_notification(signed_payload: str) -> dict:
    """Verify and decode an App Store Server Notifications V2 payload.

    Raises ValueError if the JWS signature/certificate chain doesn't verify —
    callers must treat that as an untrusted request and reject it outright.
    """
    value = signed_payload.strip()
    if not value or len(value) > 16_384:
        raise ValueError("Invalid App Store server notification payload")
    try:
        return await asyncio.to_thread(_decode_notification_sync, value)
    except Exception as exc:
        raise ValueError("App Store server notification verification failed") from exc


async def apply_apple_server_notification(notification: dict) -> None:
    """Update local Pro entitlement state from a decoded server notification.

    Silently no-ops for subscriptions we have no record of (e.g. a product ID
    outside PRO_PRODUCT_IDS, or a notification that arrives before the app's
    own transaction-verify call has recorded the original_transaction_id).
    """
    from backend.accounts import (
        get_user_id_by_original_transaction,
        record_pro_entitlement,
        revoke_pro_entitlement,
    )

    original_transaction_id = notification.get("original_transaction_id")
    notification_type = notification.get("notification_type")
    if not original_transaction_id or not notification_type:
        return

    user_id = await get_user_id_by_original_transaction(original_transaction_id)
    if user_id is None:
        return

    if notification_type in GRANTING_NOTIFICATION_TYPES:
        await record_pro_entitlement(
            user_id,
            transaction_id=notification.get("transaction_id") or original_transaction_id,
            original_transaction_id=original_transaction_id,
        )
    elif notification_type in REVOKING_NOTIFICATION_TYPES:
        await revoke_pro_entitlement(user_id)
