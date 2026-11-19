import SwiftUI

enum ConditionDetailKind: Identifiable {
    case aqi(String, String, String)
    case pollen(String, String, String)
    case heat(String, String, String)

    var id: String {
        switch self {
        case .aqi: return "aqi"
        case .pollen: return "pollen"
        case .heat: return "heat"
        }
    }

    var icon: String {
        switch self {
        case .aqi: return "wind"
        case .pollen: return "allergens"
        case .heat: return "thermometer.medium"
        }
    }

    var title: String {
        switch self {
        case .aqi(let value, _, _): return "Air \(value)"
        case .pollen(let value, _, _): return "Pollen \(value)"
        case .heat(let value, _, _): return value
        }
    }

    var explanation: String {
        switch self {
        case .aqi(_, let explanation, _), .pollen(_, let explanation, _), .heat(_, let explanation, _):
            return explanation
        }
    }

    var severity: String {
        switch self {
        case .aqi(_, _, let severity), .pollen(_, _, let severity), .heat(_, _, let severity):
            return severity
        }
    }
}

struct ConditionDetailSheet: View {
    let kind: ConditionDetailKind

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: kind.icon)
                .font(.system(size: 48, weight: .medium))
                .foregroundStyle(severityColor(kind.severity))

            Text(kind.title)
                .font(.custom("Fraunces", size: 36).weight(.semibold))
                .foregroundStyle(Color(hex: "#1C3A2B"))

            Text(kind.explanation)
                .font(.custom("Plus Jakarta Sans", size: 15))
                .foregroundStyle(Color(hex: "#4F6256"))
                .fixedSize(horizontal: false, vertical: true)

            Text("What this means for your walk")
                .font(.custom("Fraunces", size: 15).italic())
                .foregroundStyle(Color(hex: "#BA7517"))

            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: "#F0F5F0").ignoresSafeArea())
    }
}

#Preview {
    ConditionDetailSheet(kind: .aqi("Good", "Air quality is good right now. No concerns for your walk.", "good"))
}

