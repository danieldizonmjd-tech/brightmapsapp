from backend.google_environment import google_weather_code, parse_google_air_quality, parse_google_pollen


def test_parse_google_air_quality_prefers_local_epa_index():
    parsed = parse_google_air_quality(
        {
            "dateTime": "2026-05-12T12:00:00Z",
            "regionCode": "us",
            "indexes": [
                {"code": "uaqi", "aqi": 63, "category": "Moderate air quality", "dominantPollutant": "pm25"},
                {"code": "usa_epa", "aqi": 42, "category": "Good air quality", "dominantPollutant": "o3"},
            ],
            "pollutants": [
                {"code": "pm25", "concentration": {"value": 7.4}},
                {"code": "o3", "concentration": {"value": 31.0}},
            ],
            "healthRecommendations": {"generalPopulation": "Enjoy outdoor activity."},
        }
    )

    assert parsed["source"] == "google_air_quality"
    assert parsed["aqi"] == 42
    assert parsed["label"] == "Good air quality"
    assert parsed["dominant_pollutant"] == "o3"
    assert parsed["pm25"] == 7.4
    assert parsed["aqi_score"] == 1.0


def test_parse_google_pollen_uses_highest_upi_type():
    parsed = parse_google_pollen(
        {
            "regionCode": "US",
            "dailyInfo": [
                {
                    "date": {"year": 2026, "month": 5, "day": 12},
                    "pollenTypeInfo": [
                        {"code": "TREE", "displayName": "Tree", "indexInfo": {"value": 2, "category": "Moderate"}},
                        {"code": "GRASS", "displayName": "Grass", "indexInfo": {"value": 5, "category": "Very High"}},
                    ],
                }
            ],
        }
    )

    assert parsed["source"] == "google_pollen"
    assert parsed["upi"] == 5
    assert parsed["category"] == "Very High"
    assert parsed["score"] == 0.0
    assert parsed["types"]["grass"]["value"] == 5


def test_google_weather_condition_maps_to_wmo_style_code():
    assert google_weather_code("CLEAR") == 0
    assert google_weather_code("PARTLY_CLOUDY") == 2
    assert google_weather_code("HEAVY_RAIN") == 61
    assert google_weather_code("THUNDERSTORM") == 95
