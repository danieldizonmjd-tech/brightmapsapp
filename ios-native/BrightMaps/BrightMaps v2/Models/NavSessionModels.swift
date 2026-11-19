import Foundation
import CoreLocation

// MARK: - Core Nav Models

struct NavLatLng: Codable {
    let lat: Double
    let lng: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    init(lat: Double, lng: Double) { self.lat = lat; self.lng = lng }
    init(_ coord: CLLocationCoordinate2D) { lat = coord.latitude; lng = coord.longitude }
}

struct NavSegmentScore: Codable, Identifiable {
    var id: String { segmentId }
    let segmentId: String
    let distanceM: Double
    let durationS: Double
    let scores: [String: Double]  // "shade", "noise", "aqi", "green", etc.
    let dominantScore: String
    let geometry: [NavLatLng]?
    var instruction: String = ""  // real turn-by-turn text, used for background Live Activity pushes

    enum CodingKeys: String, CodingKey {
        case segmentId = "segment_id"
        case distanceM = "distance_m"
        case durationS = "duration_s"
        case scores
        case dominantScore = "dominant_score"
        case geometry
        case instruction
    }

    var comfortScore: Double {
        let shade = normalized(scores["shade"] ?? 0.5)
        let aqi   = normalized(scores["aqi"]   ?? 0.5)
        let noise = normalized(scores["noise"] ?? 0.5)
        let green = normalized(scores["green"] ?? 0.5)
        return (shade * 0.35 + (1.0 - aqi) * 0.25 + (1.0 - noise) * 0.2 + green * 0.2) * 100
    }

    func displayValue(for key: String) -> Int {
        Int((normalized(scores[key] ?? 0.0) * 100).rounded())
    }

    private func normalized(_ value: Double) -> Double {
        let candidate = value > 1 ? value / 100.0 : value
        return min(1.0, max(0.0, candidate))
    }
}

struct NavRoutePreferences: Codable {
    var shadeWeight:   Double = 0.5
    var aqiWeight:     Double = 0.3
    var noiseWeight:   Double = 0.2
    var greenWeight:   Double = 0.3
    var stressWeight:  Double = 0.5
    var thermalWeight: Double = 0.3
    var effortWeight:  Double = 0.4

    enum CodingKeys: String, CodingKey {
        case shadeWeight   = "shade_weight"
        case aqiWeight     = "aqi_weight"
        case noiseWeight   = "noise_weight"
        case greenWeight   = "green_weight"
        case stressWeight  = "stress_weight"
        case thermalWeight = "thermal_weight"
        case effortWeight  = "effort_weight"
    }
}

struct NavComfortAlert: Codable, Identifiable {
    let alertId: String
    let type: NavAlertType
    let severity: NavAlertSeverity
    let message: String
    let segmentIdsAffected: [String]
    let suggestedAction: String?
    let createdAt: Date?

    var id: String { alertId }

    enum CodingKeys: String, CodingKey {
        case alertId = "alert_id"
        case type, severity, message
        case segmentIdsAffected = "segment_ids_affected"
        case suggestedAction    = "suggested_action"
        case createdAt          = "created_at"
    }

    enum NavAlertType: String, Codable {
        case aqiSpike                = "aqi_spike"
        case heatZone                = "heat_zone"
        case noiseZone               = "noise_zone"
        case shadeGap                = "shade_gap"
        case betterRoute             = "better_route"
        case approachingComfortDrop  = "approaching_comfort_drop"
        case surfaceWarning          = "surface_warning"
        case gradientWarning         = "gradient_warning"
        case vehicleDelay            = "vehicle_delay"
    }

    enum NavAlertSeverity: String, Codable {
        case info, warning, critical

        var color: String {
            switch self {
            case .info:     return "#3B82F6"
            case .warning:  return "#F59E0B"
            case .critical: return "#EF4444"
            }
        }
    }
}

struct LiveNavSession: Codable {
    let sessionId: String
    let routeId: String?
    let mode: String
    let origin: NavLatLng
    let destination: NavLatLng
    let preferences: NavRoutePreferences
    var segments: [NavSegmentScore]
    var currentSegmentIndex: Int
    var currentPosition: NavLatLng?
    var currentComfortScore: Double
    var activeAlerts: [NavComfortAlert]
    var isActive: Bool
    var completed: Bool

    enum CodingKeys: String, CodingKey {
        case sessionId            = "session_id"
        case routeId              = "route_id"
        case mode, origin, destination, preferences, segments
        case currentSegmentIndex  = "current_segment_index"
        case currentPosition      = "current_position"
        case currentComfortScore  = "current_comfort_score"
        case activeAlerts         = "active_alerts"
        case isActive             = "is_active"
        case completed
    }
}

struct NavPositionUpdate: Codable {
    let sessionId: String
    let position: NavLatLng
    let heading: Double
    let speedMps: Double
    let timestamp: String  // ISO8601
    /// Lets the backend distinguish a genuine deviation/arrival from GPS
    /// noise (routine in dense, building-shaded urban canyons — this app's
    /// core use case) before firing a reroute or ending navigation early.
    let horizontalAccuracy: Double?

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case position, heading
        case speedMps  = "speed_mps"
        case timestamp
        case horizontalAccuracy = "horizontal_accuracy"
    }
}

enum NavUpdateType: String, Codable {
    case positionAck      = "position_ack"
    case segmentAdvance   = "segment_advance"
    case comfortUpdate    = "comfort_update"
    case alert
    case rerouteAvailable = "reroute_available"
    case rerouteForced    = "reroute_forced"
    case arrival
    case sessionStarted   = "session_started"
    case error
}

struct NavUpdate: Codable {
    let type: NavUpdateType
    let sessionId: String
    let payload: NavUpdatePayload
    let timestamp: String?

    enum CodingKeys: String, CodingKey {
        case type
        case sessionId = "session_id"
        case payload
        case timestamp
    }
}

// MARK: - Flexible payload decoding

struct NavUpdatePayload: Codable {
    private let raw: [String: AnyCodableValue]

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        raw = (try? container.decode([String: AnyCodableValue].self)) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(raw)
    }

    func alert() -> NavComfortAlert? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let alertData = raw["alert"],
              let jsonData = try? JSONEncoder().encode(alertData),
              let alert = try? decoder.decode(NavComfortAlert.self, from: jsonData) else { return nil }
        return alert
    }

    func segmentIndex() -> Int? {
        if case .int(let i)? = raw["new_index"] { return i }
        if case .int(let i)? = raw["segment_index"] { return i }
        return nil
    }

    func rerouteProposal() -> NavRerouteProposal? {
        guard let data = raw["proposal"],
              let jsonData = try? JSONEncoder().encode(data),
              let proposal = try? JSONDecoder().decode(NavRerouteProposal.self, from: jsonData) else { return nil }
        return proposal
    }

    func comfortScore() -> Double? {
        if case .double(let d)? = raw["comfort_score"] { return d }
        if case .int(let i)? = raw["comfort_score"] { return Double(i) }
        return nil
    }

    func distanceToDestinationMeters() -> Double? {
        if case .double(let d)? = raw["distance_to_destination_m"] { return d }
        if case .int(let i)? = raw["distance_to_destination_m"] { return Double(i) }
        return nil
    }

    func routeProgress() -> Double? {
        if case .double(let d)? = raw["route_progress"] { return d }
        if case .int(let i)? = raw["route_progress"] { return Double(i) }
        return nil
    }

    func double(_ key: String) -> Double? {
        if case .double(let d)? = raw[key] { return d }
        if case .int(let i)? = raw[key] { return Double(i) }
        if case .string(let s)? = raw[key] { return Double(s) }
        return nil
    }

    func int(_ key: String) -> Int? {
        if case .int(let i)? = raw[key] { return i }
        if case .double(let d)? = raw[key] { return Int(d.rounded()) }
        if case .string(let s)? = raw[key] { return Int(s) }
        return nil
    }

    func string(_ key: String) -> String? {
        if case .string(let s)? = raw[key] { return s }
        if case .int(let i)? = raw[key] { return "\(i)" }
        if case .double(let d)? = raw[key] { return "\(d)" }
        if case .bool(let b)? = raw[key] { return b ? "true" : "false" }
        return nil
    }

    func bool(_ key: String) -> Bool? {
        if case .bool(let b)? = raw[key] { return b }
        if case .int(let i)? = raw[key] { return i != 0 }
        if case .string(let s)? = raw[key] { return ["true", "1", "yes"].contains(s.lowercased()) }
        return nil
    }

    func doubleArray(_ key: String) -> [Double]? {
        guard case .array(let values)? = raw[key] else { return nil }
        return values.compactMap { value in
            switch value {
            case .double(let d): return d
            case .int(let i): return Double(i)
            case .string(let s): return Double(s)
            default: return nil
            }
        }
    }

    func intArray(_ key: String) -> [Int]? {
        guard case .array(let values)? = raw[key] else { return nil }
        return values.compactMap { value in
            switch value {
            case .int(let i): return i
            case .double(let d): return Int(d.rounded())
            case .string(let s): return Int(s)
            default: return nil
            }
        }
    }

    func dict(_ key: String) -> [String: AnyCodableValue]? {
        guard case .dict(let dict)? = raw[key] else { return nil }
        return dict
    }

    func session() -> LiveNavSession? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let sessionData = raw["session"],
              let jsonData = try? JSONEncoder().encode(sessionData),
              let session = try? decoder.decode(LiveNavSession.self, from: jsonData) else { return nil }
        return session
    }
}

// MARK: - Flexible JSON value

indirect enum AnyCodableValue: Codable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([AnyCodableValue])
    case dict([String: AnyCodableValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let v = try? c.decode(String.self)                   { self = .string(v); return }
        if let v = try? c.decode(Bool.self)                     { self = .bool(v);   return }
        if let v = try? c.decode(Int.self)                      { self = .int(v);    return }
        if let v = try? c.decode(Double.self)                   { self = .double(v); return }
        if let v = try? c.decode([AnyCodableValue].self)        { self = .array(v);  return }
        if let v = try? c.decode([String: AnyCodableValue].self){ self = .dict(v);   return }
        if c.decodeNil()                                        { self = .null;      return }
        throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unhandled JSON type")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .int(let v):    try c.encode(v)
        case .double(let v): try c.encode(v)
        case .bool(let v):   try c.encode(v)
        case .array(let v):  try c.encode(v)
        case .dict(let v):   try c.encode(v)
        case .null:          try c.encodeNil()
        }
    }
}

// MARK: - Reroute Proposal

struct NavRerouteProposal: Codable, Identifiable {
    var id: String { proposalId }
    let proposalId: String
    let trigger: String
    let originalRemainingScore: Double
    let proposedScore: Double
    let scoreDelta: Double
    let timeDeltaS: Int
    let summary: String
    /// The real replacement route, present for a "deviation" (off-route)
    /// proposal — this is what lets the client actually recover navigation
    /// instead of getting stuck showing a suggestion with nothing to apply.
    var segments: [NavSegmentScore]? = nil

    enum CodingKeys: String, CodingKey {
        case proposalId             = "proposal_id"
        case trigger
        case originalRemainingScore = "original_remaining_score"
        case proposedScore          = "proposed_score"
        case scoreDelta             = "score_delta"
        case timeDeltaS             = "time_delta_s"
        case summary
        case segments
    }

    var timeDeltaFormatted: String {
        guard timeDeltaS != 0 else { return "" }
        let mins = abs(timeDeltaS) / 60
        return timeDeltaS > 0 ? "+\(mins) min" : "\(mins) min faster"
    }
}
