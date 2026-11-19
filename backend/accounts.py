"""Account, session, trial, and user-state persistence for BrightMaps."""
from __future__ import annotations

import hashlib
import json
import logging
import os
import secrets
import uuid
from datetime import datetime, timedelta, timezone
from typing import Any, Optional

from sqlalchemy import text
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from backend.db import AsyncSessionLocal

logger = logging.getLogger("brightmaps.accounts")

TRIAL_DAYS = int(os.getenv("TRIAL_DAYS", "7"))
SESSION_DAYS = int(os.getenv("SESSION_DAYS", "30"))
REFRESH_TOKEN_DAYS = int(os.getenv("REFRESH_TOKEN_DAYS", "180"))
PBKDF2_ITERS = int(os.getenv("PASSWORD_ITERS", "200000"))
_FIREBASE_MANAGED_HASH = "__firebase_managed__"
_FIREBASE_MANAGED_SALT = "__firebase_managed__"
PASSWORD_MIN_LENGTH = int(os.getenv("PASSWORD_MIN_LENGTH", "10"))


def _utc_now() -> datetime:
    return datetime.now(timezone.utc)


def _iso(dt: datetime) -> str:
    return dt.astimezone(timezone.utc).isoformat()


def _parse_iso(value: Any) -> Optional[datetime]:
    if not value:
        return None
    if isinstance(value, datetime):
        dt = value
    else:
        dt = datetime.fromisoformat(str(value))
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.astimezone(timezone.utc)


def _validate_password_strength(password: str) -> None:
    if len(password) < PASSWORD_MIN_LENGTH:
        raise ValueError(f"Password must be at least {PASSWORD_MIN_LENGTH} characters.")
    if not any(char.islower() for char in password):
        raise ValueError("Password must include a lowercase letter.")
    if not any(char.isupper() for char in password):
        raise ValueError("Password must include an uppercase letter.")
    if not any(char.isdigit() for char in password):
        raise ValueError("Password must include a number.")


def _row_value(row: Any, key: str, default: Any = None) -> Any:
    if row is None:
        return default
    try:
        value = row[key]
    except (IndexError, KeyError, TypeError):
        value = getattr(row, key, default)
    return default if value is None else value


def _hash_password(password: str, salt_hex: str) -> str:
    salt = bytes.fromhex(salt_hex)
    digest = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, PBKDF2_ITERS)
    return digest.hex()


async def _fetch_one(session: AsyncSession, sql: str, params: dict[str, Any] | None = None) -> Any | None:
    result = await session.execute(text(sql), params or {})
    return result.mappings().first()


async def _get_user_id_by_email(session: AsyncSession, email_norm: str) -> Optional[int]:
    row = await _fetch_one(session, "SELECT id FROM users WHERE email = :email", {"email": email_norm})
    return int(row["id"]) if row else None


async def _create_firebase_managed_user(session: AsyncSession, email_norm: str) -> int:
    now = _utc_now()
    trial_ends = now + timedelta(days=TRIAL_DAYS)
    result = await session.execute(
        text(
            """
            INSERT INTO users (email, password_hash, password_salt, created_at, trial_ends_at)
            VALUES (:email, :password_hash, :password_salt, :created_at, :trial_ends_at)
            RETURNING id
            """
        ),
        {
            "email": email_norm,
            "password_hash": _FIREBASE_MANAGED_HASH,
            "password_salt": _FIREBASE_MANAGED_SALT,
            "created_at": _iso(now),
            "trial_ends_at": _iso(trial_ends),
        },
    )
    return int(result.scalar_one())


async def create_user(email: str, password: str) -> dict[str, Any]:
    email_norm = email.strip().lower()
    if not email_norm or "@" not in email_norm:
        raise ValueError("Enter a valid email address.")
    _validate_password_strength(password)

    salt_hex = secrets.token_hex(16)
    password_hash = _hash_password(password, salt_hex)
    now = _utc_now()
    trial_ends = now + timedelta(days=TRIAL_DAYS)

    async with AsyncSessionLocal() as session:
        try:
            result = await session.execute(
                text(
                    """
                    INSERT INTO users (email, password_hash, password_salt, created_at, trial_ends_at)
                    VALUES (:email, :password_hash, :password_salt, :created_at, :trial_ends_at)
                    RETURNING id
                    """
                ),
                {
                    "email": email_norm,
                    "password_hash": password_hash,
                    "password_salt": salt_hex,
                    "created_at": _iso(now),
                    "trial_ends_at": _iso(trial_ends),
                },
            )
            user_id = int(result.scalar_one())
            await session.commit()
        except IntegrityError as exc:
            await session.rollback()
            raise ValueError("An account already exists for this email.") from exc
        except Exception:
            await session.rollback()
            raise

    logger.info("User created: id=%d", user_id)
    user = await get_user_by_id(user_id)
    if not user:
        raise ValueError("User not found.")
    return user


def _synthetic_provider_email(provider: str, provider_sub: str) -> str:
    digest = hashlib.sha256(f"{provider}:{provider_sub}".encode("utf-8")).hexdigest()[:18]
    return f"{provider}-{digest}@auth.brightmaps.local"


async def upsert_provider_identity(
    provider: str,
    provider_sub: str,
    email: Optional[str] = None,
    display_name: Optional[str] = None,
    apple_refresh_token: Optional[str] = None,
) -> dict[str, Any]:
    provider_norm = (provider or "").strip().lower()
    provider_sub_norm = (provider_sub or "").strip()
    email_norm = (email or "").strip().lower()
    display_name_norm = (display_name or "").strip() or None
    apple_refresh_token_norm = (apple_refresh_token or "").strip() or None

    if provider_norm not in {"apple", "google"}:
        raise ValueError("Unsupported auth provider.")
    if not provider_sub_norm:
        raise ValueError("Provider user identifier is required.")
    if email_norm and "@" not in email_norm:
        raise ValueError("Provider account returned an invalid email.")

    async with AsyncSessionLocal() as session:
        try:
            existing_identity = await _fetch_one(
                session,
                "SELECT id FROM users WHERE provider = :provider AND provider_sub = :provider_sub",
                {"provider": provider_norm, "provider_sub": provider_sub_norm},
            )
            if existing_identity:
                user_id = int(existing_identity["id"])
                if email_norm:
                    conflict = await _fetch_one(
                        session,
                        "SELECT id FROM users WHERE email = :email AND id != :user_id",
                        {"email": email_norm, "user_id": user_id},
                    )
                    if conflict:
                        raise ValueError("That email is already linked to a different BrightMaps account.")
                    await session.execute(text("UPDATE users SET email = :email WHERE id = :user_id"), {"email": email_norm, "user_id": user_id})
                if display_name_norm:
                    await session.execute(
                        text("UPDATE users SET display_name = :display_name WHERE id = :user_id"),
                        {"display_name": display_name_norm, "user_id": user_id},
                    )
                if provider_norm == "apple" and apple_refresh_token_norm:
                    await session.execute(
                        text("UPDATE users SET apple_refresh_token = :apple_refresh_token WHERE id = :user_id"),
                        {"apple_refresh_token": apple_refresh_token_norm, "user_id": user_id},
                    )
                await session.commit()
                user = await get_user_by_id(user_id)
                if not user:
                    raise ValueError("User not found.")
                return user

            if email_norm:
                existing_email = await _fetch_one(
                    session,
                    "SELECT id, provider FROM users WHERE email = :email",
                    {"email": email_norm},
                )
                if existing_email:
                    existing_provider = str(existing_email["provider"] or "password")
                    raise ValueError(
                        f"This email is already linked to {existing_provider}. Sign in with that provider first."
                    )

            email_for_db = email_norm or _synthetic_provider_email(provider_norm, provider_sub_norm)
            user_id = await _create_firebase_managed_user(session, email_for_db)
            await session.execute(
                text(
                    """
                    UPDATE users
                    SET provider = :provider,
                        provider_sub = :provider_sub,
                        display_name = :display_name,
                        apple_refresh_token = :apple_refresh_token
                    WHERE id = :user_id
                    """
                ),
                {
                    "provider": provider_norm,
                    "provider_sub": provider_sub_norm,
                    "display_name": display_name_norm,
                    "apple_refresh_token": apple_refresh_token_norm if provider_norm == "apple" else None,
                    "user_id": user_id,
                },
            )
            await session.commit()
        except Exception:
            await session.rollback()
            raise

    user = await get_user_by_id(user_id)
    if not user:
        raise ValueError("User not found.")
    return user


async def upsert_firebase_identity(firebase_uid: str, email: str, provider: str = "password") -> dict[str, Any]:
    firebase_uid = (firebase_uid or "").strip()
    email_norm = email.strip().lower()
    provider_norm = (provider or "password").strip() or "password"

    if not firebase_uid:
        raise ValueError("Firebase UID is required.")
    if not email_norm or "@" not in email_norm:
        raise ValueError("Firebase account must include a valid email.")

    now_iso = _iso(_utc_now())
    async with AsyncSessionLocal() as session:
        try:
            existing_identity = await _fetch_one(
                session,
                "SELECT user_id FROM firebase_identities WHERE firebase_uid = :firebase_uid",
                {"firebase_uid": firebase_uid},
            )
            if existing_identity:
                user_id = int(existing_identity["user_id"])
                await session.execute(text("UPDATE users SET email = :email WHERE id = :user_id"), {"email": email_norm, "user_id": user_id})
                await session.execute(
                    text(
                        """
                        UPDATE firebase_identities
                        SET email = :email, provider = :provider, last_login_at = :last_login_at
                        WHERE firebase_uid = :firebase_uid
                        """
                    ),
                    {
                        "email": email_norm,
                        "provider": provider_norm,
                        "last_login_at": now_iso,
                        "firebase_uid": firebase_uid,
                    },
                )
                await session.commit()
                user = await get_user_by_id(user_id)
                if not user:
                    raise ValueError("User not found.")
                return user

            user_id = await _get_user_id_by_email(session, email_norm)
            if user_id is not None:
                linked_identity = await _fetch_one(
                    session,
                    "SELECT firebase_uid FROM firebase_identities WHERE user_id = :user_id",
                    {"user_id": user_id},
                )
                if linked_identity and linked_identity["firebase_uid"] != firebase_uid:
                    raise ValueError("This Walk Maps account is already linked to a different Firebase identity.")
            else:
                user_id = await _create_firebase_managed_user(session, email_norm)

            await session.execute(
                text(
                    """
                    INSERT INTO firebase_identities (firebase_uid, user_id, email, provider, created_at, last_login_at)
                    VALUES (:firebase_uid, :user_id, :email, :provider, :created_at, :last_login_at)
                    ON CONFLICT (firebase_uid) DO UPDATE SET
                        email = EXCLUDED.email,
                        provider = EXCLUDED.provider,
                        last_login_at = EXCLUDED.last_login_at
                    """
                ),
                {
                    "firebase_uid": firebase_uid,
                    "user_id": user_id,
                    "email": email_norm,
                    "provider": provider_norm,
                    "created_at": now_iso,
                    "last_login_at": now_iso,
                },
            )
            await session.execute(text("UPDATE users SET email = :email WHERE id = :user_id"), {"email": email_norm, "user_id": user_id})
            await session.commit()
        except IntegrityError as exc:
            await session.rollback()
            raise ValueError("That email is already linked to a different Walk Maps account.") from exc
        except Exception:
            await session.rollback()
            raise

    user = await get_user_by_id(user_id)
    if not user:
        raise ValueError("User not found.")
    return user


async def verify_user(email: str, password: str) -> Optional[dict[str, Any]]:
    email_norm = email.strip().lower()
    async with AsyncSessionLocal() as session:
        row = await _fetch_one(session, "SELECT * FROM users WHERE email = :email", {"email": email_norm})
    if not row:
        return None
    if row["password_hash"] == _FIREBASE_MANAGED_HASH or row["password_salt"] == _FIREBASE_MANAGED_SALT:
        return None
    expected = _hash_password(password, row["password_salt"])
    if secrets.compare_digest(expected, row["password_hash"]):
        return _row_to_user(row)
    return None


async def create_session(user_id: int) -> str:
    token = secrets.token_urlsafe(40)
    now = _utc_now()
    expires_at = now + timedelta(days=SESSION_DAYS)
    async with AsyncSessionLocal() as session:
        try:
            await session.execute(
                text(
                    """
                    INSERT INTO sessions (token, user_id, created_at, expires_at, revoked)
                    VALUES (:token, :user_id, :created_at, :expires_at, 0)
                    """
                ),
                {"token": token, "user_id": user_id, "created_at": _iso(now), "expires_at": _iso(expires_at)},
            )
            await session.commit()
        except Exception:
            await session.rollback()
            raise
    logger.debug("Session created for user_id=%d", user_id)
    return token


async def create_refresh_token(user_id: int) -> str:
    token = str(uuid.uuid4())
    now = _utc_now()
    expires_at = now + timedelta(days=REFRESH_TOKEN_DAYS)
    async with AsyncSessionLocal() as session:
        try:
            await session.execute(
                text(
                    """
                    INSERT INTO refresh_tokens (token, user_id, created_at, expires_at, revoked_at)
                    VALUES (:token, :user_id, :created_at, :expires_at, NULL)
                    """
                ),
                {"token": token, "user_id": user_id, "created_at": _iso(now), "expires_at": _iso(expires_at)},
            )
            await session.commit()
        except Exception:
            await session.rollback()
            raise
    return token


async def get_user_by_refresh_token(token: str) -> Optional[dict[str, Any]]:
    token_norm = (token or "").strip()
    if not token_norm:
        return None
    async with AsyncSessionLocal() as session:
        row = await _fetch_one(
            session,
            """
            SELECT u.*, rt.expires_at AS refresh_expires_at, rt.revoked_at AS refresh_revoked_at
            FROM refresh_tokens rt
            JOIN users u ON u.id = rt.user_id
            WHERE rt.token = :token
            """,
            {"token": token_norm},
        )
        if not row:
            return None
        if row["refresh_revoked_at"]:
            return None
        expires_at = _parse_iso(row["refresh_expires_at"])
        if not expires_at or expires_at <= _utc_now():
            await session.execute(
                text("UPDATE refresh_tokens SET revoked_at = :revoked_at WHERE token = :token"),
                {"revoked_at": _iso(_utc_now()), "token": token_norm},
            )
            await session.commit()
            return None
        return _row_to_user(row)


async def revoke_refresh_token(token: str) -> None:
    token_norm = (token or "").strip()
    if not token_norm:
        return
    async with AsyncSessionLocal() as session:
        await session.execute(
            text("UPDATE refresh_tokens SET revoked_at = :revoked_at WHERE token = :token AND revoked_at IS NULL"),
            {"revoked_at": _iso(_utc_now()), "token": token_norm},
        )
        await session.commit()


async def revoke_refresh_tokens_for_user(user_id: int) -> None:
    async with AsyncSessionLocal() as session:
        await session.execute(
            text("UPDATE refresh_tokens SET revoked_at = :revoked_at WHERE user_id = :user_id AND revoked_at IS NULL"),
            {"revoked_at": _iso(_utc_now()), "user_id": user_id},
        )
        await session.commit()


async def revoke_session(token: str) -> None:
    async with AsyncSessionLocal() as session:
        await session.execute(text("UPDATE sessions SET revoked = 1 WHERE token = :token"), {"token": token})
        await session.commit()


async def get_user_by_session(token: str) -> Optional[dict[str, Any]]:
    async with AsyncSessionLocal() as session:
        row = await _fetch_one(
            session,
            """
            SELECT u.*
            FROM sessions s
            JOIN users u ON u.id = s.user_id
            WHERE s.token = :token AND s.revoked = 0
            """,
            {"token": token},
        )
        if not row:
            return None

        sess = await _fetch_one(session, "SELECT expires_at FROM sessions WHERE token = :token", {"token": token})
        expires_at = _parse_iso(sess["expires_at"]) if sess else None
        if not expires_at or expires_at <= _utc_now():
            await session.execute(text("UPDATE sessions SET revoked = 1 WHERE token = :token"), {"token": token})
            await session.commit()
            return None
        return _row_to_user(row)


async def get_user_by_id(user_id: int) -> Optional[dict[str, Any]]:
    async with AsyncSessionLocal() as session:
        row = await _fetch_one(session, "SELECT * FROM users WHERE id = :user_id", {"user_id": user_id})
    return _row_to_user(row) if row else None


def _row_to_user(row: Any) -> dict[str, Any]:
    prefs = {}
    recent = []
    try:
        prefs = json.loads(_row_value(row, "prefs_json", "{}") or "{}")
    except json.JSONDecodeError:
        prefs = {}
    try:
        recent = json.loads(_row_value(row, "recent_trips_json", "[]") or "[]")
    except json.JSONDecodeError:
        recent = []

    created_at = _parse_iso(_row_value(row, "created_at"))
    trial_ends_at = _parse_iso(_row_value(row, "trial_ends_at"))
    paid_at = _parse_iso(_row_value(row, "paid_at"))
    pro_unlocked_at = _parse_iso(_row_value(row, "pro_unlocked_at"))
    is_pro = bool(int(_row_value(row, "is_pro", 0) or 0) or paid_at is not None)

    return {
        "id": int(row["id"]),
        "email": row["email"],
        "provider": _row_value(row, "provider"),
        "provider_sub": _row_value(row, "provider_sub"),
        "apple_refresh_token": _row_value(row, "apple_refresh_token"),
        "display_name": _row_value(row, "display_name"),
        "is_pro": is_pro,
        "pro_unlocked_at": _iso(pro_unlocked_at) if pro_unlocked_at else None,
        "created_at": _iso(created_at) if created_at else None,
        "trial_ends_at": _iso(trial_ends_at) if trial_ends_at else None,
        "paid_at": _iso(paid_at) if paid_at else None,
        "payment_amount_cents": int(_row_value(row, "payment_amount_cents", 0) or 0),
        "prefs": prefs,
        "recent_trips": recent,
    }


def get_access_status(user: dict[str, Any]) -> dict[str, Any]:
    now = _utc_now()
    paid_at = _parse_iso(user.get("paid_at"))
    trial_ends = _parse_iso(user.get("trial_ends_at"))

    is_paid = bool(user.get("is_pro")) or paid_at is not None
    in_trial = (trial_ends is not None) and (now <= trial_ends)
    has_access = is_paid or in_trial

    trial_days_left = 0
    if trial_ends and in_trial:
        delta = trial_ends - now
        trial_days_left = max(0, int(delta.total_seconds() // 86400) + 1)

    return {
        "has_access": has_access,
        "is_paid": is_paid,
        "in_trial": in_trial,
        "trial_ends_at": user.get("trial_ends_at"),
        "trial_days_left": trial_days_left,
        "price_usd": 5,
        "payment_required": not has_access,
    }


async def record_one_time_payment(user_id: int, amount_cents: int = 500) -> dict[str, Any]:
    paid_at = _utc_now()
    async with AsyncSessionLocal() as session:
        await session.execute(
            text(
                """
                UPDATE users
                SET paid_at = :paid_at,
                    payment_amount_cents = :amount_cents,
                    is_pro = 1,
                    pro_unlocked_at = COALESCE(pro_unlocked_at, :paid_at)
                WHERE id = :user_id
                """
            ),
            {"paid_at": _iso(paid_at), "amount_cents": amount_cents, "user_id": user_id},
        )
        await session.commit()
    logger.info("Payment recorded: user_id=%d amount_cents=%d", user_id, amount_cents)
    user = await get_user_by_id(user_id)
    if not user:
        raise ValueError("User not found.")
    return user


async def record_pro_entitlement(
    user_id: int,
    transaction_id: Optional[str] = None,
    original_transaction_id: Optional[str] = None,
) -> dict[str, Any]:
    unlocked_at = _utc_now()
    async with AsyncSessionLocal() as session:
        await session.execute(
            text(
                """
                UPDATE users
                SET is_pro = 1,
                    pro_unlocked_at = COALESCE(pro_unlocked_at, :unlocked_at),
                    paid_at = COALESCE(paid_at, :unlocked_at),
                    payment_amount_cents = CASE
                        WHEN payment_amount_cents IS NULL OR payment_amount_cents = 0 THEN 1999
                        ELSE payment_amount_cents
                    END
                WHERE id = :user_id
                """
            ),
            {"unlocked_at": _iso(unlocked_at), "user_id": user_id},
        )
        if transaction_id:
            resolved_original_id = (original_transaction_id or transaction_id).strip()
            await session.execute(
                text(
                    """
                    INSERT INTO entitlement_transactions
                        (transaction_id, user_id, created_at, provider, original_transaction_id)
                    VALUES (:transaction_id, :user_id, :created_at, 'apple', :original_transaction_id)
                    ON CONFLICT (transaction_id) DO UPDATE
                        SET original_transaction_id = EXCLUDED.original_transaction_id
                    """
                ),
                {
                    "transaction_id": transaction_id.strip(),
                    "user_id": user_id,
                    "created_at": _iso(unlocked_at),
                    "original_transaction_id": resolved_original_id,
                },
            )
        await session.commit()
    logger.info("Pro entitlement recorded: user_id=%d transaction_id=%s", user_id, transaction_id)
    user = await get_user_by_id(user_id)
    if not user:
        raise ValueError("User not found.")
    return user


async def revoke_pro_entitlement(user_id: int) -> None:
    async with AsyncSessionLocal() as session:
        await session.execute(
            text("UPDATE users SET is_pro = 0 WHERE id = :user_id"),
            {"user_id": user_id},
        )
        await session.commit()
    logger.info("Pro entitlement revoked: user_id=%d", user_id)


async def get_user_id_by_original_transaction(original_transaction_id: str) -> Optional[int]:
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """
                SELECT user_id FROM entitlement_transactions
                WHERE original_transaction_id = :original_transaction_id
                ORDER BY created_at DESC
                LIMIT 1
                """
            ),
            {"original_transaction_id": original_transaction_id.strip()},
        )
        row = result.first()
    return int(row[0]) if row else None


# User-scoped child tables cleared on account deletion. Each is deleted in its
# own transaction so a table that doesn't exist in a given environment can't
# block the deletion of the user record itself (Apple guideline 5.1.1(v)).
_USER_SCOPED_TABLES = (
    "sessions",
    "refresh_tokens",
    "firebase_identities",
    "entitlement_transactions",
    "comfort_profiles",
    "favorite_places",
    "journey_history",
    "saved_places",
    "saved_trips",
    "walk_sessions",
)


async def delete_account(user_id: int) -> None:
    """Permanently delete a user and all associated data.

    Required by Apple App Store guideline 5.1.1(v). Deletes every user-scoped
    child table best-effort, then the `users` row (which also carries prefs and
    recent-trip state). The users-row delete is the authoritative final step.
    """
    for table in _USER_SCOPED_TABLES:
        async with AsyncSessionLocal() as session:
            try:
                await session.execute(
                    text(f"DELETE FROM {table} WHERE user_id = :user_id"),
                    {"user_id": user_id},
                )
                await session.commit()
            except Exception as exc:
                await session.rollback()
                logger.warning("delete_account: skipping %s for user_id=%s: %s", table, user_id, exc)

    async with AsyncSessionLocal() as session:
        try:
            await session.execute(
                text("DELETE FROM users WHERE id = :user_id"),
                {"user_id": user_id},
            )
            await session.commit()
        except Exception:
            await session.rollback()
            raise
    logger.info("Account permanently deleted for user_id=%s", user_id)


async def save_user_state(user_id: int, prefs: dict[str, Any], recent_trips: list[dict[str, Any]]) -> dict[str, Any]:
    recent_trimmed = (recent_trips or [])[:8]
    async with AsyncSessionLocal() as session:
        await session.execute(
            text(
                """
                UPDATE users
                SET prefs_json = :prefs_json, recent_trips_json = :recent_trips_json
                WHERE id = :user_id
                """
            ),
            {
                "prefs_json": json.dumps(prefs or {}),
                "recent_trips_json": json.dumps(recent_trimmed),
                "user_id": user_id,
            },
        )
        await session.commit()

    user = await get_user_by_id(user_id)
    if not user:
        raise ValueError("User not found.")
    return user
