import asyncio

from starlette.requests import Request

from backend import deps


def _request(headers: dict[str, str]) -> Request:
    raw_headers = [(key.lower().encode(), value.encode()) for key, value in headers.items()]
    return Request(
        {
            "type": "http",
            "method": "GET",
            "path": "/",
            "headers": raw_headers,
            "client": ("127.0.0.1", 1234),
        }
    )


def test_client_tier_and_trial_headers_do_not_unlock_pro():
    request = _request({"X-User-Tier": "pro", "X-Trial-Active": "true"})
    assert asyncio.run(deps.get_effective_tier(request)) == deps.EffectiveTier.FREE


def test_verified_active_storekit_transaction_unlocks_pro(monkeypatch):
    async def verified(_: str) -> dict:
        return {"active": True}

    monkeypatch.setattr(deps, "verify_storekit_transaction", verified)
    request = _request({"X-App-Store-Transaction": "signed-jws"})
    assert asyncio.run(deps.get_effective_tier(request)) == deps.EffectiveTier.PRO


def test_invalid_storekit_transaction_fails_closed(monkeypatch):
    async def rejected(_: str) -> dict:
        raise ValueError("invalid")

    monkeypatch.setattr(deps, "verify_storekit_transaction", rejected)
    request = _request({"X-App-Store-Transaction": "forged"})
    assert asyncio.run(deps.get_effective_tier(request)) == deps.EffectiveTier.FREE
