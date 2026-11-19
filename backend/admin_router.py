"""Admin endpoints for BrightMaps provider usage monitoring."""
from __future__ import annotations

from datetime import date, timedelta
import os

from fastapi import APIRouter, Depends, Header

from backend.api_tracker import get_all_history, get_daily_summary
from backend.deps import require_admin_key


async def _admin(x_admin_key: str | None = Header(default=None, alias="X-Admin-Key")) -> None:
    await require_admin_key(x_admin_key)


router = APIRouter(prefix="/admin/usage", dependencies=[Depends(_admin)])


@router.get("/today")
async def usage_today():
    return get_daily_summary()


@router.get("/date/{target_date}")
async def usage_by_date(target_date: str):
    return get_daily_summary(target_date)


@router.get("/history")
async def usage_history():
    return get_all_history()


@router.get("/summary/week")
async def usage_week():
    days = [(date.today() - timedelta(days=i)).isoformat() for i in range(7)]
    summaries = [get_daily_summary(d) for d in days]
    total_cost = sum(s["estimated_cost_usd"] for s in summaries)
    total_calls = sum(s["total_api_calls"] for s in summaries)
    return {
        "period": "last_7_days",
        "total_estimated_cost_usd": round(total_cost, 4),
        "total_api_calls": total_calls,
        "daily": summaries,
    }


@router.get("/alert/check")
async def cost_alert_check():
    summary = get_daily_summary()
    daily_threshold = float(os.getenv("BRIGHTMAPS_DAILY_COST_ALERT_USD", "5.00"))
    is_over = summary["estimated_cost_usd"] > daily_threshold
    return {
        "alert": is_over,
        "today_cost_usd": summary["estimated_cost_usd"],
        "threshold_usd": daily_threshold,
        "message": (
            f"WARNING: Daily cost ${summary['estimated_cost_usd']} "
            f"exceeds threshold ${daily_threshold}"
        ) if is_over else "Cost within normal range",
    }
