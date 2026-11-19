# Shade Engine Time-of-Day Accuracy — Design

## Problem

Shade % is supposed to reflect what a person would actually experience walking
a route at a given time of day. Two things are wrong today:

1. **Nighttime** falls back to a static tree-canopy-only number instead of a
   guaranteed 100% (there's no sun, so there's no shade-related heat/UV
   exposure risk regardless of tree/building coverage).
2. **Morning/evening** doesn't show the shade growth a real low sun angle
   should produce. Root-caused to two separate, real, fixable issues rather
   than a formula bug — the existing sun-angle trig and canopy/building union
   fusion formula are both physically sound:
   - **65.9%** of the 22.3M ingested buildings default to a flat 4.0m height
     (no real `height`/`building:levels` OSM tag), so shadow-length math
     stretches off heights that are frequently far too short.
   - Tree canopy shade has **no hour-of-day sensitivity at all** — only a
     season (day-of-year) factor. Individual OSM trees are modeled as a
     static circle around the trunk rather than a directional shadow that
     shifts with sun angle, and OSM per-tree data (crown radius, height,
     deciduous status) is 90-100% defaulted anyway. The dominant, complete
     signal (NLCD satellite canopy %, 16.3M points, 100% populated) has no
     time-of-day term either.

## Goals

- Night always shows 100% shade, used everywhere shade feeds into the app
  (CPCS scoring, route line coloring, the shade widget, badges) — not just a
  display override.
- Morning/evening shade grows for a real, physically-grounded reason: better
  building height estimates and a directional (not static-circle) tree
  shadow model, not a synthetic "just make it bigger" multiplier.
- No regression to the existing (already correct) sun-angle trig or
  canopy/building union fusion formula.

## Non-Goals

- Rebuilding OSM tree data completeness (sourcing real per-tree species/height
  inventories) — flagged as a separate future enhancement, out of scope here.
- Changing route selection/ranking logic beyond what falls out of shade
  numbers changing.

## Design

### 1. Night = 100%, everywhere

`backend/shade/route_shade.py`'s nighttime branch (`not solar.is_daylight or
solar.elevation_deg <= 0`) currently returns `_with_fallback_tier(fallback_canopy_shade)`.
It changes to return a fixed result: `avg_shade_percent=100.0`, every segment
in the route also at 100%, tagged with a new `shade_source="night"`.

iOS: `ShadeType` (`Models/Route.swift`) gets a new `.night` case — distinct
color (not reusing tree/building/combined) and icon (moon), since "no sun
exposure risk" isn't the same real-world state as "covered by a tree."

### 2. Building height estimation from OSM tags

New `estimate_building_height_m(building_tag: str | None) -> float` in
`backend/data/ingest/ingest_spatial.py`, used only as the last-resort fallback
(real `height` tag first, then `building:levels`, then this):

| `building=` tag | Estimated height |
|---|---|
| house / detached / residential (unspecified) | 6m |
| apartments | 12m |
| commercial / retail / office | 9m |
| industrial / warehouse | 8m |
| garage / shed / carport / roof | 3m |
| skyscraper / tower | 100m |
| church / cathedral | 12m |
| no tag / unrecognized | 6m |

**Backfill**: a one-time migration script updates existing ingested rows.
Since `building` (the raw tag) and `height_m` are both already stored per
row, this is a data-only `UPDATE`, not a re-ingest from OSM. Target: rows
where `height_m = 4.0` exactly (the old flat default's exact value — a real
tag being precisely 4.0m is vanishingly rare, and this matches the measured
14.7M defaulted rows), recomputing `height_m` from the row's own `building`
column via the new estimator. Rows with any other height value (i.e., a real
tag-derived height) are untouched.

### 3. Directional tree shadows

**Discrete OSM trees** (`backend/shade/canopy.py`): today, a tree's shaded
area is a static circle (crown radius, defaulted to 4.5m in ~100% of cases)
around the trunk position — accurate only for a near-overhead midday sun.
Generalize the existing building shadow-projection helper
(`project_shadow` in `building_shadow.py`) to accept a circular footprint
(a `Point.buffer(crown_radius)`) in addition to a building polygon, and use
it for trees: translate the crown circle in the down-sun direction by
`assumed_tree_height_m * shadow_length_multiplier(elevation_deg)`, using a
real height where tagged, else a fixed 10.0m mature street-tree default
(current fallback is a density bucket with no usable meters value, so this
is a genuinely new capability, not a change to an existing number).

**NLCD satellite canopy** (`backend/shade/canopy.py`,
`compute_segment_canopy_shade`): no discrete tree position/height exists in
this layer (it's an areal % grid), so true geometric projection isn't
possible. Apply a bounded scaling factor to `nlcd_shade_fraction`, grounded
in the same `shadow_length_multiplier` curve used everywhere else:
normalize so a mid-elevation sun (~45°) is the 1.0× baseline, growing as
elevation drops, capped at 2.0× so it can't run away. This reflects that the
same real canopy % casts a wider ground shadow at low sun angles, without
claiming to know exactly where each tree sits.

The existing union fusion formula (`fusion.py`, `building + canopy_eff -
building*canopy_eff`) is unchanged — both of its inputs now legitimately
vary with time of day, which is what produces the combined-result growth the
user should see, so the formula itself doesn't need to change.

### Data flow

`compute_route_shade` → per-segment: `compute_segment_building_shade` (now
using estimated heights) and `compute_segment_canopy_shade` (now
elevation-scaled for NLCD, directionally projected for discrete trees) →
`fuse_shade` (unchanged) → `_finalize_shade_result` → nighttime override
applied at the `_compute_tier1_fusion` / `_tier1_fallback` boundary in
`route_shade.py` before any of the above even runs, once `is_daylight` is
false.

### Error handling / edge cases

- Backfill only ever touches rows at exactly the old default value; a
  building genuinely tagged 4.0m is not realistically distinguishable from a
  defaulted one, and this is an acceptable, documented approximation.
- NLCD elevation scaling is clamped so total shade fraction never exceeds
  100% (existing `min(1.0, ...)` clamp pattern, reused).
- Tree shadow projection reuses the same `mult is None` (elevation ≤ 0) short
  circuit already in `shadow_length_multiplier` — a tree casts no shadow at
  night, which is now moot anyway since night is a hard 100% override before
  this code path runs.

## Testing

- Unit tests for `estimate_building_height_m` covering each tag bucket and
  the untagged default.
- Backfill script test: confirms only rows at `height_m = 4.0` are touched,
  confirms `building='house'` rows land on 6m post-backfill, confirms a row
  with a real non-4.0 height is untouched.
- Tree shadow projection test: a segment near a tree shows more shade at a
  low elevation angle than the same segment/tree at a high elevation angle.
- NLCD scaling test: verifies the 1.0× baseline at ~45°, growth below that,
  clamp at 2.0×, and that total fraction never exceeds 1.0.
- Night override test: confirms 100% for every segment and the route
  average when `is_daylight` is false, regardless of what canopy/building
  data would otherwise produce.
- Full existing shade test suite re-run to confirm no regressions to the
  union fusion formula or the Tier 1/Tier 2 fallback routing logic.
