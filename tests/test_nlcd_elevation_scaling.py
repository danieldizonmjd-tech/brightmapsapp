"""NLCD satellite canopy % has no discrete tree position/height, so true
geometric shadow projection isn't possible for it (unlike discrete OSM
trees or buildings). This applies a bounded scaling factor instead,
grounded in the same shadow_length_multiplier trig used everywhere else:
1.0x at a ~45 degree "baseline" sun angle, growing as the sun drops,
capped at 2.0x so it can't run away — reflecting that the same real
canopy % casts a wider ground shadow at low sun angles.
"""
from backend.shade.canopy import _nlcd_elevation_scale


def test_scale_is_baseline_at_45_degrees():
    assert _nlcd_elevation_scale(45.0) == 1.0


def test_scale_is_baseline_above_45_degrees():
    assert _nlcd_elevation_scale(60.0) == 1.0
    assert _nlcd_elevation_scale(90.0) == 1.0


def test_scale_grows_below_45_degrees():
    # 26.57 degrees is where 1/tan(elevation) hits the 2.0x cap (see below),
    # so these two points are chosen to sit clearly above that boundary —
    # both still on the rising part of the curve, not already saturated.
    assert _nlcd_elevation_scale(40.0) > 1.0
    assert _nlcd_elevation_scale(30.0) > _nlcd_elevation_scale(40.0)


def test_scale_is_capped_at_2x():
    # Below ~26.57 degrees elevation, 1/tan(elevation) alone would exceed
    # 2.0x — these are all in that saturated zone and must clamp equal,
    # not keep climbing.
    assert _nlcd_elevation_scale(20.0) == 2.0
    assert _nlcd_elevation_scale(10.0) == 2.0
    assert _nlcd_elevation_scale(1.0) == 2.0
