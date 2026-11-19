import CoreLocation
import SwiftUI

struct TransitRouteResponse: Codable {
    let routeID: String
    let alternatives: [TransitRoute]
    let generatedAt: Date

    enum CodingKeys: String, CodingKey {
        case routeID = "route_id"
        case alternatives
        case generatedAt = "generated_at"
    }
}

struct TransitRoute: Codable, Identifiable, Equatable {
    var id: Int { optionIndex }

    let optionIndex: Int
    let summaryLabel: String
    let totalDurationLabel: String
    let totalDistanceLabel: String
    let arrivesAtLabel: String
    // Machine-readable UTC arrival instant. arrivesAtLabel is formatted
    // server-side with no timezone conversion (only correct for a user
    // physically in UTC) — always derive the displayed label from this
    // field with the device's local timezone instead of using the raw
    // server string.
    let arrivalTimeUTC: Date
    let comfortNudge: String?
    let isRecommended: Bool
    let legs: [TransitLeg]
    let encodedOverviewPolyline: String
    let transferCount: Int
    let firstLastMileMode: String

    enum CodingKeys: String, CodingKey {
        case optionIndex = "option_index"
        case summaryLabel = "summary_label"
        case totalDurationLabel = "total_duration_label"
        case totalDistanceLabel = "total_distance_label"
        case arrivesAtLabel = "arrives_at_label"
        case arrivalTimeUTC = "arrival_time_utc"
        case comfortNudge = "comfort_nudge"
        case isRecommended = "is_recommended"
        case legs
        case encodedOverviewPolyline = "encoded_overview_polyline"
        case transferCount = "transfer_count"
        case firstLastMileMode = "first_last_mile_mode"
    }

    /// The arrival label formatted in the device's local timezone —
    /// use this for display instead of arrivesAtLabel.
    var localArrivalLabel: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "h:mm a"
        return "Arrives around \(formatter.string(from: arrivalTimeUTC))"
    }

    var modeStripText: String {
        legs.map(\.shortDisplayLabel).joined(separator: " -> ")
    }
}

struct TransitLeg: Codable, Identifiable, Equatable {
    let id = UUID()
    let legType: String
    let durationLabel: String
    let distanceLabel: String
    let encodedPolyline: String
    let comfortScore: Double?
    let comfortLabel: String?
    let navigationSteps: [WalkBikeStep]?
    let transitDetail: TransitLegDetail?

    enum CodingKeys: String, CodingKey {
        case legType = "leg_type"
        case durationLabel = "duration_label"
        case distanceLabel = "distance_label"
        case encodedPolyline = "encoded_polyline"
        case comfortScore = "comfort_score"
        case comfortLabel = "comfort_label"
        case navigationSteps = "navigation_steps"
        case transitDetail = "transit_detail"
    }

    var shortDisplayLabel: String {
        if legType == "transit" {
            return transitDetail?.lineShortName.isEmpty == false
                ? (transitDetail?.lineShortName ?? "Transit")
                : transitDetail?.vehicleType ?? "Transit"
        }
        return legType == "bike" ? "Bike" : "Walk"
    }

    var coordinates: [CLLocationCoordinate2D] {
        TransitPolyline.decode(encodedPolyline)
    }
}

struct TransitLegDetail: Codable, Equatable {
    let lineName: String
    let lineShortName: String
    let lineColor: String
    let lineTextColor: String
    let vehicleType: String
    let vehicleIconLabel: String
    let agencyName: String
    let headsign: String
    let departureStopName: String
    let arrivalStopName: String
    let departureTimeLabel: String
    let arrivalTimeLabel: String
    let stopCount: Int
    let stopCountLabel: String
    let headwayLabel: String?
    let intermediateStops: [String]

    enum CodingKeys: String, CodingKey {
        case lineName = "line_name"
        case lineShortName = "line_short_name"
        case lineColor = "line_color"
        case lineTextColor = "line_text_color"
        case vehicleType = "vehicle_type"
        case vehicleIconLabel = "vehicle_icon_label"
        case agencyName = "agency_name"
        case headsign
        case departureStopName = "departure_stop_name"
        case arrivalStopName = "arrival_stop_name"
        case departureTimeLabel = "departure_time_label"
        case arrivalTimeLabel = "arrival_time_label"
        case stopCount = "stop_count"
        case stopCountLabel = "stop_count_label"
        case headwayLabel = "headway_label"
        case intermediateStops = "intermediate_stops"
    }
}

struct WalkBikeStep: Codable, Identifiable, Equatable {
    let id = UUID()
    let instruction: String
    let distanceLabel: String
    let encodedPolyline: String

    enum CodingKeys: String, CodingKey {
        case instruction
        case distanceLabel = "distance_label"
        case encodedPolyline = "encoded_polyline"
    }

    var coordinates: [CLLocationCoordinate2D] {
        TransitPolyline.decode(encodedPolyline)
    }
}

enum TransitPolyline {
    static func decode(_ encoded: String) -> [CLLocationCoordinate2D] {
        var coordinates: [CLLocationCoordinate2D] = []
        var index = encoded.startIndex
        var latitude = 0
        var longitude = 0

        func nextValue() -> Int {
            var result = 0
            var shift = 0
            while index < encoded.endIndex {
                let byte = Int(encoded[index].asciiValue ?? 63) - 63
                index = encoded.index(after: index)
                result |= (byte & 0x1F) << shift
                shift += 5
                if byte < 0x20 { break }
            }
            return (result & 1) != 0 ? ~(result >> 1) : (result >> 1)
        }

        while index < encoded.endIndex {
            latitude += nextValue()
            longitude += nextValue()
            coordinates.append(
                CLLocationCoordinate2D(
                    latitude: Double(latitude) / 100_000,
                    longitude: Double(longitude) / 100_000
                )
            )
        }
        return coordinates
    }
}

extension TransitRoute {
    func asBrightMapsRoute() -> Route {
        let overviewCoords = TransitPolyline.decode(encodedOverviewPolyline)
        let legCoords = legs.flatMap(\.coordinates)
        let coords = overviewCoords.isEmpty ? legCoords : overviewCoords
        let type: RouteType = optionIndex == 0 ? .fastest : (optionIndex == 1 ? .greenest : .shadiest)
        let steps = buildRouteSteps()
        let segments = legs.compactMap { leg -> RouteStepSegment? in
            let coords = leg.coordinates
            guard coords.count >= 2 else { return nil }
            return RouteStepSegment(
                coords: coords,
                hexColor: leg.legType == "transit" ? leg.transitDetail?.lineColor : "#5A9E87",
                isDashed: leg.legType != "transit",
                stepType: leg.legType
            )
        }
        var route = Route(
            id: UUID(),
            type: type,
            polylineCoords: coords,
            durationMinutes: Self.minutes(from: totalDurationLabel),
            distanceMiles: Self.miles(from: totalDistanceLabel),
            shadeScore: 0,
            aqiScore: 0,
            noiseScore: 0,
            greenScore: 0,
            safetyScore: 0,
            isRecommended: isRecommended,
            name: summaryLabel,
            transitLines: transitLines,
            steps: steps,
            stepSegments: segments
        )
        route.bestDepartureLabel = localArrivalLabel
        route.transitPlannedArrivalDate = arrivalTimeUTC
        route.multimodalSummary = comfortNudge
        return route
    }

    private var transitLines: [TransitLine] {
        legs.compactMap { leg in
            guard let detail = leg.transitDetail else { return nil }
            return TransitLine(
                name: detail.lineShortName.isEmpty ? detail.lineName : detail.lineShortName,
                color: Color(hex: detail.lineColor),
                emoji: detail.vehicleIconLabel.transitSymbolName
            )
        }
    }

    private func buildRouteSteps() -> [RouteStep] {
        legs.flatMap { leg -> [RouteStep] in
            if leg.legType == "transit", let detail = leg.transitDetail {
                let coords = leg.coordinates
                return [
                    RouteStep(
                        instruction: "\(detail.vehicleType) toward",
                        streetName: detail.headsign.isEmpty ? detail.arrivalStopName : detail.headsign,
                        distanceMeters: Self.meters(from: leg.distanceLabel),
                        durationSeconds: Self.seconds(from: leg.durationLabel),
                        maneuver: .straight,
                        coordinate: coords.first ?? CLLocationCoordinate2D(latitude: 0, longitude: 0),
                        polylineCoords: coords,
                        travelMode: "transit",
                        transitLineName: detail.lineShortName.isEmpty ? detail.lineName : detail.lineShortName,
                        transitLineColor: detail.lineColor,
                        transitVehicleType: detail.vehicleType,
                        transitDepartureStop: detail.departureStopName,
                        transitArrivalStop: detail.arrivalStopName,
                        transitNumStops: detail.stopCount
                    )
                ]
            }

            let steps = leg.navigationSteps ?? []
            if steps.isEmpty {
                let coords = leg.coordinates
                return [
                    RouteStep(
                        instruction: leg.legType == "bike" ? "Ride toward" : "Walk toward",
                        streetName: "the next stop",
                        distanceMeters: Self.meters(from: leg.distanceLabel),
                        durationSeconds: Self.seconds(from: leg.durationLabel),
                        maneuver: .straight,
                        coordinate: coords.first ?? CLLocationCoordinate2D(latitude: 0, longitude: 0),
                        polylineCoords: coords,
                        travelMode: leg.legType == "bike" ? "bicycling" : "walking",
                        comfortNote: leg.comfortLabel,
                        upcomingComfortScore: leg.comfortScore
                    )
                ]
            }

            return steps.map { step in
                let coords = step.coordinates
                return RouteStep(
                    instruction: step.instruction,
                    streetName: "",
                    distanceMeters: Self.meters(from: step.distanceLabel),
                    durationSeconds: max(60, Self.seconds(from: leg.durationLabel) / max(1, steps.count)),
                    maneuver: .straight,
                    coordinate: coords.first ?? CLLocationCoordinate2D(latitude: 0, longitude: 0),
                    polylineCoords: coords,
                    travelMode: leg.legType == "bike" ? "bicycling" : "walking",
                    comfortNote: leg.comfortLabel,
                    upcomingComfortScore: leg.comfortScore
                )
            }
        }
    }

    private static func minutes(from label: String) -> Int {
        let numbers = label.split { !$0.isNumber }.compactMap { Int($0) }
        if label.localizedCaseInsensitiveContains("hour"), let hours = numbers.first {
            let minutes = numbers.dropFirst().first ?? 0
            return max(1, hours * 60 + minutes)
        }
        return max(1, numbers.first ?? 1)
    }

    private static func seconds(from label: String) -> Int {
        minutes(from: label) * 60
    }

    private static func miles(from label: String) -> Double {
        let cleaned = label.replacingOccurrences(of: ",", with: "")
        let parts = cleaned.split(separator: " ")
        guard let first = parts.first, let value = Double(first) else { return 0.1 }
        if cleaned.contains("ft") {
            return value / 5280
        }
        return value
    }

    private static func meters(from label: String) -> Int {
        let cleaned = label.replacingOccurrences(of: ",", with: "")
        let parts = cleaned.split(separator: " ")
        guard let first = parts.first, let value = Double(first) else { return 0 }
        if cleaned.contains("ft") {
            return Int(value / 3.28084)
        }
        return Int(value * 1609.344)
    }

}

private extension String {
    var transitSymbolName: String {
        switch lowercased() {
        case "bus": return "bus.fill"
        case "tram", "lightrail", "transit": return "tram.fill"
        case "train": return "train.side.front.car"
        case "ferry": return "ferry.fill"
        case "cablecar": return "cablecar"
        default: return "tram.fill"
        }
    }
}

enum TransitMockData {
    static let response = TransitRouteResponse(
        routeID: "mock-transit",
        alternatives: [oneTransfer, twoTransfers, walkFallback],
        generatedAt: Date()
    )

    static let oneTransfer = TransitRoute(
        optionIndex: 0,
        summaryLabel: "Red Line · 1 transfer",
        totalDurationLabel: "About 34 minutes",
        totalDistanceLabel: "4.2 miles total",
        arrivesAtLabel: "Arrives around 3:47 PM",
        arrivalTimeUTC: Date().addingTimeInterval(34 * 60),
        comfortNudge: "Comfortable walk to the station",
        isRecommended: true,
        legs: [
            walkLeg(label: "8 min walk", comfort: "Comfortable"),
            transitLeg(line: "Red", color: "#CC0000", stops: "5 stops"),
            walkLeg(label: "4 min walk", comfort: "Very comfortable")
        ],
        encodedOverviewPolyline: "",
        transferCount: 1,
        firstLastMileMode: "walk"
    )

    static let twoTransfers = TransitRoute(
        optionIndex: 1,
        summaryLabel: "Bus 15 · 2 transfers",
        totalDurationLabel: "About 46 minutes",
        totalDistanceLabel: "6.1 miles total",
        arrivesAtLabel: "Arrives around 4:02 PM",
        arrivalTimeUTC: Date().addingTimeInterval(46 * 60),
        comfortNudge: nil,
        isRecommended: false,
        legs: [
            walkLeg(label: "6 min walk", comfort: "Decent walk"),
            transitLeg(line: "15", color: "#0F6E56", stops: "3 stops"),
            walkLeg(label: "5 min walk", comfort: "Comfortable"),
            transitLeg(line: "Blue", color: "#2F6FD6", stops: "7 stops — settle in"),
            walkLeg(label: "3 min walk", comfort: "Very comfortable")
        ],
        encodedOverviewPolyline: "",
        transferCount: 2,
        firstLastMileMode: "walk"
    )

    static let walkFallback = TransitRoute(
        optionIndex: 2,
        summaryLabel: "Walk · Direct",
        totalDurationLabel: "About 22 minutes",
        totalDistanceLabel: "1.1 miles total",
        arrivesAtLabel: "Arrives around 3:35 PM",
        arrivalTimeUTC: Date().addingTimeInterval(22 * 60),
        comfortNudge: "Gentle shade on the station walk",
        isRecommended: false,
        legs: [
            walkLeg(label: "22 min walk", comfort: "Comfortable")
        ],
        encodedOverviewPolyline: "",
        transferCount: 0,
        firstLastMileMode: "walk"
    )

    private static func walkLeg(label: String, comfort: String) -> TransitLeg {
        TransitLeg(
            legType: "walk",
            durationLabel: label,
            distanceLabel: "0.4 miles",
            encodedPolyline: "",
            comfortScore: 72,
            comfortLabel: comfort,
            navigationSteps: [
                WalkBikeStep(
                    instruction: "Continue toward the station",
                    distanceLabel: "0.2 miles",
                    encodedPolyline: ""
                )
            ],
            transitDetail: nil
        )
    }

    private static func transitLeg(line: String, color: String, stops: String) -> TransitLeg {
        TransitLeg(
            legType: "transit",
            durationLabel: "16 min on the \(line)",
            distanceLabel: "3.4 miles",
            encodedPolyline: "",
            comfortScore: nil,
            comfortLabel: nil,
            navigationSteps: nil,
            transitDetail: TransitLegDetail(
                lineName: line,
                lineShortName: line,
                lineColor: color,
                lineTextColor: "#FFFFFF",
                vehicleType: "Subway",
                vehicleIconLabel: "tram",
                agencyName: "Metro",
                headsign: "Northgate",
                departureStopName: "Civic Center Station",
                arrivalStopName: "Northgate Station",
                departureTimeLabel: "3:14 PM",
                arrivalTimeLabel: "3:31 PM",
                stopCount: 5,
                stopCountLabel: stops,
                headwayLabel: "Runs every 12 min",
                intermediateStops: ["Peachtree Center", "Arts Center", "Lindbergh Center"]
            )
        )
    }
}
