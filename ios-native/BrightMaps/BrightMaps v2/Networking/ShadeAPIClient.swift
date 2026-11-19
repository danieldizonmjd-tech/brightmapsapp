import CoreLocation
import Foundation

enum ShadeAPIError: Error {
    case invalidURL
    case serverError(Int)
    case noData
}

@MainActor
final class ShadeAPIClient {
    private let baseURL: String
    private let session: URLSession

    init(baseURL: String? = nil) {
        self.baseURL = baseURL ?? BrightMapsAPI.backendURL()
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        self.session = URLSession(configuration: config)
    }

    func fetchRouteShade(
        coordinates: [CLLocationCoordinate2D],
        datetime: Date? = nil
    ) async throws -> ShadeRouteResponse {
        let cleaned = Self.deduplicated(coordinates)
        guard cleaned.count >= 2 else { throw ShadeAPIError.noData }
        guard let url = URL(string: "\(baseURL)/v1/shade/route") else {
            throw ShadeAPIError.invalidURL
        }

        let datetimeString: String? = datetime.map {
            let formatter = ISO8601DateFormatter()
            formatter.timeZone = TimeZone(identifier: "UTC")
            return formatter.string(from: $0)
        }

        let body = ShadeRouteRequest(
            coordinates: cleaned.map { [$0.latitude, $0.longitude] },
            datetimeUtc: datetimeString
        )

        var request = BrightMapsDeviceIdentity.request(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ShadeAPIError.serverError(http.statusCode)
        }

        return try JSONDecoder().decode(ShadeRouteResponse.self, from: data)
    }

    static func sampledCoordinates(_ coordinates: [CLLocationCoordinate2D], maxPoints: Int = 200) -> [CLLocationCoordinate2D] {
        let cleaned = deduplicated(coordinates)
        guard cleaned.count > maxPoints, maxPoints >= 2 else { return cleaned }
        let stride = Double(cleaned.count - 1) / Double(maxPoints - 1)
        return (0..<maxPoints).map { idx in
            cleaned[min(cleaned.count - 1, Int((Double(idx) * stride).rounded()))]
        }
    }

    private static func deduplicated(_ coordinates: [CLLocationCoordinate2D]) -> [CLLocationCoordinate2D] {
        coordinates.reduce(into: [CLLocationCoordinate2D]()) { result, coordinate in
            guard let last = result.last else {
                result.append(coordinate)
                return
            }
            if abs(last.latitude - coordinate.latitude) > 0.0000001 ||
                abs(last.longitude - coordinate.longitude) > 0.0000001 {
                result.append(coordinate)
            }
        }
    }
}
