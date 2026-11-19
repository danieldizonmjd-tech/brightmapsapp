"""Google Places Details field-mask policy for BrightMaps.

The app calls Places Details only for paid users and only after an explicit tap.
This module centralizes field masks so no call can accidentally request the full
Places payload.
"""
from __future__ import annotations

from enum import Enum


class PlaceDetailContext(str, Enum):
    SEARCH_CARD = "search_result_card"
    ROUTE_WAYPOINT = "route_waypoint"
    PLACE_DETAIL_SCREEN = "place_detail_screen"


# Google Places API (New) field names. Keep photos and written reviews out of
# every policy; they are intentionally excluded from the paid tier.
FIELD_MASKS: dict[PlaceDetailContext, list[str]] = {
    PlaceDetailContext.SEARCH_CARD: [
        "id",
        "displayName",
        "formattedAddress",
        "location",
        "types",
    ],
    PlaceDetailContext.ROUTE_WAYPOINT: [
        "id",
        "displayName",
        "formattedAddress",
        "location",
        "types",
        "currentOpeningHours",
        "websiteUri",
    ],
    PlaceDetailContext.PLACE_DETAIL_SCREEN: [
        "id",
        "displayName",
        "formattedAddress",
        "location",
        "types",
        "currentOpeningHours",
        "websiteUri",
        "nationalPhoneNumber",
        "rating",
        "userRatingCount",
        "priceLevel",
    ],
}


def get_fields(context: str) -> list[str]:
    try:
        ctx = PlaceDetailContext(context)
    except ValueError:
        ctx = PlaceDetailContext.SEARCH_CARD
    return FIELD_MASKS[ctx]


def get_field_mask(context: str) -> str:
    return ",".join(get_fields(context))

