import ActivityKit
import SwiftUI
import WidgetKit

struct BrightMapsActivityAttributes: ActivityAttributes {
    let routeId: String
    let destination: String
    let totalDistanceLabel: String
    let routeComfortScore: Int
    let routeComfortLabel: String
    let encodedShadeStrip: String
    let travelMode: String

    public struct ContentState: Codable, Hashable {
        var nextInstruction: String
        var nextInstructionDistance: String
        var followingInstruction: String
        var etaLabel: String
        var minutesRemaining: Int
        var progressFraction: Double
        var distanceRemainingLabel: String
        var liveComfortScore: Int
        var shadeAheadFraction: Double
        var shadeStripBuckets: [Double]
        var shadeSegments: [Double]
        var shadeAvailable: Bool
        var aqiValue: Int
        var aqiLabel: String
        var aqiSeverity: String
        var pollenLabel: String
        var pollenSeverity: String
        var feelsLikeLabel: String
        var heatSeverity: String
        var conditionSummary: String
        var aqiExplanation: String
        var pollenExplanation: String
        var heatExplanation: String
        var rerouteAlertActive: Bool
        var rerouteAlertLabel: String
        var rerouteAlertDetail: String
        var topBadgeLabel: String?
        var topBadgeIcon: String?
        var topBadgeColorHex: String?
        var currentShadePct: Double?
        var shadeType: String?
        var isPro: Bool
    }
}

struct BrightMapsWidgetLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: BrightMapsActivityAttributes.self) { context in
            if context.state.isPro {
                LockScreenProView(state: context.state)
                    .activityBackgroundTint(Color(hex: "#111111"))
                    .activitySystemActionForegroundColor(.white)
            } else {
                LockScreenFreeView(state: context.state)
                    .activityBackgroundTint(Color(hex: "#111111"))
                    .activitySystemActionForegroundColor(.white)
            }
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    DynamicIslandExpandedView(state: context.state)
                }
            } compactLeading: {
                DynamicIslandCompactLeadingView(state: context.state)
            } compactTrailing: {
                Text(context.state.etaLabel)
                    .font(.custom("Fraunces", size: 12).weight(.medium))
                    .foregroundStyle(Color(hex: "#D4A843"))
            } minimal: {
                Circle()
                    .fill(badgeColor(state: context.state))
                    .frame(width: 9, height: 9)
            }
            .keylineTint(badgeColor(state: context.state))
        }
    }
}

private struct DynamicIslandCompactLeadingView: View {
    let state: BrightMapsActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: directionSymbol(for: state.nextInstruction))
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color(hex: "#0F6E56"))
            Text(state.nextInstructionDistance)
                .font(.custom("Plus Jakarta Sans", size: 12).weight(.semibold))
                .foregroundStyle(.white)
            Circle()
                .fill(badgeColor(state: state))
                .frame(width: 6, height: 6)
        }
    }
}

private struct DynamicIslandExpandedView: View {
    let state: BrightMapsActivityAttributes.ContentState

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: directionSymbol(for: state.nextInstruction))
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color(hex: "#0F6E56"))
                    Text(state.nextInstruction)
                        .font(.custom("Plus Jakarta Sans", size: 14).weight(.semibold))
                        .foregroundStyle(.white)
                }
                Text("\(state.nextInstructionDistance) · \(state.minutesRemaining) min left")
                    .font(.custom("Plus Jakarta Sans", size: 11))
                    .foregroundStyle(.white.opacity(0.5))
                if !state.followingInstruction.isEmpty {
                    Text("Then: \(state.followingInstruction)")
                        .font(.custom("Plus Jakarta Sans", size: 10))
                        .foregroundStyle(Color(hex: "#D4A843"))
                }
            }

            Divider().background(.white.opacity(0.15))

            if state.isPro {
                VStack(alignment: .trailing, spacing: 6) {
                    TopBadgePill(state: state)
                    if state.shadeAvailable {
                        ShadeStripView(buckets: state.shadeStripBuckets, height: 5)
                    }
                    Text(shadeStatusText(state))
                        .font(.custom("Plus Jakarta Sans", size: 10))
                        .foregroundStyle(.white.opacity(0.5))
                }
            } else {
                VStack(spacing: 4) {
                    Image(systemName: "lock.fill")
                        .foregroundStyle(Color(hex: "#D4A843"))
                    ShadeStripView(buckets: Array(repeating: 0.35, count: 10), height: 5)
                        .blur(radius: 2)
                    Text("Pro")
                        .font(.custom("Plus Jakarta Sans", size: 10).weight(.bold))
                        .foregroundStyle(Color(hex: "#D4A843"))
                }
            }
        }
        .padding(.horizontal, 8)
        .activityBackgroundTint(Color(hex: "#0D0D0D"))
        .activitySystemActionForegroundColor(.white)
    }
}

private struct LockScreenFreeView: View {
    let state: BrightMapsActivityAttributes.ContentState

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.nextInstruction)
                        .font(.custom("Plus Jakarta Sans", size: 16).weight(.semibold))
                        .foregroundStyle(.white)
                    Text(state.nextInstructionDistance)
                        .font(.custom("Plus Jakarta Sans", size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(state.etaLabel)
                        .font(.custom("Fraunces", size: 14).weight(.medium))
                        .foregroundStyle(Color(hex: "#D4A843"))
                    Text(state.distanceRemainingLabel)
                        .font(.custom("Plus Jakarta Sans", size: 10))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
            progressBar
        }
        .padding(16)
    }

    private var progressBar: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(.white.opacity(0.15))
                    .frame(height: 4)
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color(hex: "#0F6E56"))
                    .frame(width: geo.size.width * state.progressFraction, height: 4)
                    .animation(.easeInOut(duration: 0.6), value: state.progressFraction)
            }
        }
        .frame(height: 4)
    }
}

private struct LockScreenProView: View {
    let state: BrightMapsActivityAttributes.ContentState

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(state.nextInstruction)
                        .font(.custom("Plus Jakarta Sans", size: 15).weight(.semibold))
                        .foregroundStyle(.white)
                    Text("\(state.nextInstructionDistance) · \(state.distanceRemainingLabel)")
                        .font(.custom("Plus Jakarta Sans", size: 11))
                        .foregroundStyle(.white.opacity(0.5))
                }
                Spacer()
                TopBadgePill(state: state)
            }

            VStack(alignment: .leading, spacing: 3) {
                if state.shadeAvailable {
                    ShadeStripView(buckets: state.shadeStripBuckets, height: 8, cornerRadius: 3)
                }
                Text(state.shadeAvailable ? "\(shadeStatusText(state)) · live" : shadeStatusText(state))
                    .font(.custom("Plus Jakarta Sans", size: 9))
                    .foregroundStyle(.white.opacity(0.3))
            }

            HStack {
                Spacer()
                Text(state.etaLabel)
                    .font(.custom("Fraunces", size: 13).weight(.medium))
                    .foregroundStyle(Color(hex: "#D4A843"))
            }

            if state.rerouteAlertActive {
                RerouteAlertBanner(label: state.rerouteAlertLabel, detail: state.rerouteAlertDetail)
            }
        }
        .padding(16)
    }
}

private struct TopBadgePill: View {
    let state: BrightMapsActivityAttributes.ContentState

    var body: some View {
        if let label = state.topBadgeLabel, !label.isEmpty {
            HStack(spacing: 5) {
                Image(systemName: state.topBadgeIcon ?? "leaf.fill")
                    .font(.system(size: 10, weight: .semibold))
                Text(label)
                    .font(.custom("Plus Jakarta Sans", size: 10).weight(.semibold))
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(badgeColor(state: state))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(badgeColor(state: state).opacity(0.20), in: Capsule())
        }
    }
}

private struct StandByNavigationView: View {
    let state: BrightMapsActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("EN ROUTE")
                    .font(.custom("Plus Jakarta Sans", size: 11))
                    .foregroundStyle(.white.opacity(0.25))
                    .tracking(2)
                Spacer()
                Image(systemName: directionSymbol(for: state.nextInstruction))
                    .font(.system(size: 36, weight: .bold))
                    .foregroundStyle(Color(hex: "#0F6E56"))
                Text(state.nextInstruction)
                    .font(.custom("Fraunces", size: 26).weight(.medium))
                    .foregroundStyle(.white)
                Text(state.nextInstructionDistance)
                    .font(.custom("Plus Jakarta Sans", size: 16))
                    .foregroundStyle(Color(hex: "#D4A843"))
                Spacer()
                Text(state.distanceRemainingLabel)
                    .font(.custom("Plus Jakarta Sans", size: 13))
                    .foregroundStyle(.white.opacity(0.4))
            }
            .frame(maxWidth: .infinity)
            .padding(24)

            VStack(spacing: 12) {
                Spacer()
                Text("\(state.liveComfortScore)")
                    .font(.custom("Fraunces", size: 56).weight(.bold))
                    .foregroundStyle(comfortScoreColor(state.liveComfortScore))
                    .contentTransition(.numericText())
                    .animation(.spring(duration: 0.6), value: state.liveComfortScore)
                Text("route comfort")
                    .font(.custom("Plus Jakarta Sans", size: 12))
                    .foregroundStyle(.white.opacity(0.3))
                if state.shadeAvailable {
                    ShadeStripView(buckets: state.shadeStripBuckets, height: 14, cornerRadius: 5)
                }
                Text(shadeStatusText(state))
                    .font(.custom("Plus Jakarta Sans", size: 11))
                    .foregroundStyle(.white.opacity(0.25))
                Spacer()
                Text("Arrives \(state.etaLabel)")
                    .font(.custom("Fraunces", size: 16).weight(.medium))
                    .foregroundStyle(Color(hex: "#D4A843"))
            }
            .frame(maxWidth: .infinity)

            VStack(alignment: .trailing, spacing: 10) {
                Spacer()
                StandByConditionRow(icon: "wind", label: "AQI \(state.aqiLabel)", severity: state.aqiSeverity)
                StandByConditionRow(icon: "allergens", label: "Pollen \(state.pollenLabel)", severity: state.pollenSeverity)
                StandByConditionRow(icon: "thermometer.medium", label: state.feelsLikeLabel, severity: state.heatSeverity)
                Spacer()
                progressBar
            }
            .frame(maxWidth: .infinity)
            .padding(24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }

    private var progressBar: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Text("\(Int(state.progressFraction * 100))% complete")
                .font(.custom("Plus Jakarta Sans", size: 10))
                .foregroundStyle(.white.opacity(0.3))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.1)).frame(height: 6)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(hex: "#0F6E56"))
                        .frame(width: geo.size.width * state.progressFraction, height: 6)
                        .animation(.easeInOut(duration: 0.8), value: state.progressFraction)
                }
            }
            .frame(height: 6)
        }
    }
}

struct ShadeStripView: View {
    let buckets: [Double]
    let height: CGFloat
    var cornerRadius: CGFloat = 2

    var body: some View {
        HStack(spacing: 1) {
            ForEach(Array((buckets.isEmpty ? Array(repeating: 0.55, count: 10) : buckets).enumerated()), id: \.offset) { index, bucket in
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(shadeColor(bucket))
                    .frame(height: height)
                    .animation(.easeInOut(duration: 0.4).delay(Double(index) * 0.03), value: bucket)
            }
        }
    }

    private func shadeColor(_ value: Double) -> Color {
        switch value {
        case 0.8...: return Color(hex: "#0F6E56")
        case 0.6..<0.8: return Color(hex: "#5A9E87")
        case 0.4..<0.6: return Color(hex: "#D4A843")
        case 0.2..<0.4: return Color(hex: "#BA7517")
        default: return Color(hex: "#C87941")
        }
    }
}

private struct ConditionBadge: View {
    let label: String
    let severity: String

    var body: some View {
        Text(label)
            .font(.custom("Plus Jakarta Sans", size: 10).weight(.medium))
            .foregroundStyle(severityColor(severity))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(severityColor(severity).opacity(0.22), in: Capsule())
    }
}

private struct RerouteAlertBanner: View {
    let label: String
    let detail: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(Color(hex: "#D4A843"))
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.custom("Plus Jakarta Sans", size: 11).weight(.semibold))
                    .foregroundStyle(.white)
                Text(detail)
                    .font(.custom("Plus Jakarta Sans", size: 10))
                    .foregroundStyle(.white.opacity(0.5))
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color(hex: "#D4A843").opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(hex: "#D4A843").opacity(0.3), lineWidth: 0.5))
    }
}

private struct StandByConditionRow: View {
    let icon: String
    let label: String
    let severity: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(severityColor(severity))
            Text(label)
                .font(.custom("Plus Jakarta Sans", size: 13).weight(.medium))
                .foregroundStyle(.white.opacity(0.8))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }
}

func shadeStatusText(_ state: BrightMapsActivityAttributes.ContentState) -> String {
    guard state.shadeAvailable else { return "Shade unavailable" }
    return state.shadeAheadFraction >= 0.05 ? "shade ahead" : "Mostly sun ahead"
}

func directionSymbol(for instruction: String) -> String {
    let text = instruction.lowercased()
    if text.contains("left") { return "arrow.turn.up.left" }
    if text.contains("right") { return "arrow.turn.up.right" }
    if text.contains("straight") || text.contains("continue") { return "arrow.up" }
    if text.contains("arrive") || text.contains("destination") { return "mappin.circle.fill" }
    return "arrow.up"
}

func comfortScoreColor(_ score: Int) -> Color {
    switch score {
    case 85...100: return Color(hex: "#0F6E56")
    case 70...84: return Color(hex: "#5A9E87")
    case 55...69: return Color(hex: "#D4A843")
    case 40...54: return Color(hex: "#BA7517")
    default: return Color(hex: "#C0392B")
    }
}

func severityColor(_ severity: String) -> Color {
    switch severity {
    case "good", "low", "comfortable": return Color(hex: "#5fe0b0")
    case "moderate", "warm": return Color(hex: "#f5c842")
    case "poor", "high", "hot": return Color(hex: "#e87474")
    default: return .white.opacity(0.6)
    }
}

func badgeColor(state: BrightMapsActivityAttributes.ContentState) -> Color {
    if let hex = state.topBadgeColorHex, !hex.isEmpty {
        return Color(hex: hex)
    }
    switch state.shadeType {
    case "building": return Color(hex: "#D4A843")
    case "combined": return Color(hex: "#0F6E56")
    case "tree": return Color(hex: "#1A6E3A")
    default: return Color(hex: "#1A6E3A")
    }
}

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3:
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }
        self.init(.sRGB, red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: Double(a) / 255)
    }
}

private extension BrightMapsActivityAttributes {
    static let preview = BrightMapsActivityAttributes(
        routeId: "preview",
        destination: "Grant Park",
        totalDistanceLabel: "1.8 miles",
        routeComfortScore: 82,
        routeComfortLabel: "Very comfortable",
        encodedShadeStrip: "[]",
        travelMode: "walk"
    )
}

private extension BrightMapsActivityAttributes.ContentState {
    static let previewGood = BrightMapsActivityAttributes.ContentState(
        nextInstruction: "Turn left on Peachtree St NE",
        nextInstructionDistance: "200 ft",
        followingInstruction: "Then right on 10th St",
        etaLabel: "3:47 PM",
        minutesRemaining: 12,
        progressFraction: 0.42,
        distanceRemainingLabel: "0.8 miles left",
        liveComfortScore: 82,
        shadeAheadFraction: 0.76,
        shadeStripBuckets: [0.9, 0.82, 0.75, 0.7, 0.62, 0.55, 0.8, 0.86, 0.7, 0.66],
        shadeSegments: [0.9, 0.82, 0.75, 0.7, 0.62, 0.55, 0.8, 0.86, 0.7, 0.66],
        shadeAvailable: true,
        aqiValue: 34,
        aqiLabel: "Good",
        aqiSeverity: "good",
        pollenLabel: "Low",
        pollenSeverity: "low",
        feelsLikeLabel: "Feels 78°F",
        heatSeverity: "comfortable",
        conditionSummary: "Good shade · clean air",
        aqiExplanation: "Air quality is good right now. No concerns for your walk.",
        pollenExplanation: "Pollen is low, so most people should feel comfortable outside.",
        heatExplanation: "Heat is not a major concern on this stretch.",
        rerouteAlertActive: false,
        rerouteAlertLabel: "",
        rerouteAlertDetail: "",
        topBadgeLabel: "Canopy Walk",
        topBadgeIcon: "tree.fill",
        topBadgeColorHex: "#1A6E3A",
        currentShadePct: 76,
        shadeType: "tree",
        isPro: true
    )

    static let previewDegraded = BrightMapsActivityAttributes.ContentState(
        nextInstruction: "Continue on North Ave",
        nextInstructionDistance: "0.2 mi",
        followingInstruction: "Then left on Parkway",
        etaLabel: "4:12 PM",
        minutesRemaining: 18,
        progressFraction: 0.28,
        distanceRemainingLabel: "1.4 miles left",
        liveComfortScore: 48,
        shadeAheadFraction: 0.18,
        shadeStripBuckets: [0.12, 0.18, 0.22, 0.25, 0.31, 0.15, 0.12, 0.28, 0.4, 0.32],
        shadeSegments: [0.12, 0.18, 0.22, 0.25, 0.31, 0.15, 0.12, 0.28, 0.4, 0.32],
        shadeAvailable: true,
        aqiValue: 126,
        aqiLabel: "Poor",
        aqiSeverity: "poor",
        pollenLabel: "High",
        pollenSeverity: "high",
        feelsLikeLabel: "Feels 96°F",
        heatSeverity: "hot",
        conditionSummary: "Exposed · very warm",
        aqiExplanation: "Air quality is reduced ahead. Consider a calmer route or returning later.",
        pollenExplanation: "Pollen is elevated. BrightMaps will favor clearer corridors when possible.",
        heatExplanation: "Heat is high. Prefer shade and consider a shorter route.",
        rerouteAlertActive: true,
        rerouteAlertLabel: "AQI rising ahead",
        rerouteAlertDetail: "Shadier route available",
        topBadgeLabel: "Shade-Optimized",
        topBadgeIcon: "sun.max.trianglebadge.exclamationmark",
        topBadgeColorHex: "#D4A843",
        currentShadePct: 18,
        shadeType: nil,
        isPro: true
    )
}

#Preview("Notification Good", as: .content, using: BrightMapsActivityAttributes.preview) {
    BrightMapsWidgetLiveActivity()
} contentStates: {
    BrightMapsActivityAttributes.ContentState.previewGood
    BrightMapsActivityAttributes.ContentState.previewDegraded
}
