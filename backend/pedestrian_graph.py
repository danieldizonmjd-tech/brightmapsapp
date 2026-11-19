"""In-memory pedestrian graph per active city with baked comfort weights.

For configured launch cities, this module:

  1. Fetches all walkable OSM ways inside the city bbox via Overpass (one
     query per city, cached on disk under ``data/osm_graphs/<slug>.json``).
  2. Builds a NetworkX MultiDiGraph: nodes = way endpoints, edges = walkable
     ways (footway / path / pedestrian / residential / service / tertiary /
     secondary / living_street / unclassified / steps / track).
  3. Bakes static comfort weights per edge from OSM tags (surface, lighting,
     sidewalk presence, traffic-adjacency, has_steps).
  4. Hooks for later enrichment:
       - elevation_gain_m (filled by :func:`enrich_elevation`).
       - crime_density_score (filled by :func:`enrich_crime_density`).
       - avg_canopy_pct is the only shade signal baked per edge — a real
         per-hour building-shadow signal was never implemented (the
         previous shade_by_hour field just repeated the same canopy
         percentage 24 times, which cost real memory at city scale for
         zero extra information — removed).

Graphs are loaded lazily per city and kept in process after the first successful
load. PostGIS is used for configured launch-city extracts when enabled.

Cold load: ~30–60s per city (one-time, on backend boot or first request).
"""
from __future__ import annotations

import asyncio
import ctypes
import gc
import json
import logging
import math
import os
import sys
from collections import OrderedDict
from concurrent.futures import ProcessPoolExecutor
from concurrent.futures.process import BrokenProcessPool
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, List, Optional, Tuple

import httpx
import networkx as nx
import numpy as np
from scipy.spatial import cKDTree

from backend.city_coverage import get_active_cities, ActiveCity
from backend.config.settings import postgis_enabled_for_city
from backend.pqs.lts import classify_lts, effective_cycleway, _CYCLE_RANK
from backend.pqs.surface import surface_modifier

# Small-int coding for the PQS bike-lane classification baked per edge below
# (numpy arrays don't hold strings well) — reuses backend.pqs.lts._CYCLE_RANK
# directly so the rank order (track > lane > shared_lane) can never drift
# between the two seams. 0 = no dedicated cycleway (None), matching
# _CYCLE_RANK's own 0-default for unrecognized/absent values.
_CYCLE_RANK_TO_STR = {rank: value for value, rank in _CYCLE_RANK.items()}
from backend.spatial_queries import fetch_osm_ways_bbox_postgis

logger = logging.getLogger("brightmaps.pedestrian_graph")

# Walkable highway tag values — matches the spec's pedestrian network types.
WALKABLE_HIGHWAYS = {
    "footway", "path", "pedestrian", "residential", "service",
    "living_street", "unclassified", "tertiary", "secondary", "steps", "track",
    "cycleway", "bridleway",
}

# Per-surface score. 1.0 = fully paved/wheelchair-friendly; lower = more uncomfortable.
SURFACE_SCORES: Dict[str, float] = {
    "asphalt": 1.0, "concrete": 1.0, "paved": 1.0, "concrete:lanes": 1.0,
    "paving_stones": 0.85, "wood": 0.7, "metal": 0.8,
    "compacted": 0.6, "fine_gravel": 0.55, "gravel": 0.4, "pebblestone": 0.4,
    "cobblestone": 0.35, "sett": 0.30, "unhewn_cobblestone": 0.25,
    "dirt": 0.35, "earth": 0.35, "ground": 0.40, "grass": 0.35, "mud": 0.15, "sand": 0.20,
    "unpaved": 0.40,
}
DEFAULT_SURFACE_SCORE = 0.75

EXTRACTS_DIR = Path("data/osm_graphs")
EXTRACTS_DIR.mkdir(parents=True, exist_ok=True)

OVERPASS_URL = "https://overpass-api.de/api/interpreter"


@dataclass
class CityGraph:
    slug: str
    # `graph` is a CityGraphFacade (nx.MultiDiGraph-compatible shim), not a
    # real nx.MultiDiGraph — kept as the same field name/interface so
    # routing.py's `cg.graph.nodes[x]` / `cg.graph.get_edge_data(u, v)`
    # calls didn't need to change. `arrays` is the compact numpy
    # representation the hot A* search loop reads directly. See
    # CityGraphArrays for why both exist.
    graph: "CityGraphFacade"
    arrays: "CityGraphArrays"
    node_kdtree: cKDTree
    node_index_to_id: List[int] = field(default_factory=list)


# Registry of loaded graphs, keyed by city slug, ordered least- to
# most-recently-used.
#
# An earlier version of this cache (2026-07-09, same day) tried count-based
# LRU eviction and still got OOM-killed on a Phoenix→Miami sequence, twice,
# even with eviction happening before the new build started. Root cause:
# gc.collect() frees Python-level references, but glibc's allocator doesn't
# hand fragmented small-object memory (exactly what a NetworkX graph is —
# millions of per-node/edge dict entries) back to the OS on its own. The
# process's RSS stayed elevated after "eviction" and a second large build
# on top of it still overflowed the container.
#
# This version tried calling malloc_trim(0) after gc.collect() — the
# standard technique for forcing glibc to release reclaimable heap pages
# back to the OS — and ALSO confirmed live (2026-07-09) that it does not
# meaningfully help for this workload: evicting Chicago + Phoenix (~15GB)
# plus gc.collect() + malloc_trim(0) dropped RSS by ~7.5MB. So this cache
# is still evicted based on measured RSS against a budget (cities vary
# ~10x in size, so "keep N cities" is meaningless without knowing which
# N) — that part is real and correctly prevents unbounded growth from
# ADDING new cities forever — but eviction should NOT be understood as
# "frees real memory." It doesn't. Once this process's RSS reaches a
# given level it stays there until the process restarts; see
# RESTART_RSS_THRESHOLD_BYTES / run_memory_watchdog below for how that
# restart is made a controlled choice instead of an uncontrolled OOM kill.
_graphs: "OrderedDict[str, CityGraph]" = OrderedDict()

# Target ceiling for this process's resident memory, in bytes. Eviction
# fires before a new build starts once RSS exceeds this. Deliberately well
# under the container's real limit (24GB on Railway Pro, confirmed live
# 2026-07-09) to leave headroom for base process overhead (DB pool, NLCD
# raster access, TTLCaches) and for a new build's own transient peak (raw
# fetched rows + intermediate structures, before they collapse into the
# compact CityGraph/kdtree) on top of whatever's already resident.
MEMORY_BUDGET_BYTES = int(os.getenv("GRAPH_MEMORY_BUDGET_MB", "14000")) * 1024 * 1024

# Same threshold by default as MEMORY_BUDGET_BYTES, kept as its own env var
# so it can be tuned independently. Above this, load_city_graph_async skips
# starting a brand-new cold load entirely rather than attempting one —
# eviction (above) frees bookkeeping space but not real memory (confirmed
# live 2026-07-09), so once RSS is already at/over budget, a NEW city's
# cold load is the actual risky action, not the graphs already resident.
# Skipping it means the request falls through to the existing NLCD
# national-canopy fallback tier (routing.py's tiered shade enrichment)
# instead of adding more memory pressure — a real graceful-degradation
# path, not just "try anyway and hope."
LOAD_SHED_RSS_THRESHOLD_BYTES = int(
    os.getenv("LOAD_SHED_RSS_THRESHOLD_MB", str(MEMORY_BUDGET_BYTES // (1024 * 1024)))
) * 1024 * 1024


def should_load_shed() -> bool:
    """True if the server is under enough memory pressure that starting a
    new pedestrian-graph cold load would be risky. Callers should skip the
    load and let the request fall through to the lighter NLCD-canopy-only
    tier instead. Fails open (False) if RSS can't be measured (e.g. local
    dev on macOS) — there's nothing safe to guess otherwise.
    """
    rss = _current_rss_bytes()
    return rss is not None and rss >= LOAD_SHED_RSS_THRESHOLD_BYTES


def _current_rss_bytes() -> Optional[int]:
    """Current resident memory for this process, or None if unavailable
    (e.g. local dev on macOS — /proc doesn't exist there)."""
    try:
        with open("/proc/self/status") as f:
            for line in f:
                if line.startswith("VmRSS:"):
                    return int(line.split()[1]) * 1024
    except (FileNotFoundError, ValueError, IndexError):
        return None
    return None


def _malloc_trim() -> None:
    """Ask glibc to release reclaimable heap pages back to the OS.

    Confirmed live 2026-07-09 this does NOT meaningfully help for this
    workload: evicting both Chicago and Phoenix (~15GB combined) plus
    gc.collect() + malloc_trim(0) dropped RSS by ~7.5MB out of ~15GB. Kept
    in place as a harmless best-effort — it costs nothing and might help
    for smaller/differently-shaped allocations — but eviction should be
    understood as "stop counting this graph as resident for LRU/budget
    purposes," not "actually free this memory." The only thing that
    genuinely frees memory for this process is a restart — see the memory
    watchdog below. No-ops safely on non-glibc platforms (e.g. macOS in
    local dev/tests).
    """
    try:
        ctypes.CDLL("libc.so.6").malloc_trim(0)
    except (OSError, AttributeError):
        pass


# Hard ceiling, in bytes. If resident memory ever reaches this, the process
# restarts itself (see run_memory_watchdog) rather than risk an uncontrolled
# OOM kill from the container's real limit (24GB on Railway Pro). Restarting
# a beat early, on our own schedule, means a clean/logged exit and a normal
# Railway-managed relaunch instead of a SIGKILL mid-request. This does NOT
# prevent the restart itself — see the module comment on _graphs, real
# memory can't be reclaimed in-process — it just makes the reset controlled.
RESTART_RSS_THRESHOLD_BYTES = int(os.getenv("RESTART_RSS_THRESHOLD_MB", "20000")) * 1024 * 1024
RESTART_CHECK_INTERVAL_SECONDS = int(os.getenv("RESTART_CHECK_INTERVAL_SECONDS", "30"))


async def run_memory_watchdog() -> None:
    """Background loop: restart the process before it hits a real OOM.

    Runs for the life of the process (started as an asyncio task from
    main.py's lifespan, same pattern as the nav-activity loop). Deliberately
    uses os._exit() rather than a graceful SIGTERM-based shutdown — this is
    a self-triggered safety exit, not a deploy, and we want a GUARANTEED
    non-zero exit so Railway's restartPolicyType=on_failure definitely
    relaunches a fresh instance, rather than depending on however uvicorn's
    graceful-shutdown exit code happens to be interpreted. The tradeoff is
    that in-flight requests at that exact moment get dropped — the same
    thing that would happen if the container OOM-killed anyway, except this
    way it happens on our schedule, with a clear log line explaining why,
    instead of a silent SIGKILL.
    """
    while True:
        await asyncio.sleep(RESTART_CHECK_INTERVAL_SECONDS)
        try:
            rss = _current_rss_bytes()
            if rss is not None and rss >= RESTART_RSS_THRESHOLD_BYTES:
                logger.critical(
                    "Memory watchdog: RSS %s >= restart threshold %s — restarting for a clean reset",
                    rss, RESTART_RSS_THRESHOLD_BYTES,
                )
                os._exit(1)
        except asyncio.CancelledError:
            raise
        except Exception:
            logger.exception("Memory watchdog check failed")


def _touch(slug: str) -> None:
    """Mark a graph as most-recently-used."""
    if slug in _graphs:
        _graphs.move_to_end(slug)


def _evict_lru_until_under_budget() -> None:
    """Evict least-recently-used graphs until resident memory is back under
    MEMORY_BUDGET_BYTES, or nothing is left to evict. Called BEFORE a new
    build starts, not after — a finished graph resident in memory plus the
    transient overhead of building another is what actually spikes peak
    memory, so freeing headroom has to happen ahead of time.

    If RSS can't be measured (non-Linux), this is a no-op — there is
    nothing safe to fall back to that isn't a guess.
    """
    rss = _current_rss_bytes()
    if rss is None or not _graphs:
        return
    evicted: list[str] = []
    while rss is not None and rss > MEMORY_BUDGET_BYTES and _graphs:
        evicted_slug, _ = _graphs.popitem(last=False)
        evicted.append(evicted_slug)
        gc.collect()
        _malloc_trim()
        rss = _current_rss_bytes()
    if evicted:
        logger.info(
            "Evicted pedestrian graphs for %s to free headroom (RSS now %s, budget %s)",
            evicted, rss, MEMORY_BUDGET_BYTES,
        )


# ── Geometry helpers ─────────────────────────────────────────────────


def _haversine_m(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    R = 6371000.0
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lng2 - lng1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * R * math.asin(math.sqrt(a))


def _length_of_way(coords: List[Tuple[float, float]]) -> float:
    """Sum haversine distances along a way's coord list."""
    if len(coords) < 2:
        return 0.0
    total = 0.0
    for (la, lo), (lb, lob) in zip(coords[:-1], coords[1:]):
        total += _haversine_m(la, lo, lb, lob)
    return total


# ── Tag → static comfort weights ─────────────────────────────────────

# The only tag keys ever read anywhere in graph building: _score_from_tags()
# uses the first five plus the LTS-classifier keys below, the edge-attrs
# block in _build_graph_from_overpass() additionally reads
# avg_canopy_pct/name/ref. cycleway/cycleway:*/lanes/traffic_calming/
# segregated feed backend.pqs.lts.classify_lts (same classifier the Google
# corridor seam uses via evaluate_polyline) — colon-containing keys survive
# this dict comprehension unchanged since nothing here normalizes tag keys.
_WALKABLE_TAG_KEYS = (
    "highway", "surface", "lit", "sidewalk", "maxspeed", "avg_canopy_pct", "name", "ref",
    "cycleway", "cycleway:both", "cycleway:left", "cycleway:right",
    "lanes", "traffic_calming", "segregated",
)


def _score_from_tags(tags: dict) -> dict:
    """Compute static per-edge comfort weights from a way's OSM tags."""
    surface = str(tags.get("surface") or "").lower()
    surface_score = SURFACE_SCORES.get(surface, DEFAULT_SURFACE_SCORE)

    lit = str(tags.get("lit") or "").lower()
    if lit in {"yes", "24/7", "automatic"}:
        lighting_score = 1.0
    elif lit in {"limited", "interval"}:
        lighting_score = 0.5
    elif lit == "no":
        lighting_score = 0.25
    else:
        lighting_score = 0.6  # unknown — neutral-low

    sidewalk = str(tags.get("sidewalk") or "").lower()
    highway = tags.get("highway") or ""
    has_sidewalk = sidewalk in {"yes", "both", "left", "right", "separate"}
    is_footway = highway in {"footway", "path", "pedestrian", "steps"}
    if has_sidewalk or is_footway:
        sidewalk_score = 1.0
    elif sidewalk == "no":
        sidewalk_score = 0.4
    else:
        sidewalk_score = 0.7

    maxspeed_raw = tags.get("maxspeed")
    try:
        speed_kph = float(str(maxspeed_raw).split()[0])
    except (TypeError, ValueError, IndexError):
        speed_kph = None

    if is_footway:
        traffic_adjacency_score = 1.0
    elif speed_kph is None:
        traffic_adjacency_score = 0.7
    elif speed_kph <= 30:
        traffic_adjacency_score = 0.85
    elif speed_kph <= 50:
        traffic_adjacency_score = 0.55
    else:
        traffic_adjacency_score = 0.25

    has_steps = highway == "steps"

    return {
        "surface_score": surface_score,
        "lighting_score": lighting_score,
        "sidewalk_score": sidewalk_score,
        "traffic_adjacency_score": traffic_adjacency_score,
        "has_steps": has_steps,
        # Additive metadata — same classifier the Google corridor seam uses
        # (backend.pqs.corridor.evaluate_polyline), so a route stitched from
        # graph edges gets an identical LTS tier to one scored via PostGIS
        # corridor ways for the same tags. Both modes are baked at build time
        # (the classifier is pure and cheap) because _try_graph_router serves
        # cyclist routes too — the response path selects by request mode.
        "lts_tier": classify_lts(tags, mode="walk").tier,
        "lts_tier_bike": classify_lts(tags, mode="bike").tier,
        # Same classifier the Google corridor seam uses (backend.pqs.corridor
        # .evaluate_polyline) — see lts_tier's comment above for why both
        # modes are baked at build time.
        "pqs_surface_mod_walk": surface_modifier(tags, mode="walk"),
        "pqs_surface_mod_bike": surface_modifier(tags, mode="bike"),
        # Bike-lane provision (PQS Phase 4 Task 4) — mode-independent (the
        # physical infrastructure doesn't change between walk/bike request
        # mode, unlike lts_tier), so baked once as a single field rather
        # than _walk/_bike-suffixed pair. Int-coded via _CYCLE_RANK
        # (0=None/1=shared_lane/2=lane/3=track) since CityGraphArrays'
        # numpy arrays don't hold strings; decoded back in
        # CityGraphFacade.get_edge_data.
        "pqs_cycleway_rank": _CYCLE_RANK.get(effective_cycleway(tags), 0),
    }


# ── Synthetic graph (for tests without real OSM data) ─────────────────


def build_synthetic_graph() -> nx.MultiDiGraph:
    """Tiny synthetic graph for unit testing without network access.

    Layout:
        0 — 1 — 2 — 3
             \\_____/
    """
    g = nx.MultiDiGraph()
    nodes = [
        (0, 33.7490, -84.3880),
        (1, 33.7500, -84.3880),
        (2, 33.7510, -84.3880),
        (3, 33.7510, -84.3870),
    ]
    for nid, lat, lng in nodes:
        g.add_node(nid, lat=lat, lng=lng)
    edges = [(0, 1), (1, 2), (2, 3), (1, 3)]
    for u, v in edges:
        ulat, ulng = g.nodes[u]["lat"], g.nodes[u]["lng"]
        vlat, vlng = g.nodes[v]["lat"], g.nodes[v]["lng"]
        length = _haversine_m(ulat, ulng, vlat, vlng)
        attrs = {
            "length_m": length,
            "elevation_gain_m": 0.0,
            "surface_score": 1.0,
            "lighting_score": 1.0,
            "sidewalk_score": 1.0,
            "crime_density_score": 1.0,
            "traffic_adjacency_score": 1.0,
            "has_steps": False,
            "geometry": [(ulat, ulng), (vlat, vlng)],
        }
        g.add_edge(u, v, **dict(attrs))
        # Bidirectional for pedestrian.
        g.add_edge(v, u, **dict(attrs))
    return g


# ── Overpass fetch + graph build ─────────────────────────────────────


async def _fetch_city_ways_overpass(slug: str, bbox: Tuple[float, float, float, float]) -> dict:
    """Fetch raw walkable OSM ways for a city. Caches the JSON response on disk."""
    cache_path = EXTRACTS_DIR / f"{slug}.json"
    if cache_path.exists() and cache_path.stat().st_size > 10_000:
        try:
            return json.loads(cache_path.read_text())
        except Exception:
            pass

    s, w, n, e = bbox
    types = "|".join(sorted(WALKABLE_HIGHWAYS))
    query = (
        f"[out:json][timeout:120];"
        f"(way[highway~\"^({types})$\"]({s},{w},{n},{e}););"
        f"out body geom;"
    )
    logger.info("Fetching Overpass walkable ways for %s ...", slug)
    async with httpx.AsyncClient(timeout=180.0) as client:
        resp = await client.post(OVERPASS_URL, data={"data": query})
        resp.raise_for_status()
        data = resp.json()
    cache_path.write_text(json.dumps(data))
    logger.info(
        "Cached Overpass response for %s: %d ways, %d KB",
        slug, len(data.get("elements", [])), cache_path.stat().st_size // 1024,
    )
    return data


async def _fetch_city_ways_postgis(slug: str, bbox: Tuple[float, float, float, float]) -> dict:
    """Fetch walkable OSM ways from PostGIS and adapt them to Overpass shape."""
    s, w, n, e = bbox
    elements = await fetch_osm_ways_bbox_postgis(slug, s, w, n, e)
    logger.info("Fetched PostGIS walkable ways for %s: %d ways", slug, len(elements))
    return {"elements": elements}


def _way_node_refs(way: dict) -> tuple[list[int], list[tuple[float, float]]] | None:
    """Return (node_refs, coords) for a walkable way, or None to skip it."""
    tags = way.get("tags") or {}
    if tags.get("highway") not in WALKABLE_HIGHWAYS:
        return None
    geometry = way.get("geometry") or []
    node_refs = way.get("nodes") or []
    if len(geometry) < 2:
        return None
    # Ensure we have stable node IDs for the way endpoints. If `nodes` is
    # missing (rare with `out geom`), synthesize coord-based ids.
    if len(node_refs) != len(geometry):
        node_refs = [
            int(round(pt["lat"], 6) * 1_000_000) * 10_000_000
            + int(round(pt["lon"], 6) * 1_000_000)
            for pt in geometry
        ]
    coords = [(float(pt["lat"]), float(pt["lon"])) for pt in geometry]
    return [int(nid) for nid in node_refs], coords


def _parse_walkable_ways(
    slug: str, overpass: dict
) -> tuple[list[tuple[list[int], list[tuple[float, float]], dict]], dict[int, int]]:
    """First pass shared by both graph-build paths: parse OSM ways into
    (node_refs, coords, slim_tags) tuples plus per-node way-membership
    counts (used for junction detection in the second pass). Split out so
    the production array-based build (_build_arrays_from_overpass) and the
    NetworkX build kept for tests/backward-compat (_build_graph_from_overpass)
    share one implementation instead of drifting apart.
    """
    elements = overpass.get("elements", [])
    if not elements:
        logger.warning("Overpass returned no elements for %s", slug)
        return [], {}

    walkable_ways: list[tuple[list[int], list[tuple[float, float]], dict]] = []
    node_way_count: dict[int, int] = {}
    # Clear each slot as it's consumed (rather than `for way in elements`) so the
    # raw way dict — with its nested per-point {"lat", "lon"} dicts — is freed
    # incrementally instead of staying alive in full alongside `walkable_ways`
    # for the whole pass. At LA scale (839k ways) that second full copy of the
    # dataset was itself large enough to contribute to an OOM kill.
    for i in range(len(elements)):
        way = elements[i]
        elements[i] = None
        if way.get("type") != "way":
            continue
        parsed = _way_node_refs(way)
        if parsed is None:
            continue
        node_refs, coords = parsed
        # Only these 8 keys are ever read from a way's tags (by _score_from_tags
        # and the edge-attrs block below) — but the PostGIS-fed tags dict carries
        # the FULL merged OSM tag blob per way (lanes, oneway, bridge, wikidata,
        # addr:*, etc., often dozens of keys for a well-tagged road). Slimming it
        # here, before it enters walkable_ways, avoids holding that whole blob
        # for all ~876k ways (Chicago) across both passes — at that scale it was
        # a real contributor to a second production OOM kill (same signature as
        # the earlier LA crash, on a city with even more ways than LA).
        tags = way.get("tags") or {}
        slim_tags = {k: tags[k] for k in _WALKABLE_TAG_KEYS if k in tags}
        walkable_ways.append((node_refs, coords, slim_tags))
        for nid in set(node_refs):
            node_way_count[nid] = node_way_count.get(nid, 0) + 1

    return walkable_ways, node_way_count


def _build_graph_from_overpass(slug: str, overpass: dict) -> nx.MultiDiGraph:
    """Build the pedestrian graph as an nx.MultiDiGraph, splitting each way
    into edges only at real junctions (nodes shared with another way) or way
    endpoints — not at every surveyed shape point along the polyline.

    A way's raw geometry averages ~6 points in dense cities (measured: LA),
    so building one graph edge per consecutive point pair inflates node/edge
    counts by roughly that same factor for no routing benefit (a curving
    road between two intersections is one routing decision, not five) — at
    city scale (LA: ~839k ways) that was pushing edge count into the
    millions and exceeding the container's memory during graph load. This
    two-pass approach keeps the full polyline as each edge's `geometry` (and
    sums the real segment lengths, not the straight-line endpoint distance)
    so routing accuracy and map rendering are unaffected — only the node/edge
    *count* changes.

    NOT used on the production load path anymore (see
    _build_arrays_from_overpass, which shares this function's first pass via
    _parse_walkable_ways but stores the result as compact numpy arrays
    instead of an nx.MultiDiGraph — an nx graph of a large city's ~4-8
    million nodes/edges cost 8+GB resident, confirmed live 2026-07-09).
    Kept as-is for build_synthetic_graph()'s test fixtures and the two tests
    that exercise it directly (test_interior_points_collapse_into_one_edge,
    test_shared_node_between_two_ways_stays_a_junction) — nothing about this
    function needed to change, so it wasn't touched.
    """
    g = nx.MultiDiGraph()
    walkable_ways, node_way_count = _parse_walkable_ways(slug, overpass)

    for node_refs, coords, tags in walkable_ways:
        last_idx = len(node_refs) - 1

        def is_junction(i: int) -> bool:
            return i == 0 or i == last_idx or node_way_count.get(node_refs[i], 0) >= 2

        for nid, (lat, lng) in zip(node_refs, coords):
            if nid not in g:
                g.add_node(nid, lat=lat, lng=lng)

        scores = _score_from_tags(tags)
        raw_canopy_pct = tags.get("avg_canopy_pct")
        try:
            avg_canopy_pct = float(raw_canopy_pct) if raw_canopy_pct is not None else None
        except (TypeError, ValueError):
            avg_canopy_pct = None

        # Walk the way, collapsing runs of non-junction points into a single
        # edge that spans from one junction to the next.
        seg_start = 0
        for i in range(1, len(node_refs)):
            if not is_junction(i):
                continue
            u = node_refs[seg_start]
            v = node_refs[i]
            if u == v:
                seg_start = i
                continue
            sub_coords = coords[seg_start:i + 1]
            length = sum(
                _haversine_m(sub_coords[j][0], sub_coords[j][1], sub_coords[j + 1][0], sub_coords[j + 1][1])
                for j in range(len(sub_coords) - 1)
            )
            seg_start = i
            if length <= 0:
                continue
            attrs = {
                "length_m": length,
                "elevation_gain_m": 0.0,  # filled later by enrich_elevation
                "crime_density_score": 1.0,  # filled later by enrich_crime_density
                "avg_canopy_pct": avg_canopy_pct,
                "geometry": sub_coords,
                "name": tags.get("name") or tags.get("ref") or "",
                "highway": tags.get("highway") or "",
                "surface": tags.get("surface") or "",
                **scores,
            }
            g.add_edge(u, v, **dict(attrs))
            # Pedestrian routes are bidirectional even on one-way vehicular roads.
            g.add_edge(v, u, **dict(attrs))
    logger.info(
        "Built %s pedestrian graph: %d nodes, %d edges",
        slug, g.number_of_nodes(), g.number_of_edges(),
    )
    return g


# ── Compact array-based graph (production) ───────────────────────────


@dataclass
class CityGraphArrays:
    """Memory-compact replacement for an nx.MultiDiGraph: nodes and edges
    stored as flat numpy arrays instead of a Python dict-of-dicts object
    graph. comfort_router_v2's routing algorithm was always a hand-rolled
    A* using the nx graph purely as an adjacency/attribute store — it never
    called any of NetworkX's own graph algorithms — so this changes nothing
    about what gets computed, only how the same data is laid out in memory.
    Confirmed live 2026-07-09: Chicago's NetworkX graph (3.67M nodes, 4.32M
    edges) cost ~8.4GB resident.

    lat/lng stay float64 — float32 is only ~11m precise at these latitudes,
    not safe for the endpoint-snap-distance checks in routing.py. Per-edge
    scores/lengths use float32 (ample precision for meter-scale distances
    and 0-1 scores). Raw `highway`/`surface` tag strings are dropped
    entirely — confirmed via grep that nothing reads them back after the
    initial _score_from_tags() call at build time. `name` is deduplicated
    through a string pool since many edges share a street name.
    """
    slug: str
    node_ids: np.ndarray            # int64[N] — index -> original OSM node id
    node_lat: np.ndarray            # float64[N]
    node_lng: np.ndarray            # float64[N]
    node_id_to_index: Dict[int, int]

    indptr: np.ndarray              # int64[N+1] — CSR row pointer
    indices: np.ndarray             # int32[E]  — target node index per edge

    edge_length_m: np.ndarray               # float32[E]
    edge_elevation_gain_m: np.ndarray       # float32[E]
    edge_crime_density_score: np.ndarray    # float32[E]
    edge_canopy_pct: np.ndarray             # float32[E], NaN = no data
    edge_surface_score: np.ndarray          # float32[E]
    edge_lighting_score: np.ndarray         # float32[E]
    edge_sidewalk_score: np.ndarray         # float32[E]
    edge_traffic_adjacency_score: np.ndarray  # float32[E]
    edge_has_steps: np.ndarray              # bool[E]
    edge_lts_tier: np.ndarray               # int8[E], walk-mode LTS 1-4; -1 = unknown/stale-graph sentinel
    edge_lts_tier_bike: np.ndarray          # int8[E], bike-mode LTS 1-4; -1 = unknown/stale-graph sentinel
    edge_pqs_surface_mod_walk: np.ndarray   # float32[E], walk-mode PQS surface multiplier; 1.0 = neutral/stale-graph default
    edge_pqs_surface_mod_bike: np.ndarray   # float32[E], bike-mode PQS surface multiplier; 1.0 = neutral/stale-graph default
    edge_pqs_cycleway_rank: np.ndarray      # int8[E], 0=None/1=shared_lane/2=lane/3=track; 0 = no infra/stale-graph default
    edge_name_idx: np.ndarray               # int32[E], -1 = no name
    name_pool: List[str]

    geometry_coords: np.ndarray     # float64[(total_points, 2)] — (lat, lng)
    geometry_offsets: np.ndarray    # int64[E+1]

    @property
    def num_nodes(self) -> int:
        return len(self.node_ids)

    @property
    def num_edges(self) -> int:
        return len(self.indices)

    def index_of(self, osm_id: int) -> Optional[int]:
        return self.node_id_to_index.get(osm_id)

    def original_id(self, index: int) -> int:
        return int(self.node_ids[index])

    def out_edge_range(self, node_idx: int) -> Tuple[int, int]:
        return int(self.indptr[node_idx]), int(self.indptr[node_idx + 1])

    def edge_geometry(self, edge_idx: int) -> List[Tuple[float, float]]:
        s, e = int(self.geometry_offsets[edge_idx]), int(self.geometry_offsets[edge_idx + 1])
        return [(float(la), float(lo)) for la, lo in self.geometry_coords[s:e]]

    def edge_name(self, edge_idx: int) -> str:
        idx = int(self.edge_name_idx[edge_idx])
        return self.name_pool[idx] if idx >= 0 else ""

    def edges_between(self, u_idx: int, v_idx: int) -> List[int]:
        """All edge indices from u_idx to v_idx (parallel-edge support,
        matching MultiDiGraph's multiple-key-per-(u,v) capability)."""
        s, e = self.out_edge_range(u_idx)
        return [s + i for i, tgt in enumerate(self.indices[s:e]) if tgt == v_idx]


def _build_arrays_from_walkable_ways(
    slug: str,
    walkable_ways: list[tuple[list[int], list[tuple[float, float]], dict]],
    node_way_count: dict[int, int],
) -> CityGraphArrays:
    """Second pass, array-based equivalent of _build_graph_from_overpass's
    second pass — identical junction-detection/edge-collapsing selection
    logic, only the output representation differs."""
    node_id_to_index: Dict[int, int] = {}
    node_lat_list: List[float] = []
    node_lng_list: List[float] = []

    edge_src: List[int] = []
    edge_dst: List[int] = []
    edge_length_m: List[float] = []
    edge_elevation_gain_m: List[float] = []
    edge_crime_density_score: List[float] = []
    edge_canopy_pct: List[float] = []
    edge_surface_score: List[float] = []
    edge_lighting_score: List[float] = []
    edge_sidewalk_score: List[float] = []
    edge_traffic_adjacency_score: List[float] = []
    edge_has_steps: List[bool] = []
    edge_lts_tier: List[int] = []
    edge_lts_tier_bike: List[int] = []
    edge_pqs_surface_mod_walk: List[float] = []
    edge_pqs_surface_mod_bike: List[float] = []
    edge_pqs_cycleway_rank: List[int] = []
    edge_name_idx: List[int] = []
    name_to_idx: Dict[str, int] = {}
    name_pool: List[str] = []

    geometry_flat: List[Tuple[float, float]] = []
    geometry_offsets: List[int] = [0]

    def get_or_add_node(osm_id: int, lat: float, lng: float) -> int:
        idx = node_id_to_index.get(osm_id)
        if idx is None:
            idx = len(node_lat_list)
            node_id_to_index[osm_id] = idx
            node_lat_list.append(lat)
            node_lng_list.append(lng)
        return idx

    def get_or_add_name(name: str) -> int:
        if not name:
            return -1
        idx = name_to_idx.get(name)
        if idx is None:
            idx = len(name_pool)
            name_to_idx[name] = idx
            name_pool.append(name)
        return idx

    def add_edge_row(u_idx: int, v_idx: int, length: float, canopy_pct, name: str, scores: dict, sub_coords: List[Tuple[float, float]]) -> None:
        edge_src.append(u_idx)
        edge_dst.append(v_idx)
        edge_length_m.append(length)
        edge_elevation_gain_m.append(0.0)  # filled later by enrich_elevation
        edge_crime_density_score.append(1.0)  # filled later by enrich_crime_density
        edge_canopy_pct.append(float(canopy_pct) if canopy_pct is not None else float("nan"))
        edge_surface_score.append(scores["surface_score"])
        edge_lighting_score.append(scores["lighting_score"])
        edge_sidewalk_score.append(scores["sidewalk_score"])
        edge_traffic_adjacency_score.append(scores["traffic_adjacency_score"])
        edge_has_steps.append(scores["has_steps"])
        edge_lts_tier.append(scores.get("lts_tier", -1))
        edge_lts_tier_bike.append(scores.get("lts_tier_bike", -1))
        edge_pqs_surface_mod_walk.append(scores.get("pqs_surface_mod_walk", 1.0))
        edge_pqs_surface_mod_bike.append(scores.get("pqs_surface_mod_bike", 1.0))
        edge_pqs_cycleway_rank.append(scores.get("pqs_cycleway_rank", 0))
        edge_name_idx.append(get_or_add_name(name))
        geometry_flat.extend(sub_coords)
        geometry_offsets.append(len(geometry_flat))

    for node_refs, coords, tags in walkable_ways:
        last_idx = len(node_refs) - 1

        def is_junction(i: int) -> bool:
            return i == 0 or i == last_idx or node_way_count.get(node_refs[i], 0) >= 2

        for nid, (lat, lng) in zip(node_refs, coords):
            get_or_add_node(nid, lat, lng)

        scores = _score_from_tags(tags)
        raw_canopy_pct = tags.get("avg_canopy_pct")
        try:
            avg_canopy_pct = float(raw_canopy_pct) if raw_canopy_pct is not None else None
        except (TypeError, ValueError):
            avg_canopy_pct = None
        name = tags.get("name") or tags.get("ref") or ""

        seg_start = 0
        for i in range(1, len(node_refs)):
            if not is_junction(i):
                continue
            u_id = node_refs[seg_start]
            v_id = node_refs[i]
            if u_id == v_id:
                seg_start = i
                continue
            sub_coords = coords[seg_start:i + 1]
            length = sum(
                _haversine_m(sub_coords[j][0], sub_coords[j][1], sub_coords[j + 1][0], sub_coords[j + 1][1])
                for j in range(len(sub_coords) - 1)
            )
            seg_start = i
            if length <= 0:
                continue
            u_idx = node_id_to_index[u_id]
            v_idx = node_id_to_index[v_id]
            add_edge_row(u_idx, v_idx, length, avg_canopy_pct, name, scores, sub_coords)
            # Bidirectional, same as _build_graph_from_overpass — including
            # today's existing geometry-not-reversed behavior for the
            # reverse direction (sub_coords is stored in u->v point order
            # for BOTH directions, matching the nx version exactly; not
            # "fixed" here since that would be an unreviewed behavior
            # change outside the scope of this rewrite).
            add_edge_row(v_idx, u_idx, length, avg_canopy_pct, name, scores, sub_coords)

    n_nodes = len(node_lat_list)
    n_edges = len(edge_src)

    node_ids_by_index = np.empty(n_nodes, dtype=np.int64)
    for osm_id, idx in node_id_to_index.items():
        node_ids_by_index[idx] = osm_id
    node_lat_arr = np.array(node_lat_list, dtype=np.float64)
    node_lng_arr = np.array(node_lng_list, dtype=np.float64)

    if n_edges == 0:
        indptr = np.zeros(n_nodes + 1, dtype=np.int64)
        empty_i32 = np.zeros(0, dtype=np.int32)
        empty_f32 = np.zeros(0, dtype=np.float32)
        logger.info("Built %s pedestrian graph arrays: %d nodes, 0 edges", slug, n_nodes)
        return CityGraphArrays(
            slug=slug, node_ids=node_ids_by_index, node_lat=node_lat_arr, node_lng=node_lng_arr,
            node_id_to_index=node_id_to_index, indptr=indptr, indices=empty_i32,
            edge_length_m=empty_f32, edge_elevation_gain_m=empty_f32,
            edge_crime_density_score=empty_f32, edge_canopy_pct=empty_f32,
            edge_surface_score=empty_f32, edge_lighting_score=empty_f32,
            edge_sidewalk_score=empty_f32, edge_traffic_adjacency_score=empty_f32,
            edge_has_steps=np.zeros(0, dtype=bool),
            edge_lts_tier=np.zeros(0, dtype=np.int8),
            edge_lts_tier_bike=np.zeros(0, dtype=np.int8),
            edge_pqs_surface_mod_walk=empty_f32,
            edge_pqs_surface_mod_bike=empty_f32,
            edge_pqs_cycleway_rank=np.zeros(0, dtype=np.int8),
            edge_name_idx=empty_i32,
            name_pool=[], geometry_coords=np.zeros((0, 2), dtype=np.float64),
            geometry_offsets=np.zeros(1, dtype=np.int64),
        )

    edge_src_arr = np.array(edge_src, dtype=np.int64)
    edge_dst_arr = np.array(edge_dst, dtype=np.int32)

    # COO -> CSR: stable sort by source node so each node's edges are contiguous.
    order = np.argsort(edge_src_arr, kind="stable")
    indices = edge_dst_arr[order].astype(np.int32)
    indptr = np.zeros(n_nodes + 1, dtype=np.int64)
    counts = np.bincount(edge_src_arr, minlength=n_nodes)
    np.cumsum(counts, out=indptr[1:])

    # Geometry needs its own reordering: rebuild flat coords/offsets in the
    # new (sorted-by-source) edge order.
    geometry_coords_arr = (
        np.array(geometry_flat, dtype=np.float64) if geometry_flat else np.zeros((0, 2))
    )
    old_offsets = np.array(geometry_offsets, dtype=np.int64)
    new_geometry_chunks = []
    new_offsets = [0]
    for old_edge_idx in order:
        s, e = old_offsets[old_edge_idx], old_offsets[old_edge_idx + 1]
        new_geometry_chunks.append(geometry_coords_arr[s:e])
        new_offsets.append(new_offsets[-1] + (e - s))
    new_geometry_coords = (
        np.concatenate(new_geometry_chunks, axis=0) if new_geometry_chunks else np.zeros((0, 2))
    )

    result = CityGraphArrays(
        slug=slug,
        node_ids=node_ids_by_index,
        node_lat=node_lat_arr,
        node_lng=node_lng_arr,
        node_id_to_index=node_id_to_index,
        indptr=indptr,
        indices=indices,
        edge_length_m=np.array(edge_length_m, dtype=np.float32)[order],
        edge_elevation_gain_m=np.array(edge_elevation_gain_m, dtype=np.float32)[order],
        edge_crime_density_score=np.array(edge_crime_density_score, dtype=np.float32)[order],
        edge_canopy_pct=np.array(edge_canopy_pct, dtype=np.float32)[order],
        edge_surface_score=np.array(edge_surface_score, dtype=np.float32)[order],
        edge_lighting_score=np.array(edge_lighting_score, dtype=np.float32)[order],
        edge_sidewalk_score=np.array(edge_sidewalk_score, dtype=np.float32)[order],
        edge_traffic_adjacency_score=np.array(edge_traffic_adjacency_score, dtype=np.float32)[order],
        edge_has_steps=np.array(edge_has_steps, dtype=bool)[order],
        edge_lts_tier=np.array(edge_lts_tier, dtype=np.int8)[order],
        edge_lts_tier_bike=np.array(edge_lts_tier_bike, dtype=np.int8)[order],
        edge_pqs_surface_mod_walk=np.array(edge_pqs_surface_mod_walk, dtype=np.float32)[order],
        edge_pqs_surface_mod_bike=np.array(edge_pqs_surface_mod_bike, dtype=np.float32)[order],
        edge_pqs_cycleway_rank=np.array(edge_pqs_cycleway_rank, dtype=np.int8)[order],
        edge_name_idx=np.array(edge_name_idx, dtype=np.int32)[order],
        name_pool=name_pool,
        geometry_coords=new_geometry_coords,
        geometry_offsets=np.array(new_offsets, dtype=np.int64),
    )
    logger.info(
        "Built %s pedestrian graph arrays: %d nodes, %d edges",
        slug, result.num_nodes, result.num_edges,
    )
    return result


def _build_arrays_from_overpass(slug: str, overpass: dict) -> CityGraphArrays:
    """Production graph-build path — see CityGraphArrays for why this
    replaced the nx.MultiDiGraph this function used to return."""
    walkable_ways, node_way_count = _parse_walkable_ways(slug, overpass)
    return _build_arrays_from_walkable_ways(slug, walkable_ways, node_way_count)


class _NodesView:
    """Supports `node_id in cg.graph.nodes` / `cg.graph.nodes[node_id]`,
    matching nx.MultiDiGraph's API surface — routing.py's _try_graph_router
    and _graph_canopy_shade_score use exactly this and nothing else."""

    def __init__(self, arrays: CityGraphArrays):
        self._arrays = arrays

    def __contains__(self, osm_id: int) -> bool:
        return self._arrays.index_of(osm_id) is not None

    def __getitem__(self, osm_id: int) -> dict:
        idx = self._arrays.index_of(osm_id)
        if idx is None:
            raise KeyError(osm_id)
        return {"lat": float(self._arrays.node_lat[idx]), "lng": float(self._arrays.node_lng[idx])}


class CityGraphFacade:
    """Thin nx.MultiDiGraph-compatibility shim over CityGraphArrays.

    Scope is deliberately narrow — only `.nodes[x]` / `x in .nodes` and
    `.get_edge_data(u, v)`, the exact surface routing.py's
    _try_graph_router / _graph_canopy_shade_score call directly on `cg.graph`
    (comfort_router_v2's hot A* search loop reads CityGraphArrays directly
    instead, for speed — see find_comfort_paths). Dicts are synthesized
    on-demand per call, not stored, so this costs nothing at city scale —
    it's only ever called a handful of times per route request, never once
    per node/edge visited during search.
    """

    def __init__(self, arrays: CityGraphArrays):
        self._arrays = arrays
        self.nodes = _NodesView(arrays)

    def get_edge_data(self, u_id: int, v_id: int) -> Optional[Dict[int, dict]]:
        arrays = self._arrays
        u_idx = arrays.index_of(u_id)
        v_idx = arrays.index_of(v_id)
        if u_idx is None or v_idx is None:
            return None
        edge_indices = arrays.edges_between(u_idx, v_idx)
        if not edge_indices:
            return None
        result: Dict[int, dict] = {}
        for k, edge_idx in enumerate(edge_indices):
            canopy = arrays.edge_canopy_pct[edge_idx]
            lts_tier = int(arrays.edge_lts_tier[edge_idx])
            lts_tier_bike = int(arrays.edge_lts_tier_bike[edge_idx])
            cycleway_rank = int(arrays.edge_pqs_cycleway_rank[edge_idx])
            result[k] = {
                "length_m": float(arrays.edge_length_m[edge_idx]),
                "elevation_gain_m": float(arrays.edge_elevation_gain_m[edge_idx]),
                "crime_density_score": float(arrays.edge_crime_density_score[edge_idx]),
                "avg_canopy_pct": None if canopy != canopy else float(canopy),  # NaN check
                "geometry": arrays.edge_geometry(edge_idx),
                "name": arrays.edge_name(edge_idx),
                "surface_score": float(arrays.edge_surface_score[edge_idx]),
                "lighting_score": float(arrays.edge_lighting_score[edge_idx]),
                "sidewalk_score": float(arrays.edge_sidewalk_score[edge_idx]),
                "traffic_adjacency_score": float(arrays.edge_traffic_adjacency_score[edge_idx]),
                "has_steps": bool(arrays.edge_has_steps[edge_idx]),
                # -1 sentinel (stale/pre-PQS graph, or a synthetic test fixture
                # that never set lts_tier) surfaces as None so callers degrade
                # honestly instead of inventing a tier.
                "lts_tier": lts_tier if lts_tier >= 0 else None,
                "lts_tier_bike": lts_tier_bike if lts_tier_bike >= 0 else None,
                "pqs_surface_mod_walk": float(arrays.edge_pqs_surface_mod_walk[edge_idx]),
                "pqs_surface_mod_bike": float(arrays.edge_pqs_surface_mod_bike[edge_idx]),
                # Decode back to the effective_cycleway() string; rank 0
                # (no infra, or a stale-graph/pre-PQS-Phase-4 edge that
                # never set this field) decodes honestly to None via dict
                # .get's default rather than a fabricated category.
                "pqs_cycleway": _CYCLE_RANK_TO_STR.get(cycleway_rank),
            }
        return result


# ── KD-tree for nearest-node lookup ──────────────────────────────────


def _build_kdtree(g: nx.MultiDiGraph) -> Tuple[cKDTree, List[int]]:
    """Kept for build_synthetic_graph()'s test fixtures. Production path
    builds the kdtree directly from CityGraphArrays — see
    _build_graph_and_kdtree_sync."""
    ids = list(g.nodes())
    if not ids:
        return cKDTree(np.zeros((1, 2))), []
    coords = np.array([[g.nodes[n]["lat"], g.nodes[n]["lng"]] for n in ids])
    return cKDTree(coords), ids


def _build_kdtree_from_arrays(arrays: CityGraphArrays) -> Tuple[cKDTree, List[int]]:
    if arrays.num_nodes == 0:
        return cKDTree(np.zeros((1, 2))), []
    coords = np.column_stack([arrays.node_lat, arrays.node_lng])
    return cKDTree(coords), arrays.node_ids.tolist()


def arrays_from_nx_graph(slug: str, g: nx.MultiDiGraph) -> CityGraphArrays:
    """Convert an existing nx.MultiDiGraph into CityGraphArrays.

    Not on the production build path (that's _build_arrays_from_overpass) —
    this exists for tests that construct a small synthetic nx graph by hand
    as a CityGraph fixture (e.g. tests/test_perf_budget.py's end-to-end
    /api/routes/shaded test), so they don't need their own separate
    array-construction logic that could drift from the real schema.
    """
    node_ids = list(g.nodes())
    node_id_to_index = {nid: i for i, nid in enumerate(node_ids)}
    node_lat = np.array([g.nodes[n]["lat"] for n in node_ids], dtype=np.float64)
    node_lng = np.array([g.nodes[n]["lng"] for n in node_ids], dtype=np.float64)

    edge_src: List[int] = []
    edge_dst: List[int] = []
    edge_length_m: List[float] = []
    edge_elevation_gain_m: List[float] = []
    edge_crime_density_score: List[float] = []
    edge_canopy_pct: List[float] = []
    edge_surface_score: List[float] = []
    edge_lighting_score: List[float] = []
    edge_sidewalk_score: List[float] = []
    edge_traffic_adjacency_score: List[float] = []
    edge_has_steps: List[bool] = []
    edge_lts_tier: List[int] = []
    edge_lts_tier_bike: List[int] = []
    edge_pqs_surface_mod_walk: List[float] = []
    edge_pqs_surface_mod_bike: List[float] = []
    edge_pqs_cycleway_rank: List[int] = []
    edge_name_idx: List[int] = []
    name_to_idx: Dict[str, int] = {}
    name_pool: List[str] = []
    geometry_flat: List[Tuple[float, float]] = []
    geometry_offsets: List[int] = [0]

    def get_or_add_name(name: str) -> int:
        if not name:
            return -1
        idx = name_to_idx.get(name)
        if idx is None:
            idx = len(name_pool)
            name_to_idx[name] = idx
            name_pool.append(name)
        return idx

    for u, v, data in g.edges(data=True):
        edge_src.append(node_id_to_index[u])
        edge_dst.append(node_id_to_index[v])
        edge_length_m.append(float(data.get("length_m") or 0.0))
        edge_elevation_gain_m.append(float(data.get("elevation_gain_m") or 0.0))
        edge_crime_density_score.append(float(data.get("crime_density_score") if data.get("crime_density_score") is not None else 1.0))
        canopy = data.get("avg_canopy_pct")
        edge_canopy_pct.append(float(canopy) if canopy is not None else float("nan"))
        edge_surface_score.append(float(data.get("surface_score") if data.get("surface_score") is not None else 1.0))
        edge_lighting_score.append(float(data.get("lighting_score") if data.get("lighting_score") is not None else 1.0))
        edge_sidewalk_score.append(float(data.get("sidewalk_score") if data.get("sidewalk_score") is not None else 1.0))
        edge_traffic_adjacency_score.append(float(data.get("traffic_adjacency_score") if data.get("traffic_adjacency_score") is not None else 1.0))
        edge_has_steps.append(bool(data.get("has_steps", False)))
        lts_tier = data.get("lts_tier")
        edge_lts_tier.append(int(lts_tier) if lts_tier is not None else -1)
        lts_tier_bike = data.get("lts_tier_bike")
        edge_lts_tier_bike.append(int(lts_tier_bike) if lts_tier_bike is not None else -1)
        # Old cached/serialized graphs built before this field existed simply
        # won't have the key — 1.0 (neutral multiplier) doubles as both
        # "surface confirmed neutral" and "not yet computed", so no separate
        # out-of-band sentinel is needed here (unlike lts_tier's -1).
        surface_mod_walk = data.get("pqs_surface_mod_walk")
        edge_pqs_surface_mod_walk.append(float(surface_mod_walk) if surface_mod_walk is not None else 1.0)
        surface_mod_bike = data.get("pqs_surface_mod_bike")
        edge_pqs_surface_mod_bike.append(float(surface_mod_bike) if surface_mod_bike is not None else 1.0)
        # Same honest-degradation logic as the surface-mod fields above:
        # an old cached/serialized graph or hand-built test fixture that
        # never set this key defaults to 0 (no infra), which decodes back
        # to None via _CYCLE_RANK_TO_STR.get in get_edge_data.
        cycleway_rank = data.get("pqs_cycleway_rank")
        edge_pqs_cycleway_rank.append(int(cycleway_rank) if cycleway_rank is not None else 0)
        edge_name_idx.append(get_or_add_name(data.get("name") or ""))
        coords = list(data.get("geometry") or [])
        geometry_flat.extend(coords)
        geometry_offsets.append(len(geometry_flat))

    n_nodes = len(node_ids)
    n_edges = len(edge_src)
    if n_edges == 0:
        indptr = np.zeros(n_nodes + 1, dtype=np.int64)
        empty_i32 = np.zeros(0, dtype=np.int32)
        empty_f32 = np.zeros(0, dtype=np.float32)
        return CityGraphArrays(
            slug=slug, node_ids=np.array(node_ids, dtype=np.int64), node_lat=node_lat, node_lng=node_lng,
            node_id_to_index=node_id_to_index, indptr=indptr, indices=empty_i32,
            edge_length_m=empty_f32, edge_elevation_gain_m=empty_f32,
            edge_crime_density_score=empty_f32, edge_canopy_pct=empty_f32,
            edge_surface_score=empty_f32, edge_lighting_score=empty_f32,
            edge_sidewalk_score=empty_f32, edge_traffic_adjacency_score=empty_f32,
            edge_has_steps=np.zeros(0, dtype=bool),
            edge_lts_tier=np.zeros(0, dtype=np.int8),
            edge_lts_tier_bike=np.zeros(0, dtype=np.int8),
            edge_pqs_surface_mod_walk=empty_f32,
            edge_pqs_surface_mod_bike=empty_f32,
            edge_pqs_cycleway_rank=np.zeros(0, dtype=np.int8),
            edge_name_idx=empty_i32,
            name_pool=[], geometry_coords=np.zeros((0, 2), dtype=np.float64),
            geometry_offsets=np.zeros(1, dtype=np.int64),
        )

    edge_src_arr = np.array(edge_src, dtype=np.int64)
    order = np.argsort(edge_src_arr, kind="stable")
    indices = np.array(edge_dst, dtype=np.int32)[order]
    indptr = np.zeros(n_nodes + 1, dtype=np.int64)
    counts = np.bincount(edge_src_arr, minlength=n_nodes)
    np.cumsum(counts, out=indptr[1:])

    geometry_coords_arr = (
        np.array(geometry_flat, dtype=np.float64) if geometry_flat else np.zeros((0, 2))
    )
    old_offsets = np.array(geometry_offsets, dtype=np.int64)
    new_chunks = []
    new_offsets = [0]
    for old_edge_idx in order:
        s, e = old_offsets[old_edge_idx], old_offsets[old_edge_idx + 1]
        new_chunks.append(geometry_coords_arr[s:e])
        new_offsets.append(new_offsets[-1] + (e - s))
    new_geometry_coords = np.concatenate(new_chunks, axis=0) if new_chunks else np.zeros((0, 2))

    return CityGraphArrays(
        slug=slug,
        node_ids=np.array(node_ids, dtype=np.int64),
        node_lat=node_lat,
        node_lng=node_lng,
        node_id_to_index=node_id_to_index,
        indptr=indptr,
        indices=indices,
        edge_length_m=np.array(edge_length_m, dtype=np.float32)[order],
        edge_elevation_gain_m=np.array(edge_elevation_gain_m, dtype=np.float32)[order],
        edge_crime_density_score=np.array(edge_crime_density_score, dtype=np.float32)[order],
        edge_canopy_pct=np.array(edge_canopy_pct, dtype=np.float32)[order],
        edge_surface_score=np.array(edge_surface_score, dtype=np.float32)[order],
        edge_lighting_score=np.array(edge_lighting_score, dtype=np.float32)[order],
        edge_sidewalk_score=np.array(edge_sidewalk_score, dtype=np.float32)[order],
        edge_traffic_adjacency_score=np.array(edge_traffic_adjacency_score, dtype=np.float32)[order],
        edge_has_steps=np.array(edge_has_steps, dtype=bool)[order],
        edge_lts_tier=np.array(edge_lts_tier, dtype=np.int8)[order],
        edge_lts_tier_bike=np.array(edge_lts_tier_bike, dtype=np.int8)[order],
        edge_pqs_surface_mod_walk=np.array(edge_pqs_surface_mod_walk, dtype=np.float32)[order],
        edge_pqs_surface_mod_bike=np.array(edge_pqs_surface_mod_bike, dtype=np.float32)[order],
        edge_pqs_cycleway_rank=np.array(edge_pqs_cycleway_rank, dtype=np.int8)[order],
        edge_name_idx=np.array(edge_name_idx, dtype=np.int32)[order],
        name_pool=name_pool,
        geometry_coords=new_geometry_coords,
        geometry_offsets=np.array(new_offsets, dtype=np.int64),
    )


def _build_graph_and_kdtree_sync(slug: str, overpass: dict) -> Tuple[CityGraphArrays, cKDTree, List[int]]:
    """Runs in a worker process — see load_city_graph_async for why.

    Must stay a plain top-level function (not a closure/method) so it can be
    pickled across the process boundary for both 'spawn' (macOS/Windows) and
    'fork' (Linux) start methods.
    """
    arrays = _build_arrays_from_overpass(slug, overpass)
    kdtree, ids = _build_kdtree_from_arrays(arrays)
    return arrays, kdtree, ids


_BUILD_EXECUTOR: Optional[ProcessPoolExecutor] = None


def _get_build_executor() -> ProcessPoolExecutor:
    """Lazily create the single-worker process pool graph builds run in.

    Building a large city's graph (NetworkX construction over millions of
    nodes/edges) is pure CPU work with no I/O — run inline on the asyncio
    event loop, it blocks the ENTIRE server (every user, every city, even
    /health) for as long as the build takes. Confirmed live 2026-07-09:
    Chicago's build froze the whole backend for ~90 seconds. Offloading to
    a worker process fixes that.

    max_workers=1 serializes builds so two huge builds never compete for
    CPU/memory at once. max_tasks_per_child=1 (Python 3.11+; production
    runs 3.11-slim per the Dockerfile) kills and respawns the worker after
    every single build, so the OS guarantees full memory reclaim per city
    regardless of whether Python/glibc would have retained fragmented
    allocations otherwise — this sidesteps the malloc_trim reliability
    question entirely for the build/transient portion (the resident-cache
    eviction question is separate; see _evict_lru_until_under_budget). It
    also means a worker OOM only kills that one build — a catchable
    BrokenProcessPool in the main process — instead of taking the whole
    server down.
    """
    global _BUILD_EXECUTOR
    if _BUILD_EXECUTOR is None:
        kwargs: dict = {"max_workers": 1}
        if sys.version_info >= (3, 11):
            kwargs["max_tasks_per_child"] = 1
        _BUILD_EXECUTOR = ProcessPoolExecutor(**kwargs)
    return _BUILD_EXECUTOR


def nearest_node(slug: str, lat: float, lng: float) -> Optional[int]:
    cg = _graphs.get(slug)
    if cg is None or not cg.node_index_to_id:
        return None
    _touch(slug)
    _, idx = cg.node_kdtree.query([lat, lng])
    return int(cg.node_index_to_id[int(idx)])


def get_city_graph(slug: str) -> Optional[CityGraph]:
    cg = _graphs.get(slug)
    if cg is not None:
        _touch(slug)
    return cg


def get_loaded_slugs() -> List[str]:
    return list(_graphs.keys())


# ── Async load orchestration ─────────────────────────────────────────


async def load_city_graph_async(slug: str) -> Optional[CityGraph]:
    """Build (or rebuild) a city's pedestrian graph and store it in the registry.

    Skips entirely under memory pressure (see should_load_shed) — this is
    the single choke point every load path funnels through (organic
    requests, startup preload, the Pro warm-city endpoint), so gating it
    here makes the safeguard automatic for all current and future callers
    rather than relying on each call site to remember its own check.
    """
    cities = get_active_cities()
    city: Optional[ActiveCity] = cities.get(slug)
    if city is None:
        logger.warning("load_city_graph_async: unknown active city %s", slug)
        return None
    if should_load_shed():
        logger.info(
            "Load-shedding: skipping pedestrian graph load for %s — server under memory "
            "pressure, request(s) will fall back to the NLCD canopy-only tier",
            slug,
        )
        return None
    # Free headroom BEFORE the fetch/build, not after — see _evict_lru_until_under_budget.
    _evict_lru_until_under_budget()
    try:
        if postgis_enabled_for_city(slug):
            overpass = await _fetch_city_ways_postgis(slug, city.bbox)
        else:
            overpass = await _fetch_city_ways_overpass(slug, city.bbox)
    except Exception as e:
        logger.warning("Pedestrian graph fetch failed for %s: %s", slug, e)
        return None
    loop = asyncio.get_running_loop()
    try:
        arrays, kdtree, ids = await loop.run_in_executor(
            _get_build_executor(), _build_graph_and_kdtree_sync, slug, overpass
        )
    except BrokenProcessPool as e:
        # The worker died mid-build (e.g. OOM) — that's contained to this one
        # build, not the whole server. Drop the dead pool so the next call
        # creates a fresh one instead of reusing a broken executor.
        global _BUILD_EXECUTOR
        _BUILD_EXECUTOR = None
        logger.warning("Pedestrian graph build worker died for %s: %s", slug, e)
        return None
    if arrays.num_nodes == 0:
        logger.warning("Empty graph for %s — registry not updated", slug)
        return None
    cg = CityGraph(
        slug=slug, graph=CityGraphFacade(arrays), arrays=arrays,
        node_kdtree=kdtree, node_index_to_id=ids,
    )
    _graphs[slug] = cg
    _touch(slug)
    return cg


async def load_all_active_graphs() -> None:
    """Warm cities sequentially at startup until the memory budget is full.

    Stops rather than evicting-and-continuing once RSS is near budget —
    churning through the remaining cities at boot, each evicting the last,
    would just waste time without leaving anything extra warm. Whichever
    cities load first (iteration order of get_active_cities()) win the
    startup warm-cache; organic traffic naturally promotes others via the
    same LRU eviction as real requests come in.
    """
    for slug in get_active_cities().keys():
        rss = _current_rss_bytes()
        if rss is not None and rss >= MEMORY_BUDGET_BYTES:
            logger.info("Stopping startup graph preload: RSS %s at/over budget %s", rss, MEMORY_BUDGET_BYTES)
            break
        try:
            await load_city_graph_async(slug)
        except Exception as e:
            logger.exception("Failed to load graph for %s: %s", slug, e)


# ── Elevation + crime enrichment ─────────────────────────────────────


async def enrich_elevation(slug: str) -> None:
    """Stamp each node with elevation_m and recompute each edge's elevation_gain_m.

    Uses Open-Elevation in 100-node batches (free public service; ~1.5s per batch).
    Falls back silently if unreachable — edge elevation_gain_m stays at 0.
    """
    cg = _graphs.get(slug)
    if cg is None:
        return
    arrays = cg.arrays
    if arrays.num_nodes == 0:
        return
    elevations: Dict[int, float] = {}
    ids = arrays.node_ids.tolist()
    coords = list(zip(arrays.node_lat.tolist(), arrays.node_lng.tolist()))

    async with httpx.AsyncClient(timeout=20.0) as client:
        for chunk_start in range(0, len(coords), 100):
            chunk = coords[chunk_start:chunk_start + 100]
            chunk_ids = ids[chunk_start:chunk_start + 100]
            payload = {"locations": [{"latitude": la, "longitude": lo} for la, lo in chunk]}
            try:
                resp = await client.post(
                    "https://api.open-elevation.com/api/v1/lookup",
                    json=payload,
                )
                resp.raise_for_status()
                results = resp.json().get("results", [])
                for nid, item in zip(chunk_ids, results):
                    elevations[nid] = float(item.get("elevation") or 0.0)
            except Exception as e:
                logger.warning("Open-Elevation failed for %s chunk %d: %s", slug, chunk_start, e)
                break

    if not elevations:
        return
    # Stamp elevation_gain_m per edge, indexed by array position rather than
    # NetworkX edge iteration — same computation (max(0, downhill-to-uphill
    # delta) per directed edge), just reading/writing the array in place.
    elev_by_index = np.zeros(arrays.num_nodes, dtype=np.float64)
    for nid, elev in elevations.items():
        idx = arrays.index_of(nid)
        if idx is not None:
            elev_by_index[idx] = elev
    src_node_idx = np.repeat(np.arange(arrays.num_nodes), np.diff(arrays.indptr))
    dst_node_idx = arrays.indices.astype(np.int64)
    gain = np.maximum(0.0, elev_by_index[dst_node_idx] - elev_by_index[src_node_idx])
    arrays.edge_elevation_gain_m[:] = gain.astype(np.float32)
    logger.info("Elevation enriched for %s (%d nodes)", slug, len(elevations))


async def enrich_crime_density(slug: str) -> None:
    """Compute a crime_density_score per edge from cached city incidents.

    1.0 = no nearby incidents; lower = more incidents within 200m of edge midpoint.
    """
    cg = _graphs.get(slug)
    if cg is None:
        return
    city = get_active_cities().get(slug)
    if city is None or not city.has_crime_data:
        return
    from backend.safety import fetch_crime_incidents
    s, w, n, e = city.bbox
    incidents = await fetch_crime_incidents(s, w, n, e)
    if not incidents:
        return
    inc_coords = np.array([[i["lat"], i["lng"]] for i in incidents if i.get("lat") is not None])
    if inc_coords.size == 0:
        return
    inc_tree = cKDTree(inc_coords)
    # 200m ≈ 0.0018° at our latitudes — close enough for the KDTree query.
    radius_deg = 200.0 / 111_000.0

    arrays = cg.arrays
    num_edges = arrays.num_edges
    if num_edges == 0:
        return
    # Same midpoint definition as before: the coordinate at the middle INDEX
    # of each edge's own polyline (not a true geometric midpoint) — matches
    # `coords[len(coords) // 2]` exactly, just computed for every edge at
    # once instead of one Python loop iteration per edge.
    span_lengths = np.diff(arrays.geometry_offsets)
    has_geometry = span_lengths > 0
    mid_offsets = arrays.geometry_offsets[:-1] + (span_lengths // 2)

    counts = np.zeros(num_edges, dtype=np.int64)
    valid_edge_indices = np.nonzero(has_geometry)[0]
    if valid_edge_indices.size > 0:
        valid_midpoints = arrays.geometry_coords[mid_offsets[valid_edge_indices]]
        neighbor_lists = inc_tree.query_ball_point(valid_midpoints, r=radius_deg)
        counts[valid_edge_indices] = np.array([len(nb) for nb in neighbor_lists], dtype=np.int64)

    max_count = int(counts.max()) if num_edges else 0
    if max_count == 0:
        return
    density = counts.astype(np.float64) / max_count
    score = np.maximum(0.2, 1.0 - density)
    # Only overwrite scores for edges that were actually scored (had
    # geometry) — edges without it keep whatever score they already had,
    # matching the original's `continue`-before-recording behavior.
    arrays.edge_crime_density_score[has_geometry] = score[has_geometry].astype(np.float32)
    logger.info(
        "Crime density enriched for %s (%d edges, max=%d)",
        slug, int(has_geometry.sum()), max_count,
    )
