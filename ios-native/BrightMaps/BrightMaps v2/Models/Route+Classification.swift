import Foundation
import CoreLocation

extension Route {
    var fallbackTitle: String {
        displayName(for: .walking)
    }

    func generatedTitle(for mode: TravelMode, allowShadeFeatures: Bool = true) -> String {
        guard !classifications.isEmpty else {
            return displayName(for: mode, allowShadeFeatures: allowShadeFeatures)
        }

        let titleContributors: [ClassificationKey: String] = [
            .shadeOptimized: "Shade-Optimized Walk",
            .canopyWalk: "Canopy Walk",
            .designatedTrail: "Trail Route",
            .passesThroughPark: "Park Route",
            .protectedFromTraffic: "Protected Route",
            .waterfront: "Waterfront Walk",
            .heritageCulture: "Historic Walk",
            .lowTraffic: "Quiet Route",
            .mostDirect: "Direct Route",
            .mostlyFlat: "Easy Walk"
        ]

        let top = Array(classifications
            .filter {
                if !allowShadeFeatures,
                   $0.key == .shadeOptimized || $0.key == .canopyWalk {
                    return false
                }
                return titleContributors[$0.key] != nil
            }
            .prefix(2))

        switch top.count {
        case 0:
            return displayName(for: mode, allowShadeFeatures: allowShadeFeatures)
        case 1:
            return titleContributors[top[0].key] ?? displayName(for: mode, allowShadeFeatures: allowShadeFeatures)
        default:
            let first = top[0]
            let second = top[1]

            if first.key == .canopyWalk,
               second.key == .passesThroughPark,
               let parkName = second.enrichmentLabel {
                return "Canopy Walk through \(parkName)"
            }
            if first.key == .shadeOptimized && second.key == .canopyWalk {
                return "Shaded Canopy Walk"
            }
            if first.key == .designatedTrail,
               second.key == .passesThroughPark,
               let parkName = second.enrichmentLabel {
                return "Trail through \(parkName)"
            }
            if first.key == .waterfront,
               let waterName = first.enrichmentLabel {
                return "Walk along the \(waterName)"
            }

            let t1 = titleContributors[first.key] ?? ""
            let t2 = titleContributors[second.key] ?? ""
            let combined = [t1, t2].filter { !$0.isEmpty }.joined(separator: " · ")
            return combined.isEmpty ? displayName(for: mode, allowShadeFeatures: allowShadeFeatures) : combined
        }
    }

    var generatedTitle: String {
        generatedTitle(for: .walking)
    }

    var generatedSubtitle: String? {
        if let shade = classifications.first(where: { $0.key == .shadeOptimized }),
           let sublabel = shade.displaySublabel {
            return sublabel
        }
        if let canopy = classifications.first(where: { $0.key == .canopyWalk }),
           let sublabel = canopy.displaySublabel {
            return sublabel
        }
        if let park = classifications.first(where: { $0.key == .passesThroughPark }),
           let parkName = park.enrichmentLabel {
            return "Through \(parkName)"
        }
        return nil
    }

    var heroHeadline: String {
        guard let top = classifications.first else {
            return "A comfortable route to your destination."
        }

        switch top.key {
        case .shadeOptimized:
            return "This walk keeps you out of the sun."
        case .canopyWalk:
            guard let tier = top.canopyTier else {
                return "This route is lined with tree cover."
            }
            switch tier {
            case .gold: return "One of the shadiest walks we could find."
            case .silver: return "Heavy tree canopy most of the way."
            case .bronze: return "Good tree cover along this route."
            }
        case .designatedTrail:
            return "A dedicated trail, away from traffic."
        case .passesThroughPark:
            if let name = top.enrichmentLabel {
                return "Your route passes through \(name)."
            }
            return "This route takes you through green space."
        case .waterfront:
            if let name = top.enrichmentLabel {
                return "Walk along the \(name)."
            }
            return "A scenic waterfront route."
        case .protectedFromTraffic:
            return "Mostly separated from vehicle traffic."
        case .mostDirect:
            return "The most direct path to your destination."
        case .heritageCulture:
            return "Several historic sites along the way."
        default:
            return "A comfortable route to your destination."
        }
    }

    var formattedDistance: String {
        String(format: "%.1f mi", distanceMiles)
    }

    var formattedDuration: String {
        durationMinutes.formattedDuration
    }

    var avgShadePercent: Double? {
        if let shadeSummary, shadeSummary.hasData {
            return Double(shadeSummary.shadePercentage)
        }
        if !shadeSegments.isEmpty {
            return shadeSegments.map(\.shadePercent).reduce(0, +) / Double(shadeSegments.count)
        }
        return shadeScore > 0 ? shadeScore : nil
    }

    var topClassificationBadge: RouteClassification? {
        classifications.sorted { $0.displayPriority < $1.displayPriority }.first
    }

    var currentShadeType: String? {
        shadeSegments.first?.shadeType ?? topClassificationBadge?.shadeType
    }
}

extension RouteStep {
    var shadeAnnotation: String? {
        let nextPct = normalizedPercent(
            segmentScores["next_shade_pct"]
                ?? segmentScores["next_shade_percent"]
                ?? segmentScores["next_shade"]
        )
        let currentPct = normalizedPercent(
            segmentScores["current_shade_pct"]
                ?? segmentScores["current_shade_percent"]
                ?? segmentScores["shade"]
        ) ?? (isShaded ? 80 : 0)
        let type = (segmentScores["next_building_shade_pct"] ?? segmentScores["building_shade_pct"]).map { _ in "building" }
            ?? (segmentScores["next_canopy_shade_pct"] ?? segmentScores["canopy_shade_pct"]).map { _ in "tree" }

        guard let nextPct else { return nil }
        switch (type, nextPct, currentPct) {
        case ("tree"?, 60..., _):
            return "Entering tree cover"
        case ("building"?, 50..., _):
            return "Building shade ahead"
        case (_, 60..., _):
            return "Heavy shade ahead"
        case (_, ...15, 40...):
            return "Leaving shade - brief exposed section"
        default:
            return nil
        }
    }

    private func normalizedPercent(_ value: Double?) -> Double? {
        guard let value else { return nil }
        return value > 1 ? value : value * 100
    }
}
