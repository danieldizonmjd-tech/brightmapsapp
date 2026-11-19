"""65.9% of the 22.3M ingested buildings default to a flat 4.0m height
because they have no real `height` or `building:levels` OSM tag. That
default was blind to building type, so a 5-story downtown building and a
1-story house were modeled identically — flattening the sun-angle shadow
math regardless of the underlying trig being correct. This estimates from
the OSM `building=*` type tag instead of one flat number for everything.
"""
from backend.data.ingest.ingest_spatial import (
    DEFAULT_BUILDING_HEIGHT_M,
    estimate_building_height_m,
    extract_height_m,
)


def test_house_estimates_two_story_height():
    assert estimate_building_height_m("house") == 6.0


def test_apartments_estimates_mid_rise_height():
    assert estimate_building_height_m("apartments") == 12.0


def test_commercial_and_retail_estimate_low_rise_height():
    assert estimate_building_height_m("commercial") == 9.0
    assert estimate_building_height_m("retail") == 9.0


def test_industrial_estimates_warehouse_height():
    assert estimate_building_height_m("industrial") == 8.0


def test_garage_estimates_small_structure_height():
    assert estimate_building_height_m("garage") == 3.0


def test_skyscraper_estimates_tall_height():
    assert estimate_building_height_m("skyscraper") == 100.0


def test_generic_yes_tag_and_missing_tag_use_default():
    assert estimate_building_height_m("yes") == DEFAULT_BUILDING_HEIGHT_M
    assert estimate_building_height_m(None) == DEFAULT_BUILDING_HEIGHT_M
    assert estimate_building_height_m("") == DEFAULT_BUILDING_HEIGHT_M


def test_case_insensitive():
    assert estimate_building_height_m("House") == 6.0
    assert estimate_building_height_m("APARTMENTS") == 12.0


def test_extract_height_m_prefers_real_height_tag_over_estimate():
    assert extract_height_m({"height": "22.5", "building": "house"}) == 22.5


def test_extract_height_m_prefers_levels_over_type_estimate():
    assert extract_height_m({"building:levels": "4", "building": "house"}) == 14.0


def test_extract_height_m_falls_back_to_type_estimate():
    assert extract_height_m({"building": "apartments"}) == 12.0
    assert extract_height_m({}) == DEFAULT_BUILDING_HEIGHT_M
