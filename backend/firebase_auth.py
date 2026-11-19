"""Firebase Auth helpers for Walk Maps account integration."""
from __future__ import annotations

import json
import logging
import os
from functools import lru_cache
from typing import Any

from backend.config import (
    FIREBASE_APP_ID,
    FIREBASE_AUTH_DOMAIN,
    FIREBASE_MEASUREMENT_ID,
    FIREBASE_MESSAGING_SENDER_ID,
    FIREBASE_PROJECT_ID,
    FIREBASE_SERVICE_ACCOUNT_JSON,
    FIREBASE_SERVICE_ACCOUNT_PATH,
    FIREBASE_STORAGE_BUCKET,
    FIREBASE_WEB_API_KEY,
)

logger = logging.getLogger("brightmaps.firebase")

try:
    import firebase_admin
    from firebase_admin import auth as firebase_admin_auth
    from firebase_admin import credentials
except ImportError:  # pragma: no cover - handled by runtime config checks
    firebase_admin = None
    firebase_admin_auth = None
    credentials = None


class FirebaseConfigError(RuntimeError):
    """Raised when Firebase Auth is unavailable or misconfigured."""


def firebase_client_enabled() -> bool:
    return all(
        (
            FIREBASE_WEB_API_KEY,
            FIREBASE_AUTH_DOMAIN,
            FIREBASE_PROJECT_ID,
            FIREBASE_APP_ID,
        )
    )


def firebase_server_enabled() -> bool:
    has_creds = bool(
        FIREBASE_SERVICE_ACCOUNT_JSON
        or FIREBASE_SERVICE_ACCOUNT_PATH
        or os.getenv("GOOGLE_APPLICATION_CREDENTIALS")
    )
    return bool(FIREBASE_PROJECT_ID and has_creds and firebase_admin_auth is not None and credentials is not None)


def firebase_auth_enabled() -> bool:
    return firebase_client_enabled() and firebase_server_enabled()


def public_firebase_config() -> dict[str, Any]:
    if not firebase_auth_enabled():
        return {"enabled": False}
    return {
        "enabled": True,
        "apiKey": FIREBASE_WEB_API_KEY,
        "authDomain": FIREBASE_AUTH_DOMAIN,
        "projectId": FIREBASE_PROJECT_ID,
        "appId": FIREBASE_APP_ID,
        "storageBucket": FIREBASE_STORAGE_BUCKET,
        "messagingSenderId": FIREBASE_MESSAGING_SENDER_ID,
        "measurementId": FIREBASE_MEASUREMENT_ID,
    }


def _load_credentials():
    if credentials is None:
        raise FirebaseConfigError("firebase-admin is not installed.")
    if FIREBASE_SERVICE_ACCOUNT_JSON:
        try:
            info = json.loads(FIREBASE_SERVICE_ACCOUNT_JSON)
        except json.JSONDecodeError as exc:
            raise FirebaseConfigError("FIREBASE_SERVICE_ACCOUNT_JSON is not valid JSON.") from exc
        return credentials.Certificate(info)
    if FIREBASE_SERVICE_ACCOUNT_PATH:
        path = os.path.expanduser(FIREBASE_SERVICE_ACCOUNT_PATH)
        if not os.path.exists(path):
            raise FirebaseConfigError("FIREBASE_SERVICE_ACCOUNT_PATH does not exist.")
        return credentials.Certificate(path)
    if os.getenv("GOOGLE_APPLICATION_CREDENTIALS"):
        return credentials.ApplicationDefault()
    raise FirebaseConfigError("Firebase service account credentials are not configured.")


@lru_cache(maxsize=1)
def get_firebase_app():
    if firebase_admin is None or firebase_admin_auth is None:
        raise FirebaseConfigError("firebase-admin is not installed.")
    if not FIREBASE_PROJECT_ID:
        raise FirebaseConfigError("FIREBASE_PROJECT_ID is not configured.")
    if not firebase_server_enabled():
        raise FirebaseConfigError("Firebase server credentials are not configured.")

    options: dict[str, Any] = {"projectId": FIREBASE_PROJECT_ID}
    if FIREBASE_STORAGE_BUCKET:
        options["storageBucket"] = FIREBASE_STORAGE_BUCKET

    try:
        return firebase_admin.get_app()
    except ValueError:
        logger.info("Initializing Firebase Admin for project %s", FIREBASE_PROJECT_ID)
        return firebase_admin.initialize_app(_load_credentials(), options=options)


def verify_firebase_id_token(id_token: str) -> dict[str, Any]:
    token = (id_token or "").strip()
    if not token:
        raise ValueError("Firebase ID token is required.")
    try:
        return firebase_admin_auth.verify_id_token(token, app=get_firebase_app())
    except FirebaseConfigError:
        raise
    except Exception as exc:
        raise ValueError("Invalid Firebase ID token.") from exc
