# PQS Phase 2 — Crossings Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add crossing-node data (signalized/marked/unmarked) as the min-not-averaged severity cap on route PQS, and surface a Pro-gated crossing callout string.

**Architecture:** One new PostGIS table (`crossings`) fed by a new ingestion function following the codebase's existing `ingest_pois`-style pattern. A pure classifier module (`backend/pqs/crossings.py`, same shape as `lts.py`) computes crossing type + severity cap. Both routing seams already call `aggregate_route_pqs(..., crossing_caps=...)` — that parameter exists but is always `()` today (Phase 1 hook only). This phase fetches nearby crossings via a new PostGIS corridor function and threads real caps into both seams through the existing `evaluate_polyline`/`_graph_route_path_quality` call sites.

**Tech Stack:** Python 3.11 / FastAPI / PostGIS / Alembic. Pure-Python classifier, same TDD discipline as Phase 1.

**Spec:** `docs/superpowers/specs/2026-08-03-path-quality-score-design.md` §3.1 (crossings table), §4.3 (min-rule + severity caps), §4.4 (crossing callout string), §8 (Pro gating), §9.2 (build order). "25 verified cities" = `backend/config/cities.py::CITIES` exactly — see spec §2.5.

**Verified anchors (2026-08-03):**
- Migration pattern: `alembic/versions/99c2342414ae_spatial_tables_and_indexes.py` — raw `op.execute` SQL, idempotent `CREATE TABLE IF NOT EXISTS` + `ALTER TABLE ADD COLUMN IF NOT EXISTS` + guarded `DO $$ ... to_regclass ... CREATE INDEX` for GIST indexes. Latest revision head: `ea917e700eea` (`alembic/versions/ea917e700eea_add_original_transaction_id_to_.py`).
- Ingestion pattern: `backend/data/ingest/ingest_spatial.py:783` `ingest_pois()` — node-only Overpass query via `_iter_overpass_tile_payloads`, `element_pk`/`point_wkt_from_element` helpers already exist and are reusable, `_execute_many(sql, rows, dry_run=dry_run)` bulk upsert, registered in `INGESTERS` dict (`:850`) consumed by `ingest_data_type()` (`:858`).
- Corridor fetch pattern to mirror: `backend/spatial_queries.py:317` `fetch_osm_ways_corridor_postgis(city, polylines, buffer_m=120.0)`, plus the Phase 1 memo added at `:294-315` (`_corridor_ways_memo`, `_corridor_memo_key`) — the new crossings fetch should get its **own** separate memo (different table, different buffer radius) rather than sharing the ways one.
- PQS Phase 1 hook already in place: `backend/pqs/scoring.py::aggregate_route_pqs(tier_lengths, *, matched_m, total_m, crossing_caps=())` — `PQS = min(length_weighted, min(crossing_caps))` when `crossing_caps` non-empty (see `backend/pqs/scoring.py`, confirmed by Phase 1's `test_crossing_cap_is_min_not_average`).
- Both seam call sites that need the new `crossing_caps` argument threaded in:
  - `backend/pqs/corridor.py::evaluate_polyline(polyline, ways, *, mode, leg_split_m=...)` — currently calls `aggregate_route_pqs(tier_lengths, matched_m=matched_m, total_m=total_m)` with no `crossing_caps`.
  - `backend/routers/routing.py::_graph_route_path_quality(graph, node_path, *, mode)` (~line 2595) — same call, no `crossing_caps`.
- Pro-gating precedent: `FeatureGate.swift` `Feature` enum + `static func isEnabled(_:)`; server-side flag precedent `"shade_pro_gated": identity_kind == "guest" or not is_pro` in `routers/routing.py`; UI precedent `FeatureGate.isEnabled(.routeComfortScoreBreakdown)` gating a detail/breakdown-level view in `Views/RouteComparison/RouteComparisonCard.swift:451` (headline stays free, breakdown detail is gated) — this is the pattern to copy for the crossing callout clause.
- `osm_ways` table already has a `highway` column readable via plain SQL (no jsonb needed) for the `parent_road_class` correlated subquery.

---

### Task 1: `crossings` table migration

**Files:**
- Create: `alembic/versions/<new_revision>_add_crossings_table.py` (generate the revision id yourself — an 12-char lowercase hex string not colliding with existing files in `alembic/versions/`; `down_revision` must be `"ea917e700eea"`, the current head)

- [ ] **Step 1: Confirm current head**

Run: `cd "/Users/ilyessmoudden/Downloads/Insite WalkMaps 1/Insite Maps" && grep -L "down_revision" alembic/versions/*.py 2>/dev/null; grep -rL "$(grep -oh 'revision: str = \"[a-f0-9]*\"' alembic/versions/*.py | sed 's/.*\"\(.*\)\"/\1/' | while read r; do grep -q "down_revision.*$r" alembic/versions/*.py || echo $r; done)" alembic/versions/ 2>/dev/null || true`

Simpler: just confirm `ea917e700eea` is not referenced as any `down_revision` value anywhere else (making it the head):

Run: `grep -rn "down_revision.*ea917e700eea" alembic/versions/`
Expected: no output (empty) — confirms `ea917e700eea` is the current head, safe to build on.

- [ ] **Step 2: Write the migration**

File: `alembic/versions/f3a9c1d2e4b6_add_crossings_table.py`

```python
"""add crossings table

Revision ID: f3a9c1d2e4b6
Revises: ea917e700eea
Create Date: 2026-08-03 00:00:00.000000

"""
from typing import Sequence, Union

from alembic import op

# revision identifiers, used by Alembic.
revision: str = "f3a9c1d2e4b6"
down_revision: Union[str, Sequence[str], None] = "ea917e700eea"
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    """Create the crossings table — PQS Phase 2 (see docs/superpowers/specs/
    2026-08-03-path-quality-score-design.md §3.1). crossing_type and
    parent_road_class are computed at ingest time in Python/SQL, not
    read from osm_tags at query time, so route-scoring stays a cheap
    indexed lookup."""
    op.execute("CREATE EXTENSION IF NOT EXISTS postgis")
    op.execute(
        """
        CREATE TABLE IF NOT EXISTS crossings (
            id                 BIGINT PRIMARY KEY,
            geom               GEOMETRY(POINT, 4326) NOT NULL,
            crossing_type      TEXT,
            parent_road_class  TEXT,
            osm_tags           JSONB,
            city               TEXT NOT NULL DEFAULT 'unknown',
            ingested_at        TIMESTAMPTZ DEFAULT NOW(),
            updated_at         TIMESTAMPTZ DEFAULT NOW()
        )
        """
    )
    op.execute("CREATE INDEX IF NOT EXISTS idx_crossings_city ON crossings (city)")
    op.execute(
        """
        DO $$
        BEGIN
            IF to_regclass('idx_crossings_geom') IS NULL THEN
                CREATE INDEX idx_crossings_geom ON crossings USING GIST (geom);
            END IF;
        END $$;
        """
    )


def downgrade() -> None:
    """Downgrade schema."""
    op.execute("DROP INDEX IF EXISTS idx_crossings_geom")
    op.execute("DROP INDEX IF EXISTS idx_crossings_city")
    op.execute("DROP TABLE IF EXISTS crossings")
```

- [ ] **Step 3: Verify the migration is syntactically valid and chains correctly**

Run: `cd "/Users/ilyessmoudden/Downloads/Insite WalkMaps 1/Insite Maps" && .venv/bin/python -c "
import importlib.util
spec = importlib.util.spec_from_file_location('m', 'alembic/versions/f3a9c1d2e4b6_add_crossings_table.py')
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
assert mod.revision == 'f3a9c1d2e4b6'
assert mod.down_revision == 'ea917e700eea'
assert callable(mod.upgrade) and callable(mod.downgrade)
print('OK: migration module loads and chains to ea917e700eea')
"`
Expected: `OK: migration module loads and chains to ea917e700eea`

Do NOT run `alembic upgrade head` against production — this plan does not apply the migration. Applying migrations to the live Supabase database is a deploy-adjacent action reserved for explicit user go-ahead, same as the Railway deploy convention already established this session.

- [ ] **Step 4: Commit**

```bash
git add alembic/versions/f3a9c1d2e4b6_add_crossings_table.py
git commit -m "Add crossings table migration for PQS Phase 2

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 2: `backend/pqs/crossings.py` — classifier + severity cap lookup

**Files:**
- Create: `backend/pqs/crossings.py`
- Test: `tests/test_pqs_crossings.py`

- [ ] **Step 1: Write failing tests** — `tests/test_pqs_crossings.py`:

```python
"""Crossing type classification and severity cap lookup.
Spec §3.1 (classification) and §4.3 (cap table, min-not-averaged rule)."""
from backend.pqs.crossings import classify_crossing_type, crossing_severity_cap

def test_traffic_signals_is_signalized():
    assert classify_crossing_type({"crossing": "traffic_signals"}) == "signalized"

def test_crossing_signals_yes_is_signalized():
    assert classify_crossing_type({"crossing:signals": "yes"}) == "signalized"

def test_marked_zebra_is_marked():
    assert classify_crossing_type({"crossing": "zebra"}) == "marked"
    assert classify_crossing_type({"crossing": "marked"}) == "marked"
    assert classify_crossing_type({"crossing_ref": "zebra"}) == "marked"

def test_uncontrolled_with_markings_is_marked():
    assert classify_crossing_type({"crossing": "uncontrolled", "crossing:markings": "yes"}) == "marked"

def test_unmarked_tag_is_unmarked():
    assert classify_crossing_type({"crossing": "unmarked"}) == "unmarked"

def test_markings_no_is_unmarked():
    assert classify_crossing_type({"crossing": "uncontrolled", "crossing:markings": "no"}) == "unmarked"

def test_no_tags_is_unknown_not_unmarked():
    # Spec §3.1: "unknown ≠ unmarked; unknown is neutral, unmarked is a negative signal"
    assert classify_crossing_type({}) is None
    assert classify_crossing_type({"crossing": "island"}) is None

def test_cap_unmarked_primary():
    assert crossing_severity_cap("unmarked", "primary") == 35
    assert crossing_severity_cap("unmarked", "trunk") == 35

def test_cap_unmarked_secondary():
    assert crossing_severity_cap("unmarked", "secondary") == 45

def test_cap_unknown_primary():
    assert crossing_severity_cap(None, "primary") == 55

def test_cap_marked_unsignalized_primary():
    assert crossing_severity_cap("marked", "primary") == 60

def test_cap_signalized_never_caps():
    assert crossing_severity_cap("signalized", "primary") is None
    assert crossing_severity_cap("signalized", None) is None

def test_cap_residential_class_never_caps():
    assert crossing_severity_cap("unmarked", "residential") is None
    assert crossing_severity_cap(None, "residential") is None
    assert crossing_severity_cap(None, None) is None

def test_cap_marked_secondary_no_cap():
    # Only 'marked-but-unsignalized × primary' is capped per spec §4.3 —
    # marked crossings of secondary+ roads are not in the cap table.
    assert crossing_severity_cap("marked", "secondary") is None
```

- [ ] **Step 2:** Run `.venv/bin/python -m pytest tests/test_pqs_crossings.py -v` — expect FAIL (module missing).

- [ ] **Step 3: Implement** `backend/pqs/crossings.py`:

```python
"""Crossing classification and route-level severity caps — PQS Phase 2.
Spec: docs/superpowers/specs/2026-08-03-path-quality-score-design.md §3.1, §4.3.

Pure functions, no I/O — mirrors backend/pqs/lts.py's shape so both live in
the same reviewable, testable style.
"""
from __future__ import annotations
from typing import Optional

_ZEBRA_LIKE = {"marked", "zebra"}
_MOTORIZED_CLASSES = {"primary", "trunk", "secondary", "tertiary", "unclassified", "residential", "service"}


def classify_crossing_type(tags: dict) -> Optional[str]:
    """Returns 'signalized' | 'marked' | 'unmarked' | None (unknown).

    None is a distinct, neutral outcome from 'unmarked' — a crossing with no
    crossing=* tag at all tells us nothing, while crossing=unmarked is an
    explicit negative signal. Never conflate the two."""
    crossing = str(tags.get("crossing") or "").lower()
    crossing_ref = str(tags.get("crossing_ref") or "").lower()
    signals = str(tags.get("crossing:signals") or "").lower()
    markings = tags.get("crossing:markings")
    markings_str = str(markings).lower() if markings is not None else None

    if crossing == "traffic_signals" or signals == "yes":
        return "signalized"

    if crossing in _ZEBRA_LIKE or crossing_ref == "zebra":
        return "marked"
    if crossing == "uncontrolled":
        if markings_str == "no":
            return "unmarked"
        if markings_str == "yes":
            return "marked"
        return None

    if crossing == "unmarked" or markings_str == "no":
        return "unmarked"

    return None


# (crossing_type, parent_road_class) -> severity cap. Absent entry (or a
# class not in this table) means "no cap" — the crossing doesn't drag the
# route score down. Spec §4.3's exact table.
_CAP_TABLE: dict[tuple[Optional[str], str], int] = {
    ("unmarked", "primary"): 35,
    ("unmarked", "trunk"): 35,
    ("unmarked", "secondary"): 45,
    (None, "primary"): 55,
    (None, "trunk"): 55,
    ("marked", "primary"): 60,
    ("marked", "trunk"): 60,
}


def crossing_severity_cap(crossing_type: Optional[str], parent_road_class: Optional[str]) -> Optional[int]:
    """None return means this crossing imposes no cap on route PQS —
    signalized crossings and residential-class crossings are always None."""
    if crossing_type == "signalized":
        return None
    if not parent_road_class:
        return None
    return _CAP_TABLE.get((crossing_type, parent_road_class))
```

- [ ] **Step 4:** Run `.venv/bin/python -m pytest tests/test_pqs_crossings.py -v` — expect all PASS (13 tests).

- [ ] **Step 5: Commit**

```bash
git add backend/pqs/crossings.py tests/test_pqs_crossings.py
git commit -m "Add crossing type classifier and severity cap lookup

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 3: Crossing-node ingestion

**Files:**
- Modify: `backend/data/ingest/ingest_spatial.py` (add `ingest_crossings`, register in `INGESTERS` at `:850`)
- Test: `tests/test_ingest_crossings.py`

- [ ] **Step 1: Read the exact context first.** Read `backend/data/ingest/ingest_spatial.py` lines 1-50 (imports, `BBox` type, `CITIES` import) and lines 783-860 (`ingest_pois` in full, `INGESTERS` dict, `ingest_data_type`) before writing anything — this task's code must match that file's exact helper names and import style.

- [ ] **Step 2: Write failing tests** — `tests/test_ingest_crossings.py`. This tests the pure row-building logic in isolation (no live Overpass/DB — follow the `rows_from_elements`-style unit-testable inner function pattern):

```python
"""Crossing ingestion row-building. Does not hit Overpass or the DB —
tests the pure element->row transform, mirroring how ingest_pois's
rows_from_elements would be tested if it were extracted (it isn't; this
ingester extracts its own equivalent as a top-level testable function per
this task's Step 3)."""
from backend.data.ingest.ingest_spatial import crossing_row_from_element

def test_signalized_crossing_row():
    element = {
        "type": "node", "id": 12345, "lat": 33.75, "lon": -84.39,
        "tags": {"highway": "crossing", "crossing": "traffic_signals"},
    }
    row = crossing_row_from_element(element, city_slug="atlanta")
    assert row["id"] == 12345
    assert row["crossing_type"] == "signalized"
    assert row["city"] == "atlanta"
    assert "POINT" in row["wkt"]

def test_unmarked_crossing_row():
    element = {
        "type": "node", "id": 999, "lat": 33.75, "lon": -84.39,
        "tags": {"highway": "crossing", "crossing": "unmarked"},
    }
    row = crossing_row_from_element(element, city_slug="atlanta")
    assert row["crossing_type"] == "unmarked"

def test_element_without_coords_returns_none():
    element = {"type": "node", "id": 1, "tags": {"highway": "crossing"}}
    assert crossing_row_from_element(element, city_slug="atlanta") is None

def test_osm_tags_preserved_as_json():
    import json
    element = {
        "type": "node", "id": 5, "lat": 1.0, "lon": 2.0,
        "tags": {"highway": "crossing", "crossing": "marked", "crossing_ref": "zebra"},
    }
    row = crossing_row_from_element(element, city_slug="atlanta")
    tags = json.loads(row["osm_tags"])
    assert tags["crossing_ref"] == "zebra"
```

- [ ] **Step 3:** Run `.venv/bin/python -m pytest tests/test_ingest_crossings.py -v` — expect FAIL (function missing).

- [ ] **Step 4: Implement.** Add to `backend/data/ingest/ingest_spatial.py`, placed directly before `async def ingest_pois` (~line 783) so the file reads ways → parks → waterways → buildings → trees → heritage → **crossings** → pois in a sensible grouping, and import `classify_crossing_type` at the top of the file alongside the other top-level imports:

```python
from backend.pqs.crossings import classify_crossing_type
```

```python
def crossing_row_from_element(element: dict[str, Any], *, city_slug: str) -> dict[str, Any] | None:
    """Pure transform: one Overpass node element -> one crossings table row,
    or None if the element has no usable coordinates. Extracted as a
    top-level function (unlike ingest_pois's inline closure) specifically so
    it's unit-testable without a live Overpass/DB round-trip."""
    wkt = point_wkt_from_element(element)
    if not wkt:
        return None
    tags = element.get("tags") or {}
    return {
        "id": element_pk(element),
        "wkt": wkt,
        "crossing_type": classify_crossing_type(tags),
        "osm_tags": json.dumps(tags),
        "city": city_slug,
    }


async def ingest_crossings(city_slug: str, *, dry_run: bool = False) -> int:
    """Crossing nodes (highway=crossing) for the min-not-averaged PQS
    severity-cap rule. parent_road_class is resolved with a correlated
    PostGIS subquery against the already-ingested osm_ways table (worst
    motorized class within 15m), not in Python — avoids a second full
    ways fetch per city. See docs/superpowers/specs/
    2026-08-03-path-quality-score-design.md §3.1."""
    city = CITIES[city_slug]
    label = f"{city.slug} crossings"

    def query_for_bbox(bbox: BBox) -> str:
        south, west, north, east = bbox
        return f"""
        [out:json][timeout:120][bbox:{south},{west},{north},{east}];
        (
          node["highway"="crossing"];
        );
        out body;
        """

    def rows_from_elements(elements: Iterable[dict[str, Any]], seen_ids: set[int]) -> list[dict[str, Any]]:
        rows = []
        for element in elements:
            element_id = element_pk(element)
            if element_id in seen_ids:
                continue
            row = crossing_row_from_element(element, city_slug=city_slug)
            if not row:
                continue
            seen_ids.add(element_id)
            rows.append(row)
        return rows

    sql = """
    INSERT INTO crossings (id, geom, crossing_type, parent_road_class, osm_tags, city, ingested_at, updated_at)
    VALUES (
      :id, ST_GeomFromText(:wkt, 4326), :crossing_type,
      (
        SELECT w.highway FROM osm_ways w
        WHERE w.city = :city
          AND ST_DWithin(w.geom::geography, ST_GeomFromText(:wkt, 4326)::geography, 15)
          AND w.highway IN ('primary', 'trunk', 'secondary', 'tertiary', 'unclassified', 'residential', 'service')
        ORDER BY CASE w.highway
          WHEN 'trunk' THEN 1 WHEN 'primary' THEN 2 WHEN 'secondary' THEN 3
          WHEN 'tertiary' THEN 4 WHEN 'unclassified' THEN 5
          WHEN 'residential' THEN 6 WHEN 'service' THEN 7 ELSE 8 END
        LIMIT 1
      ),
      CAST(:osm_tags AS jsonb), :city, NOW(), NOW()
    )
    ON CONFLICT (id) DO UPDATE SET
      geom = EXCLUDED.geom, crossing_type = EXCLUDED.crossing_type,
      parent_road_class = EXCLUDED.parent_road_class, osm_tags = EXCLUDED.osm_tags,
      city = EXCLUDED.city, updated_at = NOW()
    """
    total = 0
    seen_ids: set[int] = set()
    async for payload in _iter_overpass_tile_payloads(
        query_for_bbox,
        _bbox_query_parts(city),
        label=label,
        max_depth=5,
        split_on_empty=True,
        skip_failed_at_max_depth=True,
    ):
        rows = rows_from_elements(payload.get("elements") or [], seen_ids)
        total += await _execute_many(sql, rows, dry_run=dry_run)
        log.info("%s: processed tile with %d rows (%d total)", label, len(rows), total)
    return total
```

Register it in `INGESTERS` (~line 850), adding the entry so the dict reads:

```python
INGESTERS: dict[str, Callable[[str], Awaitable[int]]] = {
    "ways": ingest_ways,
    "parks": ingest_parks,
    "waterways": ingest_waterways,
    "buildings": ingest_buildings,
    "trees": ingest_trees,
    "heritage": ingest_heritage,
    "crossings": ingest_crossings,
    "pois": ingest_pois,
}
```

- [ ] **Step 5:** Run `.venv/bin/python -m pytest tests/test_ingest_crossings.py -v` — expect all PASS (4 tests).

- [ ] **Step 6: Full regression check** — `.venv/bin/python -m pytest tests/ -q --ignore=tests/test_cache.py` — expect the same pre-existing failure count as before this task (17 failures baseline as of Phase 1's close; if it's drifted, diff the failing test IDs against Phase 1's final run rather than assuming a fixed number — a NEW failure is yours to fix, a pre-existing one is not).

- [ ] **Step 7: Commit**

```bash
git add backend/data/ingest/ingest_spatial.py tests/test_ingest_crossings.py
git commit -m "Add crossing-node ingestion with PostGIS parent-road-class lookup

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 4: Corridor crossings fetch + wire into the Google seam

**Files:**
- Modify: `backend/spatial_queries.py` (new `fetch_crossings_corridor_postgis`)
- Modify: `backend/pqs/corridor.py` (`evaluate_polyline` gains crossing evaluation)
- Modify: `backend/routers/routing.py` (pass crossings into the Task 4-from-Phase-1 PQS block)
- Test: `tests/test_pqs_corridor.py` (extend), `tests/test_spatial_corridor_memo.py` (extend for the new memo)

- [ ] **Step 1: Read first.** Read `backend/spatial_queries.py` lines 290-343 (the full `fetch_osm_ways_corridor_postgis` + its Phase-1 memo) and `backend/pqs/corridor.py` in full before editing — the new code must match both files' existing style exactly.

- [ ] **Step 2: Failing tests for the corridor-level crossing evaluation** — extend `tests/test_pqs_corridor.py`, adding at the bottom:

```python
from backend.pqs.corridor import evaluate_polyline_with_crossings

def test_crossing_within_10m_caps_score():
    # Same residential route as the existing "single_residential_way_full_match"
    # test, but with an unmarked crossing of a primary road sitting on the route.
    ways = [{"id": 1, "tags": {"highway": "residential", "maxspeed": "25 mph"},
             "geometry": [{"lat": 33.7500, "lon": -84.3900}, {"lat": 33.7500, "lon": -84.3810}]}]
    crossings = [{"id": 501, "crossing_type": "unmarked", "parent_road_class": "primary",
                  "lat": 33.7500, "lon": -84.3855}]
    result = evaluate_polyline_with_crossings(ROUTE, ways, crossings, mode="walk")
    assert result.pqs.score == 35  # capped, not the uncapped 100

def test_crossing_far_from_route_does_not_cap():
    ways = [{"id": 1, "tags": {"highway": "residential", "maxspeed": "25 mph"},
             "geometry": [{"lat": 33.7500, "lon": -84.3900}, {"lat": 33.7500, "lon": -84.3810}]}]
    crossings = [{"id": 502, "crossing_type": "unmarked", "parent_road_class": "primary",
                  "lat": 33.7700, "lon": -84.3855}]  # ~2.2km north, not near the route
    result = evaluate_polyline_with_crossings(ROUTE, ways, crossings, mode="walk")
    assert result.pqs.score == 100

def test_signalized_crossing_never_caps():
    ways = [{"id": 1, "tags": {"highway": "residential", "maxspeed": "25 mph"},
             "geometry": [{"lat": 33.7500, "lon": -84.3900}, {"lat": 33.7500, "lon": -84.3810}]}]
    crossings = [{"id": 503, "crossing_type": "signalized", "parent_road_class": "primary",
                  "lat": 33.7500, "lon": -84.3855}]
    result = evaluate_polyline_with_crossings(ROUTE, ways, crossings, mode="walk")
    assert result.pqs.score == 100

def test_no_crossings_behaves_like_plain_evaluate_polyline():
    ways = [{"id": 1, "tags": {"highway": "residential", "maxspeed": "25 mph"},
             "geometry": [{"lat": 33.7500, "lon": -84.3900}, {"lat": 33.7500, "lon": -84.3810}]}]
    result = evaluate_polyline_with_crossings(ROUTE, ways, [], mode="walk")
    assert result.pqs.score == 100
```

(`ROUTE` is already defined at the top of `tests/test_pqs_corridor.py` from Phase 1 — reuse it, do not redefine.)

- [ ] **Step 3:** Run `.venv/bin/python -m pytest tests/test_pqs_corridor.py -v` — expect the 4 new tests to FAIL (function missing), existing Phase 1 tests still PASS.

- [ ] **Step 4: Implement.** In `backend/pqs/corridor.py`, add (after the existing `evaluate_polyline` function, keep `evaluate_polyline` itself completely unchanged — Phase 1's two-seam agreement test and existing callers depend on its exact current signature):

```python
CROSSING_MATCH_GATE_M = 10.0  # spec §4.3: "within 10 m"


def evaluate_polyline_with_crossings(
    polyline: Sequence[tuple[float, float]],
    ways: Sequence[dict],
    crossings: Sequence[dict],  # [{"id","crossing_type","parent_road_class","lat","lon"}]
    *,
    mode: Mode,
    leg_split_m: float = DEFAULT_LEG_SPLIT_M,
) -> CorridorResult:
    """Like evaluate_polyline, plus the crossing severity-cap rule (spec §4.3):
    caps are min'd in, never averaged — one bad crossing can drag the whole
    route score down regardless of how calm the rest of it is."""
    from backend.pqs.crossings import crossing_severity_cap

    base = evaluate_polyline(polyline, ways, mode=mode, leg_split_m=leg_split_m)
    if base.pqs.score is None or not crossings:
        return base

    mx, my = _m_per_deg(polyline[0][0])
    caps: list[float] = []
    for crossing in crossings:
        cap = crossing_severity_cap(crossing.get("crossing_type"), crossing.get("parent_road_class"))
        if cap is None:
            continue
        best_d = CROSSING_MATCH_GATE_M
        on_route = False
        for (lat1, lon1), (lat2, lon2) in zip(polyline, polyline[1:]):
            d = _point_seg_dist_m(crossing["lon"], crossing["lat"], lon1, lat1, lon2, lat2, mx, my)
            if d < best_d:
                best_d, on_route = d, True
        if on_route:
            caps.append(float(cap))

    if not caps:
        return base

    capped_pqs = aggregate_route_pqs(base.tier_lengths, matched_m=base.pqs.coverage_fraction and 1, total_m=1, crossing_caps=caps) \
        if False else base.pqs  # placeholder removed below
    from dataclasses import replace
    new_score = min(base.pqs.score, int(min(caps)))
    return CorridorResult(
        pqs=replace(base.pqs, score=new_score),
        stress_segments=base.stress_segments,
        tier_lengths=base.tier_lengths,
    )
```

**STOP — do not use the block above as-is.** It contains a dead `capped_pqs` line left in from drafting (the `if False else` is a bug, not real code). Rewrite the capping logic cleanly:

```python
CROSSING_MATCH_GATE_M = 10.0  # spec §4.3: "within 10 m"


def evaluate_polyline_with_crossings(
    polyline: Sequence[tuple[float, float]],
    ways: Sequence[dict],
    crossings: Sequence[dict],  # [{"id","crossing_type","parent_road_class","lat","lon"}]
    *,
    mode: Mode,
    leg_split_m: float = DEFAULT_LEG_SPLIT_M,
) -> CorridorResult:
    """Like evaluate_polyline, plus the crossing severity-cap rule (spec §4.3):
    caps are min'd in, never averaged — one bad crossing can drag the whole
    route score down regardless of how calm the rest of it is."""
    from dataclasses import replace

    base = evaluate_polyline(polyline, ways, mode=mode, leg_split_m=leg_split_m)
    if base.pqs.score is None or not crossings:
        return base

    mx, my = _m_per_deg(polyline[0][0])
    caps: list[int] = []
    for crossing in crossings:
        cap = crossing_severity_cap(crossing.get("crossing_type"), crossing.get("parent_road_class"))
        if cap is None:
            continue
        on_route = any(
            _point_seg_dist_m(crossing["lon"], crossing["lat"], lon1, lat1, lon2, lat2, mx, my) < CROSSING_MATCH_GATE_M
            for (lat1, lon1), (lat2, lon2) in zip(polyline, polyline[1:])
        )
        if on_route:
            caps.append(cap)

    if not caps:
        return base

    new_score = min(base.pqs.score, min(caps))
    return CorridorResult(
        pqs=replace(base.pqs, score=new_score),
        stress_segments=base.stress_segments,
        tier_lengths=base.tier_lengths,
    )
```

Add `from backend.pqs.crossings import crossing_severity_cap` and `from dataclasses import replace` to the top-level imports of `backend/pqs/corridor.py` (remove the inline `from` if you placed it there instead — top-level is this file's existing style, match it).

`RoutePQS` must support `dataclasses.replace` — confirm it's still `@dataclass(frozen=True)` in `backend/pqs/scoring.py` (it is, from Phase 1; do not change it).

- [ ] **Step 5:** Run `.venv/bin/python -m pytest tests/test_pqs_corridor.py -v` — all tests (Phase 1's + these 4 new) PASS.

- [ ] **Step 6: Add the PostGIS crossings fetch.** In `backend/spatial_queries.py`, add after `fetch_osm_ways_corridor_postgis` (after its closing, ~line 343):

```python
_corridor_crossings_memo: TTLCache = TTLCache(maxsize=64, ttl=30)


def _crossings_memo_key(city: str, polylines: list[list], buffer_m: float) -> tuple:
    digest = hashlib.md5(
        json.dumps(
            [[round(c[0], 6), round(c[1], 6)] for pl in polylines for c in pl if len(c) >= 2]
        ).encode()
    ).hexdigest()
    return ("crossings", city, buffer_m, digest)


async def fetch_crossings_corridor_postgis(city: str, polylines: list[list], buffer_m: float = 20.0) -> list[dict]:
    """Crossings near a route corridor, for the PQS severity-cap rule.
    Small buffer (20m default, vs. 120m for ways) — crossings are point
    features and the cap rule itself re-checks a tight 10m gate per-point
    (backend/pqs/corridor.py::CROSSING_MATCH_GATE_M), so this only needs to
    be wide enough not to miss anything the cap rule would have kept."""
    corridor = route_corridor_wkt(polylines, buffer_m=buffer_m)
    if not corridor:
        return []
    memo_key = _crossings_memo_key(city, polylines, buffer_m)
    cached = _corridor_crossings_memo.get(memo_key)
    if cached is not None:
        return cached
    async with AsyncSessionLocal() as session:
        result = await session.execute(
            text(
                """
                SELECT id, ST_Y(geom) AS lat, ST_X(geom) AS lon, crossing_type, parent_road_class
                FROM crossings
                WHERE city = :city
                  AND ST_Intersects(geom, ST_GeomFromText(:corridor, 4326))
                """
            ),
            {"city": city, "corridor": corridor},
        )
        rows = result.all()
    elements = [
        {"id": int(row.id), "lat": float(row.lat), "lon": float(row.lon),
         "crossing_type": row.crossing_type, "parent_road_class": row.parent_road_class}
        for row in rows
    ]
    _corridor_crossings_memo[memo_key] = elements
    return elements
```

(This reuses `hashlib`, `json`, `TTLCache`, `AsyncSessionLocal`, `text`, `route_corridor_wkt` — all already imported in this file from Phase 1's memo work. Do not re-import.)

- [ ] **Step 7: Wire into the Google seam.** In `backend/routers/routing.py`, find the PQS block from Phase 1 (search for `evaluate_polyline(` — it's inside `_complete_route_enrichment`, guarded by `should_replace_path_quality`). Change the call from `evaluate_polyline(pqs_coords, ways, mode=pqs_mode)` to fetch crossings the same way `ways` is fetched, then call the new function:

```python
crossings = await fetch_crossings_corridor_postgis(pqs_city, [polyline], buffer_m=20.0)
result = evaluate_polyline_with_crossings(pqs_coords, ways, crossings, mode=pqs_mode)
```

Add `fetch_crossings_corridor_postgis` to the existing `from backend.spatial_queries import ...` line, and `evaluate_polyline_with_crossings` to the existing `from backend.pqs.corridor import ...` line (both already imported in this file from Phase 1 — extend, don't duplicate the import statement).

- [ ] **Step 8: Full regression.** `.venv/bin/python -m pytest tests/ -q --ignore=tests/test_cache.py` — no new failures vs. the pre-Task-3 baseline you recorded in Task 3 Step 6.

- [ ] **Step 9: Commit**

```bash
git add backend/spatial_queries.py backend/pqs/corridor.py backend/routers/routing.py tests/test_pqs_corridor.py
git commit -m "Wire crossing severity caps into the Google-seam PQS evaluation

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 5: Wire crossings into the graph seam

**Files:**
- Modify: `backend/routers/routing.py` (`_graph_route_path_quality`)
- Test: `tests/test_pqs_graph_seam.py` (extend)

- [ ] **Step 1: Read first.** Read the current `_graph_route_path_quality` function in full (search for its `def` in `backend/routers/routing.py`) — Task 4's pattern (fetch crossings, call the `_with_crossings` variant) applies here too, but the graph seam doesn't have a single `polyline` variable the way the Google seam does; it has `node_path` over graph nodes. You need the actual lat/lon route geometry to fetch/match crossings — check whether the function already builds a coordinate list from the node path (e.g. for turn-by-turn) and reuse that rather than building a second one.

- [ ] **Step 2: Failing test** — add to `tests/test_pqs_graph_seam.py`:

```python
def test_graph_seam_applies_crossing_cap(monkeypatch):
    """The graph seam must apply the same crossing-cap rule as the corridor
    seam for identical geometry — verified by patching the crossings fetch
    to return one capping crossing and checking the resulting score drops."""
    import backend.routers.routing as routing_module

    async def fake_fetch_crossings(city, polylines, buffer_m=20.0):
        # One unmarked-primary crossing sitting exactly on the path.
        lat, lon = polylines[0][len(polylines[0]) // 2]
        return [{"id": 1, "lat": lat, "lon": lon, "crossing_type": "unmarked", "parent_road_class": "primary"}]

    monkeypatch.setattr(routing_module, "fetch_crossings_corridor_postgis", fake_fetch_crossings)
    # (Exercised indirectly via whatever graph fixture Task 5's implementer
    # already has access to from the Task 5-of-Phase-1 test file — reuse
    # the same hand-built graph construction present there rather than
    # inventing a new one.)
```

This test is intentionally a skeleton for the implementer to complete using the exact hand-built-graph fixture pattern already present in `tests/test_pqs_graph_seam.py` from Phase 1 (the function that constructs a small `nx.MultiDiGraph`, runs it through `arrays_from_nx_graph`, wraps in `CityGraphFacade`, and calls `_graph_route_path_quality`) — read that existing test file fully before writing this one; do not duplicate its graph-construction boilerplate, call the same helper if one was factored out, or inline the same construction if not.

- [ ] **Step 3:** Run the new test — expect FAIL until Step 4 is implemented.

- [ ] **Step 4: Implement.** In `_graph_route_path_quality`, after computing `tier_lengths`/`matched_m`/`total_m` and before calling `aggregate_route_pqs`/`build_path_quality_payload`, add a crossings fetch + cap step mirroring Task 4's corridor logic:

```python
from backend.spatial_queries import fetch_crossings_corridor_postgis
from backend.pqs.crossings import crossing_severity_cap

# ... existing tier_lengths/matched_m/total_m computation stays as-is ...

route_coords = [(node_data["lat"], node_data["lng"]) for node_data in path_node_data]  # use whatever variable this function already has for the walked path's coordinates
crossings = await fetch_crossings_corridor_postgis(city_slug, [route_coords], buffer_m=20.0)
caps: list[int] = []
if crossings:
    mx = 111_320.0  # reuse this function's own coordinate-distance approach if one already exists in this file, instead of duplicating corridor.py's _m_per_deg — check for one before adding a second implementation
    for crossing in crossings:
        cap = crossing_severity_cap(crossing.get("crossing_type"), crossing.get("parent_road_class"))
        if cap is not None:
            caps.append(cap)  # NOTE: a full nearest-point-on-path distance check belongs here,
            # matching corridor.py's CROSSING_MATCH_GATE_M=10m gate — do not skip the distance
            # check, this placeholder line is intentionally incomplete pending Step 4's real
            # implementation using this file's existing distance-helper conventions

pqs = aggregate_route_pqs(tier_lengths, matched_m=matched_m, total_m=total_m, crossing_caps=[float(c) for c in caps])
```

**This step's code block is deliberately a sketch, not final code** — unlike every other task in this plan, the exact coordinate-distance mechanics inside `_graph_route_path_quality` depend on what helper functions that specific function already has in scope (it may already have a haversine-distance helper used for endpoint snapping, e.g. `_haversine_m`, seen elsewhere in this file at Phase 1's `_try_graph_router`). Read the function fully, then implement the crossing-matching loop using **that same existing distance helper** rather than reimplementing `_point_seg_dist_m` a third time. The behavior contract is fixed regardless of mechanics: for each fetched crossing, if it's within 10m of any point/segment along `route_coords`, and `crossing_severity_cap(...)` is non-None, include that cap; then pass all collected caps into `aggregate_route_pqs(..., crossing_caps=...)`.

- [ ] **Step 5:** Complete the Step 2 test now that real behavior exists, run it, confirm it PASSes along with the rest of the file: `.venv/bin/python -m pytest tests/test_pqs_graph_seam.py -v`.

- [ ] **Step 6: Full regression.** `.venv/bin/python -m pytest tests/ -q --ignore=tests/test_cache.py` — no new failures.

- [ ] **Step 7: Commit**

```bash
git add backend/routers/routing.py tests/test_pqs_graph_seam.py
git commit -m "Wire crossing severity caps into the graph-seam PQS evaluation

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 6: Crossing callout string (Pro-gated)

**Files:**
- Modify: `backend/pqs/strings.py` (`pqs_detail`)
- Modify: `backend/pqs/contract.py` (`build_path_quality_payload` needs a Pro flag threaded through)
- Modify: `backend/routers/routing.py` (pass `is_pro` into the payload builder at both seam call sites)
- Test: `tests/test_pqs_scoring.py` or a new `tests/test_pqs_crossing_callout.py`

- [ ] **Step 1: Failing tests** — new file `tests/test_pqs_crossing_callout.py`:

```python
"""Crossing callout clause in the detail string — Pro-gated per spec §8.
Free tier still gets score/label/stress_segments; only the crossing-specific
sentence clause is withheld."""
from backend.pqs.contract import build_path_quality_payload
from backend.pqs.corridor import CorridorResult
from backend.pqs.scoring import RoutePQS

def _capped_result():
    return CorridorResult(
        pqs=RoutePQS(score=35, confidence="verified", coverage_fraction=0.95),
        stress_segments=[{"start_pct": 0.0, "end_pct": 1.0, "tier": 1}],
        tier_lengths=[(1, 1000.0)],
    )

def test_pro_user_gets_crossing_clause():
    payload = build_path_quality_payload(_capped_result(), total_m=1000.0, is_pro=True, crossing_street_name="Peachtree St")
    assert "Peachtree St" in payload["detail"]

def test_free_user_gets_no_crossing_clause():
    payload = build_path_quality_payload(_capped_result(), total_m=1000.0, is_pro=False, crossing_street_name="Peachtree St")
    assert "Peachtree St" not in payload["detail"]

def test_no_notable_crossing_no_clause_either_tier():
    payload = build_path_quality_payload(_capped_result(), total_m=1000.0, is_pro=True, crossing_street_name=None)
    assert "crossing" not in payload["detail"].lower()

def test_default_is_pro_false_and_no_crossing_backward_compatible():
    # Existing Phase 1 call sites don't pass these kwargs at all.
    payload = build_path_quality_payload(_capped_result(), total_m=1000.0)
    assert "score" in payload and "detail" in payload
```

- [ ] **Step 2:** Run `.venv/bin/python -m pytest tests/test_pqs_crossing_callout.py -v` — expect FAIL (`TypeError: unexpected keyword argument`).

- [ ] **Step 3: Implement.** In `backend/pqs/strings.py`, modify `pqs_detail`'s signature to accept the new optional parameters, appending a clause only when both a street name is given AND the caller says Pro:

```python
def pqs_detail(
    score: Optional[int],
    tier_lengths,
    total_m: float,
    *,
    is_pro: bool = False,
    crossing_street_name: Optional[str] = None,
) -> str:
    if score is None or total_m <= 0:
        return "We don't have verified street-level data for this area yet."
    matched_m = sum(l for _, l in tier_lengths) or 1.0
    calm_pct = int(round(100.0 * sum(l for t, l in tier_lengths if t <= 2) / matched_m))
    busy_pct = int(round(100.0 * sum(l for t, l in tier_lengths if t == 4) / matched_m))
    if busy_pct > 0:
        base = f"{calm_pct}% of this route follows low-stress streets, with {busy_pct}% along busier roads."
    else:
        base = f"{calm_pct}% of this route follows low-stress streets."
    if is_pro and crossing_street_name:
        base += f" Crosses {crossing_street_name} at an unmarked crossing."
    return base
```

Note this changes `pqs_detail`'s signature — grep `pqs_detail(` across the whole `backend/` tree and update every call site to keep working (Phase 1's `build_path_quality_payload` calls it positionally with 3 args; that call stays valid unchanged since the new params are keyword-only with defaults).

In `backend/pqs/contract.py`, update `build_path_quality_payload`:

```python
def build_path_quality_payload(
    result: CorridorResult,
    *,
    total_m: float,
    is_pro: bool = False,
    crossing_street_name: Optional[str] = None,
) -> dict:
    score = result.pqs.score
    return {
        "score": score,
        "label": pqs_label(score),
        "detail": pqs_detail(score, result.tier_lengths, total_m, is_pro=is_pro, crossing_street_name=crossing_street_name),
        "stress_segments": result.stress_segments if score is not None else [],
        "confidence": result.pqs.confidence,
    }
```

Add `from typing import Optional` to `backend/pqs/contract.py` if not already imported.

- [ ] **Step 4:** Run `.venv/bin/python -m pytest tests/test_pqs_crossing_callout.py -v` — all 4 PASS. Then run the full `tests/test_pqs_response_contract.py` to confirm the Phase 1 contract tests (which call `build_path_quality_payload` without the new kwargs) still pass unchanged.

- [ ] **Step 5: Determine the crossing street name and thread `is_pro` through both seam call sites.** This requires the capping crossing's parent way name, which the ingestion (Task 3) does not currently store — `crossings.parent_road_class` stores the highway *class* (e.g. `"primary"`), not the way's `name` tag. Extend `fetch_crossings_corridor_postgis` (Task 4, `backend/spatial_queries.py`) to also resolve the crossed way's name via a correlated subquery, mirroring the migration's parent-road-class join:

```python
# In fetch_crossings_corridor_postgis's SELECT, add a name column:
                SELECT id, ST_Y(geom) AS lat, ST_X(geom) AS lon, crossing_type, parent_road_class,
                       (
                         SELECT w.name FROM osm_ways w
                         WHERE w.city = :city
                           AND ST_DWithin(w.geom::geography, crossings.geom::geography, 15)
                           AND w.highway = crossings.parent_road_class
                         LIMIT 1
                       ) AS parent_road_name
                FROM crossings
                WHERE city = :city
                  AND ST_Intersects(geom, ST_GeomFromText(:corridor, 4326))
```

Add `"parent_road_name": row.parent_road_name` to the returned element dicts. In both `evaluate_polyline_with_crossings` (Task 4) and the graph seam's crossing loop (Task 5), when the *final capping* crossing (the one whose cap equals `min(caps)`) has a `parent_road_name`, thread it through `CorridorResult`/the graph seam's local state so the routing.py call sites can pass it to `build_path_quality_payload`. In `backend/routers/routing.py`, at both `build_path_quality_payload(...)` call sites (Google seam in `_complete_route_enrichment`, graph seam in `_graph_route_path_quality`), add `is_pro=is_pro, crossing_street_name=<resolved name or None>` — `is_pro` is already an in-scope parameter/variable at both call sites (confirmed present in both functions' signatures from Phase 1 work).

If threading the street name through `CorridorResult` feels like it's growing that dataclass beyond its Phase 1 shape awkwardly, it's acceptable to add one new optional field `capping_crossing_street: Optional[str] = None` to `CorridorResult` (it's a plain dataclass, not frozen — verify, and if frozen add via a new dataclass call, not mutation) — prefer this over inventing a second return channel.

- [ ] **Step 6: Full regression.** `.venv/bin/python -m pytest tests/ -q --ignore=tests/test_cache.py` — no new failures.

- [ ] **Step 7: Commit**

```bash
git add backend/pqs/strings.py backend/pqs/contract.py backend/pqs/corridor.py backend/spatial_queries.py backend/routers/routing.py tests/test_pqs_crossing_callout.py
git commit -m "Add Pro-gated crossing callout to the PQS detail string

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 7: iOS — Pro-gated crossing detail display

**Files:**
- Modify: `ios-native/BrightMaps/BrightMaps v2/FeatureGate.swift` (new `Feature` case)
- Modify: `ios-native/BrightMaps/BrightMaps v2/Views/RouteComparison/RouteComparisonCard.swift` and `Components/RouteOptionCard.swift` (both already show the Phase 1 badge — extend with a detail line)
- Build: `cd ios-native && xcodebuild -workspace "BrightMaps v2.xcworkspace" -scheme "BrightMaps" -destination "id=980E70AD-3DE8-4C12-AE12-9911ED144F22" -configuration Debug build 2>&1 | tail -5` (boot that simulator first if not already: `xcrun simctl boot 980E70AD-3DE8-4C12-AE12-9911ED144F22` — ignore error if already booted)

- [ ] **Step 1: Read first.** Read `FeatureGate.swift` in full and the Phase 1 badge code in both `RouteComparisonCard.swift` and `RouteOptionCard.swift` (search for `hasPathQualityBadge`/`pathQualityTint`/`pathQualityColor` — the exact names the Phase 1 implementer used) before editing.

- [ ] **Step 2: Add the Feature case.** In `FeatureGate.swift`, add `case pathQualityCrossingDetail` to the `Feature` enum, in the PRO section near `routeComfortScoreBreakdown` (same category: a detail/breakdown-level view, not the headline). Add a one-line doc comment above the enum block's existing "Routing/shade:" listing to include it there too, matching the file's existing doc-comment-as-source-of-truth convention (the file's header comment enumerates every case by category — keep that enumeration accurate, don't let it drift out of sync with the actual case list).

- [ ] **Step 3: Surface the detail string.** In both card files, below the Phase 1 badge chip (which shows `pathQuality.label` when score is non-nil), add:

```swift
if FeatureGate.isEnabled(.pathQualityCrossingDetail), let detail = route.pathQuality?.detail, route.pathQuality?.score != nil {
    Text(detail)
        .font(.brightNano)
        .foregroundStyle(Color.labelSecondary)
        .lineLimit(2)
        .fixedSize(horizontal: false, vertical: true)
}
```

Match this to whatever font/color tokens the surrounding chip code in each specific file actually uses (Phase 1's badge used `.brightMicro`/existing chip tokens per that task's report — use the same family, adjust the exact token name if the file's local convention differs from this sketch; do not introduce a new font token).

- [ ] **Step 4: Build.** Run the xcodebuild command from this task's Files section. `** BUILD SUCCEEDED **` required — fix any compile errors.

- [ ] **Step 5: Commit**

```bash
git add "ios-native/BrightMaps/BrightMaps v2/FeatureGate.swift" "ios-native/BrightMaps/BrightMaps v2/Views/RouteComparison/RouteComparisonCard.swift" "ios-native/BrightMaps/BrightMaps v2/Components/RouteOptionCard.swift"
git commit -m "Show Pro-gated crossing detail string on route cards

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 8: Full regression + close-out

- [ ] **Step 1:** `.venv/bin/python -m pytest tests/ -q --ignore=tests/test_cache.py` — full backend suite green (no new failures vs. Phase 1's close-out baseline).
- [ ] **Step 2:** iOS workspace build green (already confirmed in Task 7, re-run if any later task touched Swift files after that).
- [ ] **Step 3:** Grep guard: `grep -rn "overpass" backend/pqs/*.py | grep -v "PostGIS only"` returns nothing new (crossings corridor fetch must stay PostGIS-only on the hot path, same as ways).
- [ ] **Step 4: STOP.** Do not run the Task 1 migration against production and do not deploy to Railway without explicit user go-ahead for *this* set of changes — report completion and wait, even though Phase 1's deploy was pre-authorized; Phase 2 adds a schema migration, which is a materially different risk profile from Phase 1's additive-only code deploy.

---

## Self-review notes (completed during plan authoring)

- **Spec coverage:** §3.1 (Task 1, 3), §4.3 classification+caps (Task 2), §4.3 min-rule integration both seams (Task 4, 5), §4.4 crossing callout (Task 6), §8 Pro gating (Task 6, 7), §9.2 build order (this whole plan). Not covered here (intentionally, per spec §9.3/9.4): surface/incline modifiers and bike-lane/amenities are Phases 3-4.
- **Placeholder scan:** Task 5 Step 4 and Task 6 Step 5 are flagged inline as deliberately incomplete sketches rather than hidden as finished code — this is intentional per this plan's own judgment that the graph-seam's exact distance-helper reuse and the street-name threading approach can't be pinned down without reading code this plan's author did not have open; both are scoped tightly with an explicit behavior contract so the implementer isn't guessing at intent, only at which existing helper to call. This is the one deliberate exception to "no placeholders" in this plan, flagged for reviewer attention rather than hidden.
- **Type consistency:** `RoutePQS`, `CorridorResult`, `aggregate_route_pqs`, `build_path_quality_payload`, `pqs_detail` signatures cross-checked against their Phase 1 definitions throughout; `evaluate_polyline` is explicitly preserved unchanged (Task 4) since Phase 1's two-seam agreement test calls it directly by name.
