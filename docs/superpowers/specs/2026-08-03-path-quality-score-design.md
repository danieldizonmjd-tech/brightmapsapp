# Path Quality Score (PQS) — 2.0 Design

**Date:** 2026-08-03
**Status:** Approved direction; implementation plan to follow
**Owner:** Ilyess (product), executed via subagent-driven development

## 1. Framing

PQS is a 0–100 route-level score for traffic stress and path quality — a sibling to
the shade/CPCS system, not a replacement and not merged into it. The two stay
separately tunable and separately displayed. A future combined ranking mode weights
them together at route-selection time but never collapses them into one stored number.

Everything follows the established shade pattern:

- Computed entirely server-side. iOS receives score + human strings + per-segment
  tiers for line coloring. Raw OSM tags never reach the client (CLAUDE.md §3.1).
- Honest about coverage: inside the 25 verified cities PQS is full-fidelity; outside
  them it is unavailable and says so plainly (mirrors the shade Tier-1/Tier-2 story).
  **"25 verified cities" means exactly `backend/config/cities.py::CITIES` — see §2.5.**

## 2. Codebase reality this design builds on (verified 2026-08-03)

1. **Two routing seams exist, not one.**
   - *Graph fast path:* `comfort_router_v2` (CSR A* over `pedestrian_graph`) generates
     routes in loaded launch cities. Edge weights already bake surface, sidewalk,
     traffic-adjacency, lighting, shade (`DEFAULT_WEIGHTS` includes `traffic: 0.10`,
     `sidewalk: 0.10`, `surface: 0.10`).
   - *Google fallback path:* `routers/routing.py` requests `alternatives: 3` and
     re-ranks candidates. Corridor scorers (`surface_scorer.py`,
     `traffic_speed_scorer.py`) already snap polylines to PostGIS ways via
     `fetch_osm_ways_corridor_postgis`.
   PQS must produce identical classifications at both seams, so the classifier lives
   in one module consumed by both.

2. **Way-level ingestion is already done.** `osm_ways` stores `highway`, `surface`,
   `maxspeed`, `cycleway`, `lanes`, `traffic_calming`, `smoothness`, `segregated`,
   `lit` as columns **plus the complete raw tag dict in `osm_tags` jsonb** — so
   `sidewalk`, `cycleway:left/right/both`, `crossing`-adjacent tags are recoverable
   for every already-ingested city without re-ingestion. No ways migration needed.

3. **The only new ingestion is crossing nodes.** The Overpass ways query pulls ways
   only; `highway=crossing` nodes are not captured anywhere.

4. **Duplication debt to retire, not extend:** the corridor scorers and the graph
   edge-weight baker each implement their own surface/traffic scoring with different
   thresholds. PQS unifies these behind `backend/pqs/`; the old scorers become thin
   wrappers or are deleted where safe.

5. **There are three unrelated "city list" concepts in this codebase — PQS uses
   exactly one of them.** Confirmed 2026-08-03 while investigating an apparent
   coverage discrepancy (25 vs. a "93 cities" figure seen in a `/api/routes/shaded`
   response) that turned out to be a false alarm:
   - **`backend/config/cities.py::CITIES`** (25 entries) — the *only* list that gates
     PQS. `POSTGIS_CITIES = set(CITIES.keys())` gates the Google seam
     (`postgis_enabled_for_city`); `active_city_for_point()` in `city_coverage.py` is
     built directly from the same `CITIES` dict and gates the graph seam
     (`_try_graph_router`). Both seams' real PQS coverage is this list, full stop.
   - `approved_cities.py::APPROVED_CITY_PROFILES` (~20 cities, several
     international) — a separate shade-certification confidence-scoring pipeline
     (`audit_city`, tiers certified/candidate/limited). Unrelated to PQS.
   - `city_coverage.py::SUPPORTED_CITIES` (93, surfaced as `"launch_goal": "92
     cities"` in the generic `coverage` response block) — general/weather/AQI
     coverage metadata shown even for places with zero PostGIS or graph data.
     Unrelated to PQS.
   - **Trap for later sessions:** every route envelope hardcodes
     `"engine": "comfort_v2"` (`routers/routing.py:906`) regardless of which seam
     actually produced the route — Google-seam routes carry this label too. Do not
     use the `engine` field to infer which seam served a route; check
     `active_city_for_point()` against the request coordinates instead.

## 3. Data model

### 3.1 New table: `crossings` (Alembic migration)

```
crossings
├── id                bigint PK (OSM node id)
├── geom              geometry(Point, 4326), GIST index
├── crossing_type     text: 'signalized' | 'marked' | 'unmarked' | NULL (unknown)
├── parent_road_class text (highway value of the crossed way, worst if several)
├── osm_tags          jsonb (full node tags)
├── city              text
└── ingested_at / updated_at
```

Classification from tags:
- `crossing=traffic_signals` or `crossing:signals=yes` → `signalized`
- `crossing=marked` / `crossing=zebra` / `crossing_ref=zebra` / `crossing=uncontrolled` with `crossing:markings=yes` → `marked`
- `crossing=unmarked` or `crossing:markings=no` → `unmarked`
- anything else → NULL (unknown ≠ unmarked; unknown is neutral, unmarked is a negative signal)

`parent_road_class`: the highest-stress motorized way (`primary > secondary >
tertiary > residential/service`) intersecting within 15 m of the node, computed at
ingest time, NULL if none found.

Ingestion joins the existing per-city ingest pass in `ingest_spatial.py` (same
Overpass retry/tile machinery): `node["highway"="crossing"]` per city bbox.

### 3.2 No ways migration

`incline_pct` is derived at scoring time from the existing elevation data (route
elevation profile on the Google path; baked edge grade on the graph path). Everything
else reads existing columns/jsonb.

### 3.3 Per-field confidence

Confidence is computed per field at classification time, not stored:
- `verified` — explicit OSM tag present
- `partial` — inferred from class defaults (e.g., speed inferred from highway class)
- `unavailable` — null and no defensible inference

A segment with `highway` but no `surface` still yields a full LTS tier (highway is
the primary driver) with `surface` confidence `unavailable` and a neutral surface
modifier — one missing tag never collapses the segment.

## 4. Scoring

### 4.1 Per-segment LTS classifier (`backend/pqs/lts.py`)

Level of Traffic Stress, 1 (calm) → 4 (hostile), simplified Mekuria/Furth mapped to
available tags. Mode-aware (`walk` | `bike`).

Inputs: `highway`, effective cycleway (max of `cycleway`, `cycleway:left`,
`cycleway:right`, `cycleway:both` from jsonb; `track > lane > shared_lane > none`),
parsed `maxspeed` (mph and km/h both handled; absent → inferred from highway class at
`partial` confidence), `lanes`, `traffic_calming`, `sidewalk` (walk mode).

Base tier by highway class, then modifiers:
- **LTS 1:** `footway/path/pedestrian/cycleway/living_street/track`, or
  `residential/service` with speed ≤ 25 mph — or any road with a protected
  `cycleway=track` (bike mode).
- **LTS 2:** `residential/service` above 25 mph; `tertiary` with painted lane (bike)
  or sidewalk present (walk) and speed ≤ 30 mph.
- **LTS 3:** `tertiary` without infra; `secondary` with lane/sidewalk and
  speed ≤ 35 mph.
- **LTS 4:** `primary/trunk` regardless of paint unless `cycleway=track`;
  `secondary` without infra or above 35 mph; anything ≥ 45 mph.
- `traffic_calming` present: improves one tier (min LTS 1) on residential/tertiary.
- Walk mode: `sidewalk=no` on tertiary+ worsens one tier; `sidewalk` present
  improves eligibility as above; cycleway tags ignored except `segregated=yes` paths.

### 4.2 Segment score and modifiers

`segment_score = base(LTS) × surface_mod × incline_mod`, where base: LTS 1 → 100,
2 → 75, 3 → 45, 4 → 15.

- **Surface** (categorical): paved family ×1.0; gravel/compacted ×0.9 walk, ×0.75
  bike; dirt/ground/sand ×0.8 walk, ×0.55 bike; unknown ×1.0 (neutral, `unavailable`
  confidence).
- **Incline** (mode-aware): walk penalty starts at 8% grade, bike at 4%; linear down
  to ×0.6 (walk ≥ 15%, bike ≥ 10%). Grade source: elevation profile (Google path) or
  baked edge grade (graph path).

### 4.3 Route-level PQS

1. `length_weighted = Σ(segment_score × length) / Σ(length)` over matched segments.
2. **Crossing rule (min, never averaged):** for each crossing the route passes within
   10 m, a crossing severity cap:
   - unmarked × primary/trunk → cap 35
   - unmarked × secondary → cap 45
   - unknown × primary/trunk → cap 55
   - marked-but-unsignalized × primary → cap 60
   - signalized or residential-class crossings → no cap
   `PQS = min(length_weighted, worst_cap)`.
3. Coverage guard: if < 60% of route length matched to ways, PQS is reported as
   unavailable (`score: null`, honest string), never a confident number from thin
   data (mirrors the shade timeout-honesty rule).

### 4.4 Human strings (server-side, per CLAUDE.md §3.1)

- Badge label: ≥ 80 "Quiet route" · 55–79 "Mostly calm streets" · 35–54
  "Some busy stretches" · < 35 "Busy roads".
- Detail string composed from dominant factors, e.g. "Mostly quiet streets, one
  unmarked crossing of Peachtree St." Crossing street name comes from the crossed
  way's `name` tag; omit clause when no notable crossing.
- Outside verified cities: label "Street data not verified here", `score: null`.

## 5. Routing integration

### 5.1 Google fallback seam

In the existing candidate-enrichment step (where shade + surface/traffic corridor
scorers already run): one PQS corridor evaluation per candidate using
`fetch_osm_ways_corridor_postgis` (existing function, existing PostGIS-vs-Overpass
gating — Overpass stays cold-path-only per CLAUDE.md §3.6). Produces route PQS +
per-segment `(start_pct, end_pct, lts_tier)` list mapped onto the candidate polyline.
Candidate ranking gains a PQS term next to the existing shade term; weights
config-driven so ranking behavior ships dark and is tunable.

> **Amendment (2026-08-03, Phase 1 execution):** the "existing shade ranking
> term" premise was wrong — the only candidate-ranking expression in
> `routers/routing.py` (`rank_routes` call at :3434) sits in an unreachable
> block after an unconditional `return` at :3101; the live path serves
> candidates in Google/OSRM order with `is_recommended = index == 0`. The
> PQS ranking term is therefore deferred to Phase 3, where the combined
> shade+stress optimization mode introduces a real ranking mechanism. The
> `path_quality` payload attachment shipped in Phase 1 as planned. The
> ~555-line dead block (routing.py:3103–3658) is tracked for separate cleanup.

`surface_scorer.py` / `traffic_speed_scorer.py` corridor duplicates: replaced by
reads of the PQS segment evaluation (kept API-compatible for their existing CPCS
layer consumers — CPCS layer weights unchanged in this project).

### 5.2 Graph seam

`pedestrian_graph` edge baking gains `lts_tier` + `pqs_base` per edge, computed by
the same `backend/pqs/lts.py` classifier from the same tags (extend
`_WALKABLE_TAG_KEYS` with cycleway/lanes/traffic_calming). `comfort_router_v2`
exposes a `stress` preference weight (unifying today's vaguer `traffic` weight) and
its route result reports traversed-edge tiers + route PQS through the same response
shape as the Google path. One response contract, two producers.

### 5.3 Response contract (additive)

```
route.path_quality = {
  "score": 0–100 | null,
  "label": str,                      // badge string
  "detail": str,                     // sentence, may include crossing callout (Pro)
  "stress_segments": [ {start_pct, end_pct, tier: 1–4} ],   // for line coloring
  "confidence": "verified" | "partial" | "unavailable"
}
```

## 6. iOS

- **Line coloring — mode toggle (decided):** "Traffic stress" joins the existing
  route-line mode toggle. Stress mode palette: LTS 1 calm green → 2 soft yellow-green
  → 3 amber → 4 warm red (distinct ramp; shade palette untouched, shade stays the
  default mode and the brand signature). One mode visible at a time; legend swaps
  with mode.
- **Pre-route card:** badge chip from `label` (free). Crossing callout line from
  `detail` (Pro).
- **Share card:** "% low-stress streets" stat chip alongside the shade stat (computed
  server-side into the payload; card renders string only).
- All raw-number formatting stays server-side; iOS renders strings and tiers.

## 7. Amenities (separate system, deliberately)

POI layer only — `amenity=bicycle_parking/bench/drinking_water/toilets` point pulls
into the existing `rest_stops.py`/`infrastructure_service.py` pattern, surfaced as a
Pro map-layer toggle. No scoring linkage to PQS. (Rest stops already exist; this
extends that, it does not build anything new.)

## 8. Tiering (all via FeatureGate)

- **Free:** stress route-line mode + quiet/busy badge.
- **Pro:** crossing-level detail string, surface/incline avoidance preferences
  ("avoid gravel", "avoid steep grades" — feeds candidate ranking and graph weights),
  amenity layer toggle, combined shade+stress optimization mode.

## 9. Build order (4 phases, each shippable)

1. **LTS core + route coloring:** `backend/pqs/` classifier + both-seam integration +
   response contract + iOS stress line mode + badge. No new ingestion.
2. **Crossings:** migration, node ingestion for 25 cities, min-rule caps, crossing
   callout string (Pro).
3. **Surface + incline modifiers** and Pro avoidance preferences.
4. **Bike-lane protection detail + amenities layer.**

## 10. Testing

- Unit: LTS classifier truth table (tag combos × mode), maxspeed parsing (mph/kph/
  zone), crossing classification, cap rule, coverage guard.
- Integration: golden routes in Atlanta (graph seam) and a non-graph city (Google
  seam) asserting the two seams agree on classification for identical ways.
- Regression: CPCS layer outputs unchanged where the old corridor scorers are
  wrapped; existing shade payloads byte-identical.

## 11. Non-goals (v1)

- No stroller/wheelchair profile (surface hard-filter noted for future).
- No merged CPCS+PQS single number.
- No PQS outside verified cities (honest unavailable, like shade).
- No user-reported data.
