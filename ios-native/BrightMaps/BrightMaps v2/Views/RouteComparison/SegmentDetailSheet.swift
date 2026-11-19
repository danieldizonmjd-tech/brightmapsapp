import SwiftUI

// MARK: - SegmentDetailSheet
/// Bottom sheet displayed when tapping a segment on the map
struct SegmentDetailSheet: View {
    let segment: SegmentScore
    let streetName: String?
    var onDismiss: (() -> Void)?
    
    @State private var animatedScores: [String: CGFloat] = [:]
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                // Header
                headerSection
                
                Divider()
                
                // Score sections
                VStack(spacing: 16) {
                    // Shade section
                    DetailSection(title: "Shade Coverage", icon: "sun.max.fill", iconColor: .brightAmber) {
                        SegmentScoreBar(
                            score: segment.shade,
                            animatedValue: animatedScores["shade"] ?? 0
                        )
                        Text(shadeLabelFor(segment.shade))
                            .font(.brightCaption)
                            .foregroundStyle(Color.labelSecondary)
                    }
                    
                    // Safety section
                    DetailSection(title: "Safety", icon: "shield.fill", iconColor: .safeGreen) {
                        SegmentScoreBar(
                            score: segment.safety,
                            animatedValue: animatedScores["safety"] ?? 0
                        )
                        Text(safetyLabelFor(segment.safety))
                            .font(.brightCaption)
                            .foregroundStyle(Color.labelSecondary)
                    }
                    
                    // Noise section
                    DetailSection(title: "Noise Level", icon: "speaker.wave.3.fill", iconColor: .skyBlue) {
                        SegmentScoreBar(
                            score: segment.noise,
                            animatedValue: animatedScores["noise"] ?? 0
                        )
                        Text(noiseLabelFor(segment.noise))
                            .font(.brightCaption)
                            .foregroundStyle(Color.labelSecondary)
                    }
                    
                    // Air quality section
                    DetailSection(title: "Air Quality", icon: "wind", iconColor: .sageGreen) {
                        SegmentScoreBar(
                            score: segment.aqi,
                            animatedValue: animatedScores["aqi"] ?? 0
                        )
                        Text(aqiLabelFor(segment.aqi))
                            .font(.brightCaption)
                            .foregroundStyle(Color.labelSecondary)
                    }
                    
                    // Greenery section
                    DetailSection(title: "Greenery", icon: "leaf.fill", iconColor: .forestGreen) {
                        SegmentScoreBar(
                            score: segment.green,
                            animatedValue: animatedScores["green"] ?? 0
                        )
                        Text(greenLabelFor(segment.green))
                            .font(.brightCaption)
                            .foregroundStyle(Color.labelSecondary)
                    }
                }
            }
            .padding(20)
        }
        .background(Color.sheetBackground)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            animateScores()
        }
    }
    
    // MARK: - Header Section
    private var headerSection: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(streetName ?? "Street Segment")
                    .font(.brightHeadline)
                    .foregroundStyle(Color.labelPrimary)
                
                Text("Segment details")
                    .font(.brightCaption)
                    .foregroundStyle(Color.labelSecondary)
            }
            
            Spacer()
            
            GradeBadge(grade: gradeForScore(segment.composite))
        }
    }
    
    // MARK: - Animation
    private func animateScores() {
        let scores: [(String, Float)] = [
            ("shade", segment.shade),
            ("safety", segment.safety),
            ("noise", segment.noise),
            ("aqi", segment.aqi),
            ("green", segment.green)
        ]
        
        for (index, (key, value)) in scores.enumerated() {
            withAnimation(
                .spring(response: 0.6, dampingFraction: 0.8)
                .delay(Double(index) * 0.08)
            ) {
                animatedScores[key] = CGFloat(value)
            }
        }
    }
    
    // MARK: - Label Helpers
    private func shadeLabelFor(_ score: Float) -> String {
        switch score {
        case 0.8...1.0: return "Excellent shade coverage from trees and buildings"
        case 0.6..<0.8: return "Good shade coverage along most of this segment"
        case 0.4..<0.6: return "Moderate shade — some sun exposure"
        case 0.2..<0.4: return "Limited shade — significant sun exposure"
        default: return "Minimal shade — mostly in direct sun"
        }
    }
    
    private func safetyLabelFor(_ score: Float) -> String {
        switch score {
        case 0.8...1.0: return "Very safe area with good lighting and visibility"
        case 0.6..<0.8: return "Safe area with normal urban conditions"
        case 0.4..<0.6: return "Moderate safety — stay aware of surroundings"
        case 0.2..<0.4: return "Use caution — limited visibility or lighting"
        default: return "Exercise extra caution in this area"
        }
    }
    
    private func noiseLabelFor(_ score: Float) -> String {
        switch score {
        case 0.8...1.0: return "Very quiet — residential or park area"
        case 0.6..<0.8: return "Quiet — low traffic volume"
        case 0.4..<0.6: return "Moderate noise from traffic"
        case 0.2..<0.4: return "Busy street — elevated noise levels"
        default: return "High noise area — major road or construction"
        }
    }
    
    private func aqiLabelFor(_ score: Float) -> String {
        switch score {
        case 0.8...1.0: return "Excellent air quality"
        case 0.6..<0.8: return "Good air quality"
        case 0.4..<0.6: return "Moderate — sensitive groups may be affected"
        case 0.2..<0.4: return "Fair — consider limiting outdoor activity"
        default: return "Poor air quality — minimize exposure"
        }
    }
    
    private func greenLabelFor(_ score: Float) -> String {
        switch score {
        case 0.8...1.0: return "Lush greenery — parks and tree-lined paths"
        case 0.6..<0.8: return "Good green coverage with trees nearby"
        case 0.4..<0.6: return "Some greenery along the route"
        case 0.2..<0.4: return "Limited greenery — urban setting"
        default: return "Minimal vegetation in this area"
        }
    }
}

// MARK: - DetailSection
/// Reusable section container for segment details
struct DetailSection<Content: View>: View {
    let title: String
    let icon: String
    let iconColor: Color
    @ViewBuilder let content: Content
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(iconColor)
                    .frame(width: 24, height: 24)
                    .background(
                        Circle()
                            .fill(iconColor.opacity(0.12))
                    )
                
                Text(title)
                    .font(.brightSubhead)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.labelPrimary)
            }
            
            // Content
            VStack(alignment: .leading, spacing: 6) {
                content
            }
            .padding(.leading, 32)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.cardBackground)
        )
    }
}

// MARK: - SegmentScoreBar
/// Animated horizontal score bar for segment details
struct SegmentScoreBar: View {
    let score: Float
    var animatedValue: CGFloat = 0
    
    private var barColor: Color {
        switch score {
        case 0.8...1.0: return .safeGreen
        case 0.6..<0.8: return .skyBlue
        case 0.4..<0.6: return .brightAmber
        case 0.25..<0.4: return .warningAmber
        default: return .dangerRed
        }
    }
    
    var body: some View {
        HStack(spacing: 10) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    // Track
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(Color(UIColor.separator))
                        .frame(height: 8)
                    
                    // Fill
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [barColor.opacity(0.7), barColor],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: geo.size.width * animatedValue, height: 8)
                }
            }
            .frame(height: 8)
            
            // Score label
            Text("\(Int(score * 100))%")
                .font(.brightCaption)
                .fontWeight(.bold)
                .foregroundStyle(barColor)
                .frame(width: 40, alignment: .trailing)
        }
    }
}

// MARK: - Preview
#Preview {
    Color.gray.opacity(0.3)
        .ignoresSafeArea()
        .sheet(isPresented: .constant(true)) {
            SegmentDetailSheet(
                segment: SegmentScore.sample,
                streetName: "Peachtree St NE"
            )
        }
}
