import Foundation
import CoreLocation
import Combine
import StoreKit

struct CurrentWeatherSample {
    let temperatureF: Double
    let feelsLikeF: Double?
    let humidityPercent: Int?
    let windSpeedMPH: Double?
    let weatherCode: Int
    let isDay: Bool
    let uvIndex: Double
    let source: String
}

enum BrightMapsDeviceIdentity {
    static let userDefaultsKey = "brightmaps.device_id"
    static let headerName = "X-Device-ID"
    static let signedTransactionKey = "brightmaps.storekit.signed_transaction"
    static let signedTransactionHeaderName = "X-App-Store-Transaction"

    static var deviceID: String {
        if let existing = UserDefaults.standard.string(forKey: userDefaultsKey), !existing.isEmpty {
            return existing
        }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: userDefaultsKey)
        return id
    }

    static var hasProAccess: Bool {
        TierManager.shared.isPaid
    }

    static func apply(to request: inout URLRequest, authToken: String? = nil, forceDeviceIdentity: Bool = false) {
        let signedTransaction = UserDefaults.standard.string(forKey: signedTransactionKey)
        request.setValue(signedTransaction, forHTTPHeaderField: signedTransactionHeaderName)

        if forceDeviceIdentity {
            // Used when a caller has already tried an auth token and gotten a
            // 401 back — a stale/expired token needs to actually stop being
            // sent, not get silently re-attached from the ambient fallback
            // below (which previously made a "retry without the token" retry
            // with the exact same broken token, since an explicit `nil` here
            // is indistinguishable from "caller just didn't pass one" without
            // this flag — every retry 401'd identically and the intended
            // graceful fall-back to anonymous/free access never actually ran).
            request.setValue(deviceID, forHTTPHeaderField: headerName)
            request.setValue(nil, forHTTPHeaderField: "Authorization")
            return
        }

        let explicitToken = authToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Call sites that don't pass an explicit token (most read-only calls,
        // including Places autocomplete) still identify the signed-in user
        // when one exists — otherwise a signed-in Pro user with a not-yet-
        // resynced local StoreKit entitlement gets misidentified as a guest
        // on every request that forgot to thread the token through.
        let ambientToken = explicitToken.isEmpty
            ? (KeychainHelper.get(forKey: "brightmaps.access_token") ?? KeychainHelper.get(forKey: "bmSessionToken") ?? "")
            : explicitToken
        let trimmedToken = ambientToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedToken.isEmpty {
            request.setValue("Bearer \(trimmedToken)", forHTTPHeaderField: "Authorization")
            request.setValue(nil, forHTTPHeaderField: headerName)
        } else {
            request.setValue(deviceID, forHTTPHeaderField: headerName)
            request.setValue(nil, forHTTPHeaderField: "Authorization")
        }
    }

    static func request(url: URL, timeoutInterval: TimeInterval? = nil, authToken: String? = nil, forceDeviceIdentity: Bool = false) -> URLRequest {
        let request: URLRequest
        if let timeoutInterval {
            request = URLRequest(url: url, timeoutInterval: timeoutInterval)
        } else {
            request = URLRequest(url: url)
        }
        var mutable = request
        apply(to: &mutable, authToken: authToken, forceDeviceIdentity: forceDeviceIdentity)
        return mutable
    }
}

@MainActor
final class PurchaseManager: ObservableObject {
    static let shared = PurchaseManager()

    // Auto-renewable subscription only — no lifetime/one-time product.
    static let monthlyProductID = "com.brightmaps.app.monthly.pro"
    static let annualProductID = "com.brightmaps.app.annual.pro"
    static let proProductIDs: Set<String> = [monthlyProductID, annualProductID]

    @Published var isPro: Bool = false
    @Published var isGuest: Bool = true
    @Published var products: [Product] = []
    @Published var purchaseError: String?

    var deviceID: String { BrightMapsDeviceIdentity.deviceID }

    private var transactionUpdatesTask: Task<Void, Never>?

    private init() {
        #if DEBUG
        if LocalDebugConfig.forcedUserTier == .paid {
            isPro = true
            isGuest = false
        }
        #endif

        transactionUpdatesTask = Task { [weak self] in
            await self?.listenForTransactions()
        }
    }

    deinit {
        transactionUpdatesTask?.cancel()
    }

    func loadProducts() async {
        do {
            purchaseError = nil
            let requestedIDs = Array(Self.proProductIDs).sorted()
            products = try await Product.products(for: requestedIDs)
            let loadedIDs = products.map(\.id).sorted()
            if loadedIDs.isEmpty {
                purchaseError = "BrightMaps Pro products were not returned by StoreKit for this app build."
            }
        } catch {
            #if DEBUG
            print("DEBUG StoreKit products failed: bundle=\(Bundle.main.bundleIdentifier ?? "unknown") error=\(error.localizedDescription)")
            #endif
            purchaseError = "BrightMaps Pro is temporarily unavailable."
        }
    }

    func purchase(_ product: Product, accessToken: String?) async {
        let token = accessToken?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        purchaseError = nil

        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                let transaction = try checkVerified(verification)
                guard transaction.revocationDate == nil else {
                    isPro = false
                    isGuest = true
                    purchaseError = "This Pro purchase was revoked."
                    await transaction.finish()
                    return
                }
                let signedTransaction = verification.jwsRepresentation
                UserDefaults.standard.set(signedTransaction, forKey: BrightMapsDeviceIdentity.signedTransactionKey)
                try? await BrightMapsAPI.verifyEntitlement(
                    signedTransaction: signedTransaction,
                    token: token.isEmpty ? nil : token
                )
                isPro = true
                isGuest = false
                await transaction.finish()
            case .userCancelled:
                break
            case .pending:
                purchaseError = "Purchase is pending approval."
            @unknown default:
                purchaseError = "Purchase could not be completed."
            }
        } catch {
            purchaseError = error.localizedDescription
        }
    }

    func restorePurchases(accessToken: String?) async {
        do {
            try await AppStore.sync()
            await updateProStatus(accessToken: accessToken)
        } catch {
            purchaseError = error.localizedDescription
        }
    }

    func updateProStatus(accessToken: String? = nil) async {
        #if DEBUG
        if let forcedTier = LocalDebugConfig.forcedUserTier {
            isPro = forcedTier == .paid
            isGuest = !isPro
            await TierManager.shared.refreshTier()
            return
        }
        #endif

        do {
            for await result in Transaction.currentEntitlements {
                let transaction = try checkVerified(result)
                guard Self.proProductIDs.contains(transaction.productID) else { continue }
                let active = transaction.revocationDate == nil
                isPro = active
                isGuest = !active
                if active {
                    let signedTransaction = result.jwsRepresentation
                    UserDefaults.standard.set(signedTransaction, forKey: BrightMapsDeviceIdentity.signedTransactionKey)
                    try? await BrightMapsAPI.verifyEntitlement(
                        signedTransaction: signedTransaction,
                        token: accessToken
                    )
                } else {
                    UserDefaults.standard.removeObject(forKey: BrightMapsDeviceIdentity.signedTransactionKey)
                }
                return
            }
            isPro = false
            isGuest = true
            UserDefaults.standard.removeObject(forKey: BrightMapsDeviceIdentity.signedTransactionKey)
        } catch {
            isPro = false
            isGuest = true
            purchaseError = "Could not verify BrightMaps Pro."
        }
    }

    func signOutLocally() {
        #if DEBUG
        if LocalDebugConfig.forcedUserTier == .paid {
            isPro = true
            isGuest = false
            purchaseError = nil
            return
        }
        #endif

        isPro = false
        isGuest = true
        purchaseError = nil
    }

    private func listenForTransactions() async {
        for await result in Transaction.updates {
            do {
                let transaction = try checkVerified(result)
                if Self.proProductIDs.contains(transaction.productID) {
                    isPro = transaction.revocationDate == nil
                    isGuest = !isPro
                    if isPro {
                        UserDefaults.standard.set(
                            result.jwsRepresentation,
                            forKey: BrightMapsDeviceIdentity.signedTransactionKey
                        )
                    } else {
                        UserDefaults.standard.removeObject(forKey: BrightMapsDeviceIdentity.signedTransactionKey)
                    }
                }
                await transaction.finish()
            } catch {
                purchaseError = "Could not verify a StoreKit transaction."
            }
        }
    }

    private func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .verified(let safe):
            return safe
        case .unverified:
            throw NSError(
                domain: "BrightMapsStoreKit",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "StoreKit could not verify this purchase."]
            )
        }
    }
}

// MARK: - BrightMapsAPI

enum BrightMapsAPIError: Error, LocalizedError {
    case networkUnavailable
    case invalidResponse
    case notFound
    case rateLimited
    case serverUnavailable

    var errorDescription: String? {
        switch self {
        case .networkUnavailable: return "No internet connection."
        case .invalidResponse:    return "Unexpected server response."
        case .notFound:           return "Resource not found."
        case .rateLimited:        return "Search is being rate limited."
        case .serverUnavailable:  return "Search service is temporarily unavailable."
        }
    }
}

struct ReverseGeocodeResult: Decodable {
    let formattedAddress: String
    let streetAddress: String

    enum CodingKeys: String, CodingKey {
        case formattedAddress = "formatted_address"
        case streetAddress = "street_address"
    }
}

private struct PlaceReviewsResponse: Decodable {
    let placeId: String
    let photoRefs: [String]
    let reviews: [PlaceReview]

    enum CodingKeys: String, CodingKey {
        case placeId = "place_id"
        case photoRefs = "photo_refs"
        case reviews
    }
}

private struct PlaceEnrichmentCacheEntry {
    let enrichment: PlaceEnrichment
    let expiresAt: Date
}

actor PlaceEnrichmentCache {
    private var entries: [String: PlaceEnrichmentCacheEntry] = [:]
    private var inFlight: [String: Task<PlaceEnrichment?, Never>] = [:]
    private let ttl: TimeInterval = 24 * 60 * 60

    func enrichment(
        for placeId: String,
        loader: @escaping () async -> PlaceEnrichment?
    ) async -> PlaceEnrichment? {
        pruneExpired()
        if let entry = entries[placeId], entry.expiresAt > Date() {
            return entry.enrichment
        }
        if let task = inFlight[placeId] {
            return await task.value
        }

        let task = Task<PlaceEnrichment?, Never> {
            await loader()
        }
        inFlight[placeId] = task
        let enrichment = await task.value
        inFlight[placeId] = nil
        if let enrichment {
            entries[placeId] = PlaceEnrichmentCacheEntry(
                enrichment: enrichment,
                expiresAt: Date().addingTimeInterval(ttl)
            )
        }
        return enrichment
    }

    private func pruneExpired() {
        let now = Date()
        entries = entries.filter { $0.value.expiresAt > now }
    }
}

enum CoordinateCacheKey {
    static func rounded(_ value: Double, places: Int) -> Double {
        let factor = pow(10.0, Double(places))
        return (value * factor).rounded() / factor
    }

    static func nearby(lat: Double, lng: Double, radius: Int, type: String) -> String {
        "\(rounded(lat, places: 2)):\(rounded(lng, places: 2)):\(radius):\(type)"
    }

    static func reverse(lat: Double, lng: Double) -> String {
        "\(rounded(lat, places: 4)):\(rounded(lng, places: 4))"
    }
}

struct BrightMapsAPI {

    static let apiKey = Bundle.main.object(forInfoDictionaryKey: "GMSApiKey") as? String ?? ""
    private static let placeDetailCache = PlaceEnrichmentCache()

    private static func applyGoogleRESTHeaders(to request: inout URLRequest) {
        guard let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty else { return }
        request.setValue(bundleID, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
    }

    private static func googleRESTRequest(url: URL, timeoutInterval: TimeInterval) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: timeoutInterval)
        applyGoogleRESTHeaders(to: &request)
        return request
    }

    // MARK: - Transit Navigation Mode
    static func fetchTransitRoutes(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        departureDate: Date? = nil,
        arrivalDate: Date? = nil,
        firstLastMileMode: String = "walk",
        preferredModes: [String] = [],
        routingPreference: String = "TRANSIT_ROUTING_PREFERENCE_UNSPECIFIED",
        avoidModes: [String] = [],
        authToken: String? = nil
    ) async throws -> TransitRouteResponse {
        #if DEBUG
        APIUsageTracker.shared.track(.routeCalculation)
        #endif

        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        var body: [String: Any] = [
            "origin": [
                "latitude": origin.latitude,
                "longitude": origin.longitude
            ],
            "destination": [
                "latitude": destination.latitude,
                "longitude": destination.longitude
            ],
            "first_last_mile_mode": firstLastMileMode,
            "transit_preferences": [
                "preferred_modes": preferredModes,
                "routing_preference": routingPreference,
                "avoid_modes": avoidModes
            ],
            "user_tier": BrightMapsDeviceIdentity.hasProAccess ? "pro" : "free"
        ]
        if let arrivalDate {
            body["arrival_time"] = formatter.string(from: arrivalDate)
        } else if let departureDate {
            body["departure_time"] = formatter.string(from: departureDate)
        }

        let bodyData = try JSONSerialization.data(withJSONObject: body)
        for base in backendURLCandidates() {
            guard let url = URL(string: "\(base)/transit/routes") else { continue }
            var request = BrightMapsDeviceIdentity.request(
                url: url,
                timeoutInterval: isProductionBackend(base) ? 25 : 7,
                authToken: authToken
            )
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = bodyData

            do {
                let (data, _) = try await data(
                    for: request,
                    retries: isProductionBackend(base) ? 1 : 0
                )
                return try transitJSONDecoder().decode(TransitRouteResponse.self, from: data)
            } catch {
                continue
            }
        }
        throw BrightMapsAPIError.serverUnavailable
    }

    // MARK: - Rest Stop Route Waypoints
    static func fetchRestStopRoute(
        route: Route,
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D,
        travelMode: TravelMode,
        intervalMinutes: Int,
        departureDate: Date? = nil,
        excludedPlaceIDs: [String] = [],
        excludedOSMIDs: [Int] = [],
        authToken: String? = nil
    ) async throws -> RestStopRouteResponse {
        guard travelMode == .walking || travelMode == .bicycling else {
            throw BrightMapsAPIError.invalidResponse
        }
        let supportedInterval = [20, 30, 45, 60].contains(intervalMinutes) ? intervalMinutes : 30
        let routeMode = travelMode == .bicycling ? "bike" : "walk"
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        var body: [String: Any] = [
            "encoded_polyline": GooglePolylineCodec.encode(route.polylineCoords),
            "origin": [
                "lat": origin.latitude,
                "lng": origin.longitude
            ],
            "destination": [
                "lat": destination.latitude,
                "lng": destination.longitude
            ],
            "travel_mode": routeMode,
            "interval_minutes": supportedInterval,
            "user_tier": BrightMapsDeviceIdentity.hasProAccess ? "pro" : "free",
            "excluded_place_ids": excludedPlaceIDs,
            "excluded_osm_ids": excludedOSMIDs
        ]
        if let departureDate {
            body["departure_time"] = formatter.string(from: departureDate)
        }

        let bodyData = try JSONSerialization.data(withJSONObject: body)
        var lastError: Error?
        for base in backendURLCandidates() {
            guard let url = URL(string: "\(base)/routes/rest-stops") else { continue }
            var request = BrightMapsDeviceIdentity.request(
                url: url,
                timeoutInterval: isProductionBackend(base) ? 18 : 10,
                authToken: authToken
            )
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = bodyData
            do {
                let (data, _) = try await data(for: request, retries: isProductionBackend(base) ? 1 : 0)
                return try JSONDecoder().decode(RestStopRouteResponse.self, from: data)
            } catch {
                lastError = error
                continue
            }
        }
        throw lastError ?? BrightMapsAPIError.serverUnavailable
    }

    // MARK: - Pro Feature APIs

    static func fetchJourneySummary(
        period: String = "month",
        authToken: String? = nil
    ) async throws -> JourneySummaryResponse {
        for base in backendURLCandidates() {
            guard var components = URLComponents(string: "\(base)/api/journeys/summary") else { continue }
            components.queryItems = [URLQueryItem(name: "period", value: period)]
            guard let url = components.url else { continue }
            let request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 8, authToken: authToken)
            do {
                let (data, _) = try await data(for: request, retries: isProductionBackend(base) ? 1 : 0)
                return try JSONDecoder().decode(JourneySummaryResponse.self, from: data)
            } catch {
                continue
            }
        }
        throw BrightMapsAPIError.serverUnavailable
    }

    static func fetchJourneyList(
        page: Int = 0,
        pageSize: Int = 20,
        authToken: String? = nil
    ) async throws -> JourneyListResponse {
        for base in backendURLCandidates() {
            guard var components = URLComponents(string: "\(base)/api/journeys") else { continue }
            components.queryItems = [
                URLQueryItem(name: "page", value: "\(page)"),
                URLQueryItem(name: "page_size", value: "\(pageSize)")
            ]
            guard let url = components.url else { continue }
            let request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 8, authToken: authToken)
            do {
                let (data, _) = try await data(for: request, retries: isProductionBackend(base) ? 1 : 0)
                return try JSONDecoder().decode(JourneyListResponse.self, from: data)
            } catch {
                continue
            }
        }
        throw BrightMapsAPIError.serverUnavailable
    }

    static func completeJourney(
        routeID: String,
        actualDurationSeconds: Int,
        actualDistanceMeters: Double,
        completedAt: Date = Date(),
        authToken: String? = nil
    ) async throws {
        struct Payload: Encodable {
            let routeId: String
            let actualDurationSeconds: Int
            let actualDistanceMeters: Double
            let completedAt: Date

            enum CodingKeys: String, CodingKey {
                case routeId = "route_id"
                case actualDurationSeconds = "actual_duration_seconds"
                case actualDistanceMeters = "actual_distance_meters"
                case completedAt = "completed_at"
            }
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let body = try encoder.encode(Payload(
            routeId: routeID,
            actualDurationSeconds: actualDurationSeconds,
            actualDistanceMeters: actualDistanceMeters,
            completedAt: completedAt
        ))

        for base in backendURLCandidates() {
            guard let url = URL(string: "\(base)/api/journeys/complete") else { continue }
            var request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 5, authToken: authToken)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            do {
                _ = try await data(for: request, retries: isProductionBackend(base) ? 1 : 0)
                return
            } catch {
                continue
            }
        }
        throw BrightMapsAPIError.serverUnavailable
    }

    static func registerLiveActivityPushToken(
        routeID: String,
        activityID: String,
        pushToken: String,
        authToken: String? = nil
    ) async throws {
        struct Payload: Encodable {
            let routeId: String
            let activityId: String
            let pushToken: String

            enum CodingKeys: String, CodingKey {
                case routeId = "route_id"
                case activityId = "activity_id"
                case pushToken = "push_token"
            }
        }

        let body = try JSONEncoder().encode(Payload(routeId: routeID, activityId: activityID, pushToken: pushToken))
        for base in backendURLCandidates() {
            guard let url = URL(string: "\(base)/api/nav/activity-token") else { continue }
            var request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 5, authToken: authToken)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            do {
                _ = try await data(for: request, retries: isProductionBackend(base) ? 1 : 0)
                return
            } catch {
                continue
            }
        }
        throw BrightMapsAPIError.serverUnavailable
    }

    static func fetchComfortProfile(authToken: String? = nil) async throws -> ComfortProfileResponse {
        for base in backendURLCandidates() {
            guard let url = URL(string: "\(base)/api/profile/comfort") else { continue }
            let request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 8, authToken: authToken)
            do {
                let (data, _) = try await data(for: request, retries: isProductionBackend(base) ? 1 : 0)
                return try JSONDecoder().decode(ComfortProfileResponse.self, from: data)
            } catch {
                continue
            }
        }
        throw BrightMapsAPIError.serverUnavailable
    }

    static func saveComfortProfile(_ profile: ComfortProfile, authToken: String? = nil) async throws -> ComfortProfileResponse {
        let body = try JSONEncoder().encode(profile)
        for base in backendURLCandidates() {
            guard let url = URL(string: "\(base)/api/profile/comfort") else { continue }
            var request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 8, authToken: authToken)
            request.httpMethod = "PUT"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            do {
                let (data, _) = try await data(for: request, retries: isProductionBackend(base) ? 1 : 0)
                return try JSONDecoder().decode(ComfortProfileResponse.self, from: data)
            } catch {
                continue
            }
        }
        throw BrightMapsAPIError.serverUnavailable
    }

    static func fetchTimeOptimizer(
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D,
        travelMode: TravelMode,
        date: Date = Date(),
        authToken: String? = nil
    ) async throws -> TimeOptimizerResponse {
        let calendar = Calendar.current
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "HH:mm:ss"
        let start = calendar.date(bySettingHour: 7, minute: 0, second: 0, of: date) ?? date
        let end = calendar.date(bySettingHour: 20, minute: 0, second: 0, of: date) ?? date
        let payload = TimeOptimizerRequestPayload(
            origin: .init(lat: origin.latitude, lng: origin.longitude),
            destination: .init(lat: destination.latitude, lng: destination.longitude),
            travelMode: travelMode == .bicycling ? "bike" : "walk",
            targetDate: formatter.string(from: date),
            windowStart: timeFormatter.string(from: start),
            windowEnd: timeFormatter.string(from: end),
            intervalMinutes: 30
        )
        let body = try JSONEncoder().encode(payload)
        for base in backendURLCandidates() {
            guard let url = URL(string: "\(base)/api/routes/time-optimizer") else { continue }
            var request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 12, authToken: authToken)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            do {
                let (data, _) = try await data(for: request, retries: isProductionBackend(base) ? 1 : 0)
                return try JSONDecoder().decode(TimeOptimizerResponse.self, from: data)
            } catch {
                continue
            }
        }
        throw BrightMapsAPIError.serverUnavailable
    }

    static func fetchComfortConditions(
        routeID: String,
        coordinate: CLLocationCoordinate2D,
        authToken: String? = nil
    ) async throws -> ComfortConditionsResponse {
        for base in backendURLCandidates() {
            guard var components = URLComponents(string: "\(base)/api/nav/comfort-conditions") else { continue }
            components.queryItems = [
                URLQueryItem(name: "lat", value: "\(coordinate.latitude)"),
                URLQueryItem(name: "lng", value: "\(coordinate.longitude)"),
                URLQueryItem(name: "route_id", value: routeID)
            ]
            guard let url = components.url else { continue }
            let request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 5, authToken: authToken)
            do {
                let (data, _) = try await data(for: request, retries: isProductionBackend(base) ? 1 : 0)
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                return try decoder.decode(ComfortConditionsResponse.self, from: data)
            } catch {
                continue
            }
        }
        throw BrightMapsAPIError.serverUnavailable
    }

    static func checkComfortDegradation(
        routeID: String,
        coordinate: CLLocationCoordinate2D,
        remainingEncodedPolyline: String,
        aqiScore: Double?,
        shadeScore: Double?,
        pollenLevel: String?,
        heatIndexF: Double?,
        authToken: String? = nil
    ) async throws -> ComfortReroutingAlert? {
        struct LatLngPayload: Encodable {
            let lat: Double
            let lng: Double
        }
        struct SnapshotPayload: Encodable {
            let aqiScore: Double?
            let shadeScore: Double?
            let pollenLevel: String?
            let heatIndexF: Double?

            enum CodingKeys: String, CodingKey {
                case aqiScore = "aqi_score"
                case shadeScore = "shade_score"
                case pollenLevel = "pollen_level"
                case heatIndexF = "heat_index_f"
            }
        }
        struct Payload: Encodable {
            let routeId: String
            let currentPosition: LatLngPayload
            let remainingEncodedPolyline: String
            let currentCpcsSnapshot: SnapshotPayload
            let userTier: String

            enum CodingKeys: String, CodingKey {
                case routeId = "route_id"
                case currentPosition = "current_position"
                case remainingEncodedPolyline = "remaining_encoded_polyline"
                case currentCpcsSnapshot = "current_cpcs_snapshot"
                case userTier = "user_tier"
            }
        }
        struct Response: Decodable {
            let degradationDetected: Bool
            let alert: ComfortReroutingAlert?

            enum CodingKeys: String, CodingKey {
                case degradationDetected = "degradation_detected"
                case alert
            }
        }

        let body = try JSONEncoder().encode(Payload(
            routeId: routeID,
            currentPosition: .init(lat: coordinate.latitude, lng: coordinate.longitude),
            remainingEncodedPolyline: remainingEncodedPolyline,
            currentCpcsSnapshot: .init(
                aqiScore: aqiScore,
                shadeScore: shadeScore,
                pollenLevel: pollenLevel,
                heatIndexF: heatIndexF
            ),
            userTier: TierManager.shared.headerValue == "pro" ? "pro" : "free"
        ))

        for base in backendURLCandidates() {
            guard let url = URL(string: "\(base)/api/nav/comfort-degradation/check") else { continue }
            var request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 5, authToken: authToken)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            do {
                let (data, _) = try await data(for: request, retries: isProductionBackend(base) ? 1 : 0)
                let response = try JSONDecoder().decode(Response.self, from: data)
                return response.degradationDetected ? response.alert : nil
            } catch {
                continue
            }
        }
        throw BrightMapsAPIError.serverUnavailable
    }

    static func fetchDepartureForecast(
        routeID: String,
        departureDate: Date? = nil,
        authToken: String? = nil
    ) async throws -> DepartureForecastResponse {
        let iso = ISO8601DateFormatter()
        for base in backendURLCandidates() {
            guard var components = URLComponents(string: "\(base)/api/routes/saved/\(routeID)/forecast") else { continue }
            if let departureDate {
                components.queryItems = [URLQueryItem(name: "departure_time", value: iso.string(from: departureDate))]
            }
            guard let url = components.url else { continue }
            let request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 8, authToken: authToken)
            do {
                let (data, _) = try await data(for: request, retries: isProductionBackend(base) ? 1 : 0)
                return try JSONDecoder().decode(DepartureForecastResponse.self, from: data)
            } catch {
                continue
            }
        }
        throw BrightMapsAPIError.serverUnavailable
    }

    // MARK: - fetchRoutes
    static func fetchRoutes(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        mode: String,
        waypoint: CLLocationCoordinate2D? = nil,
        avoidHighways: Bool = false,
        avoidTolls: Bool = false,
        avoidFerries: Bool = false,
        departureDate: Date? = nil,
        shadePreference: Double = 0.4,
        safetyPreference: Double = 0.4,
        maxGradePercent: Int = 12,
        maxElevationGainFt: Int = 400,
        avoidBusyIntersections: Bool = false,
        avoidGravel: Bool = false,
        avoidSteepGrades: Bool = false,
        restStopsEnabled: Bool = false,
        restStopIntervalMinutes: Int = 15,
        bikeType: String = "pedal",
        authToken: String? = nil
    ) async throws -> [Route] {
        #if DEBUG
        APIUsageTracker.shared.track(.routeCalculation)
        #endif

        let modeStr: String
        switch mode {
        case "bicycling": modeStr = "bicycling"
        case "transit":   modeStr = "transit"
        default:          modeStr = "walking"
        }

        // Walking and cycling are served by the backend route endpoint. Calling
        // the Routes web service from the app with the Maps SDK's iOS-restricted
        // key is both insecure and rejected by Google with API_KEY_SERVICE_BLOCKED.
        if waypoint == nil, modeStr == "walking" || modeStr == "bicycling" {
            let backendRoutes = (try? await fetchBackendRoutes(
                from: origin,
                to: destination,
                mode: modeStr,
                departureDate: departureDate,
                shadePreference: shadePreference,
                safetyPreference: safetyPreference,
                maxGradePercent: maxGradePercent,
                maxElevationGainFt: maxElevationGainFt,
                avoidBusyIntersections: avoidBusyIntersections,
                avoidGravel: avoidGravel,
                avoidSteepGrades: avoidSteepGrades,
                restStopsEnabled: restStopsEnabled,
                restStopIntervalMinutes: restStopIntervalMinutes,
                bikeType: bikeType,
                authToken: authToken
            )) ?? []
            guard !backendRoutes.isEmpty else {
                throw BrightMapsAPIError.serverUnavailable
            }
            return backendRoutes
        }

        let routes = try await fetchRoutesWithGoogleRoutesAPI(
                from: origin,
                to: destination,
                mode: modeStr,
                waypoint: waypoint,
                avoidHighways: avoidHighways,
                avoidTolls: avoidTolls,
                avoidFerries: avoidFerries,
                departureDate: departureDate,
                shadePreference: shadePreference,
                safetyPreference: safetyPreference,
                maxGradePercent: maxGradePercent,
                maxElevationGainFt: maxElevationGainFt,
                avoidBusyIntersections: avoidBusyIntersections,
                avoidGravel: avoidGravel,
                avoidSteepGrades: avoidSteepGrades,
                restStopsEnabled: restStopsEnabled,
                restStopIntervalMinutes: restStopIntervalMinutes,
                bikeType: bikeType,
                authToken: authToken
            )
        guard !routes.isEmpty else { throw URLError(.cannotParseResponse) }
        // Shade and elevation now come from /api/routes/shaded plus the
        // /enrichment poller. Avoid the older per-route fallback endpoints
        // here; they can time out and compete with the primary route request.
        return routes
    }

    private static func fetchRoutesWithGoogleRoutesAPI(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        mode: String,
        waypoint: CLLocationCoordinate2D? = nil,
        avoidHighways: Bool = false,
        avoidTolls: Bool = false,
        avoidFerries: Bool = false,
        departureDate: Date? = nil,
        shadePreference: Double = 0.4,
        safetyPreference: Double = 0.4,
        maxGradePercent: Int = 12,
        maxElevationGainFt: Int = 400,
        avoidBusyIntersections: Bool = false,
        avoidGravel: Bool = false,
        avoidSteepGrades: Bool = false,
        restStopsEnabled: Bool = false,
        restStopIntervalMinutes: Int = 15,
        bikeType: String = "pedal",
        authToken: String? = nil
    ) async throws -> [Route] {
        guard !apiKey.isEmpty else { throw BrightMapsAPIError.invalidResponse }
        guard let url = URL(string: "https://routes.googleapis.com/directions/v2:computeRoutes") else {
            throw URLError(.badURL)
        }

        let backendScoringTask: Task<[Route]?, Never>? = (mode == "walking" || mode == "bicycling")
            ? Task {
                try? await fetchBackendRoutes(
                    from: origin,
                    to: destination,
                    mode: mode,
                    departureDate: departureDate,
                    shadePreference: shadePreference,
                    safetyPreference: safetyPreference,
                    maxGradePercent: maxGradePercent,
                    maxElevationGainFt: maxElevationGainFt,
                    avoidBusyIntersections: avoidBusyIntersections,
                    avoidGravel: avoidGravel,
                    avoidSteepGrades: avoidSteepGrades,
                    restStopsEnabled: restStopsEnabled,
                    restStopIntervalMinutes: restStopIntervalMinutes,
                    bikeType: bikeType,
                    authToken: authToken
                )
            }
            : nil

        var payload: [String: Any] = [
            "origin": googleRoutesWaypoint(origin),
            "destination": googleRoutesWaypoint(destination),
            "travelMode": googleRoutesTravelMode(for: mode),
            "computeAlternativeRoutes": true,
            "languageCode": "en-US",
            "regionCode": "US",
            "units": "IMPERIAL",
            "polylineQuality": "HIGH_QUALITY",
            "polylineEncoding": "GEO_JSON_LINESTRING"
        ]

        if let waypoint {
            payload["intermediates"] = [googleRoutesWaypoint(waypoint)]
        }
        if let departureDate {
            payload["departureTime"] = ISO8601DateFormatter().string(from: departureDate)
        }
        if mode != "transit" {
            var modifiers: [String: Any] = ["avoidIndoor": false]
            if avoidHighways { modifiers["avoidHighways"] = true }
            if avoidTolls { modifiers["avoidTolls"] = true }
            if avoidFerries { modifiers["avoidFerries"] = true }
            payload["routeModifiers"] = modifiers
        }

        var request = googleRESTRequest(url: url, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "X-Goog-Api-Key")
        request.setValue(googleRoutesFieldMask, forHTTPHeaderField: "X-Goog-FieldMask")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw BrightMapsAPIError.invalidResponse
        }

        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let rawRoutes = json["routes"] as? [[String: Any]],
            !rawRoutes.isEmpty
        else {
            throw BrightMapsAPIError.invalidResponse
        }

        // The backend /routes/shaded response is fast (it returns enriching
        // envelopes with route IDs, then delivers shade/elevation via /enrichment
        // polling). But if we cancel too early we lose the route IDs and never
        // start polling — so shade AND elevation silently vanish. Production
        // shaded responses can land just over 3s for Atlanta routes, so keep
        // enough headroom while still falling back to the Google route if the
        // backend is genuinely slow.
        let backendScoredRoutes = await backendRoutes(
            from: backendScoringTask,
            timeoutNanoseconds: 3_500_000_000
        )
        return buildRoutesFromGoogleRoutes(
            rawRoutes: rawRoutes,
            backendScoredRoutes: backendScoredRoutes,
            mode: mode
        )
    }

    private static let googleRoutesFieldMask = [
        "routes.routeLabels",
        "routes.description",
        "routes.duration",
        "routes.staticDuration",
        "routes.distanceMeters",
        "routes.polyline",
        "routes.legs.duration",
        "routes.legs.staticDuration",
        "routes.legs.distanceMeters",
        "routes.legs.polyline",
        "routes.legs.steps.distanceMeters",
        "routes.legs.steps.staticDuration",
        "routes.legs.steps.polyline",
        "routes.legs.steps.startLocation",
        "routes.legs.steps.endLocation",
        "routes.legs.steps.navigationInstruction",
        "routes.legs.steps.travelMode",
        "routes.legs.steps.transitDetails"
    ].joined(separator: ",")

    private static func googleRoutesWaypoint(_ coordinate: CLLocationCoordinate2D) -> [String: Any] {
        [
            "location": [
                "latLng": [
                    "latitude": coordinate.latitude,
                    "longitude": coordinate.longitude
                ]
            ]
        ]
    }

    private static func googleRoutesTravelMode(for mode: String) -> String {
        switch mode {
        case "bicycling": return "BICYCLE"
        case "transit": return "TRANSIT"
        default: return "WALK"
        }
    }

    private static func appTravelMode(fromGoogleRoutes value: Any?) -> String {
        let raw = (value as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        switch raw {
        case "BICYCLE": return "bicycling"
        case "TRANSIT": return "transit"
        case "DRIVE": return "driving"
        default: return "walking"
        }
    }

    private static func buildRoutesFromGoogleRoutes(
        rawRoutes: [[String: Any]],
        backendScoredRoutes: [Route],
        mode: String
    ) -> [Route] {
        var backendScoresByType = backendScoredRoutes.reduce(into: [RouteType: [Route]]()) { result, route in
            result[route.type, default: []].append(route)
        }

        var routes: [Route] = []
        for (i, raw) in rawRoutes.prefix(3).enumerated() {
            let provisionalType: RouteType = i == 0 ? .fastest : (i == 1 ? .greenest : .shadiest)
            let typedBackendRoute = backendScoresByType[provisionalType]?.isEmpty == false
                ? backendScoresByType[provisionalType]?.removeFirst()
                : nil
            let backendScoredRoute = typedBackendRoute ?? (i < backendScoredRoutes.count ? backendScoredRoutes[i] : nil)

            var stepCoords: [CLLocationCoordinate2D] = []
            var parsedSteps: [RouteStep] = []
            var segments: [RouteStepSegment] = []

            let legs = raw["legs"] as? [[String: Any]] ?? []
            for leg in legs {
                let legSteps = leg["steps"] as? [[String: Any]] ?? []
                for step in legSteps {
                    let stepPolyline = coordinatesFromGoogleRoutesPolyline(step["polyline"])
                    if !stepPolyline.isEmpty {
                        stepCoords.append(contentsOf: stepPolyline)
                    }

                    let stepMode = appTravelMode(fromGoogleRoutes: step["travelMode"])
                    let nav = step["navigationInstruction"] as? [String: Any]
                    let cleanInstruction = (nav?["instructions"] as? String ?? "")
                        .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
                        .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let maneuver = nav?["maneuver"] as? String ?? "STRAIGHT"
                    let transit = googleRoutesTransitDetails(from: step)
                    let displayText = splitInstructionText(
                        cleanInstruction: cleanInstruction,
                        extractedStreetName: inferredStreetName(from: cleanInstruction),
                        travelMode: stepMode,
                        transitLineName: transit.lineName
                    )
                    let coordinate = googleRoutesLocation(step["startLocation"])
                        ?? stepPolyline.first
                        ?? googleRoutesLocation(step["endLocation"])
                        ?? CLLocationCoordinate2D(latitude: 0, longitude: 0)
                    let durationSeconds = googleRoutesDurationSeconds(step["staticDuration"])
                    let distanceMeters = Int(numericValue(step["distanceMeters"]) ?? 0)

                    parsedSteps.append(RouteStep(
                        instruction: displayText.instruction.isEmpty ? fallbackInstruction(for: stepMode) : displayText.instruction,
                        streetName: displayText.streetName,
                        distanceMeters: distanceMeters,
                        durationSeconds: durationSeconds,
                        maneuver: Maneuver(googleString: maneuver),
                        coordinate: coordinate,
                        polylineCoords: stepPolyline,
                        travelMode: stepMode,
                        transitLineName: transit.lineName,
                        transitLineColor: transit.lineColor,
                        transitVehicleType: transit.vehicleType,
                        transitDepartureStop: transit.departureStop,
                        transitArrivalStop: transit.arrivalStop,
                        transitNumStops: transit.stopCount,
                        trafficRatio: 1.0
                    ))

                    guard !stepPolyline.isEmpty else { continue }
                    segments.append(RouteStepSegment(
                        coords: stepPolyline,
                        hexColor: stepMode == "transit" ? transit.lineColor : nil,
                        isDashed: stepMode == "walking",
                        stepType: stepMode,
                        trafficRatio: 1.0
                    ))
                }
            }

            if stepCoords.isEmpty {
                stepCoords = coordinatesFromGoogleRoutesPolyline(raw["polyline"])
            }
            guard !stepCoords.isEmpty else { continue }

            let durationSec = googleRoutesDurationSeconds(raw["duration"])
            let legDurationSec = legs.reduce(0) { total, leg in
                total + googleRoutesDurationSeconds(leg["duration"])
            }
            let distMeters = Int(numericValue(raw["distanceMeters"]) ?? 0)
            let legDistanceMeters = legs.reduce(0) { total, leg in
                total + Int(numericValue(leg["distanceMeters"]) ?? 0)
            }
            let effectiveDurationSec = durationSec > 0 ? durationSec : legDurationSec
            let effectiveDistanceMeters = distMeters > 0 ? distMeters : legDistanceMeters
            let effectiveDurationMinutes = routeDurationMinutes(
                seconds: effectiveDurationSec,
                distanceMeters: effectiveDistanceMeters,
                mode: mode
            )

            var googleRoute = Route(
                id: UUID(),
                type: provisionalType,
                polylineCoords: stepCoords,
                durationMinutes: effectiveDurationMinutes,
                distanceMiles: Double(effectiveDistanceMeters) / 1609.34,
                shadeScore: backendScoredRoute?.shadeScore ?? 0,
                aqiScore: backendScoredRoute?.aqiScore ?? 0,
                noiseScore: backendScoredRoute?.noiseScore ?? 0,
                greenScore: backendScoredRoute?.greenScore ?? 0,
                safetyScore: backendScoredRoute?.safetyScore ?? 0,
                isRecommended: backendScoredRoute?.isRecommended ?? false,
                trafficLevel: .light,
                steps: parsedSteps,
                stepSegments: segments
            )
            if (mode == "walking" || mode == "bicycling") && !hasResolvedBackendShade(backendScoredRoute) {
                googleRoute.enrichmentState = backendScoredRoute?.backendRouteID == nil
                    ? .complete
                    : (backendScoredRoute?.enrichmentState ?? .pending)
            }
            googleRoute.name = googleRoutesRouteName(raw)
            applyBackendEnrichment(from: backendScoredRoute, to: &googleRoute, fallbackSteps: parsedSteps)
            routes.append(googleRoute)
        }

        return relabelRoutesByScore(routes)
    }

    private static func applyBackendEnrichment(
        from backendScoredRoute: Route?,
        to route: inout Route,
        fallbackSteps: [RouteStep]
    ) {
        let backendShadeResolved = hasResolvedBackendShade(backendScoredRoute)
        route.elevationGainFt = backendScoredRoute?.elevationGainFt ?? route.elevationGainFt
        route.elevationLossFt = backendScoredRoute?.elevationLossFt ?? route.elevationLossFt
        route.safetyDataAvailable = backendScoredRoute?.safetyDataAvailable ?? false
        if backendShadeResolved {
            route.shadeScore = backendScoredRoute?.shadeScore ?? route.shadeScore
            route.shadeSegments = backendScoredRoute?.shadeSegments ?? []
            route.shadeSummary = backendScoredRoute?.shadeSummary
        }
        route.elevationProfile = backendScoredRoute?.elevationProfile ?? []
        route.microclimateScore = backendScoredRoute?.microclimateScore ?? 0
        route.heatDeltaF = backendScoredRoute?.heatDeltaF ?? 0
        route.coolCorridorPercent = backendScoredRoute?.coolCorridorPercent ?? 0
        route.pollenIndex = backendScoredRoute?.pollenIndex ?? route.pollenIndex
        route.pollenCategory = backendScoredRoute?.pollenCategory ?? route.pollenCategory
        route.airQualityLabel = backendScoredRoute?.airQualityLabel ?? route.airQualityLabel
        route.airQualitySource = backendScoredRoute?.airQualitySource ?? route.airQualitySource
        route.walkScore = backendScoredRoute?.walkScore ?? 0
        route.bestDepartureLabel = backendScoredRoute?.bestDepartureLabel
        route.multimodalSummary = backendScoredRoute?.multimodalSummary
        route.coverageCity = backendScoredRoute?.coverageCity
        // Free-tier, independent of the shade-resolution gate below — traffic
        // stress isn't part of shade at all (CLAUDE.md §8, no FeatureGate check).
        route.pathQuality = backendScoredRoute?.pathQuality
        if backendShadeResolved {
            route.shadeDataTier = backendScoredRoute?.shadeDataTier ?? "unverified"
            route.shadeDataLabel = backendScoredRoute?.shadeDataLabel ?? "Shade data unavailable"
            route.shadeCertified = backendScoredRoute?.shadeCertified ?? false
            route.shadeSegmentColoringEnabled = backendScoredRoute?.shadeSegmentColoringEnabled ?? false
            route.shadeConfidence = backendScoredRoute?.shadeConfidence ?? 0
            route.shadeTier = backendScoredRoute?.shadeTier
            route.shadeSourceTop = backendScoredRoute?.shadeSourceTop
            route.buildingShadowsIncluded = backendScoredRoute?.buildingShadowsIncluded ?? false
            route.shadeDataYear = backendScoredRoute?.shadeDataYear
            route.shadeProseSummary = backendScoredRoute?.shadeProseSummary
            route.treeShadePct = backendScoredRoute?.treeShadePct
            route.buildingShadePct = backendScoredRoute?.buildingShadePct
            route.combinedShadePct = backendScoredRoute?.combinedShadePct
            route.exposedPct = backendScoredRoute?.exposedPct
        }
        route.bikeInfraCoveragePercent = backendScoredRoute?.bikeInfraCoveragePercent ?? 0
        route.protectedBikeCoveragePercent = backendScoredRoute?.protectedBikeCoveragePercent ?? 0
        route.carFreeBikeCoveragePercent = backendScoredRoute?.carFreeBikeCoveragePercent ?? 0
        route.classifications = backendScoredRoute?.classifications ?? []
        route.adaAccessible = backendScoredRoute?.adaAccessible ?? false
        route.adaDataComplete = backendScoredRoute?.adaDataComplete ?? false
        route.classificationDegraded = backendScoredRoute?.classificationDegraded ?? false
        route.routeComfortScore = backendScoredRoute?.routeComfortScore
        route.routeComfortLabel = backendScoredRoute?.routeComfortLabel
        route.routeComfortNudge = backendScoredRoute?.routeComfortNudge
        route.layerBreakdown = backendScoredRoute?.layerBreakdown ?? []
        route.backendRouteID = backendScoredRoute?.backendRouteID
        route.enrichmentState = backendScoredRoute?.backendRouteID == nil
            ? .complete
            : (backendScoredRoute?.enrichmentState ?? route.enrichmentState)

        let googleViaNames = prominentStreetNames(from: fallbackSteps)
        route.mainStreets = backendScoredRoute?.mainStreets.isEmpty == false ? (backendScoredRoute?.mainStreets ?? []) : googleViaNames
        route.viaNames = backendScoredRoute?.viaNames.isEmpty == false ? (backendScoredRoute?.viaNames ?? []) : googleViaNames
    }

    private static func hasResolvedBackendShade(_ route: Route?) -> Bool {
        guard let route else { return false }
        return route.shadeSummary?.hasData == true
            || route.shadeScore > 0
            || !route.shadeSegments.isEmpty
    }

    private static func coordinatesFromGoogleRoutesPolyline(_ value: Any?) -> [CLLocationCoordinate2D] {
        guard let polyline = value as? [String: Any] else { return [] }
        if let geoJSON = (polyline["geoJsonLinestring"] as? [String: Any])
            ?? (polyline["geoJsonLineString"] as? [String: Any]) {
            return parseCoordinatePairs(geoJSON["coordinates"])
        }
        if let encoded = polyline["encodedPolyline"] as? String {
            return decodePolyline(encoded)
        }
        return []
    }

    private static func googleRoutesDurationSeconds(_ value: Any?) -> Int {
        if let number = numericValue(value) {
            return Int(number.rounded())
        }
        guard let string = value as? String else { return 0 }
        let raw = string
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "s", with: "")
        return Int((Double(raw) ?? 0).rounded())
    }

    private static func routeDurationMinutes(seconds: Int, distanceMeters: Int, mode: String) -> Int {
        if seconds > 0 {
            return max(1, Int(ceil(Double(seconds) / 60.0)))
        }

        let miles = Double(max(0, distanceMeters)) / 1609.34
        guard miles > 0 else { return 1 }
        let mph: Double
        switch mode.lowercased() {
        case "walking", "walk":
            mph = 3.1
        case "bicycling", "bicycle", "cycling", "bike":
            mph = 11.5
        case "transit":
            mph = 14.0
        default:
            mph = 3.1
        }
        return max(1, Int(ceil((miles / mph) * 60.0)))
    }

    private static func googleRoutesLocation(_ value: Any?) -> CLLocationCoordinate2D? {
        guard let raw = value as? [String: Any] else { return nil }
        let latLng = (raw["latLng"] as? [String: Any])
            ?? (raw["location"] as? [String: Any])?["latLng"] as? [String: Any]
            ?? raw
        guard
            let latitude = numericValue(latLng["latitude"] ?? latLng["lat"]),
            let longitude = numericValue(latLng["longitude"] ?? latLng["lng"])
        else {
            return nil
        }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    private static func googleRoutesTransitDetails(from step: [String: Any]) -> (
        lineName: String?,
        lineColor: String?,
        vehicleType: String?,
        departureStop: String?,
        arrivalStop: String?,
        stopCount: Int?
    ) {
        guard let transit = step["transitDetails"] as? [String: Any] else {
            return (nil, nil, nil, nil, nil, nil)
        }
        let line = transit["transitLine"] as? [String: Any]
        let vehicle = line?["vehicle"] as? [String: Any]
        let stopDetails = transit["stopDetails"] as? [String: Any]
        let departure = stopDetails?["departureStop"] as? [String: Any]
        let arrival = stopDetails?["arrivalStop"] as? [String: Any]
        return (
            lineName: (line?["name"] as? String)
                ?? (line?["shortName"] as? String)
                ?? (transit["headsign"] as? String),
            lineColor: line?["color"] as? String,
            vehicleType: vehicle?["type"] as? String,
            departureStop: departure?["name"] as? String,
            arrivalStop: arrival?["name"] as? String,
            stopCount: Int(numericValue(transit["stopCount"]) ?? 0)
        )
    }

    private static func googleRoutesRouteName(_ raw: [String: Any]) -> String? {
        if let description = (raw["description"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !description.isEmpty {
            return description
        }
        let labels = (raw["routeLabels"] as? [String]) ?? []
        if labels.contains(where: { $0 == "DEFAULT_ROUTE" }) {
            return nil
        }
        return labels.first?
            .replacingOccurrences(of: "_", with: " ")
            .capitalized
    }

    private static func fallbackInstruction(for stepMode: String) -> String {
        switch stepMode {
        case "transit": return "Board transit"
        case "bicycling": return "Continue biking"
        default: return "Continue walking"
        }
    }

    /// Reassigns `RouteType` to each route based on actual computed scores rather than
    /// position in the Google response. `fastest` = shortest duration, `shadiest` = highest
    /// shade score, `greenest` = whatever remains (tends to be the comfort middle ground).
    /// Ties broken by duration.
    private static func relabelRoutesByScore(_ routes: [Route]) -> [Route] {
        guard routes.count >= 2 else { return routes }
        var working = routes
        var assigned: [UUID: RouteType] = [:]

        if let fastestIdx = working.indices.min(by: { working[$0].durationMinutes < working[$1].durationMinutes }) {
            assigned[working[fastestIdx].id] = .fastest
        }
        let shadeCandidates = working.filter { assigned[$0.id] == nil }
        if let shadiest = shadeCandidates.max(by: {
            ($0.shadeScore, -$0.durationMinutes) < ($1.shadeScore, -$1.durationMinutes)
        }), shadiest.shadeScore > 0 {
            assigned[shadiest.id] = .shadiest
        }
        for i in working.indices {
            if assigned[working[i].id] == nil {
                assigned[working[i].id] = .greenest
            }
        }
        for i in working.indices {
            if let newType = assigned[working[i].id] {
                working[i].type = newType
            }
        }
        return working
    }

    static func fetchRouteIntelligence(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        mode: String,
        departureDate: Date? = nil,
        shadePreference: Double = 0.4,
        safetyPreference: Double = 0.4,
        maxGradePercent: Int = 12,
        maxElevationGainFt: Int = 400,
        avoidBusyIntersections: Bool = false,
        avoidGravel: Bool = false,
        avoidSteepGrades: Bool = false,
        restStopsEnabled: Bool = false,
        restStopIntervalMinutes: Int = 15,
        bikeType: String = "pedal",
        authToken: String? = nil
    ) async throws -> [Route] {
        try await fetchBackendRoutes(
            from: origin,
            to: destination,
            mode: mode,
            departureDate: departureDate,
            shadePreference: shadePreference,
            safetyPreference: safetyPreference,
            maxGradePercent: maxGradePercent,
            maxElevationGainFt: maxElevationGainFt,
            avoidBusyIntersections: avoidBusyIntersections,
            avoidGravel: avoidGravel,
            avoidSteepGrades: avoidSteepGrades,
            restStopsEnabled: restStopsEnabled,
            restStopIntervalMinutes: restStopIntervalMinutes,
            bikeType: bikeType,
            authToken: authToken
        ) ?? []
    }

    private static func backendRoutes(
        from task: Task<[Route]?, Never>?,
        timeoutNanoseconds: UInt64
    ) async -> [Route] {
        guard let task else { return [] }

        let result = await withTaskGroup(of: [Route]?.self) { group in
            group.addTask { await task.value }
            group.addTask {
                try? await Task.sleep(nanoseconds: timeoutNanoseconds)
                return nil
            }

            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }

        if result == nil {
            task.cancel()
        }
        return result ?? []
    }

    // MARK: - Traffic color by delay ratio
    /// Returns a Google-Maps-style traffic hex color from a duration_in_traffic/duration ratio.
    private static func trafficHexColor(ratio: Double) -> String {
        switch ratio {
        case ..<1.10: return "#22C55E"   // green  — light traffic
        case ..<1.28: return "#F59E0B"   // amber  — moderate
        case ..<1.60: return "#EF4444"   // red    — heavy
        default:      return "#7F1D1D"   // dark red — severe
        }
    }

    private static func trafficLevel(for ratio: Double) -> TrafficLevel {
        switch ratio {
        case ..<1.12: return .light
        case ..<1.35: return .moderate
        default: return .heavy
        }
    }

    private static func adjustedTrafficRatio(
        baseRatio: Double,
        step: [String: Any],
        index: Int,
        total: Int,
        hasTrafficData: Bool
    ) -> Double {
        let distanceM = Double((step["distance"] as? [String: Any])?["value"] as? Int ?? 0)
        let durationS = Double((step["duration"] as? [String: Any])?["value"] as? Int ?? 0)
        let speedMph = durationS > 0 ? (distanceM / durationS) * 2.23694 : 0
        let instruction = ((step["html_instructions"] as? String) ?? "").lowercased()

        if isSmallLocalRoad(instruction: instruction, distanceM: distanceM),
           (!hasTrafficData || baseRatio < 1.08) {
            return 1.02
        }

        var modifier = 0.0
        if instruction.contains("merge") || instruction.contains("ramp") {
            modifier += 0.16
        }
        if instruction.contains("downtown") || instruction.contains("street") || instruction.contains("avenue") {
            modifier += 0.07
        }
        if speedMph > 0 && speedMph < 16 {
            modifier += 0.18
        } else if speedMph < 28 {
            modifier += 0.08
        } else if speedMph > 48 {
            modifier -= 0.04
        }

        let wave = sin(Double(index + 1) * 1.73) * 0.07
        let position = total <= 1 ? 0.0 : Double(index) / Double(total - 1)
        let intersectionPenalty = (position > 0.18 && position < 0.82) ? 0.04 : 0.0
        return max(0.90, min(2.25, baseRatio + modifier + wave + intersectionPenalty))
    }

    private static func isSmallLocalRoad(instruction: String, distanceM: Double) -> Bool {
        let majorRoadHints = [
            "interstate", "highway", "freeway", "expressway", "parkway",
            "state route", "us-", "i-", "merge", "ramp", "exit"
        ]
        if majorRoadHints.contains(where: { instruction.contains($0) }) {
            return false
        }

        let localRoadHints = [
            "street", " st", "road", " rd", "avenue", " ave",
            "lane", " ln", "drive", " dr", "boulevard", " blvd",
            "court", " ct", "place", " pl", "way"
        ]
        if localRoadHints.contains(where: { instruction.contains($0) }) {
            return true
        }
        return distanceM > 0 && distanceM < 900
    }

    private static func fallbackShadeScore(for type: RouteType, departureDate: Date?) -> Double {
        let date = departureDate ?? Date()
        let hour = Double(Calendar.current.component(.hour, from: date))
        let minute = Double(Calendar.current.component(.minute, from: date)) / 60.0
        let decimalHour = hour + minute
        let middayExposure = max(0.0, sin((decimalHour - 6.0) * .pi / 12.0))
        let timeAdjustedBase = 58.0 - middayExposure * 18.0
        switch type {
        case .fastest:
            return max(18.0, timeAdjustedBase - 24.0)
        case .greenest:
            return min(86.0, max(36.0, timeAdjustedBase + 6.0))
        case .shadiest:
            return min(92.0, max(54.0, timeAdjustedBase + 22.0))
        }
    }

    // MARK: - Polyline decoder (Google encoding algorithm)
    private static func decodePolyline(_ encoded: String) -> [CLLocationCoordinate2D] {
        var coords: [CLLocationCoordinate2D] = []
        var index = encoded.startIndex
        var lat = 0
        var lng = 0
        while index < encoded.endIndex {
            func next() -> Int {
                var result = 0
                var shift  = 0
                while index < encoded.endIndex {
                    let b = Int(encoded[index].asciiValue ?? 63) - 63
                    index = encoded.index(after: index)
                    result |= (b & 0x1F) << shift
                    shift  += 5
                    if b < 0x20 { break }
                }
                return (result & 1) != 0 ? ~(result >> 1) : (result >> 1)
            }
            lat += next()
            lng += next()
            coords.append(CLLocationCoordinate2D(latitude: Double(lat) / 1e5,
                                                 longitude: Double(lng) / 1e5))
        }
        return coords
    }

    // MARK: - Demo / fallback routes
    private static func demoRoutes(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D
    ) -> [Route] {
        let fastest = Route(
            id: UUID(), type: .fastest,
            polylineCoords: [origin, destination],
            durationMinutes: 19, distanceMiles: 1.1,
            shadeScore: 31, aqiScore: 0, noiseScore: 61, greenScore: 40,
            safetyScore: 65,
            isRecommended: false
        )
        let greenest = Route(
            id: UUID(), type: .greenest,
            polylineCoords: intermediateCoords(from: origin, to: destination, count: 4),
            durationMinutes: 24, distanceMiles: 1.4,
            shadeScore: 64, aqiScore: 0, noiseScore: 22, greenScore: 82,
            safetyScore: 78,
            isRecommended: true
        )
        let shadiest = Route(
            id: UUID(), type: .shadiest,
            polylineCoords: intermediateCoords(from: origin, to: destination, count: 5),
            durationMinutes: 27, distanceMiles: 1.5,
            shadeScore: 82, aqiScore: 0, noiseScore: 28, greenScore: 75,
            safetyScore: 82,
            isRecommended: false
        )
        return [fastest, greenest, shadiest]
    }

    // MARK: - autocomplete
    static func autocomplete(
        query: String,
        near location: CLLocationCoordinate2D? = nil,
        sessionToken: String? = nil
    ) async throws -> [Place] {
        guard !query.isEmpty else { return [] }
        guard BrightMapsDeviceIdentity.hasProAccess else {
            return await FreeSearchProvider.searchPlaces(query: query, near: location)
        }
        #if DEBUG
        APIUsageTracker.shared.track(.googlePlacesAutocomplete)
        #endif

        // Goes straight to the backend (Places API New), same as
        // fetchNearbyPlaces — no direct-from-client legacy Places API
        // pre-attempt here. That legacy `maps.googleapis.com/.../autocomplete`
        // call adds a multi-second dead-end before falling through on this
        // per-keystroke debounced path: normal typing cadence cancels the
        // whole request before the (working) backend fallback ever
        // completes, so typed search silently never returns anything while
        // single-tap category search (which skips straight to the backend)
        // works fine.
        guard let location else {
            return await FreeSearchProvider.searchPlaces(query: query, near: nil)
        }

        // Round to ~1km grid — keeps results locally relevant while maximising backend cache hits
        let lat = CoordinateCacheKey.rounded(location.latitude, places: 2)
        let lng = CoordinateCacheKey.rounded(location.longitude, places: 2)

        var comps = URLComponents(string: "\(backendURL())/api/places/autocomplete")!
        var queryItems = [
            URLQueryItem(name: "q",      value: query),
            URLQueryItem(name: "lat",    value: "\(lat)"),
            URLQueryItem(name: "lng",    value: "\(lng)"),
            URLQueryItem(name: "radius", value: "10000"),
        ]
        if let sessionToken, !sessionToken.isEmpty {
            queryItems.append(URLQueryItem(name: "session_token", value: sessionToken))
        }
        for base in backendURLCandidates() {
            comps = URLComponents(string: "\(base)/api/places/autocomplete")!
            comps.queryItems = queryItems
            guard let url = comps.url else { continue }
            let req = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: isProductionBackend(base) ? 5.5 : 1.4)
            guard let response = try? await data(for: req, retries: isProductionBackend(base) ? 1 : 0) else { continue }
            let data = response.0
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let predictions = json["predictions"] as? [[String: Any]] {
                let decoded = predictions.compactMap { pred -> Place? in
                    guard let name = pred["name"] as? String else { return nil }
                    let placeId = pred["place_id"] as? String
                    let address = pred["address"] as? String ?? ""
                    let types = pred["types"] as? [String] ?? []
                    let category = types.isEmpty
                        ? (pred["category"] as? String ?? "place")
                        : categoryFromGoogleTypes(types)
                    let coordinate = placeCoordinate(from: pred)
                    return Place(
                        id: UUID(),
                        placeId: placeId,
                        name: name,
                        address: address,
                        coordinate: coordinate,
                        category: category,
                        rating: 0,
                        distance: 0,
                        isOpen: nil,
                        hours: "",
                        description: pred["description"] as? String ?? ""
                    )
                }
                if !decoded.isEmpty { return decoded }
            }
        }
        return await FreeSearchProvider.searchPlaces(query: query, near: location)
    }

    // MARK: - searchPlaces
    static func searchPlaces(query: String, near location: CLLocationCoordinate2D? = nil) async throws -> [Place] {
        try await autocomplete(query: query, near: location)
    }

    // MARK: - textSearch (distance-ranked via Google searchText API)
    /// Use for submitted searches (e.g. user hits return) — returns nearest locations first.
    /// More expensive per call than autocomplete; not for per-keystroke use.
    static func textSearch(
        query: String,
        near location: CLLocationCoordinate2D? = nil,
        radius: Int = 15000
    ) async throws -> [Place] {
        guard !query.isEmpty else { return [] }
        guard BrightMapsDeviceIdentity.hasProAccess else {
            return await FreeSearchProvider.searchPlaces(
                query: query,
                near: location,
                radiusMeters: CLLocationDistance(radius)
            )
        }
        #if DEBUG
        APIUsageTracker.shared.track(.googlePlacesTextSearch)
        #endif

        guard let location else {
            if let direct = try? await directGoogleTextSearch(
                query: query,
                near: nil,
                radius: radius
            ), !direct.isEmpty {
                return direct
            }
            return await FreeSearchProvider.searchPlaces(
                query: query,
                near: nil,
                radiusMeters: CLLocationDistance(radius)
            )
        }

        let lat = CoordinateCacheKey.rounded(location.latitude, places: 2)
        let lng = CoordinateCacheKey.rounded(location.longitude, places: 2)

        let queryItems = [
            URLQueryItem(name: "q",      value: query),
            URLQueryItem(name: "lat",    value: "\(lat)"),
            URLQueryItem(name: "lng",    value: "\(lng)"),
            URLQueryItem(name: "radius", value: "\(radius)"),
            URLQueryItem(name: "limit",  value: "20"),
        ]
        for base in backendURLCandidates() {
            var comps = URLComponents(string: "\(base)/api/places/search")!
            comps.queryItems = queryItems
            guard let url = comps.url else { continue }
            let req = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: isProductionBackend(base) ? 6.5 : 1.5)
            guard let response = try? await data(for: req, retries: isProductionBackend(base) ? 1 : 0),
                  let json = try? JSONSerialization.jsonObject(with: response.0) as? [String: Any],
                  let places = json["places"] as? [[String: Any]] else {
                continue
            }
            let decoded = places.compactMap { p -> Place? in
                guard let name = p["name"] as? String else { return nil }
                let placeId = p["place_id"] as? String
                let address = p["address"] as? String ?? ""
                let types = p["types"] as? [String] ?? []
                let category = types.isEmpty
                    ? (p["category"] as? String ?? "place")
                    : categoryFromGoogleTypes(types)
                let coordinate = placeCoordinate(from: p)
                return Place(
                    id: UUID(),
                    placeId: placeId,
                    name: name,
                    address: address,
                    coordinate: coordinate,
                    category: category,
                    rating: 0,
                    distance: 0,
                    isOpen: nil,
                    hours: "",
                    description: p["description"] as? String ?? ""
                )
            }
            if !decoded.isEmpty { return decoded }
        }
        if let direct = try? await directGoogleTextSearch(
            query: query,
            near: location,
            radius: radius
        ), !direct.isEmpty {
            return direct
        }

        return await FreeSearchProvider.searchPlaces(
            query: query,
            near: location,
            radiusMeters: CLLocationDistance(radius)
        )
    }

    // MARK: - fetchPlaceDetail
    static func fetchPlaceDetail(
        placeId: String,
        near location: CLLocationCoordinate2D? = nil,
        sessionToken: String? = nil,
        enriched: Bool = false,
        context: String? = nil
    ) async throws -> Place {
        guard BrightMapsDeviceIdentity.hasProAccess else {
            throw BrightMapsAPIError.notFound
        }
        #if DEBUG
        APIUsageTracker.shared.track(.googlePlacesDetails)
        #endif

        let lat = location?.latitude ?? 33.749
        let lng = location?.longitude ?? -84.388

        var comps = URLComponents(string: "\(backendURL())/api/places/details")!
        var queryItems = [
            URLQueryItem(name: "place_id", value: placeId),
            URLQueryItem(name: "lat", value: "\(lat)"),
            URLQueryItem(name: "lng", value: "\(lng)"),
            URLQueryItem(name: "enriched", value: enriched ? "true" : "false"),
            URLQueryItem(name: "context", value: context ?? (enriched ? "place_detail_screen" : "search_result_card")),
        ]
        if let sessionToken, !sessionToken.isEmpty {
            queryItems.append(URLQueryItem(name: "session_token", value: sessionToken))
        }
        comps.queryItems = queryItems
        if let url = comps.url {
            let req = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 6)
            if let response = try? await data(for: req, retries: 0),
               let json = try? JSONSerialization.jsonObject(with: response.0) as? [String: Any],
               let name = json["name"] as? String {
                let coordinate = placeCoordinate(
                    from: json,
                    fallback: CLLocationCoordinate2D(latitude: lat, longitude: lng)
                )
                let distM = numericValue(json["distance_m"]) ?? 0
                let isOpen = json["is_open"] as? Bool
                let weekdayHours = json["weekday_text"] as? [String]
                var place = Place(
                    id: UUID(),
                    placeId: json["place_id"] as? String ?? placeId,
                    name: name,
                    address: json["address"] as? String ?? "",
                    coordinate: coordinate,
                    category: (json["types"] as? [String]).map(categoryFromGoogleTypes)
                        ?? json["category"] as? String
                        ?? "place",
                    rating: json["rating"] as? Double ?? 0,
                    distance: distM / 1609.34,
                    isOpen: isOpen,
                    hours: weekdayHours?.first ?? "",
                    description: json["formatted_address"] as? String ?? ""
                )
                place.reviewCount = json["user_ratings_total"] as? Int
                place.phone = json["phone"] as? String
                place.website = json["website"] as? String
                place.priceLevel = json["price_level"] as? Int
                place.photoReferences = nil
                place.weekdayHours = weekdayHours
                return place
            }
        }
        if let direct = try? await directGooglePlaceDetail(
            placeId: placeId,
            near: location,
            sessionToken: sessionToken,
            enriched: enriched
        ) {
            return direct
        }
        throw BrightMapsAPIError.notFound
    }

    // MARK: - fetchNearbyPlaces
    static func fetchNearbyPlaces(
        lat: Double, lng: Double,
        type: String = "restaurant",
        radius: Int = 1000
    ) async throws -> [Place] {
        guard BrightMapsDeviceIdentity.hasProAccess else {
            return await FreeSearchProvider.searchPlaces(
                query: type.replacingOccurrences(of: "_", with: " "),
                near: CLLocationCoordinate2D(latitude: lat, longitude: lng),
                radiusMeters: CLLocationDistance(radius)
            )
        }
        #if DEBUG
        APIUsageTracker.shared.track(.googlePlacesNearby)
        #endif

        let queryItems = [
            URLQueryItem(name: "lat",    value: "\(lat)"),
            URLQueryItem(name: "lng",    value: "\(lng)"),
            URLQueryItem(name: "type",   value: type),
            URLQueryItem(name: "radius", value: "\(radius)"),
        ]
        for base in backendURLCandidates() {
            var comps = URLComponents(string: "\(base)/api/places/nearby")!
            comps.queryItems = queryItems
            guard let url = comps.url else { continue }
            let req = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: isProductionBackend(base) ? 6 : 1.5)
            if let (data, _) = try? await data(for: req, retries: 1),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let places = json["places"] as? [[String: Any]] {
                let mapped: [Place] = places.prefix(20).compactMap { p -> Place? in
                    guard let name = p["name"] as? String else { return nil }
                    let coordinate = placeCoordinate(from: p)
                    guard CLLocationCoordinate2DIsValid(coordinate),
                          abs(coordinate.latitude) > 0.0001 || abs(coordinate.longitude) > 0.0001 else { return nil }
                    let distM = numericValue(p["distance_m"]) ?? 0
                    let isOpen = p["is_open"] as? Bool
                    let address = (p["address"] as? String) ?? (p["vicinity"] as? String) ?? ""
                    let types = p["types"] as? [String] ?? []
                    let category = types.isEmpty
                        ? ((p["category"] as? String) ?? type)
                        : categoryFromGoogleTypes(types)
                    return Place(
                        id: UUID(),
                        placeId: p["place_id"] as? String,
                        name: name,
                        address: address,
                        coordinate: coordinate,
                        category: category,
                        rating: p["rating"] as? Double ?? 0,
                        distance: distM / 1609.34,
                        isOpen: isOpen,
                        hours: "",
                        description: ""
                    )
                }
                if !mapped.isEmpty { return mapped }
            }
        }

        let origin = CLLocationCoordinate2D(latitude: lat, longitude: lng)
        if let directNearby = try? await directGoogleNearbySearch(
            type: type,
            near: origin,
            radius: radius
        ), !directNearby.isEmpty {
            return directNearby
        }

        if let directText = try? await directGoogleTextSearch(
            query: localizedCategoryQuery(for: type),
            near: origin,
            radius: radius
        ), !directText.isEmpty {
            return directText
        }

        return await FreeSearchProvider.searchPlaces(
            query: localizedCategoryQuery(for: type),
            near: origin,
            radiusMeters: CLLocationDistance(radius)
        )
    }

    // MARK: - fetchEnvironment
    // MARK: Integration: Replace with proprietary or third-party environmental API
    // (AirNow for AQI, Solcast for shade, custom noise model).
    // Cache responses locally with 15-min TTL keyed by (lat, lng) grid cell.
    static func fetchEnvironment(lat: Double, lng: Double) async throws -> EnvironmentConditions {
        try await Task.sleep(nanoseconds: 100_000_000)
        return EnvironmentConditions(
            aqi: 0,
            aqiLabel: "Live",
            shadePercent: 0,
            noiseLevel: "Live",
            uvIndex: 0
        )
    }

    // MARK: - Immediate Google Elevation fill
    struct ImmediateElevationStats {
        let gainFt: Int
        let lossFt: Int
        let profile: [ElevationProfilePoint]
    }

    static func routesWithImmediateElevationStats(_ routes: [Route]) async -> [Route] {
        guard !apiKey.isEmpty, !routes.isEmpty else { return routes }

        return await withTaskGroup(of: (Int, Route).self, returning: [Route].self) { group in
            for (index, route) in routes.enumerated() {
                group.addTask {
                    let enriched = await routeWithImmediateElevationStats(route)
                    return (index, enriched)
                }
            }

            var keyedRoutes: [(Int, Route)] = []
            for await result in group {
                keyedRoutes.append(result)
            }
            return keyedRoutes
                .sorted { $0.0 < $1.0 }
                .map(\.1)
        }
    }

    private static func routeWithImmediateElevationStats(_ route: Route) async -> Route {
        guard route.elevationProfile.count < 2 || route.elevationGainFt == 0 else {
            #if DEBUG
            print("[ElevationDebug] routeWithImmediateElevationStats SKIP route=\(route.id) already has profileCount=\(route.elevationProfile.count) gainFt=\(route.elevationGainFt)")
            #endif
            return route
        }
        #if DEBUG
        print("[ElevationDebug] routeWithImmediateElevationStats FETCHING route=\(route.id) coordCount=\(route.polylineCoords.count)")
        #endif
        let stats: ImmediateElevationStats? = await withTaskGroup(
            of: (String, ImmediateElevationStats?).self,
            returning: ImmediateElevationStats?.self
        ) { group in
            group.addTask {
                do { return ("backend", try await fetchBackendElevationStats(for: route.polylineCoords)) }
                catch {
                    #if DEBUG
                    print("[ElevationDebug] fetchBackendElevationStats THREW route=\(route.id) error=\(error)")
                    #endif
                    return ("backend", nil)
                }
            }
            group.addTask {
                do { return ("google", try await fetchGoogleElevationStats(for: route.polylineCoords)) }
                catch {
                    #if DEBUG
                    print("[ElevationDebug] fetchGoogleElevationStats THREW route=\(route.id) error=\(error)")
                    #endif
                    return ("google", nil)
                }
            }
            for await (source, candidate) in group {
                if let candidate {
                    #if DEBUG
                    print("[ElevationDebug] routeWithImmediateElevationStats WON route=\(route.id) source=\(source) gainFt=\(candidate.gainFt) lossFt=\(candidate.lossFt) profileCount=\(candidate.profile.count)")
                    #endif
                    group.cancelAll()
                    return candidate
                }
            }
            return nil
        }
        guard let stats else {
            #if DEBUG
            print("[ElevationDebug] routeWithImmediateElevationStats BOTH FAILED route=\(route.id)")
            #endif
            return route
        }

        var updated = route
        updated.elevationProfile = stats.profile
        updated.elevationGainFt = stats.gainFt
        updated.elevationLossFt = stats.lossFt
        if updated.enrichmentState == .pending {
            updated.enrichmentState = .enriching
        }
        updated.analysisUpdatedAt = Date()
        return updated
    }

    // MARK: - Nationwide shade (polyline-based, decoupled from backend routing)

    /// Fills shade for any route that lacks it by shading the route's own
    /// polyline via the 3-tier engine (city fusion / NLCD national / fallback).
    /// This is what makes shade available across the whole contiguous US: it
    /// does not depend on the backend being able to graph-route the area.
    static func routesWithNationwideShade(_ routes: [Route]) async -> [Route] {
        guard !routes.isEmpty else { return routes }
        return await withTaskGroup(of: (Int, Route).self, returning: [Route].self) { group in
            for (index, route) in routes.enumerated() {
                group.addTask { (index, await routeWithNationwideShade(route)) }
            }
            var keyed: [(Int, Route)] = []
            for await result in group { keyed.append(result) }
            return keyed.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    private static func routeWithNationwideShade(_ route: Route) async -> Route {
        // Skip routes the backend already shaded.
        guard route.shadeSegments.isEmpty, route.polylineCoords.count >= 2 else {
            #if DEBUG
            print("[ShadeDebug] routeWithNationwideShade SKIPPED route=\(route.id) alreadyHasSegments=\(!route.shadeSegments.isEmpty) coords=\(route.polylineCoords.count)")
            #endif
            return route
        }
        guard let shade = try? await fetchPolylineShade(for: route.polylineCoords) else {
            #if DEBUG
            print("[ShadeDebug] fetchPolylineShade FAILED/nil for route=\(route.id)")
            #endif
            return route
        }
        let segments = parseBackendShadeSegments(shade, topLevelSegments: shade["shade_segments"])
        #if DEBUG
        print("[ShadeDebug] fetchPolylineShade OK route=\(route.id) rawSegmentsInResponse=\((shade["shade_segments"] as? [Any])?.count ?? -1) parsedSegments=\(segments.count)")
        #endif
        guard !segments.isEmpty else { return route }

        var updated = route
        updated.shadeSegments = segments
        if let avg = numericValue(shade["avg_shade_percent"]) { updated.shadeScore = avg }
        updated.shadeTier = shade["shade_tier"] as? String
        updated.shadeSourceTop = shade["shade_source"] as? String
        updated.buildingShadowsIncluded = (shade["building_shadows_included"] as? Bool) ?? false
        updated.shadeDataYear = shade["shade_data_year"] as? String
        updated.treeShadePct = numericValue(shade["tree_shade_pct"])
        updated.buildingShadePct = numericValue(shade["building_shade_pct"])
        updated.combinedShadePct = numericValue(shade["combined_shade_pct"])
        updated.exposedPct = numericValue(shade["exposed_pct"])
        updated.shadeSegmentColoringEnabled = true
        updated.shadeCertified = true
        updated.shadeDataTier = (shade["shade_tier"] as? String) ?? "deterministic"
        updated.shadeDataLabel = "\(Int(updated.shadeScore.rounded()))% shaded"
        updated.analysisUpdatedAt = Date()
        return updated
    }

    private static func fetchPolylineShade(
        for coordinates: [CLLocationCoordinate2D]
    ) async throws -> [String: Any]? {
        let distanceMeters = routeDistanceMeters(coordinates)
        let targetPoints = min(400, max(80, Int(ceil(distanceMeters / 75.0)) + 1))
        let sampled = ShadeAPIClient.sampledCoordinates(coordinates, maxPoints: targetPoints)
        guard sampled.count >= 2 else { return nil }
        let polyline = sampled.map { [$0.longitude, $0.latitude] }
        let body = try JSONSerialization.data(withJSONObject: [
            "polyline": polyline,
            "departure_time": ISO8601DateFormatter().string(from: BrightMapsClock.now),
        ])
        for base in backendURLCandidates() {
            guard let url = URL(string: "\(base)/api/v1/routes/shade-polyline") else { continue }
            var request = BrightMapsDeviceIdentity.request(
                url: url,
                timeoutInterval: isProductionBackend(base) ? 25 : 5
            )
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            guard let (data, response) = try? await data(for: request, retries: isProductionBackend(base) ? 1 : 0),
                  (200...299).contains(response.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            return json
        }
        return nil
    }

    private static func fetchBackendElevationStats(
        for coordinates: [CLLocationCoordinate2D]
    ) async throws -> ImmediateElevationStats {
        guard coordinates.count >= 2 else { throw BrightMapsAPIError.invalidResponse }
        let sampleCount = BrightMapsDeviceIdentity.hasProAccess ? 48 : 24
        let sampled = ShadeAPIClient.sampledCoordinates(coordinates, maxPoints: 400)
        let body = try JSONSerialization.data(withJSONObject: [
            "route_coords": sampled.map { [$0.longitude, $0.latitude] },
            "sample_count": sampleCount,
        ])
        for base in backendURLCandidates() {
            guard let url = URL(string: "\(base)/api/routes/elevation") else { continue }
            var request = BrightMapsDeviceIdentity.request(
                url: url,
                timeoutInterval: isProductionBackend(base) ? 7.0 : 4.0
            )
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body

            guard let (data, response) = try? await data(for: request, retries: 0),
                  (200...299).contains(response.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let elevation = json["elevation"] as? [String: Any] else {
                continue
            }
            return immediateElevationStats(from: elevation, distanceMeters: routeDistanceMeters(coordinates))
        }
        throw BrightMapsAPIError.invalidResponse
    }

    private static func fetchGoogleElevationStats(
        for coordinates: [CLLocationCoordinate2D]
    ) async throws -> ImmediateElevationStats {
        let maxSamples = BrightMapsDeviceIdentity.hasProAccess ? 48 : 24
        let samples = sampledElevationCoordinates(coordinates, maxSamples: maxSamples)
        guard samples.count >= 2 else { throw BrightMapsAPIError.invalidResponse }

        var components = URLComponents(string: "https://maps.googleapis.com/maps/api/elevation/json")!
        components.queryItems = [
            URLQueryItem(
                name: "locations",
                value: samples
                    .map { "\(CoordinateCacheKey.rounded($0.latitude, places: 5)),\(CoordinateCacheKey.rounded($0.longitude, places: 5))" }
                    .joined(separator: "|")
            ),
            URLQueryItem(name: "key", value: apiKey)
        ]
        guard let url = components.url else { throw BrightMapsAPIError.invalidResponse }

        let request = googleRESTRequest(url: url, timeoutInterval: 5.0)
        let (data, _) = try await data(for: request, retries: 0)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["status"] as? String) == "OK",
              let results = json["results"] as? [[String: Any]] else {
            throw BrightMapsAPIError.invalidResponse
        }

        let elevations = results.compactMap { numericValue($0["elevation"]) }
        guard elevations.count >= 2 else { throw BrightMapsAPIError.invalidResponse }

        var cumulativeGainMeters = 0.0
        var gainMeters = 0.0
        var lossMeters = 0.0
        var previousElevation = elevations[0]
        var previousCoordinate = samples[0]

        let profile: [ElevationProfilePoint] = elevations.enumerated().map { index, elevation in
            let grade: Double
            if index == 0 {
                grade = 0
            } else {
                let delta = elevation - previousElevation
                if delta > 0 {
                    gainMeters += delta
                    cumulativeGainMeters += delta
                } else {
                    lossMeters += abs(delta)
                }
                let distance = max(
                    1.0,
                    CLLocation(latitude: previousCoordinate.latitude, longitude: previousCoordinate.longitude)
                        .distance(from: CLLocation(latitude: samples[index].latitude, longitude: samples[index].longitude))
                )
                grade = (delta / distance) * 100.0
                previousElevation = elevation
                previousCoordinate = samples[index]
            }

            return ElevationProfilePoint(
                pointIndex: index,
                elevationMeters: elevation,
                cumulativeGainMeters: cumulativeGainMeters,
                grade: grade
            )
        }

        return ImmediateElevationStats(
            gainFt: Int((gainMeters * 3.28084).rounded()),
            lossFt: Int((lossMeters * 3.28084).rounded()),
            profile: profile
        )
    }

    private static func immediateElevationStats(
        from elevation: [String: Any],
        distanceMeters: Double
    ) -> ImmediateElevationStats {
        let rawElevations = (elevation["elevations"] as? [Any]) ?? (elevation["profile"] as? [Any]) ?? []
        let elevations = rawElevations.compactMap { value -> Double? in
            if let number = numericValue(value) { return number }
            if let point = value as? [String: Any] {
                return numericValue(point["elevation"]) ?? numericValue(point["elevation_m"])
            }
            return nil
        }
        let fallbackGainM = numericValue(elevation["gain"])
            ?? numericValue(elevation["elevation_gain"])
            ?? numericValue(elevation["gain_m"])
            ?? 0
        let fallbackLossM = numericValue(elevation["loss"])
            ?? numericValue(elevation["elevation_loss"])
            ?? numericValue(elevation["loss_m"])
            ?? 0

        guard elevations.count >= 2 else {
            let profile = [
                ElevationProfilePoint(pointIndex: 0, elevationMeters: 0, cumulativeGainMeters: 0, grade: 0),
                ElevationProfilePoint(pointIndex: 1, elevationMeters: max(0, fallbackGainM - fallbackLossM), cumulativeGainMeters: fallbackGainM, grade: 0),
            ]
            return ImmediateElevationStats(
                gainFt: Int((fallbackGainM * 3.28084).rounded()),
                lossFt: Int((fallbackLossM * 3.28084).rounded()),
                profile: profile
            )
        }

        var gainM = 0.0
        var lossM = 0.0
        var cumulativeGainM = 0.0
        var previous = elevations[0]
        let segmentDistance = max(1.0, distanceMeters / Double(max(1, elevations.count - 1)))
        let profile = elevations.enumerated().map { index, elevation in
            let grade: Double
            if index == 0 {
                grade = 0
            } else {
                let delta = elevation - previous
                if delta > 0 {
                    gainM += delta
                    cumulativeGainM += delta
                } else {
                    lossM += abs(delta)
                }
                grade = (delta / segmentDistance) * 100.0
                previous = elevation
            }
            return ElevationProfilePoint(
                pointIndex: index,
                elevationMeters: elevation,
                cumulativeGainMeters: cumulativeGainM,
                grade: grade
            )
        }

        return ImmediateElevationStats(
            gainFt: Int((max(gainM, fallbackGainM) * 3.28084).rounded()),
            lossFt: Int((max(lossM, fallbackLossM) * 3.28084).rounded()),
            profile: profile
        )
    }

    private static func routeDistanceMeters(_ coordinates: [CLLocationCoordinate2D]) -> Double {
        guard coordinates.count >= 2 else { return 0 }
        return zip(coordinates, coordinates.dropFirst()).reduce(0.0) { total, pair in
            total + CLLocation(latitude: pair.0.latitude, longitude: pair.0.longitude)
                .distance(from: CLLocation(latitude: pair.1.latitude, longitude: pair.1.longitude))
        }
    }

    private static func sampledElevationCoordinates(
        _ coordinates: [CLLocationCoordinate2D],
        maxSamples: Int
    ) -> [CLLocationCoordinate2D] {
        guard coordinates.count > maxSamples else { return coordinates }
        let step = Double(coordinates.count - 1) / Double(maxSamples - 1)
        var sampled: [CLLocationCoordinate2D] = []
        for sampleIndex in 0..<maxSamples {
            let sourceIndex = min(coordinates.count - 1, Int((Double(sampleIndex) * step).rounded()))
            let coordinate = coordinates[sourceIndex]
            if sampled.last.map({ $0.latitude != coordinate.latitude || $0.longitude != coordinate.longitude }) ?? true {
                sampled.append(coordinate)
            }
        }
        if let last = coordinates.last,
           sampled.last.map({ $0.latitude != last.latitude || $0.longitude != last.longitude }) ?? true {
            sampled.append(last)
        }
        return sampled
    }

    // MARK: - Phase 2: AQI + rest-stop intelligence
    static func fetchAQISample(lat: Double, lng: Double) async throws -> AQILayerData.Sample {
        #if DEBUG
        APIUsageTracker.shared.track(.aqiFetch)
        #endif
        // The shipped iOS key and the server key intentionally have different
        // application restrictions. Race both valid Google AQI paths and use
        // the first real response instead of serially burning both timeouts.
        return try await withThrowingTaskGroup(of: AQILayerData.Sample?.self) { group in
            group.addTask { try? await fetchGoogleAirQualityDirect(lat: lat, lng: lng) }
            group.addTask { try? await fetchGoogleAirQualityFromBackend(lat: lat, lng: lng) }
            for try await sample in group {
                if let sample {
                    group.cancelAll()
                    return sample
                }
            }
            throw BrightMapsAPIError.invalidResponse
        }
    }

    private static func fetchGoogleAirQualityFromBackend(lat: Double, lng: Double) async throws -> AQILayerData.Sample {
        var lastError: Error?
        for base in backendURLCandidates() {
            var comps = URLComponents(string: "\(base)/api/aqi")!
            comps.queryItems = [
                URLQueryItem(name: "lat", value: "\(CoordinateCacheKey.rounded(lat, places: 3))"),
                URLQueryItem(name: "lng", value: "\(CoordinateCacheKey.rounded(lng, places: 3))"),
            ]
            guard let url = comps.url else { continue }
            let req = BrightMapsDeviceIdentity.request(
                url: url,
                timeoutInterval: isProductionBackend(base) ? 10 : 4
            )
            do {
                let (data, _) = try await data(for: req, retries: 0)
                guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      (json["source"] as? String) == "google_air_quality" else {
                    throw BrightMapsAPIError.invalidResponse
                }
                return AQILayerData.Sample(
                    lat: lat,
                    lng: lng,
                    aqi: json["aqi"] as? Int ?? 55,
                    label: json["label"] as? String ?? "Moderate",
                    pedestrianLabel: json["pedestrian_label"] as? String ?? "Air quality available",
                    confidence: json["confidence"] as? Double ?? 0.5
                )
            } catch {
                lastError = error
                continue
            }
        }
        throw lastError ?? BrightMapsAPIError.invalidResponse
    }

    /// Current weather, sourced server-side from Google Weather (primary)
    /// with an Open-Meteo fallback.
    static func fetchCurrentWeather(lat: Double, lng: Double) async throws -> CurrentWeatherSample {
        var lastError: Error?
        for base in backendURLCandidates() {
            var components = URLComponents(string: "\(base)/api/weather")!
            components.queryItems = [
                URLQueryItem(name: "lat", value: String(lat)),
                URLQueryItem(name: "lng", value: String(lng)),
            ]
            guard let url = components.url else { continue }
            do {
                let request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 5)
                let (data, _) = try await data(for: request, retries: 0)
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let temperature = numericValue(json["temp_f"]),
                      let weatherCode = numericValue(json["weather_code"]),
                      let uvIndex = numericValue(json["uv_index"]) else {
                    throw BrightMapsAPIError.invalidResponse
                }
                let isDay = numericValue(json["is_day"]).map { $0 > 0 } ?? true
                return CurrentWeatherSample(
                    temperatureF: temperature,
                    feelsLikeF: numericValue(json["feels_like_f"]),
                    humidityPercent: numericValue(json["humidity"]).map { Int($0.rounded()) },
                    windSpeedMPH: numericValue(json["wind_mph"]),
                    weatherCode: Int(weatherCode),
                    isDay: isDay,
                    uvIndex: uvIndex,
                    source: json["source"] as? String ?? "open_meteo"
                )
            } catch {
                lastError = error
            }
        }
        throw lastError ?? BrightMapsAPIError.invalidResponse
    }

    /// Pro feature: proactively warm a city's shade-optimized routing engine so
    /// it's ready before the user's first real route request there, instead of
    /// silently falling back to Google-route shade labeling while it lazily
    /// loads. Call on app launch (for Pro users with a home city set) and
    /// whenever the home city selection changes — the server holds this in
    /// memory only, so it needs to be re-triggered after any backend restart.
    static func warmHomeCity(citySlug: String) async throws {
        guard let url = URL(string: "\(backendURL())/api/routes/warm-city") else {
            throw BrightMapsAPIError.invalidResponse
        }
        var req = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 8)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["city_slug": citySlug])
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["detail"] as? String ?? "Could not warm shade-optimized routing for this city."
            throw NSError(domain: "BrightMapsWarmCity", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    static func fetchMapLayer(
        layer: MapLayerType,
        bounds: MapBounds,
        citySlug: String,
        departureTime: Date? = nil
    ) async throws -> MapLayerData {
        let bbox = [
            String(format: "%.6f", bounds.west),
            String(format: "%.6f", bounds.south),
            String(format: "%.6f", bounds.east),
            String(format: "%.6f", bounds.north),
        ].joined(separator: ",")

        var lastError: Error?
        for base in backendURLCandidates() {
            var comps = URLComponents(string: "\(base)/api/v1/layers/\(layer.rawValue)")!
            var queryItems = [
                URLQueryItem(name: "bbox", value: bbox),
                URLQueryItem(name: "city_slug", value: citySlug),
            ]
            if let departureTime {
                queryItems.append(URLQueryItem(name: "time", value: ISO8601DateFormatter().string(from: departureTime)))
            }
            comps.queryItems = queryItems
            guard let url = comps.url else { continue }

            let request = BrightMapsDeviceIdentity.request(
                url: url,
                timeoutInterval: isProductionBackend(base) ? 10 : 4
            )
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    throw BrightMapsAPIError.invalidResponse
                }
                return try parseMapLayerData(layer: layer, data: data)
            } catch {
                lastError = error
                continue
            }
        }
        throw lastError ?? BrightMapsAPIError.invalidResponse
    }

    static func fetchComfortCorridors(
        lat: Double,
        lng: Double,
        budgetMinutes: Int,
        travelMode: TravelMode,
        citySlug: String
    ) async throws -> MapLayerData {
        var lastError: Error?
        for base in backendURLCandidates() {
            var comps = URLComponents(string: "\(base)/api/v1/explore/comfort-corridors")!
            comps.queryItems = [
                URLQueryItem(name: "lat", value: "\(lat)"),
                URLQueryItem(name: "lng", value: "\(lng)"),
                URLQueryItem(name: "budget_minutes", value: "\(budgetMinutes)"),
                URLQueryItem(name: "travel_mode", value: backendTravelMode(for: travelMode)),
                URLQueryItem(name: "city_slug", value: citySlug),
            ]
            guard let url = comps.url else { continue }
            let request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: isProductionBackend(base) ? 10 : 4)
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                      let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let rows = json["corridors"] as? [[String: Any]] else {
                    throw BrightMapsAPIError.invalidResponse
                }
                return mapLayerDataFromExploreRows(rows, layer: .comfort, idKey: "corridor_id")
            } catch {
                lastError = error
                continue
            }
        }
        throw lastError ?? BrightMapsAPIError.invalidResponse
    }

    static func fetchExploreTrails(
        lat: Double,
        lng: Double,
        radiusMeters: Int,
        minShadePercent: Double,
        travelMode: TravelMode,
        citySlug: String
    ) async throws -> MapLayerData {
        var lastError: Error?
        for base in backendURLCandidates() {
            var comps = URLComponents(string: "\(base)/api/v1/explore/trails")!
            comps.queryItems = [
                URLQueryItem(name: "lat", value: "\(lat)"),
                URLQueryItem(name: "lng", value: "\(lng)"),
                URLQueryItem(name: "radius_m", value: "\(radiusMeters)"),
                URLQueryItem(name: "min_shade_pct", value: "\(minShadePercent)"),
                URLQueryItem(name: "travel_mode", value: backendTravelMode(for: travelMode)),
                URLQueryItem(name: "city_slug", value: citySlug),
            ]
            guard let url = comps.url else { continue }
            let request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: isProductionBackend(base) ? 10 : 4)
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                      let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let rows = json["trails"] as? [[String: Any]] else {
                    throw BrightMapsAPIError.invalidResponse
                }
                return mapLayerDataFromExploreRows(rows, layer: .trails, idKey: "trail_id")
            } catch {
                lastError = error
                continue
            }
        }
        throw lastError ?? BrightMapsAPIError.invalidResponse
    }

    static func fetchRoundTripRoutes(
        origin: CLLocationCoordinate2D,
        targetDistanceMeters: Double,
        travelMode: TravelMode,
        comfortPreference: ComfortPreference,
        departureTime: Date?,
        citySlug: String
    ) async throws -> [Route] {
        let backendMode = backendTravelMode(for: travelMode)
        var body: [String: Any] = [
            "origin_lat": origin.latitude,
            "origin_lng": origin.longitude,
            "target_distance_m": targetDistanceMeters,
            "travel_mode": backendMode,
            "comfort_preference": comfortPreference.rawValue,
            "city_slug": citySlug,
        ]
        if let departureTime {
            body["departure_time"] = ISO8601DateFormatter().string(from: departureTime)
        }
        let bodyData = try JSONSerialization.data(withJSONObject: body)

        var lastError: Error?
        for base in backendURLCandidates() {
            guard let url = URL(string: "\(base)/api/v1/routes/roundtrip") else { continue }
            var request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: isProductionBackend(base) ? 14 : 6)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = bodyData
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                      let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let rawRoutes = json["routes"] as? [[String: Any]] else {
                    throw BrightMapsAPIError.invalidResponse
                }
                return rawRoutes.enumerated().compactMap { index, raw in
                    guard var route = parseBackendRoute(raw, responseCertification: nil, backendMode: backendMode)?.0 else {
                        return nil
                    }
                    route.isRecommended = (raw["is_recommended"] as? Bool) ?? (index == 0)
                    if route.name == nil {
                        route.name = raw["name"] as? String
                    }
                    return route
                }
            } catch {
                lastError = error
                continue
            }
        }
        throw lastError ?? BrightMapsAPIError.invalidResponse
    }

    /// Wander mode: comfort-optimized loops that fit a time budget.
    /// Returns the loops as a renderable line layer plus a server-written summary.
    static func fetchWanderLoops(
        origin: CLLocationCoordinate2D,
        durationMinutes: Int,
        travelMode: TravelMode,
        citySlug: String
    ) async throws -> (layerData: MapLayerData, summary: String) {
        let body: [String: Any] = [
            "origin_lat": origin.latitude,
            "origin_lng": origin.longitude,
            "duration_minutes": durationMinutes,
            "mode": travelMode == .bicycling ? "bike" : "walk",
            "city_slug": citySlug,
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: body)

        var lastError: Error?
        for base in backendURLCandidates() {
            guard let url = URL(string: "\(base)/api/v1/routes/wander") else { continue }
            var request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: isProductionBackend(base) ? 14 : 6)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = bodyData
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                      let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let rawLoops = json["loops"] as? [[String: Any]] else {
                    throw BrightMapsAPIError.invalidResponse
                }
                let rows: [[String: Any]] = rawLoops.map { loop in
                    var row = loop
                    row["geometry"] = loop["polyline"]
                    let score = (loop["comfort_score"] as? Int) ?? Int((loop["comfort_score"] as? Double) ?? 0)
                    row["color_hex"] = score >= 80 ? "#1A6E3A" : score >= 60 ? "#D4A843" : "#BA7517"
                    return row
                }
                let layerData = mapLayerDataFromExploreRows(rows, layer: .comfort, idKey: "loop_id")
                let summary = (json["summary"] as? String) ?? "Found \(rawLoops.count) comfortable loops nearby."
                return (layerData, summary)
            } catch {
                lastError = error
                continue
            }
        }
        throw lastError ?? BrightMapsAPIError.invalidResponse
    }

    /// Pinned-destination shade preview — lightweight, no turn-by-turn.
    static func fetchRoutePreview(
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D,
        travelMode: TravelMode,
        citySlug: String
    ) async throws -> PinnedRoutePreview {
        var lastError: Error?
        for base in backendURLCandidates() {
            var comps = URLComponents(string: "\(base)/api/v1/routes/preview")!
            comps.queryItems = [
                URLQueryItem(name: "origin_lat", value: "\(origin.latitude)"),
                URLQueryItem(name: "origin_lng", value: "\(origin.longitude)"),
                URLQueryItem(name: "dest_lat", value: "\(destination.latitude)"),
                URLQueryItem(name: "dest_lng", value: "\(destination.longitude)"),
                URLQueryItem(name: "travel_mode", value: backendTravelMode(for: travelMode)),
                URLQueryItem(name: "city_slug", value: citySlug),
            ]
            guard let url = comps.url else { continue }
            let request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: isProductionBackend(base) ? 10 : 4)
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    throw BrightMapsAPIError.invalidResponse
                }
                return try JSONDecoder().decode(PinnedRoutePreview.self, from: data)
            } catch {
                lastError = error
                continue
            }
        }
        throw lastError ?? BrightMapsAPIError.invalidResponse
    }

    static func completeTrip(
        routeID: String,
        actualStartTime: Date,
        actualEndTime: Date,
        distanceWalkedMeters: Double,
        citySlug: String
    ) async throws -> TripCompletionSummary {
        let body: [String: Any] = [
            "route_id": routeID,
            "actual_start_time": ISO8601DateFormatter().string(from: actualStartTime),
            "actual_end_time": ISO8601DateFormatter().string(from: actualEndTime),
            "distance_walked_m": distanceWalkedMeters,
            "city_slug": citySlug,
        ]
        let bodyData = try JSONSerialization.data(withJSONObject: body)

        var lastError: Error?
        for base in backendURLCandidates() {
            guard let url = URL(string: "\(base)/api/v1/trips/complete") else { continue }
            var request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: isProductionBackend(base) ? 10 : 4)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = bodyData
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                    throw BrightMapsAPIError.invalidResponse
                }
                return try JSONDecoder().decode(TripCompletionSummary.self, from: data)
            } catch {
                lastError = error
                continue
            }
        }
        throw lastError ?? BrightMapsAPIError.invalidResponse
    }

    private static func mapLayerDataFromExploreRows(_ rows: [[String: Any]], layer: MapLayerType, idKey: String) -> MapLayerData {
        let features = rows.enumerated().compactMap { index, row -> MapLayerFeature? in
            let coords = lineCoordinates(row["geometry"])
            guard coords.count >= 2 else { return nil }
            var props = stringProperties(row)
            props["color_hex"] = props["color_hex"] ?? props["classification_color_hex"]
            let id = props[idKey] ?? "\(layer.rawValue)-explore-\(index)"
            return MapLayerFeature(id: id, geometry: .lineString(coords), properties: props)
        }
        return MapLayerData(layerType: layer, features: features)
    }

    private static func backendTravelMode(for travelMode: TravelMode) -> String {
        travelMode == .bicycling ? "cyclist" : "pedestrian"
    }

    private static func parseMapLayerData(layer: MapLayerType, data: Data) throws -> MapLayerData {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = json["features"] as? [[String: Any]] else {
            throw BrightMapsAPIError.invalidResponse
        }

        let features = rows.enumerated().compactMap { index, row -> MapLayerFeature? in
            guard let geometryRaw = row["geometry"] as? [String: Any],
                  let geometry = parseMapLayerGeometry(geometryRaw) else { return nil }
            let props = stringProperties(row["properties"] as? [String: Any] ?? [:])
            let id = stringValue(row["id"])
                ?? props["id"]
                ?? props["trail_id"]
                ?? props["corridor_id"]
                ?? "\(layer.rawValue)-\(index)"
            return MapLayerFeature(id: id, geometry: geometry, properties: props)
        }
        return MapLayerData(layerType: layer, features: features)
    }

    private static func parseMapLayerGeometry(_ raw: [String: Any]) -> MapLayerGeometry? {
        guard let type = raw["type"] as? String else { return nil }
        let coordinates = raw["coordinates"]
        switch type {
        case "Point":
            return pointCoordinate(coordinates).map(MapLayerGeometry.point)
        case "LineString":
            let line = lineCoordinates(coordinates)
            return line.count >= 2 ? .lineString(line) : nil
        case "MultiLineString":
            let lines = multiLineCoordinates(coordinates).filter { $0.count >= 2 }
            return lines.isEmpty ? nil : .multiLineString(lines)
        case "Polygon":
            let rings = polygonCoordinates(coordinates).filter { $0.count >= 3 }
            return rings.isEmpty ? nil : .polygon(rings)
        case "MultiPolygon":
            let polygons = multiPolygonCoordinates(coordinates).map { $0.filter { $0.count >= 3 } }.filter { !$0.isEmpty }
            return polygons.isEmpty ? nil : .multiPolygon(polygons)
        default:
            return nil
        }
    }

    private static func pointCoordinate(_ raw: Any?) -> CLLocationCoordinate2D? {
        guard let pair = raw as? [Any], pair.count >= 2,
              let lon = numericValue(pair[0]),
              let lat = numericValue(pair[1]) else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    private static func lineCoordinates(_ raw: Any?) -> [CLLocationCoordinate2D] {
        guard let rows = raw as? [[Any]] else { return [] }
        return rows.compactMap { pointCoordinate($0) }
    }

    private static func multiLineCoordinates(_ raw: Any?) -> [[CLLocationCoordinate2D]] {
        guard let lines = raw as? [[[Any]]] else { return [] }
        return lines.map { lineCoordinates($0) }
    }

    private static func polygonCoordinates(_ raw: Any?) -> [[CLLocationCoordinate2D]] {
        guard let rings = raw as? [[[Any]]] else { return [] }
        return rings.map { lineCoordinates($0) }
    }

    private static func multiPolygonCoordinates(_ raw: Any?) -> [[[CLLocationCoordinate2D]]] {
        guard let polygons = raw as? [[[[Any]]]] else { return [] }
        return polygons.map { polygonCoordinates($0) }
    }

    private static func stringProperties(_ raw: [String: Any]) -> [String: String] {
        raw.reduce(into: [:]) { partial, item in
            if let value = stringValue(item.value) {
                partial[item.key] = value
            }
        }
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        if let bool = value as? Bool { return bool ? "true" : "false" }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func fetchGoogleAirQualityDirect(lat: Double, lng: Double) async throws -> AQILayerData.Sample {
        guard !apiKey.isEmpty else { throw BrightMapsAPIError.invalidResponse }
        var comps = URLComponents(string: "https://airquality.googleapis.com/v1/currentConditions:lookup")!
        comps.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        guard let url = comps.url else { throw BrightMapsAPIError.invalidResponse }

        var request = googleRESTRequest(url: url, timeoutInterval: 3.5)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "universalAqi": true,
            "location": [
                "latitude": CoordinateCacheKey.rounded(lat, places: 3),
                "longitude": CoordinateCacheKey.rounded(lng, places: 3)
            ],
            "extraComputations": [
                "HEALTH_RECOMMENDATIONS",
                "DOMINANT_POLLUTANT_CONCENTRATION",
                "POLLUTANT_CONCENTRATION",
                "LOCAL_AQI"
            ],
            "languageCode": "en"
        ])

        let (data, _) = try await data(for: request, retries: 0)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let indexes = json["indexes"] as? [[String: Any]] else {
            throw BrightMapsAPIError.invalidResponse
        }
        let preferred = indexes.first { ($0["code"] as? String) == "usa_epa" }
            ?? indexes.first
        guard let index = preferred,
              let aqi = numericValue(index["aqi"]).map({ Int($0.rounded()) }) else {
            throw BrightMapsAPIError.invalidResponse
        }
        return AQILayerData.Sample(
            lat: lat,
            lng: lng,
            aqi: aqi,
            label: index["category"] as? String ?? index["displayName"] as? String ?? aqiCategory(for: aqi),
            pedestrianLabel: pedestrianAQILabel(for: aqi),
            confidence: 0.92
        )
    }

    private static func aqiCategory(for aqi: Int) -> String {
        switch aqi {
        case 0...50: return "Good"
        case 51...100: return "Moderate"
        case 101...150: return "Sensitive"
        case 151...200: return "Unhealthy"
        case 201...300: return "Very unhealthy"
        default: return "Hazardous"
        }
    }

    private static func pedestrianAQILabel(for aqi: Int) -> String {
        switch aqi {
        case 0...50: return "Clean air for walking"
        case 51...100: return "Moderate air quality"
        case 101...150: return "Sensitive groups should reduce long efforts"
        case 151...200: return "Limit outdoor exertion"
        default: return "Avoid extended outdoor exertion"
        }
    }

    private struct RestStopsResponse: Decodable {
        let stops: [RestStop]
        let summary: RestStopSummary
    }

    static func fetchRestStopsNear(
        lat: Double,
        lng: Double,
        radius: Int = 900,
        limit: Int = 30
    ) async throws -> (stops: [RestStop], summary: RestStopSummary) {
        var comps = URLComponents(string: "\(backendURL())/api/rest-stops/nearby")!
        comps.queryItems = [
            URLQueryItem(name: "lat", value: "\(CoordinateCacheKey.rounded(lat, places: 4))"),
            URLQueryItem(name: "lng", value: "\(CoordinateCacheKey.rounded(lng, places: 4))"),
            URLQueryItem(name: "radius", value: "\(radius)"),
            URLQueryItem(name: "limit", value: "\(limit)"),
        ]
        guard let url = comps.url else { throw BrightMapsAPIError.invalidResponse }
        let req = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 8)
        let (data, _) = try await data(for: req, retries: 1)
        let response = try JSONDecoder().decode(RestStopsResponse.self, from: data)
        return (response.stops, response.summary)
    }

    static func fetchRestStopsForRoute(
        coordinates: [CLLocationCoordinate2D],
        limit: Int = 40
    ) async throws -> (stops: [RestStop], summary: RestStopSummary) {
        guard coordinates.count >= 2 else {
            return ([], RestStopSummary(count: 0, byKind: [:], longestGapMeters: 0))
        }
        guard let url = URL(string: "\(backendURL())/api/rest-stops/route") else {
            throw BrightMapsAPIError.invalidResponse
        }
        var request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "route_coords": coordinates.map { [$0.longitude, $0.latitude] },
            "buffer_m": 90,
            "limit": limit,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, _) = try await data(for: request, retries: 1)
        let response = try JSONDecoder().decode(RestStopsResponse.self, from: data)
        return (response.stops, response.summary)
    }

    // MARK: - Helpers

    /// Returns the BrightMaps backend URL.
    // MARK: - Active city gates
    /// Bounding box check for the cities where the backend graph router (comfort_v2)
    /// runs end-to-end. Mirrors backend/city_coverage.py active_city_for_point.
    static func isActiveCityPoint(_ coord: CLLocationCoordinate2D) -> Bool {
        activeCityBoxes.contains { box in
            coord.latitude >= box.minLat && coord.latitude <= box.maxLat &&
                coord.longitude >= box.minLon && coord.longitude <= box.maxLon
        }
    }

    private static let activeCityBoxes: [(minLat: Double, maxLat: Double, minLon: Double, maxLon: Double)] = [
        (33.4, 34.2, -84.9, -84.0),
        (33.0, 33.9, -112.8, -111.5),
        (25.4, 26.3, -80.7, -80.0),
        (29.4, 30.2, -95.9, -94.9),
        (32.4, 33.3, -97.5, -96.4),
        (40.4, 41.1, -74.5, -73.6),
        (41.5, 42.3, -88.3, -87.5),
        (33.7, 34.4, -118.7, -117.6),
        (37.4, 38.0, -122.6, -121.7),
        (38.7, 39.2, -77.5, -76.8),
        (42.1, 42.6, -71.5, -70.8),
        (47.3, 47.8, -122.5, -121.9),
        (30.0, 30.7, -98.1, -97.4),
        (39.5, 40.0, -105.3, -104.6),
        (35.9, 36.4, -87.1, -86.4),
        (45.3, 45.7, -123.0, -122.3),
        (32.5, 33.1, -117.4, -116.8),
        (39.8, 40.2, -75.5, -74.9),
        (29.8, 30.2, -90.4, -89.6),
        (27.7, 28.2, -82.8, -82.1),
        (35.0, 35.5, -81.2, -80.5),
        (33.3, 33.7, -87.1, -86.5),
        (31.9, 32.2, -81.4, -80.9),
        (32.6, 33.0, -80.3, -79.8),
        (40.4, 40.9, -112.2, -111.6)
    ]

    /// In Release builds reads BrightMapsBackendURL from Info.plist (set per build config).
    static func backendURL() -> String {
        if let override = Bundle.main.object(forInfoDictionaryKey: "BrightMapsBackendURL") as? String,
           !override.isEmpty,
           !override.hasPrefix("$(") {
            return override
        }
        #if DEBUG
        if let debugOverride = LocalDebugConfig.backendURLOverride,
           !debugOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return debugOverride
        }
        #endif
        return "https://brightmaps-backend-production.up.railway.app"
    }

    static func backendURLCandidates() -> [String] {
        let primary = backendURL()
        let production = "https://brightmaps-backend-production.up.railway.app"
        #if DEBUG
        if primary != production {
            return [primary, production]
        }
        #endif
        return [primary]
    }

    private static func isProductionBackend(_ baseURL: String) -> Bool {
        baseURL.contains("railway.app") || baseURL.contains("brightmaps-backend")
    }

    // MARK: - Pro Environmental Layers
    static func fetchPollenForecast(lat: Double, lng: Double, days: Int = 5) async throws -> [String: Any] {
        guard BrightMapsDeviceIdentity.hasProAccess else {
            throw BrightMapsAPIError.notFound
        }
        #if DEBUG
        APIUsageTracker.shared.track(.pollenForecast)
        #endif

        for base in backendURLCandidates() {
            var components = URLComponents(string: "\(base)/api/pollen/forecast")
            components?.queryItems = [
                URLQueryItem(name: "lat", value: "\(lat)"),
                URLQueryItem(name: "lng", value: "\(lng)"),
                URLQueryItem(name: "days", value: "\(days)")
            ]
            guard let url = components?.url else { continue }
            let request = BrightMapsDeviceIdentity.request(
                url: url,
                timeoutInterval: isProductionBackend(base) ? 8 : 3
            )
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { continue }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw BrightMapsAPIError.invalidResponse
            }
            if json["error"] != nil {
                throw BrightMapsAPIError.notFound
            }
            return json
        }
        throw BrightMapsAPIError.serverUnavailable
    }

    static func routesWithPollenSummary(_ routes: [Route]) async -> [Route] {
        guard BrightMapsDeviceIdentity.hasProAccess,
              let coordinate = representativeRouteCoordinate(routes) else {
            return routes
        }
        guard let data = try? await fetchPollenForecast(
            lat: coordinate.latitude,
            lng: coordinate.longitude,
            days: 1
        ),
              let forecast = data["forecast"] as? [[String: Any]],
              let today = forecast.first else {
            return routes
        }

        let pollenTypes = today["pollen_types"] as? [String: [String: Any]] ?? [:]
        let maxIndex = pollenTypes.values
            .compactMap { pollenSeverityScore($0) }
            .max() ?? 0
        let summary = (today["overall_description"] as? String)
            ?? pollenTypes.values.compactMap { $0["human_description"] as? String }.first
            ?? "Pollen data available"

        return routes.map { route in
            var updated = route
            let current = updated.pollenCategory.trimmingCharacters(in: .whitespacesAndNewlines)
            let shouldReplace = current.isEmpty
                || current.localizedCaseInsensitiveContains("unavailable")
                || current.localizedCaseInsensitiveContains("no pollen data")
                || current.localizedCaseInsensitiveContains("pollen available")
            if shouldReplace {
                updated.pollenCategory = summary
                updated.pollenIndex = Int(maxIndex.rounded())
            }
            return updated
        }
    }

    private static func pollenSeverityScore(_ value: [String: Any]) -> Double? {
        if let numeric = numericValue(value["index"] ?? value["value"] ?? value["upi"]) {
            return numeric
        }
        let severity = (value["severity"] as? String ?? value["category"] as? String ?? "")
            .lowercased()
            .replacingOccurrences(of: " ", with: "_")
        switch severity {
        case "none": return 0
        case "very_low": return 1
        case "low": return 2
        case "moderate": return 3
        case "high": return 4
        case "very_high": return 5
        default: return nil
        }
    }

    private static func representativeRouteCoordinate(_ routes: [Route]) -> CLLocationCoordinate2D? {
        guard let route = routes.first, !route.polylineCoords.isEmpty else { return nil }
        return route.polylineCoords[route.polylineCoords.count / 2]
    }

    static func fetchInfrastructure(layer: String, bounds: MapBounds) async throws -> InfrastructureFeatureCollection {
        guard BrightMapsDeviceIdentity.hasProAccess else {
            throw BrightMapsAPIError.notFound
        }
        #if DEBUG
        APIUsageTracker.shared.track(.infrastructureQuery)
        #endif

        for base in backendURLCandidates() {
            var components = URLComponents(string: "\(base)/api/infrastructure/\(layer)")
            components?.queryItems = [
                URLQueryItem(name: "south", value: "\(bounds.south)"),
                URLQueryItem(name: "west", value: "\(bounds.west)"),
                URLQueryItem(name: "north", value: "\(bounds.north)"),
                URLQueryItem(name: "east", value: "\(bounds.east)")
            ]
            guard let url = components?.url else { continue }
            let request = BrightMapsDeviceIdentity.request(
                url: url,
                timeoutInterval: isProductionBackend(base) ? 8 : 3
            )
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { continue }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  json["error"] == nil else {
                throw BrightMapsAPIError.invalidResponse
            }
            return parseInfrastructure(json)
        }
        throw BrightMapsAPIError.serverUnavailable
    }

    /// Pro-gated amenities map layer (bicycle parking, benches, water, restrooms,
    /// shelters, cafes) for a viewport bounds box. Mirrors `fetchInfrastructure`'s
    /// bounds-request shape and pro_required error handling, but decodes the
    /// `{stops, summary}` response shape shared with `/api/rest-stops/*`
    /// (via the same `RestStopsResponse` type) rather than a GeoJSON
    /// FeatureCollection, since that's the actual shape `/api/infrastructure/amenities`
    /// returns.
    static func fetchAmenitiesLayer(bounds: MapBounds) async throws -> (stops: [RestStop], summary: RestStopSummary) {
        guard BrightMapsDeviceIdentity.hasProAccess else {
            throw BrightMapsAPIError.notFound
        }
        #if DEBUG
        APIUsageTracker.shared.track(.infrastructureQuery)
        #endif

        for base in backendURLCandidates() {
            var components = URLComponents(string: "\(base)/api/infrastructure/amenities")
            components?.queryItems = [
                URLQueryItem(name: "south", value: "\(bounds.south)"),
                URLQueryItem(name: "west", value: "\(bounds.west)"),
                URLQueryItem(name: "north", value: "\(bounds.north)"),
                URLQueryItem(name: "east", value: "\(bounds.east)")
            ]
            guard let url = components?.url else { continue }
            let request = BrightMapsDeviceIdentity.request(
                url: url,
                timeoutInterval: isProductionBackend(base) ? 8 : 3
            )
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { continue }
                guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      json["error"] == nil else {
                    throw BrightMapsAPIError.invalidResponse
                }
                let decoded = try JSONDecoder().decode(RestStopsResponse.self, from: data)
                return (decoded.stops, decoded.summary)
            } catch {
                continue
            }
        }
        throw BrightMapsAPIError.serverUnavailable
    }

    private static func parseInfrastructure(_ json: [String: Any]) -> InfrastructureFeatureCollection {
        let features = (json["features"] as? [[String: Any]] ?? []).compactMap { raw -> InfrastructureFeature? in
            guard let geometry = raw["geometry"] as? [String: Any] else { return nil }
            let propertiesRaw = raw["properties"] as? [String: Any] ?? [:]
            let properties = propertiesRaw.reduce(into: [String: String]()) { partial, item in
                partial[item.key] = String(describing: item.value)
            }
            let id = String(describing: raw["id"] ?? properties["id"] ?? UUID().uuidString)
            let type = geometry["type"] as? String
            if type == "Point",
               let coords = geometry["coordinates"] as? [Double],
               coords.count >= 2 {
                return InfrastructureFeature(
                    id: id,
                    geometry: .point(CLLocationCoordinate2D(latitude: coords[1], longitude: coords[0])),
                    properties: properties
                )
            }
            if type == "LineString",
               let coords = geometry["coordinates"] as? [[Double]] {
                let line = coords.compactMap { pair -> CLLocationCoordinate2D? in
                    guard pair.count >= 2 else { return nil }
                    return CLLocationCoordinate2D(latitude: pair[1], longitude: pair[0])
                }
                return InfrastructureFeature(id: id, geometry: .line(line), properties: properties)
            }
            return nil
        }
        return InfrastructureFeatureCollection(features: features)
    }

    // MARK: - Feedback
    /// Fire-and-forget post of route feedback to the backend. Returns silently on any failure
    /// (caller treats the local cache as the source of truth for the user's UI).
    static func submitRouteFeedback(
        routeBackendId: String?,
        rating: Int,
        comfortDimension: String?,
        lat: Double?,
        lng: Double?,
        note: String?,
        authToken: String?
    ) async {
        guard let url = URL(string: "\(backendURL())/api/feedback") else { return }
        var body: [String: Any] = ["rating": rating]
        if let routeBackendId { body["route_id"] = routeBackendId }
        if let comfortDimension { body["comfort_dimension"] = comfortDimension }
        if let lat { body["lat"] = lat }
        if let lng { body["lng"] = lng }
        if let note { body["note"] = note }
        var req = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 8, authToken: authToken)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [])
        _ = try? await URLSession.shared.data(for: req)
    }

    /// Fetch the user's stored route feedback history from the backend. Returns [] on failure.
    static func fetchRouteFeedback(authToken: String?, limit: Int = 200) async -> [[String: Any]] {
        guard let url = URL(string: "\(backendURL())/api/feedback/me?limit=\(limit)") else { return [] }
        let req = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 8, authToken: authToken)
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return [] }
        return arr
    }

    static func warmBackend() {
        // Intentionally no-op. The old health-check ping created noisy timeout logs
        // on launch/search and could compete with the first real Places request.
    }

    @discardableResult
    private static func data(
        for request: URLRequest,
        retries: Int = 1
    ) async throws -> (Data, HTTPURLResponse) {
        var attempt = 0
        var lastError: Error?

        while attempt <= retries {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    throw BrightMapsAPIError.invalidResponse
                }
                switch http.statusCode {
                case 200..<300:
                    return (data, http)
                case 404:
                    throw BrightMapsAPIError.notFound
                case 429:
                    throw BrightMapsAPIError.rateLimited
                case 500..<600:
                    throw BrightMapsAPIError.serverUnavailable
                default:
                    throw BrightMapsAPIError.invalidResponse
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
                if attempt >= retries || !isRetryable(error) {
                    throw error
                }
                let delay = UInt64(180_000_000 * UInt64(attempt + 1))
                try? await Task.sleep(nanoseconds: delay)
            }
            attempt += 1
        }

        throw lastError ?? BrightMapsAPIError.networkUnavailable
    }

    private static func isRetryable(_ error: Error) -> Bool {
        if let brightError = error as? BrightMapsAPIError {
            switch brightError {
            case .networkUnavailable, .rateLimited, .serverUnavailable:
                return true
            case .invalidResponse, .notFound:
                return false
            }
        }

        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorTimedOut,
                 NSURLErrorCannotFindHost,
                 NSURLErrorCannotConnectToHost,
                 NSURLErrorNetworkConnectionLost,
                 NSURLErrorDNSLookupFailed,
                 NSURLErrorNotConnectedToInternet:
                return true
            default:
                return false
            }
        }
        return false
    }

    private static func transitJSONDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: value) {
                return date
            }
            let plain = ISO8601DateFormatter()
            plain.formatOptions = [.withInternetDateTime]
            if let date = plain.date(from: value) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid transit date: \(value)"
            )
        }
        return decoder
    }

    static func fetchComfortCanvas(bounds: MapBounds) async throws -> ComfortCanvasData {
        var comps = URLComponents(string: "\(backendURL())/api/comfort-canvas")!
        comps.queryItems = [
            URLQueryItem(name: "south", value: "\(bounds.south)"),
            URLQueryItem(name: "west", value: "\(bounds.west)"),
            URLQueryItem(name: "north", value: "\(bounds.north)"),
            URLQueryItem(name: "east", value: "\(bounds.east)"),
            URLQueryItem(name: "resolution", value: "50"),
        ]
        guard let url = comps.url else { throw BrightMapsAPIError.invalidResponse }
        let request = BrightMapsDeviceIdentity.request(url: url)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw BrightMapsAPIError.invalidResponse
        }
        let decoder = JSONDecoder()
        return try decoder.decode(ComfortCanvasData.self, from: data)
    }

    // MARK: - Google Places photo URL helper
    static func placesPhotoURL(ref: String, maxWidth: Int = 800) -> URL? {
        if ref.contains("/photos/") {
            var comps = URLComponents(string: "https://places.googleapis.com/v1/\(ref)/media")!
            comps.queryItems = [
                URLQueryItem(name: "maxWidthPx", value: "\(maxWidth)"),
                URLQueryItem(name: "key", value: apiKey),
            ]
            return comps.url
        }
        var comps = URLComponents(string: "https://maps.googleapis.com/maps/api/place/photo")!
        comps.queryItems = [
            URLQueryItem(name: "maxwidth",        value: "\(maxWidth)"),
            URLQueryItem(name: "photoreference",  value: ref),
            URLQueryItem(name: "key",             value: apiKey),
        ]
        return comps.url
    }

    private static func fetchBackendRoutes(
        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        mode: String,
        departureDate: Date? = nil,
        shadePreference: Double = 0.4,
        safetyPreference: Double = 0.4,
        maxGradePercent: Int = 12,
        maxElevationGainFt: Int = 400,
        avoidBusyIntersections: Bool = false,
        avoidGravel: Bool = false,
        avoidSteepGrades: Bool = false,
        restStopsEnabled: Bool = false,
        restStopIntervalMinutes: Int = 15,
        bikeType: String = "pedal",
        authToken: String? = nil
    ) async throws -> [Route]? {
        let backendMode = mode == "bicycling" ? "cyclist" : "pedestrian"
        let body: [String: Any] = [
            "start_lat": origin.latitude,
            "start_lng": origin.longitude,
            "end_lat": destination.latitude,
            "end_lng": destination.longitude,
            "mode": backendMode,
            "bike_type": bikeType,
            "shade_preference": shadePreference,
            "safety_preference": safetyPreference,
            "max_grade_percent": maxGradePercent,
            "max_elevation_gain_ft": maxElevationGainFt,
            "avoid_busy_intersections": avoidBusyIntersections,
            "avoid_gravel": avoidGravel,
            "avoid_steep_grades": avoidSteepGrades,
            "rest_stops_enabled": restStopsEnabled,
            "rest_stop_interval_minutes": restStopIntervalMinutes,
            "departure_time": ISO8601DateFormatter().string(from: departureDate ?? BrightMapsClock.now)
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        for base in backendURLCandidates() {
            guard let url = URL(string: base + "/api/routes/shaded") else { continue }
            func makeRequest(authToken token: String?, forceDeviceIdentity: Bool = false) -> URLRequest {
                var request = BrightMapsDeviceIdentity.request(
                    url: url,
                    timeoutInterval: isProductionBackend(base) ? 45 : 5,
                    authToken: token,
                    forceDeviceIdentity: forceDeviceIdentity
                )
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = bodyData
                return request
            }

            var request = makeRequest(authToken: authToken)
            do {
            var (data, response) = try await URLSession.shared.data(for: request)
            guard var http = response as? HTTPURLResponse else {
                continue
            }
            if http.statusCode == 401,
               authToken?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                // authToken: nil alone isn't enough here — apply(to:) falls
                // back to an ambient Keychain token when no explicit token is
                // passed, so a plain nil retry silently re-sent the exact
                // same expired/invalid token and 401'd again every time.
                // forceDeviceIdentity actually suppresses that fallback.
                request = makeRequest(authToken: nil, forceDeviceIdentity: true)
                (data, response) = try await URLSession.shared.data(for: request)
                guard let retryHTTP = response as? HTTPURLResponse else {
                    continue
                }
                http = retryHTTP
            }
            guard http.statusCode == 200 else { continue }

            guard
                let json      = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let rawRoutes = json["routes"] as? [[String: Any]]
            else {
                continue
            }
            let responseCertification = json["city_certification"] as? [String: Any]
            if rawRoutes.isEmpty, json["message"] != nil {
                return []
            }
            guard !rawRoutes.isEmpty else { continue }

            var routeWithScores: [(Route, Double)] = []
            for raw in rawRoutes {
                guard let parsed = parseBackendRoute(
                    raw,
                    responseCertification: responseCertification,
                    backendMode: backendMode
                ), routeGeometryMatchesRequest(
                    parsed.0,
                    origin: origin,
                    destination: destination
                ) else { continue }
                routeWithScores.append(parsed)
            }

            guard !routeWithScores.isEmpty else { continue }

            let maxComposite = routeWithScores.map { $0.1 }.max() ?? 0.0
            return routeWithScores.map { (route, score) in
                var r = route
                r.isRecommended = (score == maxComposite)
                return r
            }
            } catch {
                continue
            }
        }
        return nil
    }

    private static func routeGeometryMatchesRequest(
        _ route: Route,
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D
    ) -> Bool {
        guard let first = route.polylineCoords.first,
              let last = route.polylineCoords.last else { return false }

        let requestedDistance = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
            .distance(from: CLLocation(latitude: destination.latitude, longitude: destination.longitude))
        // Routing providers can snap a city/place centroid to a nearby street,
        // but a route from another suburb must never pass this check.
        let tolerance = min(5_000.0, max(1_200.0, requestedDistance * 0.10))
        let originMismatch = CLLocation(latitude: first.latitude, longitude: first.longitude)
            .distance(from: CLLocation(latitude: origin.latitude, longitude: origin.longitude))
        let destinationMismatch = CLLocation(latitude: last.latitude, longitude: last.longitude)
            .distance(from: CLLocation(latitude: destination.latitude, longitude: destination.longitude))
        return originMismatch <= tolerance && destinationMismatch <= tolerance
    }

    static func fetchRouteEnrichment(
        routeID: String,
        authToken: String? = nil
    ) async throws -> Route? {
        for base in backendURLCandidates() {
            guard let url = URL(string: base + "/api/routes/\(routeID)/enrichment") else { continue }
            let request = BrightMapsDeviceIdentity.request(
                url: url,
                timeoutInterval: isProductionBackend(base) ? 10.0 : 2.5,
                authToken: authToken
            )

            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse else { continue }
                if http.statusCode == 404 { continue }
                guard (200...299).contains(http.statusCode),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    continue
                }

                let status = (json["status"] as? String ?? "").lowercased()
                guard let raw = (json["route"] as? [String: Any])
                    ?? (json["enrichment"] as? [String: Any]) else {
                    return nil
                }
                let backendMode = (raw["mode"] as? String) ?? "pedestrian"
                guard var route = parseBackendRoute(
                    raw,
                    responseCertification: json["city_certification"] as? [String: Any],
                    backendMode: backendMode
                )?.0 else {
                    return nil
                }
                route.backendRouteID = route.backendRouteID ?? routeID
                route.enrichmentState = status == "complete" ? .complete : .enriching
                return route
            } catch {
                continue
            }
        }
        throw BrightMapsAPIError.invalidResponse
    }

    private static func parseBackendRoute(
        _ raw: [String: Any],
        responseCertification: [String: Any]?,
        backendMode: String
    ) -> (Route, Double)? {
        let coords = parseCoordinatePairs(raw["polyline"])
        guard !coords.isEmpty else {
            return nil
        }

        let durationMin = (raw["duration_min"] as? Int) ?? Int((raw["duration_min"] as? Double) ?? 0)
        let distanceM = (raw["distance_m"] as? Double) ?? Double((raw["distance_m"] as? Int) ?? 0)
        let shadeDict = raw["shade_score"] as? [String: Any]
        let shadeReliability = raw["shade_reliability"] as? [String: Any]
        let shadeSummary = parseBackendShadeSummary(raw["shade_summary"])
        let shadeRoutingEnabled = (shadeReliability?["routing_enabled"] as? Bool) ?? false
        let shadeSegmentColoringEnabled = (shadeReliability?["map_segment_coloring_enabled"] as? Bool) ?? false
        let shadeSegments = parseBackendShadeSegments(shadeDict, topLevelSegments: raw["shade_segments"])
        let summaryShadePercent = Double(shadeSummary?.shadePercentage ?? 0)
        let computedFromSegments = shadeSegments.isEmpty ? 0.0 :
            shadeSegments.map { Double($0.shadePercent) }.reduce(0, +) / Double(shadeSegments.count)
        let parsedShadeScore = numericValue(shadeDict?["avg_shade_percent"])
            ?? numericValue(raw["avg_shade_percent"])
        let backendShadeScore = (parsedShadeScore ?? 0) > 0 ? parsedShadeScore : nil
        let shadeScore = backendShadeScore
            ?? (summaryShadePercent > 0 ? summaryShadePercent : nil)
            ?? (computedFromSegments > 0 ? computedFromSegments : nil)
            ?? parsedShadeScore
            ?? 0.0
        let isNightRoute = (raw["time_context"] as? String) == "night" || (raw["is_dark"] as? Bool) == true
        let routeCertification = (raw["city_certification"] as? [String: Any]) ?? responseCertification
        let safetyAvailable = (raw["safety_data_available"] as? Bool) ?? routeSafetyAvailable(routeCertification)
        let safetyScore = safetyAvailable ? combinedSafetyPercent(from: raw, night: isNightRoute) : 0
        let compositeScore = (raw["composite_score"] as? Double) ?? 0.0

        let routeTypeStr = (raw["route_type"] as? String) ?? ""
        let routeType: RouteType
        switch routeTypeStr {
        case "fastest": routeType = .fastest
        case "greenest": routeType = .greenest
        case "shadiest": routeType = .shadiest
        case "car_free_trail": routeType = .greenest
        case "scenic": routeType = .greenest
        case "safest": routeType = .shadiest
        case "accessible": routeType = .fastest
        default: routeType = .fastest
        }

        let elevDict = raw["elevation"] as? [String: Any]
        let elevGainM = numericValue(elevDict?["gain"])
            ?? numericValue(elevDict?["elevation_gain"])
            ?? 0
        let elevLossM = numericValue(elevDict?["loss"])
            ?? numericValue(elevDict?["elevation_loss"])
            ?? 0
        let elevGainFt = Int((elevGainM * 3.28084).rounded())
        let elevationProfile = parseElevationProfile(elevDict, distanceM: distanceM)
        let elevLossFt = Int((elevLossM * 3.28084).rounded())
        let infraSegments = parseBackendInfraSegments(raw["infra_segments"])
        let backendSteps = parseBackendRouteSteps(raw["directions_steps"], routePolyline: coords)
        let microclimate = raw["microclimate"] as? [String: Any]
        let airQuality = raw["air_quality"] as? [String: Any]
        let hasGoogleAirQuality = (airQuality?["source"] as? String) == "google_air_quality"
        let avgAQI = numericValue(raw["avg_aqi"])
            ?? numericValue(airQuality?["avg_aqi"])
            ?? numericValue(airQuality?["aqi"])
        let pollen = raw["pollen"] as? [String: Any]
        let walkScore = raw["walk_score"] as? [String: Any]
        let departureWindows = raw["departure_windows"] as? [[String: Any]]
        let multimodal = raw["multimodal_summary"] as? [String: Any]
        // Backend computes this per-route from real tree density + shade % +
        // surface score (routing.py's route_green_score, 0.0-1.0 scale) —
        // was previously discarded here in favor of a hardcoded 70, which
        // made the Green Canopy widget show identical numbers for every
        // route in the country regardless of actual location.
        let rawGreenScore = numericValue(raw["green_score"])
        let greenScore = rawGreenScore.map { $0 <= 1 ? $0 * 100 : $0 } ?? 45

        var route = Route(
            id: UUID(),
            type: routeType,
            polylineCoords: coords,
            durationMinutes: durationMin,
            distanceMiles: distanceM / 1609.34,
            shadeScore: shadeScore,
            aqiScore: hasGoogleAirQuality ? max(0, min(100, avgAQI ?? 0)) : 0,
            noiseScore: 30,
            greenScore: greenScore,
            safetyScore: safetyScore,
            isRecommended: false
        )
        route.name = raw["name"] as? String
        route.safetyDataAvailable = safetyAvailable
        route.mainStreets = stringArray(raw["main_streets"])
        route.viaNames = stringArray(raw["via_names"])
        if route.viaNames.isEmpty { route.viaNames = route.mainStreets }
        if route.viaNames.isEmpty {
            route.viaNames = prominentStreetNames(from: backendSteps)
            route.mainStreets = route.viaNames
        }
        route.elevationGainFt = elevGainFt
        route.elevationLossFt = elevLossFt > 0 ? elevLossFt : elevationLossFeet(from: elevationProfile)
        route.elevationProfile = elevationProfile
        route.shadeSegments = shadeSegments
        route.shadeSummary = shadeSummary
        route.steps = backendSteps
        route.stepSegments = buildBackendStepSegments(
            coords: coords,
            mode: backendMode,
            shadeSegments: shadeSegments,
            infraSegments: infraSegments
        )
        route.microclimateScore = (microclimate?["score"] as? Double) ?? 0
        route.heatDeltaF = (microclimate?["heat_delta_f"] as? Double) ?? 0
        route.coolCorridorPercent = (microclimate?["cool_corridor_percent"] as? Double) ?? 0
        route.pollenIndex = Int(
            numericValue(pollen?["upi"])
                ?? numericValue(pollen?["index"])
                ?? numericValue(pollen?["value"])
                ?? 0
        )
        route.pollenCategory = (pollen?["human_description"] as? String)
            ?? (pollen?["overall_description"] as? String)
            ?? (pollen?["category"] as? String)
            ?? "Pollen unavailable"
        route.airQualityLabel = hasGoogleAirQuality ? ((airQuality?["label"] as? String) ?? "Air quality available") : "Air quality unavailable"
        route.airQualitySource = hasGoogleAirQuality ? "google_air_quality" : "pending"
        route.walkScore = (walkScore?["score"] as? Double) ?? (raw["walkability_index"] as? Double) ?? 0
        route.bestDepartureLabel = (raw["bike_route_badge"] as? String) ?? (departureWindows?.first?["label"] as? String)
        route.multimodalSummary = multimodal?["label"] as? String
        route.coverageCity = raw["coverage_city"] as? String
        let parsedShadeTier = shadeReliability?["tier"] as? String
        let parsedShadeLabel = shadeReliability?["label"] as? String
        let reliabilityCityName = ((shadeReliability?["city"] as? [String: Any])?["name"] as? String)
            ?? ((routeCertification?["city"] as? [String: Any])?["name"] as? String)
            ?? route.coverageCity
        let hasBackendShadeData = (boolValue(raw["shade_available"]) ?? false)
            || shadeSummary?.hasData == true
            || shadeScore > 0
            || !shadeSegments.isEmpty
        let parsedLabelUnavailable = parsedShadeLabel?.localizedCaseInsensitiveContains("unavailable") == true
        let fallbackShadeLabel = reliabilityCityName.map { "\($0) NLCD canopy shade" } ?? "NLCD canopy shade"
        route.shadeDataTier = (hasBackendShadeData && (parsedShadeTier == nil || parsedLabelUnavailable))
            ? "deterministic"
            : (parsedShadeTier ?? "unknown")
        route.shadeDataLabel = shadeSummary?.hasData == true
            ? (shadeSummary?.shadeLabel ?? fallbackShadeLabel)
            : ((hasBackendShadeData && (parsedShadeLabel == nil || parsedLabelUnavailable))
                ? fallbackShadeLabel
                : (parsedShadeLabel ?? "Shade data unavailable"))
        route.shadeCertified = shadeRoutingEnabled || hasBackendShadeData
        route.shadeSegmentColoringEnabled = shadeSegmentColoringEnabled || !shadeSegments.isEmpty
        route.shadeConfidence = numericValue(shadeReliability?["confidence"]) ?? (hasBackendShadeData ? 0.72 : 0)
        route.shadeTier = (raw["shade_tier"] as? String) ?? parsedShadeTier
        route.shadeSourceTop = (raw["shade_source"] as? String)
            ?? (shadeDict?["shade_source"] as? String)
        route.buildingShadowsIncluded = boolValue(raw["building_shadows_included"]) ?? false
        route.shadeDataYear = (raw["shade_data_year"] as? String)
            ?? numericValue(raw["shade_data_year"]).map { String(Int($0.rounded())) }
        route.shadeProseSummary = (raw["shade_summary_prose"] as? String)
            ?? (raw["shade_summary_text"] as? String)
            ?? (raw["shade_summary"] as? String)
        route.treeShadePct = numericValue(raw["tree_shade_pct"])
            ?? numericValue(shadeDict?["tree_shade_pct"])
            ?? numericValue(raw["canopy_shade_pct"])
            ?? numericValue(shadeDict?["canopy_shade_pct"])
        route.buildingShadePct = numericValue(raw["building_shade_pct"])
            ?? numericValue(shadeDict?["building_shade_pct"])
        route.combinedShadePct = numericValue(raw["combined_shade_pct"])
            ?? numericValue(shadeDict?["combined_shade_pct"])
            ?? numericValue(raw["mixed_shade_pct"])
            ?? numericValue(shadeDict?["mixed_shade_pct"])
        route.exposedPct = numericValue(raw["exposed_pct"])
            ?? numericValue(shadeDict?["exposed_pct"])
        route.bikeInfraCoveragePercent = numericValue(raw["bike_infra_coverage_percent"]) ?? 0
        route.protectedBikeCoveragePercent = numericValue(raw["protected_bike_coverage_percent"]) ?? 0
        route.carFreeBikeCoveragePercent = numericValue(raw["car_free_bike_coverage_percent"]) ?? 0
        route.engine = raw["engine"] as? String
        route.backendRouteID = raw["route_id"] as? String
        route.enrichmentState = routeEnrichmentState(from: raw)
        // Don't surface interim/lower-fidelity shade estimates (e.g. the
        // fast "precomputed_canopy" lookup published while full_fusion is
        // still computing in the background) — better to show nothing until
        // the accurate result lands a few seconds later than to flash a
        // materially-wrong shade percentage and route-line coloring that
        // then jumps. Leaves every shade field at Route's own "not loaded
        // yet" defaults so this is indistinguishable from the pre-first-poll
        // state. Skipped once the tier is already top quality, so a fast
        // full_fusion result isn't held back for no reason.
        if route.enrichmentState != .complete, route.shadeTier?.lowercased() != "full_fusion" {
            route.shadeScore = 0
            route.shadeSegments = []
            route.shadeSummary = nil
            route.shadeDataTier = "unknown"
            route.shadeDataLabel = "Shade data unavailable"
            route.shadeCertified = false
            route.shadeSegmentColoringEnabled = false
            route.shadeConfidence = 0
            route.shadeTier = nil
            route.shadeSourceTop = nil
            route.buildingShadowsIncluded = false
            route.treeShadePct = nil
            route.buildingShadePct = nil
            route.combinedShadePct = nil
            route.exposedPct = nil
        }
        route.routeComfortScore = Int((numericValue(raw["route_comfort_score"]) ?? compositeScore).rounded())
        route.routeComfortLabel = raw["route_comfort_label"] as? String
        route.routeComfortNudge = raw["route_comfort_nudge"] as? String
        route.layerBreakdown = parseLayerBreakdown(raw["layer_breakdown"])
        route.classifications = parseRouteClassifications(raw["classifications"])
        route.adaAccessible = boolValue(raw["ada_accessible"]) ?? false
        route.adaDataComplete = boolValue(raw["ada_data_complete"]) ?? false
        route.classificationDegraded = boolValue(raw["classification_degraded"]) ?? false
        route.pathQuality = parseBackendPathQuality(raw["path_quality"])
        return (route, compositeScore)
    }

    private static func parseRouteClassifications(_ value: Any?) -> [RouteClassification] {
        guard let rows = value as? [[String: Any]] else { return [] }
        return rows
            .compactMap(RouteClassification.init(json:))
            .sorted { $0.displayPriority < $1.displayPriority }
    }

    private static func parseLayerBreakdown(_ value: Any?) -> [RouteLayerScore] {
        guard let rows = value as? [[String: Any]] else { return [] }
        return rows.compactMap { row in
            guard let layer = row["layer"] as? String,
                  let label = row["label"] as? String else { return nil }
            return RouteLayerScore(
                layer: layer,
                label: label,
                score: Int((numericValue(row["score"]) ?? 0).rounded()),
                weight: numericValue(row["weight"]) ?? 0,
                contributionLabel: row["contribution_label"] as? String ?? ""
            )
        }
    }

    private static func boolValue(_ value: Any?) -> Bool? {
        if let value = value as? Bool { return value }
        if let value = value as? NSNumber { return value.boolValue }
        if let value = value as? String {
            switch value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: return nil
            }
        }
        return nil
    }

    private static func routeEnrichmentState(from raw: [String: Any]) -> RouteEnrichmentState {
        let status = ((raw["enrichment_status"] as? String) ?? (raw["status"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let elevationStatus = (raw["elevation_status"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch status {
        case "pending": return .pending
        case "enriching": return .enriching
        case "complete": return .complete
        default:
            return elevationStatus == "pending" ? .enriching : .complete
        }
    }

    private static func combinedSafetyPercent(from raw: [String: Any], night: Bool) -> Double {
        let baseSafety = (raw["safety_percent"] as? Double) ?? 75.0
        guard night else { return baseSafety }

        let lighting = ((raw["lighting_score"] as? Double) ?? 0.70) * 100.0
        let traffic = ((raw["traffic_speed_score"] as? Double) ?? 0.70) * 100.0
        let surface = ((raw["surface_score"] as? Double) ?? 0.70) * 100.0
        let infra = (raw["infra_coverage_percent"] as? Double) ?? 0.0
        return min(100.0, max(0.0, baseSafety * 0.38 + lighting * 0.30 + traffic * 0.16 + surface * 0.10 + infra * 0.06))
    }

    private static func routeSafetyAvailable(_ certification: [String: Any]?) -> Bool {
        guard let certification else { return false }
        let status = (certification["status"] as? String)?.lowercased()
        let tier = (certification["tier"] as? String)?.lowercased()
        return status == "approved_city" || tier == "active"
    }

    private static func parseCoordinatePairs(_ value: Any?) -> [CLLocationCoordinate2D] {
        if let pairs = value as? [[Double]] {
            return pairs.compactMap { pair in
                guard pair.count >= 2 else { return nil }
                return CLLocationCoordinate2D(latitude: pair[1], longitude: pair[0])
            }
        }
        guard let pairs = value as? [[Any]] else { return [] }
        return pairs.compactMap { pair in
            guard pair.count >= 2,
                  let lng = numericValue(pair[0]),
                  let lat = numericValue(pair[1]) else { return nil }
            return CLLocationCoordinate2D(latitude: lat, longitude: lng)
        }
    }

    private static func stringArray(_ value: Any?) -> [String] {
        guard let values = value as? [Any] else { return [] }
        return values.compactMap { value in
            (value as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        .filter { !$0.isEmpty }
    }

    private static func parseBackendRouteSteps(
        _ value: Any?,
        routePolyline: [CLLocationCoordinate2D]
    ) -> [RouteStep] {
        guard let rawSteps = value as? [[String: Any]], !rawSteps.isEmpty else { return [] }

        return rawSteps.enumerated().compactMap { index, raw in
            let cleanInstruction = (raw["instruction"] as? String ?? "")
                .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let streetName = ((raw["street_name"] as? String) ?? inferredStreetName(from: cleanInstruction))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let mode = (raw["travel_mode"] as? String ?? raw["mode"] as? String ?? "walking").lowercased()
            let displayText = splitInstructionText(
                cleanInstruction: cleanInstruction,
                extractedStreetName: streetName,
                travelMode: mode,
                transitLineName: nil
            )
            let stepPolyline = approximateStepPolyline(for: index, rawSteps: rawSteps, routePolyline: routePolyline)
            let coord = stepPolyline.first ?? coordinate(from: raw)
            return RouteStep(
                instruction: displayText.instruction,
                streetName: displayText.streetName,
                distanceMeters: Int(numericValue(raw["distance_m"]) ?? 0),
                durationSeconds: Int(numericValue(raw["duration_s"]) ?? numericValue(raw["duration_sec"]) ?? 0),
                maneuver: Maneuver(googleString: raw["maneuver"] as? String ?? "straight"),
                coordinate: coord,
                polylineCoords: stepPolyline,
                travelMode: mode
            )
        }
    }

    private static func prominentStreetNames(from steps: [RouteStep]) -> [String] {
        let ignored = ["", "route", "unnamed road", "walking", "bicycling"]
        var totals: [String: Int] = [:]
        var display: [String: String] = [:]

        for step in steps {
            let name = step.streetName.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = name.lowercased()
            guard !ignored.contains(key), !name.localizedCaseInsensitiveContains("arrive") else { continue }
            totals[key, default: 0] += max(1, step.distanceMeters)
            display[key] = name
        }

        return totals
            .sorted { lhs, rhs in
                if lhs.value == rhs.value { return lhs.key < rhs.key }
                return lhs.value > rhs.value
            }
            .prefix(4)
            .compactMap { display[$0.key] }
    }

    private static func parseBackendShadeSummary(_ value: Any?) -> RouteShadeSummary? {
        guard let raw = value as? [String: Any] else { return nil }
        let rawType = (raw["dominant_shade_type"] as? String ?? "exposed").lowercased()
        let shadeType = ShadeType(rawValue: rawType) ?? .exposed
        let percent = Int((numericValue(raw["shade_percentage"]) ?? 0).rounded())
        let shadeLabel = (raw["shade_label"] as? String) ?? "\(max(0, min(100, percent)))% shaded"
        let shadeNarrative = (raw["shade_narrative"] as? String) ?? ""
        let dominantLabel = (raw["dominant_shade_label"] as? String) ?? shadeType.label
        let defaultColorHex: String
        switch shadeType {
        case .tree, .national: defaultColorHex = "#2D6A4F"
        case .building: defaultColorHex = "#C68B2F"
        case .combined, .mixed: defaultColorHex = "#3A7E8A"
        case .exposed: defaultColorHex = "#E8D5A3"
        case .night: defaultColorHex = "#4A5578"
        case .unknown: defaultColorHex = "#A8B5A0"
        }
        let colorHex = (raw["shade_color_hex"] as? String) ?? defaultColorHex
        return RouteShadeSummary(
            shadePercentage: max(0, min(100, percent)),
            shadeLabel: shadeLabel,
            shadeNarrative: shadeNarrative,
            shadedDistanceMeters: numericValue(raw["shaded_distance_meters"]) ?? 0,
            dominantShadeType: shadeType,
            dominantShadeLabel: dominantLabel,
            shadeColorHex: colorHex,
            canopyAvailable: boolValue(raw["canopy_available"]) ?? false,
            shadowAvailable: boolValue(raw["shadow_available"]) ?? false,
            isDaylight: boolValue(raw["is_daylight"]) ?? true
        )
    }

    /// Manual dict-based parse for `path_quality`, matching the style of the
    /// other parseBackend* functions in this file (Route itself isn't
    /// Codable-decoded from the raw route dict). Every field is optional-safe
    /// so a backend response without `path_quality` yields nil, not a crash.
    private static func parseBackendPathQuality(_ value: Any?) -> RoutePathQuality? {
        guard let raw = value as? [String: Any] else { return nil }
        guard let label = raw["label"] as? String, let detail = raw["detail"] as? String else { return nil }
        let confidence = (raw["confidence"] as? String) ?? "unavailable"
        let rawScore = numericValue(raw["score"])
        let score = rawScore.map { Int($0.rounded()) }
        let rawSegments = (raw["stress_segments"] as? [[String: Any]]) ?? []
        let segments = rawSegments.compactMap { segRaw -> RoutePathQuality.StressSegment? in
            guard let start = numericValue(segRaw["start_pct"]),
                  let end = numericValue(segRaw["end_pct"]),
                  let tier = numericValue(segRaw["tier"]) else { return nil }
            return RoutePathQuality.StressSegment(startPct: start, endPct: end, tier: Int(tier.rounded()))
        }
        return RoutePathQuality(
            score: score,
            label: label,
            detail: detail,
            stressSegments: segments,
            confidence: confidence
        )
    }

    private static func parseBackendShadeSegments(_ shadeDict: [String: Any]?, topLevelSegments: Any? = nil) -> [RouteShadeSegment] {
        let rawSegments = (shadeDict?["shade_segments"] as? [[String: Any]])
            ?? (topLevelSegments as? [[String: Any]])
            ?? []
        guard !rawSegments.isEmpty else { return [] }
        return rawSegments.enumerated().compactMap { index, raw in
            let rawShade = numericValue(raw["shade_pct"])
                ?? numericValue(raw["shade_percent"])
                ?? numericValue(raw["shade_level"])
                ?? numericValue(raw["shade"])
                ?? 0.0
            let shadePercent = rawShade > 1 ? rawShade : rawShade * 100
            let coordinates = parseCoordinatePairs(
                raw["coordinates"]
                    ?? raw["coords"]
                    ?? raw["polyline"]
                    ?? ((raw["geometry"] as? [String: Any])?["coordinates"])
            )
            let parsedStartCoord = parseCoordinatePair(raw["start_coord"] ?? raw["start_coordinate"] ?? raw["start"])
            let parsedEndCoord = parseCoordinatePair(raw["end_coord"] ?? raw["end_coordinate"] ?? raw["end"])
            let startCoord = parsedStartCoord ?? coordinates.first
            let endCoord = parsedEndCoord ?? coordinates.last
            return RouteShadeSegment(
                segmentID: (raw["segment_id"] as? String) ?? (raw["id"] as? String),
                segmentIndex: index,
                shadePercent: min(100.0, max(0.0, shadePercent)),
                lastUpdated: Date(),
                confidenceScore: numericValue(raw["confidence"]) ?? 0.92,
                startPct: normalizedFraction(raw["start_pct"] ?? raw["start_percent"]),
                endPct: normalizedFraction(raw["end_pct"] ?? raw["end_percent"]),
                shadeType: (raw["shade_type"] as? String) ?? (raw["type"] as? String),
                shadeSource: raw["shade_source"] as? String,
                shadeLabel: raw["shade_label"] as? String,
                shadeColorHex: raw["shade_color_hex"] as? String,
                coordinates: coordinates,
                startCoord: startCoord,
                endCoord: endCoord,
                lengthMeters: numericValue(raw["length_m"]) ?? numericValue(raw["length_meters"]),
                buildingShadePct: numericValue(raw["building_shade_pct"]),
                canopyShadePct: numericValue(raw["canopy_shade_pct"] ?? raw["tree_shade_pct"])
            )
        }
    }

    private static func parseCoordinatePair(_ value: Any?) -> CLLocationCoordinate2D? {
        if let coords = value as? [Double], coords.count >= 2 {
            return CLLocationCoordinate2D(latitude: coords[1], longitude: coords[0])
        }
        if let coords = value as? [Any], coords.count >= 2,
           let lon = numericValue(coords[0]),
           let lat = numericValue(coords[1]) {
            return CLLocationCoordinate2D(latitude: lat, longitude: lon)
        }
        if let dict = value as? [String: Any] {
            let lat = numericValue(dict["lat"] ?? dict["latitude"])
            let lon = numericValue(dict["lon"] ?? dict["lng"] ?? dict["longitude"])
            if let lat, let lon {
                return CLLocationCoordinate2D(latitude: lat, longitude: lon)
            }
        }
        return nil
    }

    private static func normalizedFraction(_ value: Any?) -> Double? {
        guard let number = numericValue(value) else { return nil }
        return min(1.0, max(0.0, number > 1 ? number / 100.0 : number))
    }

    private struct BackendInfraSegment {
        let hasInfra: Bool
        let infraType: String?
    }

    private static func parseBackendInfraSegments(_ value: Any?) -> [BackendInfraSegment] {
        guard let rawSegments = value as? [[String: Any]] else { return [] }
        return rawSegments.map { raw in
            BackendInfraSegment(
                hasInfra: (raw["has_infra"] as? Bool) ?? false,
                infraType: raw["infra_type"] as? String
            )
        }
    }

    private static func buildBackendStepSegments(
        coords: [CLLocationCoordinate2D],
        mode: String,
        shadeSegments: [RouteShadeSegment],
        infraSegments: [BackendInfraSegment]
    ) -> [RouteStepSegment] {
        guard coords.count >= 2 else { return [] }
        let segmentCount = coords.count - 1
        return (0..<segmentCount).map { index in
            let infra = index < infraSegments.count ? infraSegments[index] : nil
            let stepType: String
            if mode == "cyclist", infra?.hasInfra == true {
                stepType = infra?.infraType ?? "bike_lane"
            } else if mode == "cyclist" {
                stepType = "bicycling"
            } else if infra?.hasInfra == true {
                stepType = infra?.infraType ?? "sidewalk"
            } else {
                stepType = "walking"
            }
            return RouteStepSegment(
                coords: [coords[index], coords[index + 1]],
                hexColor: nil,
                isDashed: false,
                stepType: stepType,
                trafficRatio: 1.0
            )
        }
    }

    private static func numericValue(_ value: Any?) -> Double? {
        if let number = value as? Double { return number }
        if let number = value as? Float { return Double(number) }
        if let number = value as? Int { return Double(number) }
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string) }
        return nil
    }

    private static func placeCoordinate(
        from payload: [String: Any],
        fallback: CLLocationCoordinate2D? = nil
    ) -> CLLocationCoordinate2D {
        let geometry = payload["geometry"] as? [String: Any]
        let nestedLocation = (payload["location"] as? [String: Any])
            ?? (geometry?["location"] as? [String: Any])

        let lat = numericValue(payload["lat"])
            ?? numericValue(payload["latitude"])
            ?? numericValue(nestedLocation?["lat"])
            ?? numericValue(nestedLocation?["latitude"])
            ?? fallback?.latitude
            ?? 0

        let lng = numericValue(payload["lng"])
            ?? numericValue(payload["lon"])
            ?? numericValue(payload["longitude"])
            ?? numericValue(nestedLocation?["lng"])
            ?? numericValue(nestedLocation?["lon"])
            ?? numericValue(nestedLocation?["longitude"])
            ?? fallback?.longitude
            ?? 0

        return CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    private static func directGoogleTextSearch(
        query: String,
        near location: CLLocationCoordinate2D?,
        radius: Int
    ) async throws -> [Place] {
        guard !apiKey.isEmpty else { throw BrightMapsAPIError.invalidResponse }

        var comps = URLComponents(string: "https://maps.googleapis.com/maps/api/place/textsearch/json")
        var queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "key", value: apiKey),
            URLQueryItem(name: "radius", value: "\(radius)"),
        ]
        if let location {
            queryItems.append(URLQueryItem(name: "location", value: "\(location.latitude),\(location.longitude)"))
        }
        comps?.queryItems = queryItems

        guard let url = comps?.url else { throw BrightMapsAPIError.invalidResponse }
        let request = googleRESTRequest(url: url, timeoutInterval: 7)
        let (data, _) = try await data(for: request, retries: 1)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BrightMapsAPIError.invalidResponse
        }
        guard googlePlacesStatusIsUsable(json) else { throw BrightMapsAPIError.serverUnavailable }
        let results = json["results"] as? [[String: Any]] ?? []

        return results.prefix(20).compactMap {
            placeFromGooglePayload($0, fallbackCoordinate: location)
        }
    }

    private static func directGoogleNearbySearch(
        type: String,
        near location: CLLocationCoordinate2D,
        radius: Int
    ) async throws -> [Place] {
        guard !apiKey.isEmpty else { throw BrightMapsAPIError.invalidResponse }

        var comps = URLComponents(string: "https://maps.googleapis.com/maps/api/place/nearbysearch/json")
        comps?.queryItems = [
            URLQueryItem(name: "location", value: "\(location.latitude),\(location.longitude)"),
            URLQueryItem(name: "radius", value: "\(min(max(radius, 1_000), 20_000))"),
            URLQueryItem(name: "type", value: legacyGoogleNearbyType(for: type)),
            URLQueryItem(name: "key", value: apiKey),
        ]

        guard let url = comps?.url else { throw BrightMapsAPIError.invalidResponse }
        let request = googleRESTRequest(url: url, timeoutInterval: 7)
        let (data, _) = try await data(for: request, retries: 1)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw BrightMapsAPIError.invalidResponse
        }
        guard googlePlacesStatusIsUsable(json) else { throw BrightMapsAPIError.serverUnavailable }

        let results = json["results"] as? [[String: Any]] ?? []
        return results.compactMap {
            placeFromGooglePayload($0, fallbackCoordinate: location)
        }
        .sorted { $0.distance < $1.distance }
    }

    private static func directGooglePlaceDetail(
        placeId: String,
        near location: CLLocationCoordinate2D?,
        sessionToken: String?,
        enriched: Bool
    ) async throws -> Place {
        guard !apiKey.isEmpty else { throw BrightMapsAPIError.invalidResponse }

        let basicFields = [
            "place_id", "name", "formatted_address", "geometry", "type"
        ]
        let detailFields = basicFields + [
            "opening_hours", "website", "formatted_phone_number",
            "rating", "user_ratings_total", "price_level"
        ]

        var comps = URLComponents(string: "https://maps.googleapis.com/maps/api/place/details/json")
        var queryItems = [
            URLQueryItem(name: "place_id", value: placeId),
            URLQueryItem(name: "key", value: apiKey),
            URLQueryItem(name: "fields", value: (enriched ? detailFields : basicFields).joined(separator: ",")),
        ]
        if let sessionToken, !sessionToken.isEmpty {
            queryItems.append(URLQueryItem(name: "sessiontoken", value: sessionToken))
        }
        comps?.queryItems = queryItems

        guard let url = comps?.url else { throw BrightMapsAPIError.invalidResponse }
        let request = googleRESTRequest(url: url, timeoutInterval: 7)
        let (data, _) = try await data(for: request, retries: 1)
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              googlePlacesStatusIsUsable(json),
              let result = json["result"] as? [String: Any],
              let place = placeFromGooglePayload(result, fallbackCoordinate: location) else {
            throw BrightMapsAPIError.invalidResponse
        }
        return place
    }

    private static func googlePlacesStatusIsUsable(_ json: [String: Any]) -> Bool {
        let status = (json["status"] as? String)?.uppercased() ?? "OK"
        return status == "OK" || status == "ZERO_RESULTS"
    }

    private static func placeFromGooglePayload(
        _ payload: [String: Any],
        fallbackName: String? = nil,
        fallbackAddress: String = "",
        fallbackCoordinate: CLLocationCoordinate2D? = nil
    ) -> Place? {
        let name = (payload["name"] as? String) ?? fallbackName ?? ""
        guard !name.isEmpty else { return nil }

        let coordinate = placeCoordinate(from: payload, fallback: fallbackCoordinate)
        guard CLLocationCoordinate2DIsValid(coordinate) else { return nil }

        let address = (payload["formatted_address"] as? String)
            ?? (payload["vicinity"] as? String)
            ?? fallbackAddress
        let types = payload["types"] as? [String]
            ?? (payload["type"] as? [String])
            ?? []
        let openingHours = payload["opening_hours"] as? [String: Any]
        let weekdayHours = openingHours?["weekday_text"] as? [String]
        let origin = fallbackCoordinate.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) }
        let destination = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let distanceMiles = origin.map { $0.distance(from: destination) / 1609.344 } ?? 0

        var place = Place(
            id: UUID(),
            placeId: payload["place_id"] as? String,
            name: name,
            address: address,
            coordinate: coordinate,
            category: categoryFromGoogleTypes(types),
            rating: numericValue(payload["rating"]) ?? 0,
            distance: distanceMiles,
            isOpen: openingHours?["open_now"] as? Bool,
            hours: weekdayHours?.first ?? "",
            description: address
        )
        place.reviewCount = (payload["user_ratings_total"] as? Int)
            ?? numericValue(payload["user_ratings_total"]).map(Int.init)
        place.phone = payload["formatted_phone_number"] as? String
        place.website = payload["website"] as? String
        place.priceLevel = (payload["price_level"] as? Int)
            ?? numericValue(payload["price_level"]).map(Int.init)
        place.weekdayHours = weekdayHours
        return place
    }

    private static func categoryFromGoogleTypes(_ types: [String]) -> String {
        let priority = [
            "grocery_or_supermarket", "supermarket", "convenience_store",
            "restaurant", "cafe", "bakery", "bar", "meal_takeaway",
            "gas_station", "pharmacy", "hospital", "doctor", "dentist",
            "bank", "atm", "shopping_mall", "clothing_store", "store",
            "park", "campground", "tourist_attraction", "museum",
            "art_gallery", "movie_theater", "school", "university",
            "library", "transit_station", "subway_station", "bus_station",
            "train_station", "airport", "parking", "lodging", "gym",
            "stadium", "church", "place_of_worship", "post_office",
            "police", "fire_station", "city_hall", "spa", "beauty_salon",
            "laundry", "restroom"
        ]
        let lowered = types.map { $0.lowercased() }
        if let match = priority.first(where: { lowered.contains($0) }) {
            switch match {
            case "meal_takeaway":
                return "fast_food"
            case "grocery_or_supermarket", "supermarket":
                return "grocery"
            case "convenience_store":
                return "convenience"
            case "tourist_attraction":
                return "attraction"
            case "art_gallery":
                return "gallery"
            case "movie_theater":
                return "cinema"
            case "transit_station":
                return "transit"
            case "lodging":
                return "hotel"
            case "church", "place_of_worship":
                return "religious"
            case "beauty_salon":
                return "beauty"
            default:
                return match
            }
        }
        return lowered.first(where: { $0 != "point_of_interest" && $0 != "establishment" }) ?? "place"
    }

    private static func legacyGoogleNearbyType(for type: String) -> String {
        switch type.lowercased() {
        case "food":
            return "restaurant"
        case "coffee":
            return "cafe"
        case "grocery", "grocery_or_supermarket":
            return "supermarket"
        case "transit", "transit_station":
            return "transit_station"
        case "hotel":
            return "lodging"
        default:
            return type
        }
    }

    private static func localizedCategoryQuery(for type: String) -> String {
        switch type.lowercased() {
        case "food", "restaurant":
            return "restaurants near me"
        case "coffee", "cafe":
            return "coffee shops near me"
        case "gas_station":
            return "gas stations near me"
        case "grocery", "grocery_or_supermarket", "supermarket":
            return "grocery stores near me"
        case "pharmacy":
            return "pharmacies near me"
        case "bank":
            return "banks near me"
        case "park":
            return "parks near me"
        case "parking":
            return "parking near me"
        case "transit", "transit_station":
            return "transit stations near me"
        default:
            return "\(type.replacingOccurrences(of: "_", with: " ")) near me"
        }
    }

    private static func parseElevationProfile(_ elevDict: [String: Any]?, distanceM: Double) -> [ElevationProfilePoint] {
        let rawElevations = elevDict?["elevations"] as? [Any]
        var elevations = rawElevations?.compactMap { value -> Double? in
            if let number = value as? Double { return number }
            if let number = value as? Float { return Double(number) }
            if let number = value as? Int { return Double(number) }
            if let number = value as? NSNumber { return number.doubleValue }
            if let string = value as? String { return Double(string) }
            return nil
        } ?? []
        if elevations.isEmpty {
            let gainM = numericValue(elevDict?["gain"])
                ?? numericValue(elevDict?["elevation_gain"])
                ?? 0
            let lossM = numericValue(elevDict?["loss"])
                ?? numericValue(elevDict?["elevation_loss"])
                ?? 0
            if gainM > 0 || lossM > 0 {
                elevations = [0, max(0, gainM - lossM)]
            }
        }
        guard !elevations.isEmpty else { return [] }
        let segmentDistance = max(1.0, distanceM / Double(max(1, elevations.count - 1)))
        var cumulativeGain = 0.0
        var previous = elevations[0]

        return elevations.enumerated().map { index, elevation in
            if index > 0 {
                cumulativeGain += max(0.0, elevation - previous)
            }
            let grade = index == 0 ? 0.0 : ((elevation - previous) / segmentDistance) * 100.0
            let point = ElevationProfilePoint(
                pointIndex: index,
                elevationMeters: elevation,
                cumulativeGainMeters: cumulativeGain,
                grade: grade
            )
            previous = elevation
            return point
        }
    }

    private static func elevationLossFeet(from profile: [ElevationProfilePoint]) -> Int {
        guard profile.count >= 2 else { return 0 }
        var lossMeters = 0.0
        var previous = profile[0].elevationMeters
        for point in profile.dropFirst() {
            lossMeters += max(0.0, previous - point.elevationMeters)
            previous = point.elevationMeters
        }
        return Int((lossMeters * 3.28084).rounded())
    }

    private static func intermediateCoords(        from origin: CLLocationCoordinate2D,
        to destination: CLLocationCoordinate2D,
        count: Int
    ) -> [CLLocationCoordinate2D] {
        guard count >= 2 else { return [origin, destination] }
        var coords = [origin]
        let latOffset = (destination.latitude  - origin.latitude)  / Double(count - 1)
        let lngOffset = (destination.longitude - origin.longitude) / Double(count - 1)
        // Add a slight perpendicular bulge for visual differentiation
        let bulge = (Double(count) - 2.0) * 0.0015
        for i in 1..<(count - 1) {
            let t = Double(i) / Double(count - 1)
            coords.append(CLLocationCoordinate2D(
                latitude:  origin.latitude  + latOffset  * Double(i) + bulge * sin(.pi * t),
                longitude: origin.longitude + lngOffset  * Double(i) + bulge * cos(.pi * t)
            ))
        }
        coords.append(destination)
        return coords
    }

    private static func splitInstructionText(
        cleanInstruction: String,
        extractedStreetName: String,
        travelMode: String,
        transitLineName: String?
    ) -> (instruction: String, streetName: String) {
        let trimmedInstruction = cleanInstruction
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let candidateStreet = extractedStreetName
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
            ? inferredStreetName(from: trimmedInstruction)
            : extractedStreetName.trimmingCharacters(in: .whitespacesAndNewlines)

        if travelMode == "transit" {
            let transitTitle = transitLineName?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (
                instruction: trimmedInstruction.isEmpty ? "Board transit" : trimmedInstruction,
                streetName: transitTitle?.isEmpty == false ? transitTitle! : (candidateStreet.isEmpty ? "Transit" : candidateStreet)
            )
        }

        // No street name could be extracted or inferred (e.g. a compound
        // maneuver like "Turn left and turn right" with nothing named in it,
        // common on short blocks). Falling back to the raw instruction text
        // used to leak turn-by-turn phrasing into street-name aggregation
        // (the route card's "via" summary) — "Unnamed Road" matches Google's
        // own convention and is already filtered out by prominentStreetNames.
        let streetName = candidateStreet.isEmpty ? "Unnamed Road" : candidateStreet
        return (instruction: trimmedInstruction, streetName: streetName)
    }

    private static func inferredStreetName(from instruction: String) -> String {
        // "toward"/"towards" excluded as *start* separators: Google's walking
        // directions use that phrasing to reference a nearby landmark for
        // wayfinding aid in dense areas ("Head toward Yankee Stadium"), not to
        // name the street you're on. But a single instruction often combines
        // both clauses — "Turn right onto Grand Concourse toward Yankee
        // Stadium" — so the extracted suffix must also be truncated at the
        // first "toward"/"towards" it contains, not just avoid starting there.
        let separators = [" onto ", " on ", " to stay on ", " ramp to "]
        let landmarkMarkers = [" toward ", " towards "]
        let lowered = instruction.lowercased()
        for separator in separators {
            if let range = lowered.range(of: separator) {
                var suffix = instruction[range.upperBound...]
                let suffixLowered = lowered[range.upperBound...]
                for marker in landmarkMarkers {
                    if let markerRange = suffixLowered.range(of: marker) {
                        suffix = instruction[range.upperBound..<markerRange.lowerBound]
                        break
                    }
                }
                let trimmed = suffix.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        return ""
    }

    private static func coordinate(from step: [String: Any]) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: step["lat"] as? Double ?? 0,
            longitude: step["lng"] as? Double ?? 0
        )
    }

    private static func approximateStepPolyline(
        for index: Int,
        rawSteps: [[String: Any]],
        routePolyline: [CLLocationCoordinate2D]
    ) -> [CLLocationCoordinate2D] {
        guard !routePolyline.isEmpty else { return [coordinate(from: rawSteps[index])] }

        let startCoordinate = coordinate(from: rawSteps[index])
        let priorCoordinate = index > 0 ? coordinate(from: rawSteps[index - 1]) : routePolyline.first ?? startCoordinate
        let searchStart = nearestPolylineIndex(to: priorCoordinate, in: routePolyline)
        let startIndex = nearestPolylineIndex(to: startCoordinate, in: routePolyline, startingAt: searchStart)

        let endIndex: Int
        if index + 1 < rawSteps.count {
            let nextCoordinate = coordinate(from: rawSteps[index + 1])
            endIndex = nearestPolylineIndex(to: nextCoordinate, in: routePolyline, startingAt: startIndex)
        } else {
            endIndex = routePolyline.count - 1
        }

        let clampedEndIndex = max(startIndex, min(routePolyline.count - 1, endIndex))
        let slice = Array(routePolyline[startIndex...clampedEndIndex])
        if slice.count >= 2 {
            return slice
        }
        if startIndex < routePolyline.count - 1 {
            return Array(routePolyline[startIndex...min(routePolyline.count - 1, startIndex + 1)])
        }
        return [startCoordinate]
    }

    private static func nearestPolylineIndex(
        to coordinate: CLLocationCoordinate2D,
        in polyline: [CLLocationCoordinate2D],
        startingAt startIndex: Int = 0
    ) -> Int {
        guard !polyline.isEmpty else { return 0 }
        let start = max(0, min(startIndex, polyline.count - 1))
        let reference = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        var bestIndex = start
        var bestDistance = CLLocationDistance.greatestFiniteMagnitude

        for index in start..<polyline.count {
            let candidate = polyline[index]
            let distance = reference.distance(
                from: CLLocation(latitude: candidate.latitude, longitude: candidate.longitude)
            )
            if distance < bestDistance {
                bestDistance = distance
                bestIndex = index
            }
        }
        return bestIndex
    }
}

// MARK: - PlaceEnrichment
struct PlaceEnrichment {
    var photoReferences: [String] = []
    var phone: String? = nil
    var website: String? = nil
    var priceLevel: Int? = nil
    var reviewCount: Int? = nil
    var reviews: [PlaceReview] = []
    var weekdayHours: [String]? = nil
}

// MARK: - Google Places Details enrichment
extension BrightMapsAPI {
    static func fetchPlaceEnrichment(placeId: String) async -> PlaceEnrichment? {
        guard !placeId.isEmpty, BrightMapsDeviceIdentity.hasProAccess else { return nil }
        return await placeDetailCache.enrichment(for: placeId) {
            guard let detailPlace = try? await fetchPlaceDetail(
                placeId: placeId,
                enriched: true,
                context: "place_detail_screen"
            ) else {
                return nil
            }

            return PlaceEnrichment(
                photoReferences: [],
                phone: detailPlace.phone,
                website: detailPlace.website,
                priceLevel: detailPlace.priceLevel,
                reviewCount: detailPlace.reviewCount,
                reviews: [],
                weekdayHours: detailPlace.weekdayHours
            )
        }
    }

    private static func fetchPlaceReviews(placeId: String) async -> PlaceReviewsResponse? {
        guard !placeId.isEmpty else { return nil }
        var comps = URLComponents(string: "\(backendURL())/api/places/reviews")!
        comps.queryItems = [URLQueryItem(name: "place_id", value: placeId)]
        guard let url = comps.url else { return nil }
        let req = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 8)
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse,
              http.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(PlaceReviewsResponse.self, from: data)
    }

    static func reverseGeocode(coordinate: CLLocationCoordinate2D) async -> ReverseGeocodeResult? {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let streetLabel = await ReverseGeocodeService.shared.reverseGeocode(location) else { return nil }
        return ReverseGeocodeResult(formattedAddress: streetLabel, streetAddress: streetLabel)
    }
}
