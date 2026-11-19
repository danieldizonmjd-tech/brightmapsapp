"""Regression coverage for App Store Server Notifications V2 handling.

Before this, the backend only ever granted Pro access (record_pro_entitlement)
and had no path to revoke it — a cancelled, expired, or refunded subscription
would leave a user permanently marked is_pro=1 server-side. These tests cover
the new revoke path and the notification-to-entitlement mapping that drives
it, plus the untrusted-payload rejection the webhook depends on.
"""
from __future__ import annotations

import asyncio
import os
from contextlib import asynccontextmanager
from unittest.mock import AsyncMock, MagicMock, patch

import pytest
from fastapi.testclient import TestClient

os.environ.setdefault("WALKMAPS_ENABLE_DEV_BYPASS", "1")

from backend.apple_iap import apply_apple_server_notification, decode_apple_server_notification


@pytest.fixture(scope="module")
def client():
    from backend.main import app
    return TestClient(app)


def _mock_session(fetchone_result=None):
    session = MagicMock()
    execute_result = MagicMock()
    execute_result.first.return_value = fetchone_result
    session.execute = AsyncMock(return_value=execute_result)
    session.commit = AsyncMock()

    @asynccontextmanager
    async def _session_cm():
        yield session

    return session, _session_cm


def test_revoke_pro_entitlement_updates_is_pro_to_zero():
    from backend.accounts import revoke_pro_entitlement

    session, session_cm = _mock_session()
    with patch("backend.accounts.AsyncSessionLocal", side_effect=session_cm):
        asyncio.run(revoke_pro_entitlement(42))

    session.execute.assert_awaited_once()
    query_text = str(session.execute.call_args.args[0])
    assert "is_pro = 0" in query_text
    assert session.execute.call_args.args[1] == {"user_id": 42}
    session.commit.assert_awaited_once()


def test_get_user_id_by_original_transaction_returns_match():
    from backend.accounts import get_user_id_by_original_transaction

    session, session_cm = _mock_session(fetchone_result=(7,))
    with patch("backend.accounts.AsyncSessionLocal", side_effect=session_cm):
        result = asyncio.run(get_user_id_by_original_transaction("orig-txn-1"))

    assert result == 7


def test_get_user_id_by_original_transaction_returns_none_when_unknown():
    from backend.accounts import get_user_id_by_original_transaction

    session, session_cm = _mock_session(fetchone_result=None)
    with patch("backend.accounts.AsyncSessionLocal", side_effect=session_cm):
        result = asyncio.run(get_user_id_by_original_transaction("never-seen"))

    assert result is None


def test_apply_notification_grants_pro_on_subscribed():
    with patch("backend.accounts.get_user_id_by_original_transaction", new=AsyncMock(return_value=99)), \
         patch("backend.accounts.record_pro_entitlement", new=AsyncMock()) as mock_record, \
         patch("backend.accounts.revoke_pro_entitlement", new=AsyncMock()) as mock_revoke:
        asyncio.run(apply_apple_server_notification({
            "notification_type": "SUBSCRIBED",
            "original_transaction_id": "orig-1",
            "transaction_id": "txn-1",
        }))

    mock_record.assert_awaited_once_with(
        99, transaction_id="txn-1", original_transaction_id="orig-1",
    )
    mock_revoke.assert_not_awaited()


def test_apply_notification_grants_pro_on_did_renew():
    with patch("backend.accounts.get_user_id_by_original_transaction", new=AsyncMock(return_value=99)), \
         patch("backend.accounts.record_pro_entitlement", new=AsyncMock()) as mock_record, \
         patch("backend.accounts.revoke_pro_entitlement", new=AsyncMock()) as mock_revoke:
        asyncio.run(apply_apple_server_notification({
            "notification_type": "DID_RENEW",
            "original_transaction_id": "orig-1",
            "transaction_id": "txn-2",
        }))

    mock_record.assert_awaited_once()
    mock_revoke.assert_not_awaited()


@pytest.mark.parametrize(
    "notification_type", ["EXPIRED", "GRACE_PERIOD_EXPIRED", "REVOKE", "REFUND"]
)
def test_apply_notification_revokes_pro_on_terminal_events(notification_type):
    with patch("backend.accounts.get_user_id_by_original_transaction", new=AsyncMock(return_value=99)), \
         patch("backend.accounts.record_pro_entitlement", new=AsyncMock()) as mock_record, \
         patch("backend.accounts.revoke_pro_entitlement", new=AsyncMock()) as mock_revoke:
        asyncio.run(apply_apple_server_notification({
            "notification_type": notification_type,
            "original_transaction_id": "orig-1",
        }))

    mock_revoke.assert_awaited_once_with(99)
    mock_record.assert_not_awaited()


def test_apply_notification_ignores_did_fail_to_renew_grace_period():
    """DID_FAIL_TO_RENEW can still be within Apple's billing grace period —
    should not immediately cut off access; EXPIRED/GRACE_PERIOD_EXPIRED are
    the definitive signals once grace actually ends."""
    with patch("backend.accounts.get_user_id_by_original_transaction", new=AsyncMock(return_value=99)), \
         patch("backend.accounts.record_pro_entitlement", new=AsyncMock()) as mock_record, \
         patch("backend.accounts.revoke_pro_entitlement", new=AsyncMock()) as mock_revoke:
        asyncio.run(apply_apple_server_notification({
            "notification_type": "DID_FAIL_TO_RENEW",
            "subtype": "GRACE_PERIOD",
            "original_transaction_id": "orig-1",
        }))

    mock_record.assert_not_awaited()
    mock_revoke.assert_not_awaited()


def test_apply_notification_noops_for_unknown_subscription():
    """A notification for a subscription we have no entitlement_transactions
    record of (e.g. arrived before our own verify call, or an unrelated
    product) must not raise or touch any user row."""
    with patch("backend.accounts.get_user_id_by_original_transaction", new=AsyncMock(return_value=None)), \
         patch("backend.accounts.record_pro_entitlement", new=AsyncMock()) as mock_record, \
         patch("backend.accounts.revoke_pro_entitlement", new=AsyncMock()) as mock_revoke:
        asyncio.run(apply_apple_server_notification({
            "notification_type": "SUBSCRIBED",
            "original_transaction_id": "orig-unknown",
        }))

    mock_record.assert_not_awaited()
    mock_revoke.assert_not_awaited()


def test_apply_notification_noops_when_fields_missing():
    with patch("backend.accounts.get_user_id_by_original_transaction", new=AsyncMock()) as mock_lookup:
        asyncio.run(apply_apple_server_notification({"notification_type": "SUBSCRIBED"}))
        asyncio.run(apply_apple_server_notification({"original_transaction_id": "orig-1"}))

    mock_lookup.assert_not_awaited()


def test_decode_notification_rejects_empty_payload():
    with pytest.raises(ValueError):
        asyncio.run(decode_apple_server_notification(""))


def test_decode_notification_rejects_oversized_payload():
    with pytest.raises(ValueError):
        asyncio.run(decode_apple_server_notification("x" * 20_000))


def test_decode_notification_rejects_invalid_signature():
    with patch("backend.apple_iap._build_verifier") as mock_build:
        mock_verifier = MagicMock()
        mock_verifier.verify_and_decode_notification.side_effect = ValueError("bad signature")
        mock_build.return_value = mock_verifier

        with pytest.raises(ValueError):
            asyncio.run(decode_apple_server_notification("not-a-real-jws"))


def test_decode_notification_extracts_fields_from_valid_payload():
    mock_notification_type = MagicMock()
    mock_notification_type.value = "DID_RENEW"
    mock_subtype = None

    mock_payload = MagicMock()
    mock_payload.notificationType = mock_notification_type
    mock_payload.rawNotificationType = "DID_RENEW"
    mock_payload.subtype = mock_subtype
    mock_payload.data.signedTransactionInfo = "signed-txn-jws"

    mock_transaction = MagicMock()
    mock_transaction.transactionId = "txn-123"
    mock_transaction.originalTransactionId = "orig-txn-123"
    mock_transaction.productId = "com.brightmaps.app.monthly.pro"

    with patch("backend.apple_iap._build_verifier") as mock_build:
        mock_verifier = MagicMock()
        mock_verifier.verify_and_decode_notification.return_value = mock_payload
        mock_verifier.verify_and_decode_signed_transaction.return_value = mock_transaction
        mock_build.return_value = mock_verifier

        result = asyncio.run(decode_apple_server_notification("signed-payload-jws"))

    assert result["notification_type"] == "DID_RENEW"
    assert result["transaction_id"] == "txn-123"
    assert result["original_transaction_id"] == "orig-txn-123"
    assert result["product_id"] == "com.brightmaps.app.monthly.pro"


def test_webhook_rejects_missing_signed_payload(client):
    resp = client.post("/api/v1/apple/notifications", json={})
    assert resp.status_code == 400


def test_webhook_rejects_invalid_signature(client):
    with patch(
        "backend.routers.auth.decode_apple_server_notification",
        new=AsyncMock(side_effect=ValueError("bad signature")),
    ):
        resp = client.post("/api/v1/apple/notifications", json={"signedPayload": "not-real"})
    assert resp.status_code == 400


def test_webhook_applies_valid_notification(client):
    with patch(
        "backend.routers.auth.decode_apple_server_notification",
        new=AsyncMock(return_value={
            "notification_type": "DID_RENEW",
            "original_transaction_id": "orig-1",
            "transaction_id": "txn-1",
        }),
    ), patch(
        "backend.routers.auth.apply_apple_server_notification", new=AsyncMock()
    ) as mock_apply:
        resp = client.post("/api/v1/apple/notifications", json={"signedPayload": "a-real-looking-jws"})

    assert resp.status_code == 200, resp.text
    assert resp.json() == {"ok": True}
    mock_apply.assert_awaited_once()
