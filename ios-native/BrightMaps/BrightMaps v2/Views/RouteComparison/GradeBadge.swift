import SwiftUI

// MARK: - GradeBadge
/// Circular badge displaying route grade (A–F)
struct GradeBadge: View {
    let grade: String
    
    private var gradeColor: Color {
        switch grade.uppercased() {
        case "A", "A+": return .safeGreen
        case "B", "B+": return .skyBlue
        case "C", "C+": return .brightAmber
        case "D", "D+": return .warningAmber
        default: return .dangerRed
        }
    }
    
    var body: some View {
        Text(grade.uppercased())
            .font(.system(size: 14, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(
                Circle()
                    .fill(gradeColor)
                    .shadow(color: gradeColor.opacity(0.4), radius: 4, x: 0, y: 2)
            )
            .accessibilityLabel("Grade \(grade)")
    }
}

// MARK: - RecommendationBadge
/// Pill badge showing recommendation reason
struct RecommendationBadge: View {
    let reason: String?
    
    var body: some View {
        if let reason = reason, !reason.isEmpty {
            Text(reason)
                .font(.brightMicro)
                .fontWeight(.bold)
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(Color.forestGreen)
                )
                .accessibilityLabel("Recommended: \(reason)")
        }
    }
}

// MARK: - Helper
func gradeForScore(_ score: Float) -> String {
    switch score {
    case 0.9...1.0: return "A"
    case 0.8..<0.9: return "B"
    case 0.7..<0.8: return "C"
    case 0.6..<0.7: return "D"
    default: return "F"
    }
}

// MARK: - Preview
#Preview {
    VStack(spacing: 16) {
        HStack(spacing: 12) {
            GradeBadge(grade: "A")
            GradeBadge(grade: "B")
            GradeBadge(grade: "C")
            GradeBadge(grade: "D")
            GradeBadge(grade: "F")
        }
        
        HStack(spacing: 8) {
            RecommendationBadge(reason: "Shadiest")
            RecommendationBadge(reason: "Fastest")
            RecommendationBadge(reason: "Greenest")
        }
    }
    .padding()
}
