"""NLCD_TIER2_ENABLED=0 must block the raster read regardless of which
caller reaches sample_canopy_along_route(). A production incident showed
the kill switch checked in only ONE of two call sites (route_shade.py's
_compute_tier2_nlcd_national) while a second, ungated call site
(routing.py's _national_nlcd_route_shade) crashed the whole process twice
in a row via an uncatchable libtiff SIGABRT even with the switch set. The
check now lives inside sample_canopy_along_route() itself so it's
authoritative for every current and future caller."""
import os
from unittest.mock import patch

from backend.shade.nlcd_national import sample_canopy_along_route


def test_kill_switch_blocks_raster_open_entirely():
    with patch.dict(os.environ, {"NLCD_TIER2_ENABLED": "0"}):
        with patch("backend.shade.nlcd_national._open_nlcd_dataset") as mock_open:
            result = sample_canopy_along_route([(-87.65, 41.85), (-87.66, 41.86)])
    mock_open.assert_not_called()
    assert result["avg_shade_percent"] == 0.0
    assert result["shade_available"] is False


def test_default_enabled_still_opens_dataset():
    with patch.dict(os.environ, {}, clear=False):
        os.environ.pop("NLCD_TIER2_ENABLED", None)
        with patch("backend.shade.nlcd_national._open_nlcd_dataset", return_value=None) as mock_open:
            sample_canopy_along_route([(-87.65, 41.85), (-87.66, 41.86)])
    mock_open.assert_called_once()
