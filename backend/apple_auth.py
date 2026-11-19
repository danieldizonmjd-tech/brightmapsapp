"""Apple Sign in with Apple identity token verification."""
import logging
import hashlib
import time
from functools import lru_cache
from typing import Optional

import httpx
import jwt  # PyJWT
from jwt.algorithms import RSAAlgorithm

logger = logging.getLogger("brightmaps.apple_auth")

APPLE_KEYS_URL = "https://appleid.apple.com/auth/keys"
APPLE_ISSUER = "https://appleid.apple.com"
APPLE_BUNDLE_ID = "com.brightmaps.app"
_KEY_CACHE: dict = {}
_KEY_CACHE_AT: float = 0.0
_KEY_CACHE_TTL: float = 3600.0  # refresh Apple public keys every hour


def _fetch_apple_public_keys() -> dict:
    global _KEY_CACHE, _KEY_CACHE_AT
    now = time.monotonic()
    if _KEY_CACHE and (now - _KEY_CACHE_AT) < _KEY_CACHE_TTL:
        return _KEY_CACHE
    try:
        resp = httpx.get(APPLE_KEYS_URL, timeout=10)
        resp.raise_for_status()
        jwks = resp.json()
        keys = {}
        for key_data in jwks.get("keys", []):
            kid = key_data.get("kid")
            if kid:
                keys[kid] = RSAAlgorithm.from_jwk(key_data)
        _KEY_CACHE = keys
        _KEY_CACHE_AT = now
        logger.debug("Refreshed %d Apple public keys", len(keys))
        return keys
    except Exception as exc:
        logger.error("Failed to fetch Apple public keys: %s", exc)
        if _KEY_CACHE:
            return _KEY_CACHE
        raise


def verify_apple_id_token(identity_token: str, raw_nonce: Optional[str] = None) -> dict:
    """
    Verify an Apple identity token and return the decoded claims.
    Raises ValueError on any verification failure.
    Returns dict with at least 'sub' (Apple user ID) and optionally 'email'.
    """
    try:
        header = jwt.get_unverified_header(identity_token)
    except Exception as exc:
        raise ValueError(f"Malformed Apple identity token: {exc}") from exc

    kid = header.get("kid")
    if not kid:
        raise ValueError("Apple identity token missing 'kid' header.")

    try:
        public_keys = _fetch_apple_public_keys()
    except Exception as exc:
        raise ValueError(f"Could not retrieve Apple public keys: {exc}") from exc

    public_key = public_keys.get(kid)
    if public_key is None:
        # Key might have rotated — force a refresh and try once more
        global _KEY_CACHE_AT
        _KEY_CACHE_AT = 0.0
        public_keys = _fetch_apple_public_keys()
        public_key = public_keys.get(kid)
    if public_key is None:
        raise ValueError(f"Unknown Apple key id: {kid}")

    try:
        claims = jwt.decode(
            identity_token,
            public_key,
            algorithms=["RS256"],
            audience=APPLE_BUNDLE_ID,
            issuer=APPLE_ISSUER,
            options={"require": ["sub", "iss", "aud", "exp", "iat"]},
        )
    except jwt.ExpiredSignatureError as exc:
        raise ValueError("Apple identity token has expired.") from exc
    except jwt.InvalidAudienceError as exc:
        raise ValueError("Apple identity token audience mismatch.") from exc
    except jwt.InvalidIssuerError as exc:
        raise ValueError("Apple identity token issuer mismatch.") from exc
    except Exception as exc:
        raise ValueError(f"Apple identity token verification failed: {exc}") from exc

    if raw_nonce:
        expected_nonce = hashlib.sha256(raw_nonce.encode("utf-8")).hexdigest()
        if claims.get("nonce") != expected_nonce:
            raise ValueError("Apple identity token nonce mismatch.")

    return claims
