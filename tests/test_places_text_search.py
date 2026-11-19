from unittest.mock import AsyncMock, patch

import pytest

from backend import places_service


@pytest.mark.asyncio
async def test_text_search_uses_valid_bias_payload_and_sorts_by_distance() -> None:
    places_service._TEXT_SEARCH_CACHE.clear()
    response = AsyncMock()
    response.raise_for_status = lambda: None
    response.json = lambda: {
        "places": [
            {
                "id": "far",
                "displayName": {"text": "Far"},
                "location": {"latitude": 33.90, "longitude": -84.50},
            },
            {
                "id": "near",
                "displayName": {"text": "Near"},
                "location": {"latitude": 33.75, "longitude": -84.39},
            },
        ]
    }
    client = AsyncMock()
    client.post.return_value = response

    with patch.object(places_service, "PLACES_MOCK_MODE", False), patch.object(
        places_service, "GOOGLE_MAPS_API_KEY", "test-key"
    ), patch.object(places_service, "get_google_places_client", return_value=client):
        results = await places_service.fetch_places_text_search(
            "coffee", 33.749, -84.388, radius=5_000, max_results=20
        )

    body = client.post.await_args.kwargs["json"]
    assert "rankPreference" not in body
    assert body["pageSize"] == 20
    assert body["locationBias"]["circle"]["center"] == {
        "latitude": 33.749,
        "longitude": -84.388,
    }
    assert [place["place_id"] for place in results] == ["near", "far"]
    assert results[0]["distance_m"] < results[1]["distance_m"]
