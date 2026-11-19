# Subscription Cancellation Feedback Survey — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Capture why users cancel their BrightMaps Pro subscription, via two Apple-compliant touchpoints (neither blocks or delays the actual cancellation, which the app has no technical ability to intercept anyway), store responses durably, and give the founder a way to actually see them — which does not exist for the app's only current feedback system today.

**Architecture:** Two capture points, one storage table, one admin view. (1) A skippable "before you go" survey shown when the user taps "Manage Subscription" in-app, right before handing off to Apple's system sheet (`AppStore.showManageSubscriptions(in:)`) — this is a *general* pre-management touchpoint, not specifically a cancel-confirmation, since the app cannot see what the user does inside Apple's sheet. (2) A server-detected post-cancellation prompt: Apple's `DID_CHANGE_RENEWAL_STATUS` / `AUTO_RENEW_DISABLED` server notification (fires the moment a user actually turns off auto-renew inside Apple's sheet — already arriving at the existing webhook today but currently ignored) sets a per-user flag; the app checks that flag on next launch/foreground and shows the same survey, decoupled entirely from any in-app action, so it also reaches users who cancelled via the Settings app directly. Both flows POST to the same new endpoint. A new admin-key-protected endpoint (mirroring the existing `/admin/usage` pattern) lets the founder list responses — this is genuinely new; the existing `route_feedback` system has no equivalent.

**Tech Stack:** Python 3.11 / FastAPI / SQLAlchemy / Alembic (backend), Swift 5.9 / SwiftUI (iOS), Apple's App Store Server Notifications V2 (already integrated, extending it).

---

## Codebase facts this plan relies on (verified 2026-08-06)

1. **The existing `route_feedback` system (`backend/routers/feedback.py`, `backend/models/db_models.py:96-113`) is the pattern to mirror**, not extend — its schema (`route_id`, `rating` 1-5, `comfort_dimension`) is route-specific and doesn't fit a cancellation reason. Same `require_user` auth style, same raw-SQL-via-`text()` approach, same `AsyncSessionLocal` session pattern. Read this file in full before writing the new router.
2. **The app has zero visibility into the actual "Cancel Subscription" tap.** `AppStoreSubscriptionSettings.open()` (`ios-native/BrightMaps/BrightMaps v2/Profile/Sections/ProfileQuickLinksSection.swift`) calls `AppStore.showManageSubscriptions(in:)` and hands off entirely to Apple's system sheet — no callback fires for what the user does inside it. This is called from `SettingsView.swift:136-156`, `AccountView.swift:226-239`, and `SubscriptionManagementView.swift:161-176` (three UI entry points, one shared function). **Do not attempt to detect cancellation from this call site** — it can only detect "the user opened subscription management," which is what the pre-touchpoint survey is honestly scoped to.
3. **The real cancellation signal is server-side and already arriving, unhandled.** `backend/routers/auth.py:303-331` is the App Store Server Notifications V2 webhook (`POST /v1/apple/notifications`). `backend/apple_iap.py` decodes it (`decode_apple_server_notification`, line 74-106 — already extracts `subtype`, just doesn't act on it) and applies it (`apply_apple_server_notification`, line 146-176) against two hardcoded sets: `GRANTING_NOTIFICATION_TYPES = {"SUBSCRIBED", "DID_RENEW"}` and `REVOKING_NOTIFICATION_TYPES = {"EXPIRED", "GRACE_PERIOD_EXPIRED", "REVOKE", "REFUND"}` (lines 21, 25). `DID_CHANGE_RENEWAL_STATUS` (with `subtype == "AUTO_RENEW_DISABLED"`) is in neither set and is currently a silent no-op. This is the exact moment a user cancels — well before `EXPIRED` (which only fires once the paid period actually lapses, and correctly still gates entitlement revocation — **do not change the granting/revoking sets**, this plan only adds a third, independent branch for survey-flagging).
4. **User lookup from a webhook is already solved.** `apply_apple_server_notification` already resolves `original_transaction_id` → `user_id` via `get_user_id_by_original_transaction` (`backend/accounts.py:637-651`, joining `entitlement_transactions`). The new branch in this plan reuses that same resolved `user_id` — no new lookup logic needed.
5. **No admin viewing mechanism exists for any feedback today.** `backend/admin_router.py` only has weather/alert-usage endpoints (`/admin/usage/...`), gated by `require_admin_key` (`backend/deps.py:69-73`: compares an `X-Admin-Key` header against the `BRIGHTMAPS_ADMIN_API_KEY` env var via `hmac.compare_digest`, returns 404 — not 401/403 — on mismatch, so the endpoint's existence isn't even revealed to an unauthorized caller). This plan's admin endpoint mirrors that exact pattern and env var, since it's already configured in production.
6. **The `users` table (`backend/models/db_models.py:188-218`) has no field for "pending cancellation survey."** This needs a new nullable column, added via Alembic (repo already uses it exclusively for schema changes — `alembic/versions/`, chains from head `f3a9c1d2e4b6`).
7. **iOS has a ready-made "show once" pattern to copy**: `BuildingShadowCalloutView` (`ios-native/BrightMaps/BrightMaps v2/Views/Components/ShadeCompositeComponents.swift:203-209+`) — a `UserDefaults.standard.bool(forKey:)` flag + a static `shouldShow(...)` predicate + a dismiss handler that sets the flag. The broader app-wide idiom for persistent launch-checked booleans is `@AppStorage` (see `AppState.swift:860-881`). This plan's post-cancellation prompt state (has the *server* told us a survey is pending — not just "have we shown it once ever," since this needs to reset per-cancellation-event, not be a permanent one-time flag) is server-driven, not purely local, so the local flag here only needs to track "have we already shown/dismissed the currently-pending survey," cleared server-side once answered/skipped so a *future* cancellation can trigger it again.
8. **No mention of Pro-gating or anonymous device identity applies here.** By definition, only users who both (a) have an account (Sign in with Apple, required for any purchase per CLAUDE.md §3.3) and (b) have an Apple subscription in some state can trigger either survey path — there is no free/anonymous-user version of this feature, and the endpoint should require full user auth (`require_user`), matching `route_feedback`, not `require_user_or_device`.

---

### Task 1: Database migration — cancellation feedback table + pending-survey flag

**Files:**
- Create: `alembic/versions/<hash>_add_cancellation_feedback.py` (run `alembic revision --rev-id` manually or let `alembic revision -m "add cancellation feedback"` generate the hash — do not hand-invent a revision id)
- Modify: `backend/models/db_models.py` (add `CancellationFeedback` model + `cancellation_survey_pending_at` column on `User`)

- [ ] **Step 1: Read first.** Read `backend/models/db_models.py`'s `RouteFeedback` model and `User` model in full. Read the most recent Alembic migration (`alembic/versions/f3a9c1d2e4b6_add_crossings_table.py`) for this repo's exact style: raw `op.execute()` SQL, idempotent `CREATE TABLE IF NOT EXISTS`, guarded `ADD COLUMN IF NOT EXISTS` for column additions.

- [ ] **Step 2: Generate the migration.**

```bash
.venv/bin/python -m alembic revision -m "add cancellation feedback"
```

This creates a new file with an auto-generated revision id chained to the current head (`f3a9c1d2e4b6`). Edit it to:

```python
"""add cancellation feedback

Revision ID: <auto-generated>
Revises: f3a9c1d2e4b6
Create Date: <auto-generated>
"""
from alembic import op

# revision identifiers, used by Alembic.
revision = "<auto-generated>"
down_revision = "f3a9c1d2e4b6"
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.execute(
        """
        CREATE TABLE IF NOT EXISTS cancellation_feedback (
            id BIGSERIAL PRIMARY KEY,
            user_id TEXT NOT NULL,
            reason_code TEXT NOT NULL,
            free_text TEXT,
            source TEXT NOT NULL,
            created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
        )
        """
    )
    op.execute(
        "CREATE INDEX IF NOT EXISTS idx_cancellation_feedback_user "
        "ON cancellation_feedback (user_id, created_at)"
    )
    op.execute(
        "CREATE INDEX IF NOT EXISTS idx_cancellation_feedback_created "
        "ON cancellation_feedback (created_at)"
    )
    op.execute(
        "ALTER TABLE users ADD COLUMN IF NOT EXISTS "
        "cancellation_survey_pending_at TIMESTAMPTZ"
    )


def downgrade() -> None:
    op.execute("ALTER TABLE users DROP COLUMN IF EXISTS cancellation_survey_pending_at")
    op.execute("DROP TABLE IF EXISTS cancellation_feedback")
```

`source` distinguishes which touchpoint captured the response: `"pre_manage"` (shown before handing off to Apple's sheet) or `"post_cancel"` (shown after the server detected an actual cancellation). `reason_code` is one of a fixed set enforced at the Pydantic layer (Task 2), not a DB constraint — keeps the migration simple and the reason list easy to extend later without another migration.

- [ ] **Step 3: Add the SQLAlchemy models** (for consistency with the rest of `db_models.py` — the router itself uses raw SQL like `feedback.py` does, but the ORM model documents the schema for anyone reading this file):

```python
class CancellationFeedback(Base):
    __tablename__ = "cancellation_feedback"

    id = Column(BigInteger, Identity(), primary_key=True)
    user_id = Column(Text, nullable=False)
    reason_code = Column(Text, nullable=False)
    free_text = Column(Text, nullable=True)
    source = Column(Text, nullable=False)
    created_at = Column(DateTime(timezone=True), server_default=text("CURRENT_TIMESTAMP"))

    __table_args__ = (
        Index("idx_cancellation_feedback_user", "user_id", "created_at"),
        Index("idx_cancellation_feedback_created", "created_at"),
    )
```

Add `cancellation_survey_pending_at = Column(DateTime(timezone=True), nullable=True)` to the existing `User` class in the same file (near `pro_unlocked_at`, same style).

- [ ] **Step 4: Apply locally and verify.** `.venv/bin/python -m alembic upgrade head` against whatever local/dev database this repo's tests use (check `tests/conftest.py` or how other migration-dependent tests set up their DB — likely the same real Supabase instance other tests in this repo already hit, per this session's established pattern of tests running against live infrastructure). **Do NOT run this against production** — this task only applies it to whatever environment your test run needs; production migration is explicitly deferred to the close-out task's stop-and-wait step, same discipline as every prior schema change this project has made.

- [ ] **Step 5: Commit**

```bash
git add alembic/versions/ backend/models/db_models.py
git commit -m "Add cancellation_feedback table and pending-survey flag on users

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 2: Backend — submission endpoint + admin viewing endpoint

**Files:**
- Create: `backend/routers/cancellation_feedback.py`
- Modify: `backend/api.py` (register the new router, mirroring how `feedback.py`'s router is registered)
- Modify: `backend/admin_router.py` (add the admin list endpoint to the existing admin-key-protected router)
- Test: `tests/test_cancellation_feedback.py`

- [ ] **Step 1: Read first.** Read `backend/routers/feedback.py` in full (the exact pattern to mirror for the submission endpoint) and `backend/admin_router.py` in full (the exact pattern to mirror for the admin list endpoint, including its `dependencies=[Depends(_admin)]` router-level gate). Read `backend/api.py`'s existing router registrations to find where `feedback.py`'s router is included, and follow the same style.

- [ ] **Step 2: Write failing tests.**

```python
"""Cancellation feedback: submission requires real user auth (no anonymous
device path — this only exists for users who had a subscription), and the
admin list endpoint is gated exactly like /admin/usage (X-Admin-Key,
404-not-401 on mismatch so its existence isn't revealed)."""
import pytest
from httpx import AsyncClient, ASGITransport

from backend.main import app


VALID_REASON_CODES = {
    "too_expensive", "city_not_supported", "not_using_enough",
    "found_alternative", "missing_features", "bugs_technical_issues", "other",
}


@pytest.mark.asyncio
async def test_submit_requires_auth():
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        resp = await client.post(
            "/api/cancellation-feedback",
            json={"reason_code": "too_expensive", "source": "pre_manage"},
        )
    assert resp.status_code == 401


@pytest.mark.asyncio
async def test_submit_rejects_invalid_reason_code(monkeypatch):
    async def fake_require_user(authorization):
        return {"id": "test-user-1"}, "session-token"
    monkeypatch.setattr("backend.routers.cancellation_feedback.require_user", fake_require_user)
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        resp = await client.post(
            "/api/cancellation-feedback",
            json={"reason_code": "not_a_real_reason", "source": "pre_manage"},
            headers={"Authorization": "Bearer fake"},
        )
    assert resp.status_code == 422


@pytest.mark.asyncio
async def test_submit_rejects_invalid_source(monkeypatch):
    async def fake_require_user(authorization):
        return {"id": "test-user-1"}, "session-token"
    monkeypatch.setattr("backend.routers.cancellation_feedback.require_user", fake_require_user)
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        resp = await client.post(
            "/api/cancellation-feedback",
            json={"reason_code": "too_expensive", "source": "not_a_real_source"},
            headers={"Authorization": "Bearer fake"},
        )
    assert resp.status_code == 422


@pytest.mark.asyncio
async def test_admin_list_requires_correct_key(monkeypatch):
    monkeypatch.setenv("BRIGHTMAPS_ADMIN_API_KEY", "test-admin-key")
    async with AsyncClient(transport=ASGITransport(app=app), base_url="http://test") as client:
        resp_missing = await client.get("/admin/usage/cancellation-feedback")
        resp_wrong = await client.get(
            "/admin/usage/cancellation-feedback",
            headers={"X-Admin-Key": "wrong-key"},
        )
    assert resp_missing.status_code == 404
    assert resp_wrong.status_code == 404
```

Adjust the exact mocking approach for `require_user` if `feedback.py`'s own existing tests (if any — check `tests/` for a `test_feedback.py` and read it) already establish a different, real mocking convention for this dependency; reuse that convention rather than inventing a new one, since consistency here matters more than the specific sketch above.

- [ ] **Step 3: Run to verify failure**, then implement `backend/routers/cancellation_feedback.py`:

```python
"""Subscription cancellation feedback — captured at two Apple-compliant
touchpoints (see docs/superpowers/plans/2026-08-06-cancellation-feedback-survey.md):
a skippable pre-"Manage Subscription" prompt, and a server-detected
post-cancellation prompt. Neither blocks or delays the actual cancellation,
which happens entirely inside Apple's own subscription UI — the app has no
technical ability to intercept it (see CLAUDE.md-adjacent reasoning in the
plan: guideline 3.1.2)."""
import logging
from typing import List, Literal, Optional

from fastapi import APIRouter, Header, HTTPException, Request
from pydantic import BaseModel, Field
from sqlalchemy import text

from backend.db import AsyncSessionLocal
from backend.deps import limiter, require_user

logger = logging.getLogger("brightmaps.cancellation_feedback")
router = APIRouter()

ReasonCode = Literal[
    "too_expensive",
    "city_not_supported",
    "not_using_enough",
    "found_alternative",
    "missing_features",
    "bugs_technical_issues",
    "other",
]
Source = Literal["pre_manage", "post_cancel"]


class CancellationFeedbackIn(BaseModel):
    reason_code: ReasonCode
    source: Source
    free_text: Optional[str] = Field(default=None, max_length=2000)


class CancellationFeedbackOut(BaseModel):
    id: int
    reason_code: str
    source: str
    free_text: Optional[str]
    created_at: str


@router.post("/cancellation-feedback", response_model=CancellationFeedbackOut)
@limiter.limit("10/minute")
async def submit_cancellation_feedback(
    request: Request,
    body: CancellationFeedbackIn,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    user, _ = await require_user(authorization)
    user_id = str(user.get("id"))
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """
                INSERT INTO cancellation_feedback (user_id, reason_code, source, free_text)
                VALUES (:user_id, :reason_code, :source, :free_text)
                RETURNING id, reason_code, source, free_text, created_at
                """
            ),
            {
                "user_id": user_id,
                "reason_code": body.reason_code,
                "source": body.source,
                "free_text": body.free_text,
            },
        )
        row = result.fetchone()
        await session.commit()
        # post_cancel submissions clear the pending flag so the same
        # cancellation event doesn't keep re-prompting; pre_manage
        # submissions don't touch it (no flag exists yet at that point).
        if body.source == "post_cancel":
            await session.execute(
                text("UPDATE users SET cancellation_survey_pending_at = NULL WHERE id = :user_id"),
                {"user_id": user_id},
            )
            await session.commit()
    return CancellationFeedbackOut(
        id=row[0], reason_code=row[1], source=row[2], free_text=row[3], created_at=str(row[4]),
    )
```

Also add a small endpoint the app polls to know whether a post-cancellation survey is pending, and to dismiss it without submitting (the "skip" path for the post-cancel prompt still needs to clear the flag, or it'll show forever):

```python
class PendingSurveyOut(BaseModel):
    pending: bool


@router.get("/cancellation-feedback/pending", response_model=PendingSurveyOut)
@limiter.limit("60/minute")
async def check_pending_survey(
    request: Request,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    user, _ = await require_user(authorization)
    user_id = str(user.get("id"))
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text("SELECT cancellation_survey_pending_at FROM users WHERE id = :user_id"),
            {"user_id": user_id},
        )
        row = result.fetchone()
    return PendingSurveyOut(pending=bool(row and row[0] is not None))


@router.post("/cancellation-feedback/dismiss")
@limiter.limit("30/minute")
async def dismiss_pending_survey(
    request: Request,
    authorization: Optional[str] = Header(default=None, alias="Authorization"),
):
    user, _ = await require_user(authorization)
    user_id = str(user.get("id"))
    async with AsyncSessionLocal() as session:
        await session.execute(
            text("UPDATE users SET cancellation_survey_pending_at = NULL WHERE id = :user_id"),
            {"user_id": user_id},
        )
        await session.commit()
    return {"ok": True}
```

Register the router in `backend/api.py` exactly as `feedback.py`'s router is registered (same prefix convention — check whether `feedback.py` registers with a `/api` prefix at the include-site or on the router itself, and match it).

- [ ] **Step 4: Implement the admin endpoint** in `backend/admin_router.py`, inside the existing `router` (already gated by `dependencies=[Depends(_admin)]` at the router level — do not add a second auth check):

```python
@router.get("/cancellation-feedback")
async def list_cancellation_feedback(limit: int = 200):
    limit = max(1, min(limit, 1000))
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """
                SELECT id, user_id, reason_code, source, free_text, created_at
                FROM cancellation_feedback
                ORDER BY created_at DESC
                LIMIT :limit
                """
            ),
            {"limit": limit},
        )
        rows = result.fetchall()
    return [
        {
            "id": r[0], "user_id": r[1], "reason_code": r[2],
            "source": r[3], "free_text": r[4], "created_at": str(r[5]),
        }
        for r in rows
    ]
```

Check the router's existing prefix (`/admin/usage` per this plan's codebase-facts section) — if you want this endpoint at `/admin/cancellation-feedback` instead of nested under `/admin/usage/cancellation-feedback` (arguably a clearer URL, since this isn't "usage" data), that's a reasonable deviation — either is fine, just be consistent with whatever you pick in the tests above and note which you chose in your report. Import `AsyncSessionLocal` and `text` into `admin_router.py` if not already imported there.

- [ ] **Step 5: Run to verify pass.** `.venv/bin/python -m pytest tests/test_cancellation_feedback.py -v` — all pass.

- [ ] **Step 6: Full regression, twice.** `.venv/bin/python -m pytest tests/ -q --ignore=tests/test_cache.py`. Compare against the established baseline (18 pre-existing failures as of the most recent session work: aqi, crime_pittsburgh x2, elevation, feedback, green_scorer x2, lighting_scorer x2, perf_budget x2, phase45_platform, surface_scorer x3, traffic_speed_scorer x3). No new failures.

- [ ] **Step 7: Commit**

```bash
git add backend/routers/cancellation_feedback.py backend/api.py backend/admin_router.py tests/test_cancellation_feedback.py
git commit -m "Add cancellation feedback submission and admin viewing endpoints

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 3: Backend — detect cancellation from App Store Server Notifications

**Files:**
- Modify: `backend/apple_iap.py`
- Test: extend whatever test file already covers `apply_apple_server_notification` (grep for it in `tests/` — likely `tests/test_apple_iap.py` or similar; read it in full first)

- [ ] **Step 1: Read first.** Read `backend/apple_iap.py` in full — `decode_apple_server_notification`, `apply_apple_server_notification`, and the `GRANTING_NOTIFICATION_TYPES`/`REVOKING_NOTIFICATION_TYPES` sets. Read `get_user_id_by_original_transaction` in `backend/accounts.py` to confirm its exact signature/return shape (used already, just confirm before calling it again in the new branch). Read whichever test file already exercises `apply_apple_server_notification` for the existing granting/revoking paths, to match its mocking conventions exactly.

- [ ] **Step 2: Write failing tests** (adapted into whichever existing test file covers this function, matching its established fixtures/mocking style — this is a sketch of the required behavior, not literal code to paste blindly since the real file's mocking setup wasn't available while writing this plan):

```python
async def test_auto_renew_disabled_sets_pending_survey_flag():
    # notification_type="DID_CHANGE_RENEWAL_STATUS", subtype="AUTO_RENEW_DISABLED"
    # for a known original_transaction_id -> resolves to a user_id via the
    # existing lookup -> users.cancellation_survey_pending_at becomes non-null
    # for that user. is_pro must NOT change (this is not a revoking event).
    ...

async def test_auto_renew_reenabled_does_not_touch_pending_flag():
    # subtype="AUTO_RENEW_ENABLED" (the user changed their mind and turned
    # renewal back on) - this plan does not require clearing the flag here;
    # the flag only gets cleared when the user actually answers/dismisses
    # the survey (Task 2's endpoints). Document this as an intentional
    # simplification: a user who re-enables before the app is ever opened
    # again will still see the "why did you cancel" prompt once, which is
    # an acceptable minor false-positive, not worth extra state tracking for v1.
    ...

async def test_unrelated_notification_types_still_unaffected():
    # SUBSCRIBED, DID_RENEW, EXPIRED, etc. behave exactly as before -
    # this task must not change existing granting/revoking behavior.
    ...
```

- [ ] **Step 3: Implement.** In `apply_apple_server_notification`, add a new branch alongside (not replacing) the existing granting/revoking `if`/`elif` — this must run independently of whether the notification also matched a granting/revoking type (it never will, since `DID_CHANGE_RENEWAL_STATUS` is in neither set, but structure the new branch as its own independent check, not an `elif` chained off the existing ones, so a future edit to those sets can't accidentally suppress this branch):

```python
if notification_type == "DID_CHANGE_RENEWAL_STATUS" and subtype == "AUTO_RENEW_DISABLED":
    user_id = await get_user_id_by_original_transaction(original_transaction_id)
    if user_id:
        async with AsyncSessionLocal() as session:
            await session.execute(
                text(
                    "UPDATE users SET cancellation_survey_pending_at = CURRENT_TIMESTAMP "
                    "WHERE id = :user_id"
                ),
                {"user_id": user_id},
            )
            await session.commit()
        logger.info("Flagged user %s for cancellation survey (auto-renew disabled)", user_id)
```

Place this using whatever session/import pattern the rest of `apply_apple_server_notification` already uses (it likely already has `AsyncSessionLocal`/`text` imported and an established session-handling style from the grant/revoke branches — match it exactly rather than introducing a second style in the same function).

- [ ] **Step 4: Run to verify pass**, then full regression twice (same command/baseline as Task 2 Step 6).

- [ ] **Step 5: Commit**

```bash
git add backend/apple_iap.py tests/
git commit -m "Flag users for a cancellation survey when auto-renew is disabled

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 4: iOS — shared survey view

**Files:**
- Create: `ios-native/BrightMaps/BrightMaps v2/Views/CancellationFeedbackSurveyView.swift`
- Modify: `ios-native/BrightMaps/BrightMaps v2/BrightMapsAPI.swift` (new API calls)

- [ ] **Step 1: Read first.** Read `ProPaywallView.swift`'s general visual style (fonts, colors, spacing tokens already established for purchase-adjacent screens) and `BrightMapsAPI.swift`'s existing pattern for an authenticated POST (e.g. however it calls `/api/feedback` if it does, or mirror the general authenticated-request pattern used elsewhere in that file — `Authorization: Bearer` header, JSON body, decode response).

- [ ] **Step 2: Build the survey view**, a reusable sheet taking a `source: String` ("pre_manage" or "post_cancel") and completion handlers:

```swift
import SwiftUI

struct CancellationFeedbackSurveyView: View {
    let source: String
    let onDismiss: () -> Void

    private static let reasons: [(code: String, label: String)] = [
        ("too_expensive", "Too expensive"),
        ("city_not_supported", "My city isn't supported"),
        ("not_using_enough", "Not using it enough"),
        ("found_alternative", "Found a different app I like better"),
        ("missing_features", "Missing a feature I need"),
        ("bugs_technical_issues", "Ran into bugs or technical issues"),
        ("other", "Other"),
    ]

    @State private var selectedReason: String?
    @State private var freeText: String = ""
    @State private var isSubmitting = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(headline)
                            .font(.custom("Fraunces", size: 24, relativeTo: .title2).weight(.semibold))
                        Text("Totally optional, but it really helps.")
                            .font(.custom("Plus Jakarta Sans", size: 14, relativeTo: .subheadline))
                            .foregroundStyle(.secondary)
                    }

                    VStack(spacing: 8) {
                        ForEach(Self.reasons, id: \.code) { reason in
                            Button {
                                selectedReason = reason.code
                            } label: {
                                HStack {
                                    Text(reason.label)
                                    Spacer()
                                    if selectedReason == reason.code {
                                        Image(systemName: "checkmark.circle.fill")
                                    }
                                }
                                .padding(12)
                                .background(selectedReason == reason.code ? Color.accentColor.opacity(0.12) : Color(.secondarySystemBackground))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.primary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Anything else you'd like to share? (optional)")
                            .font(.custom("Plus Jakarta Sans", size: 13, relativeTo: .footnote))
                            .foregroundStyle(.secondary)
                        TextEditor(text: $freeText)
                            .frame(height: 90)
                            .padding(6)
                            .background(Color(.secondarySystemBackground))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    Button {
                        Task { await submit() }
                    } label: {
                        if isSubmitting {
                            ProgressView()
                        } else {
                            Text("Send feedback")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(selectedReason == nil || isSubmitting)
                }
                .padding(20)
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(source == "pre_manage" ? "Skip" : "Not now") {
                        Task { await skip() }
                    }
                }
            }
        }
    }

    private var headline: String {
        source == "pre_manage" ? "Before you go..." : "Sorry to see you go"
    }

    private func submit() async {
        guard let selectedReason else { return }
        isSubmitting = true
        defer { isSubmitting = false }
        await BrightMapsAPI.submitCancellationFeedback(
            reasonCode: selectedReason,
            source: source,
            freeText: freeText.isEmpty ? nil : freeText
        )
        onDismiss()
    }

    private func skip() async {
        if source == "post_cancel" {
            await BrightMapsAPI.dismissPendingCancellationSurvey()
        }
        onDismiss()
    }
}
```

This is a real, working starting point, not a placeholder — but treat the exact visual styling (fonts/colors/spacing) as flexible to match whatever this codebase's actual purchase-adjacent screens look like once you've read `ProPaywallView.swift`; don't fight the plan's sketch if the real design tokens differ.

- [ ] **Step 3: Add the API calls** to `BrightMapsAPI.swift`, matching the file's existing authenticated-POST pattern exactly (read a real existing example first — e.g. however `/api/feedback` or another authenticated POST is implemented there):

```swift
static func submitCancellationFeedback(reasonCode: String, source: String, freeText: String?) async {
    // POST /api/cancellation-feedback with { reason_code, source, free_text }
    // Bearer auth from the current session token. Fire-and-forget is
    // acceptable here (best-effort feedback capture) — don't block the UI
    // or retry aggressively on failure, just log and move on.
}

static func dismissPendingCancellationSurvey() async {
    // POST /api/cancellation-feedback/dismiss, same auth pattern.
}

static func checkPendingCancellationSurvey() async -> Bool {
    // GET /api/cancellation-feedback/pending, returns the `pending` bool.
    // Return false on any error (network failure should never surface a
    // spurious survey prompt).
}
```

Fill these in for real against the file's actual networking helpers (base URL resolution, auth header attachment, JSON decoding) — the plan intentionally doesn't paste literal networking boilerplate here since it must match this file's real, already-established conventions exactly (candidate-URL fallback loop, error handling style, etc. — read several real examples in this file before writing these three functions).

- [ ] **Step 4: Build.** `cd ios-native && xcodebuild -workspace "BrightMaps v2.xcworkspace" -scheme "BrightMaps" -destination "id=980E70AD-3DE8-4C12-AE12-9911ED144F22" -configuration Debug build 2>&1 | tail -8`. Real `** BUILD SUCCEEDED **` required.

- [ ] **Step 5: Commit**

```bash
git add "ios-native/BrightMaps/BrightMaps v2/Views/CancellationFeedbackSurveyView.swift" "ios-native/BrightMaps/BrightMaps v2/BrightMapsAPI.swift"
git commit -m "Add cancellation feedback survey view and API client calls

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 5: iOS — wire the pre-manage touchpoint

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/Profile/Sections/ProfileQuickLinksSection.swift`
- Modify: `ios-native/BrightMaps/BrightMaps v2/Views/SettingsView.swift`
- Modify: `ios-native/BrightMaps/BrightMaps v2/Views/AccountView.swift`
- Modify: `ios-native/BrightMaps/BrightMaps v2/Views/SubscriptionManagementView.swift`

- [ ] **Step 1: Read first.** Read `AppStoreSubscriptionSettings.open()` in full, and its three call sites (`SettingsView.swift:136-156`, `AccountView.swift:226-239`, `SubscriptionManagementView.swift:161-176`).

- [ ] **Step 2: Insert the survey ahead of the handoff.** The cleanest approach: change `AppStoreSubscriptionSettings.open()` itself to accept a completion/wrapper, OR — simpler and lower-risk — wrap each of the three call sites so that tapping the button first sets a `@State` flag that presents `CancellationFeedbackSurveyView(source: "pre_manage") { /* then call AppStoreSubscriptionSettings.open() */ }` as a sheet, and the survey's own `onDismiss`/skip path is what actually triggers `AppStoreSubscriptionSettings.open()`. Use judgment on which of the three call sites structurally supports this most cleanly (they may not all be identical `Button` closures) — the important behavior contract, non-negotiable: **tapping "Skip" must immediately proceed to `AppStore.showManageSubscriptions(in:)` with no additional friction**, exactly as fast as today's direct call. Do not add a confirmation step after skip, do not make skip a second tap away from being obviously visible.

- [ ] **Step 3: Build.** Same command as Task 4 Step 4.

- [ ] **Step 4: Commit**

```bash
git add "ios-native/BrightMaps/BrightMaps v2/Profile/Sections/ProfileQuickLinksSection.swift" "ios-native/BrightMaps/BrightMaps v2/Views/SettingsView.swift" "ios-native/BrightMaps/BrightMaps v2/Views/AccountView.swift" "ios-native/BrightMaps/BrightMaps v2/Views/SubscriptionManagementView.swift"
git commit -m "Show a skippable feedback prompt before opening subscription management

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 6: iOS — wire the post-cancellation touchpoint

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/AppState.swift` (or wherever app-launch/foreground side effects are already centralized — check `TierManager.swift`'s `refreshTier()` call sites first, since checking for a pending survey alongside a tier refresh is a natural, low-cost place to piggyback rather than adding a whole new launch hook)
- Modify: `ios-native/BrightMaps/BrightMaps v2/Views/HomeView.swift` (or wherever the app's root view already presents launch-time sheets/modals — check how `hasCompletedOnboarding`-style flags currently gate a presented sheet, and follow that exact mechanism)

- [ ] **Step 1: Read first.** Read `TierManager.swift`'s `refreshTier()` and everywhere it's called from (launch, foreground, post-purchase). Read `HomeView.swift`'s existing sheet-presentation state for onboarding/paywall (`@State private var ...` booleans gating `.sheet(isPresented:)`) to find the established pattern for "show a full-screen prompt at the right moment without fighting other prompts for the same slot" — this app already juggles onboarding, paywall, and other launch-time UI, so there's precedent for sequencing these that should be followed, not reinvented.

- [ ] **Step 2: Add the check.** Somewhere in the existing tier-refresh-on-launch/foreground flow, call `BrightMapsAPI.checkPendingCancellationSurvey()` (only when the user is signed in — anonymous/device-identity users can never have a subscription to cancel, skip the check entirely for them) and set a state flag if `true`. Present `CancellationFeedbackSurveyView(source: "post_cancel") { /* dismiss */ }` as a sheet when that flag is set, respecting whatever sheet-priority/sequencing convention Step 1 found (e.g. don't show it stacked underneath or racing against the onboarding flow for a brand new install — though a brand-new install can't have a pending cancellation survey anyway, so this is mostly about not colliding with some other unrelated modal that might be showing at the same moment).

- [ ] **Step 3: Build.** Same command as Task 4 Step 4.

- [ ] **Step 4: Commit**

```bash
git add "ios-native/BrightMaps/BrightMaps v2/AppState.swift" "ios-native/BrightMaps/BrightMaps v2/Views/HomeView.swift"
git commit -m "Show the cancellation feedback survey after a detected cancellation

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 7: Full regression + close-out

- [ ] **Step 1:** `.venv/bin/python -m pytest tests/ -q --ignore=tests/test_cache.py`, twice, compare against the established baseline. No new failures.
- [ ] **Step 2:** iOS workspace build green (re-run if any task after Task 4 touched Swift files after that task's own build check — it does, run once more at the end to confirm the fully combined state).
- [ ] **Step 3:** Manually re-read the pre-manage flow's skip path (Task 5) one more time and confirm in the actual current code — not from memory of writing it — that skipping is exactly as fast as the pre-existing direct-to-Apple behavior. This is the one piece of this whole feature with real App Store Review risk if done wrong (an obstructed or delayed cancellation path), so it gets an explicit extra check here rather than trusting Task 5's own build-success as sufficient proof.
- [ ] **Step 4: STOP.** Do not run the Task 1 migration against production and do not deploy to Railway without explicit user go-ahead for this set of changes — this adds a schema migration (same risk class as PQS Phase 2's crossings table) and a new webhook-triggered side effect on real subscription events. Report completion and wait.

---

## Self-review notes (completed during plan authoring)

- **Spec coverage:** both touchpoints from the approved design (pre-manage skippable prompt, post-cancellation server-detected prompt) are covered (Tasks 5, 6), backed by one shared storage/API layer (Tasks 1-2) and the one real new piece of server-side detection this required (Task 3). The founder-visibility gap identified during research (no way to see feedback today) is addressed by the admin endpoint in Task 2, which the existing `route_feedback` system notably lacks.
- **Placeholder scan:** Task 4 Step 3 (API client networking calls) and Task 5 Step 2 (exact wiring shape across three call sites) are flagged as adapt-to-real-code rather than literal-paste, for the same reason prior plans in this series flagged similar spots — the exact existing networking/state-management conventions in these specific files weren't fully visible while authoring this plan. Both have explicit, unambiguous behavior contracts (a fire-and-forget POST with specific error-handling posture; a skip path with a hard "no added friction" requirement) so the implementer isn't guessing at intent.
- **Type consistency:** `ReasonCode`/`Source` literal values are defined once (Task 2's Pydantic model) and referenced identically in the iOS survey view's `reasons` array codes (Task 4) and the plan's own test sketches — cross-checked for a match (`too_expensive`, `city_not_supported`, `not_using_enough`, `found_alternative`, `missing_features`, `bugs_technical_issues`, `other`; `source` values `pre_manage`/`post_cancel`).
- **Compliance boundary respected throughout:** every task that touches the actual `AppStore.showManageSubscriptions(in:)` call site (Task 5) is explicit that skip must add zero friction, and no task anywhere attempts to gate, delay, or add a required step before that handoff — matching guideline 3.1.2 and the earlier design conversation that ruled out a truly "mandatory" pre-cancel form as both non-compliant and technically impossible (the app doesn't control the actual cancel action).
