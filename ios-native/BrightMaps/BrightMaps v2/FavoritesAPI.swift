import Foundation
import CoreLocation

// MARK: - Auth + Favorites API models

struct AuthResponse: Decodable {
    let token: String
    let refreshToken: String?
    let user: AuthUser
    let provider: String?
    let displayName: String?
    let isPro: Bool

    struct AuthUser: Decodable {
        let id: Int
        let email: String
    }

    enum CodingKeys: String, CodingKey {
        case token
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case user
        case userId = "user_id"
        case provider
        case email
        case displayName = "display_name"
        case isPro = "is_pro"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let token = try container.decodeIfPresent(String.self, forKey: .token) {
            self.token = token
            self.refreshToken = nil
            self.user = try container.decode(AuthUser.self, forKey: .user)
            self.provider = nil
            self.displayName = nil
            self.isPro = false
            return
        }

        self.token = try container.decode(String.self, forKey: .accessToken)
        self.refreshToken = try container.decodeIfPresent(String.self, forKey: .refreshToken)
        self.provider = try container.decodeIfPresent(String.self, forKey: .provider)
        self.displayName = try container.decodeIfPresent(String.self, forKey: .displayName)
        self.isPro = try container.decodeIfPresent(Bool.self, forKey: .isPro) ?? false

        if let user = try container.decodeIfPresent(AuthUser.self, forKey: .user) {
            self.user = user
        } else {
            let rawUserId = try container.decodeIfPresent(String.self, forKey: .userId) ?? "0"
            let userId = Int(rawUserId) ?? 0
            let email = try container.decodeIfPresent(String.self, forKey: .email) ?? ""
            self.user = AuthUser(id: userId, email: email)
        }
    }
}

struct SavedFavoritePlace: Codable, Identifiable {
    let id: Int
    let placeId: String
    let name: String
    let address: String?
    let lat: Double?
    let lng: Double?
    let category: String?

    enum CodingKeys: String, CodingKey {
        case id, name, address, lat, lng, category
        case placeId = "place_id"
    }
}

struct SavedFavoriteRoute: Codable, Identifiable {
    let id: Int
    let name: String
    let originName: String?
    let destName: String?
    let distanceM: Double?
    let durationMinutes: Int?
    let shadePct: Double?
    let comfortScore: Double?
    let createdAt: String?

    enum CodingKeys: String, CodingKey {
        case id, name
        case originName = "origin_name", destName = "dest_name"
        case distanceM = "distance_m", durationMinutes = "duration_minutes"
        case shadePct = "shade_pct", comfortScore = "comfort_score"
        case createdAt = "created_at"
    }
}

struct UserStateResponse {
    let prefs: [String: Any]
    let recentTrips: [[String: Any]]
}

// MARK: - BrightMapsAPI extension

extension BrightMapsAPI {
    private static func backendEndpoint(_ path: String) throws -> URL {
        guard let url = URL(string: "\(backendURL())\(path)") else {
            throw BrightMapsAPIError.invalidResponse
        }
        return url
    }

    // MARK: Auth

    static func register(email: String, password: String) async throws -> AuthResponse {
        let url = try backendEndpoint("/api/auth/register")
        var req = BrightMapsDeviceIdentity.request(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["email": email, "password": password])
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["detail"] as? String ?? "Registration failed"
            throw NSError(domain: "BrightMapsAuth", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        return try JSONDecoder().decode(AuthResponse.self, from: data)
    }

    static func login(email: String, password: String) async throws -> AuthResponse {
        let url = try backendEndpoint("/api/auth/login")
        var req = BrightMapsDeviceIdentity.request(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["email": email, "password": password])
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["detail"] as? String ?? "Login failed"
            throw NSError(domain: "BrightMapsAuth", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        return try JSONDecoder().decode(AuthResponse.self, from: data)
    }

    static func appleSignIn(
        identityToken: String,
        nonce: String,
        authorizationCode: String? = nil,
        email: String?,
        fullName: String?
    ) async throws -> AuthResponse {
        let url = try backendEndpoint("/api/auth/apple")
        var req = BrightMapsDeviceIdentity.request(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = [
            "identity_token": identityToken,
            "raw_nonce": nonce,
            "device_id": BrightMapsDeviceIdentity.deviceID
        ]
        if let authorizationCode, !authorizationCode.isEmpty { body["authorization_code"] = authorizationCode }
        if let email { body["email"] = email }
        if let fullName { body["full_name"] = fullName }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["detail"] as? String ?? "Apple Sign In failed"
            throw NSError(domain: "BrightMapsAuth", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        return try JSONDecoder().decode(AuthResponse.self, from: data)
    }

    static func appleProSignIn(
        identityToken: String,
        nonce: String,
        authorizationCode: String? = nil,
        email: String?,
        fullName: String?
    ) async throws -> AuthResponse {
        let url = try backendEndpoint("/api/v1/auth/apple")
        var req = BrightMapsDeviceIdentity.request(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String: Any] = [
            "identity_token": identityToken,
            "raw_nonce": nonce,
            "device_id": BrightMapsDeviceIdentity.deviceID
        ]
        if let authorizationCode, !authorizationCode.isEmpty { body["authorization_code"] = authorizationCode }
        if let email, !email.isEmpty { body["email"] = email }
        if let fullName, !fullName.isEmpty { body["full_name"] = fullName }
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["detail"] as? String ?? "Apple Sign In failed"
            throw NSError(domain: "BrightMapsAuth", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        return try JSONDecoder().decode(AuthResponse.self, from: data)
    }

    static func refreshAppleSession(refreshToken: String) async throws -> AuthResponse {
        let url = try backendEndpoint("/api/v1/auth/refresh")
        var req = BrightMapsDeviceIdentity.request(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["refresh_token": refreshToken])
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["detail"] as? String ?? "Sign in expired. Please continue with Apple again."
            throw NSError(domain: "BrightMapsAuth", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        return try JSONDecoder().decode(AuthResponse.self, from: data)
    }

    static func verifyEntitlement(signedTransaction: String, token: String?) async throws {
        let url = try backendEndpoint("/api/v1/entitlements/verify")
        var req = BrightMapsDeviceIdentity.request(url: url, authToken: token)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["signed_transaction": signedTransaction])
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["detail"] as? String ?? "Pro verification failed"
            throw NSError(domain: "BrightMapsEntitlement", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
    }

    static func signOut(token: String) async throws {
        let url = try backendEndpoint("/api/v1/auth/signout")
        var req = BrightMapsDeviceIdentity.request(url: url, authToken: token)
        req.httpMethod = "POST"
        _ = try await URLSession.shared.data(for: req)
    }

    /// Permanently deletes the signed-in user's account (Apple guideline 5.1.1(v)).
    /// Throws on any non-success status so the caller can surface an error.
    static func deleteAccount(token: String) async throws {
        let url = try backendEndpoint("/api/v1/account")
        var req = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 15, authToken: token)
        req.httpMethod = "DELETE"
        let (_, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw BrightMapsAPIError.invalidResponse
        }
    }

    // MARK: Favorite Places

    static func addFavoritePlace(place: Place, token: String) async throws {
        let url = try backendEndpoint("/api/user/favorites/places")
        var req = BrightMapsDeviceIdentity.request(url: url, authToken: token)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "place_id": place.placeId ?? "",
            "name": place.name,
            "address": place.address,
            "lat": place.coordinate.latitude,
            "lng": place.coordinate.longitude,
            "category": place.category
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        _ = try await URLSession.shared.data(for: req)
    }

    static func removeFavoritePlace(placeId: String, token: String) async throws {
        let url = try backendEndpoint("/api/user/favorites/places/\(placeId)")
        var req = BrightMapsDeviceIdentity.request(url: url, authToken: token)
        req.httpMethod = "DELETE"
        _ = try await URLSession.shared.data(for: req)
    }

    static func getFavoritePlaces(token: String) async throws -> [SavedFavoritePlace] {
        let url = try backendEndpoint("/api/user/favorites/places")
        let req = BrightMapsDeviceIdentity.request(url: url, authToken: token)
        let (data, _) = try await URLSession.shared.data(for: req)
        let resp = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let places = resp?["places"] as? [[String: Any]] ?? []
        let placeData = try JSONSerialization.data(withJSONObject: places)
        return try JSONDecoder().decode([SavedFavoritePlace].self, from: placeData)
    }

    // MARK: Favorite Routes

    static func addFavoriteRoute(routeId: String, name: String, origin: String, destination: String,
                                  distanceM: Double, durationMinutes: Int, shadePct: Double,
                                  comfortScore: Double, token: String) async throws {
        let url = try backendEndpoint("/api/user/favorites/routes")
        var req = BrightMapsDeviceIdentity.request(url: url, authToken: token)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "name": name,
            "origin_name": origin,
            "dest_name": destination,
            "distance_m": distanceM,
            "duration_minutes": durationMinutes,
            "shade_pct": shadePct,
            "comfort_score": comfortScore
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        _ = try await URLSession.shared.data(for: req)
    }

    static func getFavoriteRoutes(token: String) async throws -> [SavedFavoriteRoute] {
        let url = try backendEndpoint("/api/user/favorites/routes")
        let req = BrightMapsDeviceIdentity.request(url: url, authToken: token)
        let (data, _) = try await URLSession.shared.data(for: req)
        let resp = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let routes = resp?["routes"] as? [[String: Any]] ?? []
        let routeData = try JSONSerialization.data(withJSONObject: routes)
        return try JSONDecoder().decode([SavedFavoriteRoute].self, from: routeData)
    }

    static func removeFavoriteRoute(routeId: Int, token: String) async throws {
        let url = try backendEndpoint("/api/user/favorites/routes/\(routeId)")
        var req = BrightMapsDeviceIdentity.request(url: url, authToken: token)
        req.httpMethod = "DELETE"
        _ = try await URLSession.shared.data(for: req)
    }

    // MARK: User State

    static func getUserState(token: String) async throws -> UserStateResponse {
        let url = try backendEndpoint("/api/user/state")
        let req = BrightMapsDeviceIdentity.request(url: url, authToken: token)
        let (data, _) = try await URLSession.shared.data(for: req)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return UserStateResponse(
            prefs: json?["prefs"] as? [String: Any] ?? [:],
            recentTrips: json?["recent_trips"] as? [[String: Any]] ?? []
        )
    }

    static func saveUserState(
        prefs: [String: Any],
        recentTrips: [[String: Any]] = [],
        token: String
    ) async throws {
        let url = try backendEndpoint("/api/user/state")
        var req = BrightMapsDeviceIdentity.request(url: url, authToken: token)
        req.httpMethod = "PUT"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "prefs": prefs,
            "recent_trips": recentTrips
        ])
        _ = try await URLSession.shared.data(for: req)
    }
}
