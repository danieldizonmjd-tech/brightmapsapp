"""Celery tasks for periodic shade source refresh."""

from __future__ import annotations

import logging

from celery import Celery
from celery.schedules import crontab

log = logging.getLogger(__name__)

app = Celery("brightmaps_refresh")
app.config_from_object("celeryconfig", silent=True)

app.conf.beat_schedule = {
    "refresh-osm-trees-weekly": {
        "task": "refresh.osm_trees",
        "schedule": crontab(hour=2, minute=0, day_of_week=2),
    },
    "refresh-buildings-monthly": {
        "task": "refresh.buildings",
        "schedule": crontab(hour=3, minute=0, day_of_month=1),
    },
}


@app.task(name="refresh.osm_trees", bind=True, max_retries=3)
def refresh_osm_trees(self):
    """Download fresh Geofabrik extracts for supported states and ingest trees."""
    import os
    from pathlib import Path
    import subprocess

    from backend.data.ingest.ingest_osm_trees import ingest_osm_trees

    supported_states = [
        "georgia",
        "texas",
        "florida",
        "arizona",
        "california",
        "new-york",
        "illinois",
    ]

    conn_string = os.environ["DATABASE_URL"]
    pbf_dir = Path(os.getenv("OSM_PBF_DIR", "/data/osm"))
    pbf_dir.mkdir(parents=True, exist_ok=True)

    for state in supported_states:
        url = f"https://download.geofabrik.de/north-america/us/{state}-latest.osm.pbf"
        pbf_path = pbf_dir / f"{state}.osm.pbf"
        try:
            subprocess.run(["wget", "-q", "-O", str(pbf_path), url], check=True, timeout=1800)
            count = ingest_osm_trees(pbf_path, conn_string)
            log.info("Refreshed %s OSM trees for %s", count, state)
        except Exception as exc:
            log.error("OSM tree refresh failed for %s: %s", state, exc)
            raise self.retry(exc=exc, countdown=3600)

