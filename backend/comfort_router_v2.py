"""Comfort Router v2 — weighted A* over a pedestrian graph.

Inputs:
    graph        : NetworkX MultiDiGraph from pedestrian_graph (with baked weights).
    start_node   : OSM node id (from pedestrian_graph.nearest_node).
    end_node     : OSM node id.
    weights      : Dict[str, float] preference weights (default below).
    hour         : Hour-of-day (0..23) for shade selection.
    k            : Number of diverse paths to return.

Output:
    List[ComfortPath]: ranked by composite comfort score, with diverse edges.

Diversity comes from a Yen-style variant: after each shortest path is found,
edges used in that path are penalized in subsequent A* runs (multiplicative
edge-cost bump). This produces overlap-light alternatives without exhaustive
k-shortest-paths enumeration.

Per-request runtime target: <200ms on the ATL+PGH graph for typical 2–5km
walks.
"""
from __future__ import annotations

import heapq
import math
from dataclasses import dataclass, field
from typing import Dict, List, Optional, Tuple

import networkx as nx

WALKING_SPEED_M_S = 1.35

DEFAULT_WEIGHTS: Dict[str, float] = {
    "shade": 0.25,
    "safety": 0.20,
    "elevation": 0.15,
    "surface": 0.10,
    "lighting": 0.10,
    "sidewalk": 0.10,
    "traffic": 0.10,
}


@dataclass
class ComfortPath:
    nodes: List[int]
    geometry: List[Tuple[float, float]]
    length_m: float
    duration_s: float
    elevation_gain_m: float
    comfort_score: float
    shade_score: float
    safety_score: float
    surface_score: float
    lighting_score: float
    sidewalk_score: float
    label: str = ""
    via_names: List[str] = field(default_factory=list)

    def to_dict(self) -> dict:
        return {
            "nodes": self.nodes,
            "geometry": [[lat, lng] for lat, lng in self.geometry],
            "length_m": self.length_m,
            "duration_s": self.duration_s,
            "elevation_gain_m": self.elevation_gain_m,
            "comfort_score": self.comfort_score,
            "shade_score": self.shade_score,
            "safety_score": self.safety_score,
            "surface_score": self.surface_score,
            "lighting_score": self.lighting_score,
            "sidewalk_score": self.sidewalk_score,
            "label": self.label,
            "via_names": self.via_names,
        }


def _edge_shade_fraction(data: dict) -> float:
    """Canopy-based shade fraction for one edge.

    There's no real per-hour building-shadow signal baked into the graph
    (that would need actual sun-position modeling per edge, which isn't
    implemented) — canopy coverage is the only shade data available here,
    and it doesn't vary by hour, so there's nothing gained from storing 24
    identical copies of it per edge. That used to be exactly what
    shade_by_hour was: the same value repeated 24 times, at real memory
    cost across a multi-million-edge city graph.
    """
    canopy_pct = data.get("avg_canopy_pct")
    return float(canopy_pct) / 100.0 if canopy_pct is not None else 0.5


def _edge_discomfort(data: dict, weights: Dict[str, float], hour: int) -> float:
    """0.0 (perfectly comfortable) to ~1.0+ (very uncomfortable).

    `hour` is threaded through from find_comfort_paths()'s public signature
    but no longer used here — shade is canopy-only (see _edge_shade_fraction)
    and has no hourly signal to look up.
    """
    shade = _edge_shade_fraction(data)

    length = max(1.0, float(data.get("length_m") or 0.0))
    elev_gain = float(data.get("elevation_gain_m") or 0.0)
    # 5% grade -> normalized 1.0 elevation penalty.
    elev_penalty = min(1.0, (elev_gain / length) * 20.0)

    penalty = (
        weights.get("shade", 0.0) * (1.0 - shade)
        + weights.get("safety", 0.0) * (1.0 - float(data.get("crime_density_score") or 1.0))
        + weights.get("elevation", 0.0) * elev_penalty
        + weights.get("surface", 0.0) * (1.0 - float(data.get("surface_score") or 1.0))
        + weights.get("lighting", 0.0) * (1.0 - float(data.get("lighting_score") or 1.0))
        + weights.get("sidewalk", 0.0) * (1.0 - float(data.get("sidewalk_score") or 1.0))
        + weights.get("traffic", 0.0) * (1.0 - float(data.get("traffic_adjacency_score") or 1.0))
    )
    if data.get("has_steps"):
        penalty += 0.5  # large penalty: avoid stairs unless no other path.
    return penalty


def _edge_cost(
    data: dict, weights: Dict[str, float], hour: int,
    penalized_edges: Optional[Dict[Tuple[int, int, int], float]] = None,
    edge_id: Optional[Tuple[int, int, int]] = None,
) -> float:
    base = float(data.get("length_m") or 0.0)
    pen = _edge_discomfort(data, weights, hour)
    cost = base * (1.0 + pen)
    if penalized_edges and edge_id is not None and edge_id in penalized_edges:
        cost *= (1.0 + penalized_edges[edge_id])
    return cost


def _haversine_m(a: Tuple[float, float], b: Tuple[float, float]) -> float:
    R = 6371000.0
    lat1, lng1 = a
    lat2, lng2 = b
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lng2 - lng1)
    h = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * R * math.asin(math.sqrt(h))


def _astar(
    g: nx.MultiDiGraph, start: int, end: int,
    weights: Dict[str, float], hour: int,
    penalized_edges: Optional[Dict[Tuple[int, int, int], float]],
) -> Optional[List[int]]:
    if start == end:
        return [start]
    if start not in g or end not in g:
        return None
    end_coord = (g.nodes[end]["lat"], g.nodes[end]["lng"])

    def heuristic(n: int) -> float:
        return _haversine_m((g.nodes[n]["lat"], g.nodes[n]["lng"]), end_coord)

    open_heap: List[Tuple[float, int, int]] = []
    # Tiebreaker sequence id avoids comparing node ids for heap stability.
    seq = 0
    heapq.heappush(open_heap, (heuristic(start), seq, start))
    gscore: Dict[int, float] = {start: 0.0}
    came_from: Dict[int, Tuple[int, int]] = {}
    closed: set[int] = set()

    while open_heap:
        _, _, cur = heapq.heappop(open_heap)
        if cur == end:
            path = [cur]
            while cur in came_from:
                cur, _ = came_from[cur]
                path.append(cur)
            return list(reversed(path))
        if cur in closed:
            continue
        closed.add(cur)
        for _, nxt, k, data in g.out_edges(cur, keys=True, data=True):
            edge_id = (cur, nxt, k)
            cost = _edge_cost(data, weights, hour, penalized_edges, edge_id)
            tentative = gscore[cur] + cost
            if tentative < gscore.get(nxt, math.inf):
                gscore[nxt] = tentative
                came_from[nxt] = (cur, k)
                seq += 1
                heapq.heappush(open_heap, (tentative + heuristic(nxt), seq, nxt))
    return None


def _path_to_comfortpath(
    g: nx.MultiDiGraph, node_path: List[int],
    weights: Dict[str, float], hour: int,
) -> ComfortPath:
    length_m = 0.0
    elev_gain = 0.0
    shade_acc = surf_acc = safe_acc = light_acc = side_acc = 0.0
    geometry: List[Tuple[float, float]] = []
    name_lengths: Dict[str, float] = {}

    for u, v in zip(node_path[:-1], node_path[1:]):
        if v not in g[u]:
            continue
        # Pick the cheapest parallel edge for this pair.
        best_k = None
        best_cost = math.inf
        for k, data in g[u][v].items():
            c = _edge_cost(data, weights, hour)
            if c < best_cost:
                best_cost, best_k = c, k
        if best_k is None:
            continue
        data = g[u][v][best_k]
        length_m += data["length_m"]
        elev_gain += float(data.get("elevation_gain_m") or 0.0)
        shade = _edge_shade_fraction(data)
        shade_acc += shade * data["length_m"]
        surf_acc += float(data.get("surface_score") or 1.0) * data["length_m"]
        safe_acc += float(data.get("crime_density_score") or 1.0) * data["length_m"]
        light_acc += float(data.get("lighting_score") or 1.0) * data["length_m"]
        side_acc += float(data.get("sidewalk_score") or 1.0) * data["length_m"]
        name = str(data.get("name") or "").strip()
        if name and len(name) <= 64:
            name_lengths[name] = name_lengths.get(name, 0.0) + float(data["length_m"])
        coords = data.get("geometry") or []
        if not geometry and coords:
            geometry.append(coords[0])
        geometry.extend(coords[1:])

    if length_m <= 0.0:
        return ComfortPath(
            nodes=node_path, geometry=[], length_m=0.0, duration_s=0.0,
            elevation_gain_m=0.0, comfort_score=0.0,
            shade_score=0.0, safety_score=0.0, surface_score=0.0,
            lighting_score=0.0, sidewalk_score=0.0,
        )

    shade_score = shade_acc / length_m
    surf_score = surf_acc / length_m
    safe_score = safe_acc / length_m
    light_score = light_acc / length_m
    side_score = side_acc / length_m
    via_names = [
        name for name, _length in sorted(
            name_lengths.items(),
            key=lambda item: (-item[1], item[0].lower()),
        )
    ][:4]

    weight_keys = ("shade", "safety", "surface", "lighting", "sidewalk")
    total_w = sum(weights.get(k, 0.0) for k in weight_keys) or 1.0
    composite = (
        weights.get("shade", 0.0) * shade_score
        + weights.get("safety", 0.0) * safe_score
        + weights.get("surface", 0.0) * surf_score
        + weights.get("lighting", 0.0) * light_score
        + weights.get("sidewalk", 0.0) * side_score
    )
    comfort_score = max(0.0, min(1.0, composite / total_w))

    return ComfortPath(
        nodes=node_path,
        geometry=geometry,
        length_m=length_m,
        duration_s=length_m / WALKING_SPEED_M_S,
        elevation_gain_m=elev_gain,
        comfort_score=comfort_score,
        shade_score=shade_score,
        safety_score=safe_score,
        surface_score=surf_score,
        lighting_score=light_score,
        sidewalk_score=side_score,
        via_names=via_names,
    )


def find_comfort_paths(
    g: nx.MultiDiGraph, start_node: int, end_node: int,
    k: int = 3,
    weights: Optional[Dict[str, float]] = None,
    hour: int = 12,
) -> List[ComfortPath]:
    """Find up to `k` diverse comfort-weighted paths from start_node to end_node."""
    merged_weights: Dict[str, float] = {**DEFAULT_WEIGHTS, **(weights or {})}
    paths: List[ComfortPath] = []
    penalized: Dict[Tuple[int, int, int], float] = {}

    for _ in range(max(1, k)):
        node_path = _astar(g, start_node, end_node, merged_weights, hour, penalized)
        if not node_path or len(node_path) < 2:
            break
        cp = _path_to_comfortpath(g, node_path, merged_weights, hour)
        if cp.length_m <= 0:
            break
        paths.append(cp)
        # Penalize edges in this path (both directions, since pedestrian edges are
        # bidirectional) to encourage diversity in subsequent searches.
        for u, v in zip(node_path[:-1], node_path[1:]):
            if v in g[u]:
                for kk in g[u][v].keys():
                    penalized[(u, v, kk)] = penalized.get((u, v, kk), 0.0) + 1.5
            if u in g[v]:
                for kk in g[v][u].keys():
                    penalized[(v, u, kk)] = penalized.get((v, u, kk), 0.0) + 1.5

    # Label routes by score profile (fastest = shortest duration; shadiest = max shade).
    if paths:
        fastest = min(paths, key=lambda p: p.duration_s)
        fastest.label = "fastest"
        remaining = [p for p in paths if p.label == ""]
        if remaining:
            shadiest = max(remaining, key=lambda p: p.shade_score)
            if shadiest.shade_score > 0.05:
                shadiest.label = "shadiest"
        for p in paths:
            if p.label == "":
                p.label = "comfort"
    return paths


# ── Array-based path (production) ────────────────────────────────────
#
# Everything below is the same algorithm as above — heap-based A*, same
# edge-cost formula, same Yen-style edge-penalty diversity mechanism, same
# path scoring/aggregation — ported to read from a CityGraphArrays instead
# of an nx.MultiDiGraph. The functions above are kept exactly as they were
# for build_synthetic_graph()-based tests and backward compatibility; they
# are not on the production call path anymore (see pedestrian_graph.py's
# CityGraphArrays for why: an nx graph of a large city cost 8+GB resident).
# ComfortPath.nodes stays in ORIGINAL OSM node-id space throughout, exactly
# as before — arrays are used only for internal search-loop speed, the
# external contract is unchanged.

from backend.pedestrian_graph import CityGraphArrays  # noqa: E402


def _edge_shade_fraction_arr(arr: "CityGraphArrays", edge_idx: int) -> float:
    canopy_pct = arr.edge_canopy_pct[edge_idx]
    if math.isnan(canopy_pct):
        return 0.5
    return float(canopy_pct) / 100.0


def _edge_discomfort_arr(arr: "CityGraphArrays", edge_idx: int, weights: Dict[str, float]) -> float:
    shade = _edge_shade_fraction_arr(arr, edge_idx)
    length = max(1.0, float(arr.edge_length_m[edge_idx]))
    elev_gain = float(arr.edge_elevation_gain_m[edge_idx])
    elev_penalty = min(1.0, (elev_gain / length) * 20.0)

    penalty = (
        weights.get("shade", 0.0) * (1.0 - shade)
        + weights.get("safety", 0.0) * (1.0 - float(arr.edge_crime_density_score[edge_idx] or 1.0))
        + weights.get("elevation", 0.0) * elev_penalty
        + weights.get("surface", 0.0) * (1.0 - float(arr.edge_surface_score[edge_idx] or 1.0))
        + weights.get("lighting", 0.0) * (1.0 - float(arr.edge_lighting_score[edge_idx] or 1.0))
        + weights.get("sidewalk", 0.0) * (1.0 - float(arr.edge_sidewalk_score[edge_idx] or 1.0))
        + weights.get("traffic", 0.0) * (1.0 - float(arr.edge_traffic_adjacency_score[edge_idx] or 1.0))
    )
    if arr.edge_has_steps[edge_idx]:
        penalty += 0.5  # large penalty: avoid stairs unless no other path.
    return penalty


def _edge_cost_arr(
    arr: "CityGraphArrays", edge_idx: int, weights: Dict[str, float],
    penalized_edges: Optional[Dict[int, float]] = None,
) -> float:
    base = float(arr.edge_length_m[edge_idx])
    pen = _edge_discomfort_arr(arr, edge_idx, weights)
    cost = base * (1.0 + pen)
    if penalized_edges and edge_idx in penalized_edges:
        cost *= (1.0 + penalized_edges[edge_idx])
    return cost


def _astar_arr(
    arr: "CityGraphArrays", start_idx: int, end_idx: int,
    weights: Dict[str, float],
    penalized_edges: Optional[Dict[int, float]],
) -> Optional[List[int]]:
    """Same algorithm as _astar, operating on array indices for speed.
    Returns a list of NODE INDICES — caller converts to original OSM ids."""
    if start_idx == end_idx:
        return [start_idx]

    end_lat = arr.node_lat[end_idx]
    end_lng = arr.node_lng[end_idx]

    def heuristic(idx: int) -> float:
        return _haversine_m((arr.node_lat[idx], arr.node_lng[idx]), (end_lat, end_lng))

    open_heap: List[Tuple[float, int, int]] = []
    seq = 0
    heapq.heappush(open_heap, (heuristic(start_idx), seq, start_idx))
    gscore: Dict[int, float] = {start_idx: 0.0}
    came_from: Dict[int, int] = {}
    closed: set[int] = set()

    while open_heap:
        _, _, cur = heapq.heappop(open_heap)
        if cur == end_idx:
            path = [cur]
            while cur in came_from:
                cur = came_from[cur]
                path.append(cur)
            return list(reversed(path))
        if cur in closed:
            continue
        closed.add(cur)
        s, e = arr.out_edge_range(cur)
        for edge_idx in range(s, e):
            nxt = int(arr.indices[edge_idx])
            cost = _edge_cost_arr(arr, edge_idx, weights, penalized_edges)
            tentative = gscore[cur] + cost
            if tentative < gscore.get(nxt, math.inf):
                gscore[nxt] = tentative
                came_from[nxt] = cur
                seq += 1
                heapq.heappush(open_heap, (tentative + heuristic(nxt), seq, nxt))
    return None


def _best_edge_between_arr(arr: "CityGraphArrays", u_idx: int, v_idx: int, weights: Dict[str, float]) -> Optional[int]:
    """Cheapest parallel edge from u_idx to v_idx — matches
    _path_to_comfortpath's `min(g[u][v].items(), key=cost)` selection."""
    s, e = arr.out_edge_range(u_idx)
    best_idx = None
    best_cost = math.inf
    for edge_idx in range(s, e):
        if int(arr.indices[edge_idx]) != v_idx:
            continue
        c = _edge_cost_arr(arr, edge_idx, weights)
        if c < best_cost:
            best_cost, best_idx = c, edge_idx
    return best_idx


def _path_to_comfortpath_arr(
    arr: "CityGraphArrays", index_path: List[int],
    weights: Dict[str, float],
) -> ComfortPath:
    length_m = 0.0
    elev_gain = 0.0
    shade_acc = surf_acc = safe_acc = light_acc = side_acc = 0.0
    geometry: List[Tuple[float, float]] = []
    name_lengths: Dict[str, float] = {}

    node_path_ids = [arr.original_id(i) for i in index_path]

    for u_idx, v_idx in zip(index_path[:-1], index_path[1:]):
        edge_idx = _best_edge_between_arr(arr, u_idx, v_idx, weights)
        if edge_idx is None:
            continue
        edge_length = float(arr.edge_length_m[edge_idx])
        length_m += edge_length
        elev_gain += float(arr.edge_elevation_gain_m[edge_idx])
        shade = _edge_shade_fraction_arr(arr, edge_idx)
        shade_acc += shade * edge_length
        surf_acc += float(arr.edge_surface_score[edge_idx] or 1.0) * edge_length
        safe_acc += float(arr.edge_crime_density_score[edge_idx] or 1.0) * edge_length
        light_acc += float(arr.edge_lighting_score[edge_idx] or 1.0) * edge_length
        side_acc += float(arr.edge_sidewalk_score[edge_idx] or 1.0) * edge_length
        name = arr.edge_name(edge_idx).strip()
        if name and len(name) <= 64:
            name_lengths[name] = name_lengths.get(name, 0.0) + edge_length
        coords = arr.edge_geometry(edge_idx)
        if not geometry and coords:
            geometry.append(coords[0])
        geometry.extend(coords[1:])

    if length_m <= 0.0:
        return ComfortPath(
            nodes=node_path_ids, geometry=[], length_m=0.0, duration_s=0.0,
            elevation_gain_m=0.0, comfort_score=0.0,
            shade_score=0.0, safety_score=0.0, surface_score=0.0,
            lighting_score=0.0, sidewalk_score=0.0,
        )

    shade_score = shade_acc / length_m
    surf_score = surf_acc / length_m
    safe_score = safe_acc / length_m
    light_score = light_acc / length_m
    side_score = side_acc / length_m
    via_names = [
        name for name, _length in sorted(
            name_lengths.items(),
            key=lambda item: (-item[1], item[0].lower()),
        )
    ][:4]

    weight_keys = ("shade", "safety", "surface", "lighting", "sidewalk")
    total_w = sum(weights.get(k, 0.0) for k in weight_keys) or 1.0
    composite = (
        weights.get("shade", 0.0) * shade_score
        + weights.get("safety", 0.0) * safe_score
        + weights.get("surface", 0.0) * surf_score
        + weights.get("lighting", 0.0) * light_score
        + weights.get("sidewalk", 0.0) * side_score
    )
    comfort_score = max(0.0, min(1.0, composite / total_w))

    return ComfortPath(
        nodes=node_path_ids,
        geometry=geometry,
        length_m=length_m,
        duration_s=length_m / WALKING_SPEED_M_S,
        elevation_gain_m=elev_gain,
        comfort_score=comfort_score,
        shade_score=shade_score,
        safety_score=safe_score,
        surface_score=surf_score,
        lighting_score=light_score,
        sidewalk_score=side_score,
        via_names=via_names,
    )


def find_comfort_paths_arr(
    arr: "CityGraphArrays", start_node: int, end_node: int,
    k: int = 3,
    weights: Optional[Dict[str, float]] = None,
    hour: int = 12,
) -> List[ComfortPath]:
    """Array-based equivalent of find_comfort_paths — same public contract
    (start_node/end_node are ORIGINAL OSM node ids, k diverse paths via
    edge-penalization, same fastest/shadiest/comfort labeling). This is
    what routing.py's _try_graph_router actually calls in production."""
    del hour  # unused — see _edge_discomfort's original docstring
    merged_weights: Dict[str, float] = {**DEFAULT_WEIGHTS, **(weights or {})}
    start_idx = arr.index_of(start_node)
    end_idx = arr.index_of(end_node)
    if start_idx is None or end_idx is None:
        return []

    paths: List[ComfortPath] = []
    penalized: Dict[int, float] = {}

    for _ in range(max(1, k)):
        index_path = _astar_arr(arr, start_idx, end_idx, merged_weights, penalized)
        if not index_path or len(index_path) < 2:
            break
        cp = _path_to_comfortpath_arr(arr, index_path, merged_weights)
        if cp.length_m <= 0:
            break
        paths.append(cp)
        for u_idx, v_idx in zip(index_path[:-1], index_path[1:]):
            s, e = arr.out_edge_range(u_idx)
            for edge_idx in range(s, e):
                if int(arr.indices[edge_idx]) == v_idx:
                    penalized[edge_idx] = penalized.get(edge_idx, 0.0) + 1.5
            s2, e2 = arr.out_edge_range(v_idx)
            for edge_idx in range(s2, e2):
                if int(arr.indices[edge_idx]) == u_idx:
                    penalized[edge_idx] = penalized.get(edge_idx, 0.0) + 1.5

    if paths:
        fastest = min(paths, key=lambda p: p.duration_s)
        fastest.label = "fastest"
        remaining = [p for p in paths if p.label == ""]
        if remaining:
            shadiest = max(remaining, key=lambda p: p.shade_score)
            if shadiest.shade_score > 0.05:
                shadiest.label = "shadiest"
        for p in paths:
            if p.label == "":
                p.label = "comfort"
    return paths
