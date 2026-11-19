"""Rolling per-phase latency metrics for the perf budget contract."""
from collections import deque
from threading import Lock
from typing import Deque, Dict

_metrics: Dict[str, Deque[float]] = {}
_lock = Lock()


def record(phase: str, duration_s: float) -> None:
    """Append a single observation. Bounded ring buffer (500 entries per phase)."""
    if duration_s < 0 or duration_s > 600:
        return
    with _lock:
        dq = _metrics.setdefault(phase, deque(maxlen=500))
        dq.append(duration_s)


def snapshot() -> Dict[str, Dict[str, float]]:
    """Return p50/p95/p99 + sample count for every recorded phase."""
    out: Dict[str, Dict[str, float]] = {}
    with _lock:
        for phase, dq in _metrics.items():
            if not dq:
                continue
            arr = sorted(dq)
            n = len(arr)
            out[phase] = {
                "n": n,
                "p50": arr[n // 2],
                "p95": arr[int(n * 0.95)] if n > 1 else arr[0],
                "p99": arr[int(n * 0.99)] if n >= 100 else arr[-1],
                "max": arr[-1],
                "min": arr[0],
            }
    return out


def reset() -> None:
    with _lock:
        _metrics.clear()
