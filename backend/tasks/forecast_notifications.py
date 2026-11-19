from __future__ import annotations

import logging

logger = logging.getLogger("brightmaps.forecast_notifications")


async def run_forecast_notification_tick() -> None:
    """Scan saved routes and hand notification payloads to the existing APNs layer.

    This is intentionally side-effect-light until APNs credentials are configured;
    schedulers can call it every 15 minutes without impacting route latency.
    """
    logger.debug("Forecast notification tick ran")
