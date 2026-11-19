import SwiftUI

// MARK: - VerifiedShadeCity
// Shared between SettingsView (Home City picker) and OnboardingView (city
// coverage screen) so both surfaces show the exact same 25-city list and
// coverage preview.

struct VerifiedShadeCity: Identifiable, Equatable {
    let name: String
    let slug: String
    let minLon: Double
    let minLat: Double
    let maxLon: Double
    let maxLat: Double
    let timezone: String

    var id: String { slug }
    var centerLon: Double { (minLon + maxLon) / 2.0 }
    var centerLat: Double { (minLat + maxLat) / 2.0 }
    var lonSpan: Double { maxLon - minLon }
    var latSpan: Double { maxLat - minLat }

    var coordinateSummary: String {
        String(format: "%.1f, %.1f to %.1f, %.1f", minLat, minLon, maxLat, maxLon)
    }

    static func city(for slug: String) -> VerifiedShadeCity? {
        all.first { $0.slug == slug }
    }

    static let all: [VerifiedShadeCity] = [
        .init(name: "Atlanta", slug: "atlanta", minLon: -84.9, minLat: 33.4, maxLon: -84.0, maxLat: 34.2, timezone: "America/New_York"),
        .init(name: "Austin", slug: "austin", minLon: -98.1, minLat: 30.0, maxLon: -97.4, maxLat: 30.7, timezone: "America/Chicago"),
        .init(name: "Birmingham", slug: "birmingham", minLon: -87.1, minLat: 33.3, maxLon: -86.5, maxLat: 33.7, timezone: "America/Chicago"),
        .init(name: "Boston", slug: "boston", minLon: -71.5, minLat: 42.1, maxLon: -70.8, maxLat: 42.6, timezone: "America/New_York"),
        .init(name: "Charleston", slug: "charleston", minLon: -80.3, minLat: 32.6, maxLon: -79.8, maxLat: 33.0, timezone: "America/New_York"),
        .init(name: "Charlotte", slug: "charlotte", minLon: -81.2, minLat: 35.0, maxLon: -80.5, maxLat: 35.5, timezone: "America/New_York"),
        .init(name: "Chicago", slug: "chicago", minLon: -88.3, minLat: 41.5, maxLon: -87.5, maxLat: 42.3, timezone: "America/Chicago"),
        .init(name: "Dallas", slug: "dallas", minLon: -97.5, minLat: 32.4, maxLon: -96.4, maxLat: 33.3, timezone: "America/Chicago"),
        .init(name: "Denver", slug: "denver", minLon: -105.3, minLat: 39.5, maxLon: -104.6, maxLat: 40.0, timezone: "America/Denver"),
        .init(name: "Houston", slug: "houston", minLon: -95.9, minLat: 29.4, maxLon: -94.9, maxLat: 30.2, timezone: "America/Chicago"),
        .init(name: "Los Angeles", slug: "los_angeles", minLon: -118.7, minLat: 33.7, maxLon: -117.6, maxLat: 34.4, timezone: "America/Los_Angeles"),
        .init(name: "Miami", slug: "miami", minLon: -80.7, minLat: 25.4, maxLon: -80.0, maxLat: 26.3, timezone: "America/New_York"),
        .init(name: "Nashville", slug: "nashville", minLon: -87.1, minLat: 35.9, maxLon: -86.4, maxLat: 36.4, timezone: "America/Chicago"),
        .init(name: "New Orleans", slug: "new_orleans", minLon: -90.4, minLat: 29.8, maxLon: -89.6, maxLat: 30.2, timezone: "America/Chicago"),
        .init(name: "New York City", slug: "nyc", minLon: -74.5, minLat: 40.4, maxLon: -73.6, maxLat: 41.1, timezone: "America/New_York"),
        .init(name: "Philadelphia", slug: "philadelphia", minLon: -75.5, minLat: 39.8, maxLon: -74.9, maxLat: 40.2, timezone: "America/New_York"),
        .init(name: "Phoenix", slug: "phoenix", minLon: -112.8, minLat: 33.0, maxLon: -111.5, maxLat: 33.9, timezone: "America/Phoenix"),
        .init(name: "Portland", slug: "portland", minLon: -123.0, minLat: 45.3, maxLon: -122.3, maxLat: 45.7, timezone: "America/Los_Angeles"),
        .init(name: "Salt Lake City", slug: "salt_lake_city", minLon: -112.2, minLat: 40.4, maxLon: -111.6, maxLat: 40.9, timezone: "America/Denver"),
        .init(name: "San Diego", slug: "san_diego", minLon: -117.4, minLat: 32.5, maxLon: -116.8, maxLat: 33.1, timezone: "America/Los_Angeles"),
        .init(name: "San Francisco", slug: "san_francisco", minLon: -122.6, minLat: 37.4, maxLon: -121.7, maxLat: 38.0, timezone: "America/Los_Angeles"),
        .init(name: "Savannah", slug: "savannah", minLon: -81.4, minLat: 31.9, maxLon: -80.9, maxLat: 32.2, timezone: "America/New_York"),
        .init(name: "Seattle", slug: "seattle", minLon: -122.5, minLat: 47.3, maxLon: -121.9, maxLat: 47.8, timezone: "America/Los_Angeles"),
        .init(name: "Tampa", slug: "tampa", minLon: -82.8, minLat: 27.7, maxLon: -82.1, maxLat: 28.2, timezone: "America/New_York"),
        .init(name: "Washington DC", slug: "washington_dc", minLon: -77.5, minLat: 38.7, maxLon: -76.8, maxLat: 39.2, timezone: "America/New_York")
    ]
}

// VerifiedShadeCoveragePreview and its map now live in CityBBoxMapPreview.swift
// (a real embedded map with the bbox overlaid, replacing the earlier
// abstract grid-and-rectangle diagram).
