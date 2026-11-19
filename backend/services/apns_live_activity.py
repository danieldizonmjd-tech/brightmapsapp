from __future__ import annotations

import logging
import os
import time
from typing import Any

import httpx
import jwt

logger = logging.getLogger("brightmaps.apns_live_activity")

_TOKEN_CACHE: tuple[str, int] | None = None


def is_apns_configured() -> bool:
    return all([
        os.getenv("APNS_TEAM_ID"),
        os.getenv("APNS_KEY_ID"),
        _auth_key(),
        _topic(),
    ])


async def send_live_activity_update(push_token: str, content_state: dict[str, Any]) -> bool:
    if not is_apns_configured():
        logger.debug("APNs Live Activity credentials are not configured")
        return False

    payload = {
        "aps": {
            "timestamp": int(time.time()),
            "event": "update",
            "content-state": content_state,
            "stale-date": int(time.time()) + 90,
        }
    }
    headers = {
        "authorization": f"bearer {_provider_token()}",
        "apns-topic": _topic(),
        "apns-push-type": "liveactivity",
        "apns-priority": "10",
    }
    url = f"{_apns_base_url()}/3/device/{push_token}"

    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            response = await client.post(url, json=payload, headers=headers)
        if response.status_code == 200:
            return True
        logger.warning(
            "APNs Live Activity update failed: status=%s body=%s",
            response.status_code,
            response.text[:240],
        )
    except Exception:
        logger.debug("APNs Live Activity update failed", exc_info=True)
    return False


def _apns_base_url() -> str:
    env = os.getenv("APNS_ENV", "sandbox").strip().lower()
    if env == "production":
        return "https://api.push.apple.com"
    return "https://api.sandbox.push.apple.com"


def _topic() -> str:
    explicit = os.getenv("APNS_LIVE_ACTIVITY_TOPIC")
    if explicit:
        return explicit
    bundle_id = os.getenv("APNS_BUNDLE_ID", "com.brightmaps.app")
    return f"{bundle_id}.push-type.liveactivity"


def _auth_key() -> str | None:
    raw = os.getenv("APNS_AUTH_KEY")
    if raw:
        return raw.replace("\\n", "\n")

    path = os.getenv("APNS_AUTH_KEY_PATH")
    if path:
        try:
            with open(path, "r", encoding="utf-8") as handle:
                return handle.read()
        except OSError:
            logger.debug("Could not read APNs auth key at %s", path, exc_info=True)
    return None


def _provider_token() -> str:
    global _TOKEN_CACHE
    now = int(time.time())
    if _TOKEN_CACHE and now - _TOKEN_CACHE[1] < 50 * 60:
        return _TOKEN_CACHE[0]

    team_id = os.environ["APNS_TEAM_ID"]
    key_id = os.environ["APNS_KEY_ID"]
    auth_key = _auth_key()
    if not auth_key:
        raise RuntimeError("APNS_AUTH_KEY or APNS_AUTH_KEY_PATH is required")
    token = jwt.encode(
        {"iss": team_id, "iat": int(time.time())},
        auth_key,
        algorithm="ES256",
        headers={"kid": key_id},
    )
    _TOKEN_CACHE = (token, now)
    return token
