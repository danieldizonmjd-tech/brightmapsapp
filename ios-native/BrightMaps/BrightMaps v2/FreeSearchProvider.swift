import CoreLocation
import MapKit
import Observation

@Observable
final class FreeSearchProvider {

    private(set) var results: [MKMapItem] = []
    private var searchTask: Task<Void, Never>?

    func search(query: String, near region: MapKit.MKCoordinateRegion) {
        guard query.count >= 2 else {
            results = []
            return
        }

        searchTask?.cancel()
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }

            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = query
            request.region = region
            request.resultTypes = [.address, .pointOfInterest]

            do {
                #if DEBUG
                APIUsageTracker.shared.track(.mkLocalSearch)
                #endif
                let search = MKLocalSearch(request: request)
                let response = try await search.start()
                await MainActor.run {
                    self.results = response.mapItems
                }
            } catch {
                await MainActor.run { self.results = [] }
            }
        }
    }

    func cancel() {
        searchTask?.cancel()
        results = []
    }

    func searchPlaces(
        query: String,
        near coordinate: CLLocationCoordinate2D?,
        radiusMeters: CLLocationDistance = 10_000
    ) async -> [Place] {
        guard query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 else { return [] }
        let region = Self.region(near: coordinate, radiusMeters: radiusMeters)
        return await Self.searchPlaces(query: query, region: region, origin: coordinate)
    }

    static func searchPlaces(
        query: String,
        near coordinate: CLLocationCoordinate2D?,
        radiusMeters: CLLocationDistance = 10_000
    ) async -> [Place] {
        let region = Self.region(near: coordinate, radiusMeters: radiusMeters)
        return await searchPlaces(query: query, region: region, origin: coordinate)
    }

    static func searchPlaces(
        query: String,
        region: MapKit.MKCoordinateRegion,
        origin: CLLocationCoordinate2D?
    ) async -> [Place] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return [] }

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = trimmed
        request.region = region
        request.resultTypes = [.address, .pointOfInterest]

        do {
            #if DEBUG
            APIUsageTracker.shared.track(.mkLocalSearch)
            #endif
            let response = try await MKLocalSearch(request: request).start()
            return response.mapItems.prefix(20).map { item in
                place(from: item, origin: origin)
            }
        } catch {
            return []
        }
    }

    static func region(
        near coordinate: CLLocationCoordinate2D?,
        radiusMeters: CLLocationDistance = 10_000
    ) -> MapKit.MKCoordinateRegion {
        let center = coordinate ?? CLLocationCoordinate2D(latitude: 33.749, longitude: -84.388)
        let span = MapKit.MKCoordinateRegion(
            center: center,
            latitudinalMeters: radiusMeters * 2,
            longitudinalMeters: radiusMeters * 2
        ).span
        return MapKit.MKCoordinateRegion(center: center, span: span)
    }

    static func place(from item: MKMapItem, origin: CLLocationCoordinate2D?) -> Place {
        let coordinate = item.placemark.coordinate
        let distanceMiles: Double
        if let origin {
            let from = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
            let to = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
            distanceMiles = from.distance(from: to) / 1609.344
        } else {
            distanceMiles = 0
        }

        let address = item.placemark.title ?? [
            item.placemark.thoroughfare,
            item.placemark.locality,
            item.placemark.administrativeArea
        ].compactMap { $0 }.joined(separator: ", ")

        return Place(
            id: UUID(),
            placeId: nil,
            name: item.name ?? address.ifEmpty("Selected place"),
            address: address,
            coordinate: coordinate,
            category: category(for: item.pointOfInterestCategory),
            rating: 0,
            distance: distanceMiles,
            isOpen: nil,
            hours: "",
            description: item.url?.host ?? ""
        )
    }

    private static func category(for category: MKPointOfInterestCategory?) -> String {
        switch category {
        case .restaurant:
            return "restaurant"
        case .cafe:
            return "cafe"
        case .bakery:
            return "bakery"
        case .brewery, .winery, .nightlife:
            return "bar"
        case .foodMarket:
            return "grocery"
        case .gasStation:
            return "gas"
        case .store:
            return "store"
        case .park, .nationalPark:
            return "park"
        case .beach:
            return "beach"
        case .campground:
            return "campground"
        case .publicTransport:
            return "transit"
        case .airport:
            return "airport"
        case .hotel:
            return "hotel"
        case .hospital:
            return "hospital"
        case .pharmacy:
            return "pharmacy"
        case .bank:
            return "bank"
        case .atm:
            return "atm"
        case .parking:
            return "parking"
        case .movieTheater, .theater:
            return "cinema"
        case .museum:
            return "museum"
        case .amusementPark, .aquarium, .zoo:
            return "attraction"
        case .school:
            return "school"
        case .university:
            return "university"
        case .library:
            return "library"
        case .fitnessCenter:
            return "gym"
        case .stadium:
            return "stadium"
        case .laundry:
            return "laundry"
        case .restroom:
            return "restroom"
        case .marina:
            return "marina"
        case .carRental:
            return "car_rental"
        case .evCharger:
            return "ev_charger"
        case .fireStation:
            return "fire_station"
        case .police:
            return "police"
        case .postOffice:
            return "post_office"
        default:
            return "place"
        }
    }
}

private extension String {
    func ifEmpty(_ fallback: String) -> String {
        isEmpty ? fallback : self
    }
}
