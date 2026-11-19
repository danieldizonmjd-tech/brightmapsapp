import Foundation
import MapKit

enum PollenHeatmapType: String, CaseIterable, Identifiable {
    case tree = "TREE_UPI"
    case grass = "GRASS_UPI"
    case weed = "WEED_UPI"

    var id: String { rawValue }
}

final class PollenHeatmapOverlay: MKTileOverlay {
    private let pollenType: PollenHeatmapType
    private let apiKey: String

    init(type: PollenHeatmapType, apiKey: String = PollenHeatmapOverlay.defaultAPIKey) {
        pollenType = type
        self.apiKey = apiKey
        super.init(urlTemplate: nil)
        canReplaceMapContent = false
    }

    override func url(forTilePath path: MKTileOverlayPath) -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "pollen.googleapis.com"
        components.path = "/v1/mapTypes/\(pollenType.rawValue)/heatmapTiles/\(path.z)/\(path.x)/\(path.y)"
        components.queryItems = [URLQueryItem(name: "key", value: apiKey)]
        return components.url ?? URL(fileURLWithPath: "/dev/null")
    }

    override func loadTile(
        at path: MKTileOverlayPath,
        result: @escaping (Data?, Error?) -> Void
    ) {
        let url = url(forTilePath: path)
        var request = URLRequest(url: url, timeoutInterval: 8)
        if let bundleID = Bundle.main.bundleIdentifier, !bundleID.isEmpty {
            request.setValue(bundleID, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        }

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                result(nil, error)
                return
            }
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                result(nil, URLError(.badServerResponse))
                return
            }
            result(data, nil)
        }.resume()
    }

    static var defaultAPIKey: String {
        if let key = Bundle.main.object(forInfoDictionaryKey: "GooglePollenAPIKey") as? String,
           !key.isEmpty,
           !key.hasPrefix("$(") {
            return key
        }
        if let key = Bundle.main.object(forInfoDictionaryKey: "GMSApiKey") as? String,
           !key.isEmpty,
           !key.hasPrefix("$(") {
            return key
        }
        return ""
    }
}
