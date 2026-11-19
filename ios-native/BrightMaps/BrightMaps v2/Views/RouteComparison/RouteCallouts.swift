import SwiftUI

// MARK: - ShadeHighlightRow
/// Displays shade percentage and longest sun stretch as a highlighted summary row
struct ShadeHighlightRow: View {
    let shadedPercent: Float
    let longestSunStretch: Float?
    
    private var shadeColor: Color {
        switch shadedPercent {
        case 70...100: return .safeGreen
        case 50..<70: return .skyBlue
        case 30..<50: return .brightAmber
        default: return .dangerRed
        }
    }
    
    private var sunStretchWarning: Bool {
        guard let stretch = longestSunStretch else { return false }
        return stretch > 100
    }
    
    var body: some View {
        HStack(spacing: 12) {
            // Shade percentage badge
            HStack(spacing: 6) {
                Image(systemName: "tree.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(shadeColor)
                
                Text("\(Int(shadedPercent))% shaded")
                    .font(.brightCaption)
                    .fontWeight(.semibold)
                    .foregroundStyle(shadeColor)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(shadeColor.opacity(0.12))
            )
            
            // Longest sun stretch (if significant)
            if let stretch = longestSunStretch, stretch > 50 {
                HStack(spacing: 5) {
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(sunStretchWarning ? Color.dangerRed : Color.brightAmber)
                    
                    Text("\(Int(stretch))m in sun")
                        .font(.brightCaption)
                        .foregroundStyle(sunStretchWarning ? .dangerRed : Color.labelSecondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill((sunStretchWarning ? Color.dangerRed : Color.brightAmber).opacity(0.10))
                )
            }
            
            Spacer(minLength: 0)
        }
    }
}

// MARK: - RouteCallouts
/// Displays highlights and warnings as pill badges
struct RouteCallouts: View {
    let highlights: [String]
    let warnings: [String]
    
    var body: some View {
        if !highlights.isEmpty || !warnings.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                // Highlights
                if !highlights.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(highlights, id: \.self) { highlight in
                            CalloutPill(text: highlight, style: .highlight)
                        }
                    }
                }
                
                // Warnings
                if !warnings.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(warnings, id: \.self) { warning in
                            CalloutPill(text: warning, style: .warning)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - CalloutPill
struct CalloutPill: View {
    enum Style {
        case highlight, warning
        
        var backgroundColor: Color {
            switch self {
            case .highlight: return Color.safeGreen.opacity(0.10)
            case .warning: return Color.warningAmber.opacity(0.10)
            }
        }
        
        var foregroundColor: Color {
            switch self {
            case .highlight: return Color.labelSecondary
            case .warning: return Color.warningAmber
            }
        }
    }
    
    let text: String
    let style: Style
    
    var body: some View {
        Text(text)
            .font(.brightMicro)
            .fontWeight(.medium)
            .foregroundStyle(style.foregroundColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(style.backgroundColor)
            )
    }
}

// MARK: - FlowLayout
/// Simple horizontal flow layout that wraps to new lines
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrangeSubviews(proposal: proposal, subviews: subviews)
        return result.size
    }
    
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrangeSubviews(proposal: proposal, subviews: subviews)
        for (index, frame) in result.frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                                   proposal: ProposedViewSize(frame.size))
        }
    }
    
    private func arrangeSubviews(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        let maxWidth = proposal.width ?? .infinity
        var frames: [CGRect] = []
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var totalHeight: CGFloat = 0
        
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            
            if currentX + size.width > maxWidth && currentX > 0 {
                currentX = 0
                currentY += lineHeight + spacing
                lineHeight = 0
            }
            
            frames.append(CGRect(x: currentX, y: currentY, width: size.width, height: size.height))
            lineHeight = max(lineHeight, size.height)
            currentX += size.width + spacing
            totalHeight = currentY + lineHeight
        }
        
        return (CGSize(width: maxWidth, height: totalHeight), frames)
    }
}

// MARK: - Preview
#Preview {
    VStack(spacing: 20) {
        ShadeHighlightRow(
            shadedPercent: 72,
            longestSunStretch: 150
        )
        
        ShadeHighlightRow(
            shadedPercent: 45,
            longestSunStretch: 280
        )
        
        ShadeHighlightRow(
            shadedPercent: 85,
            longestSunStretch: 30
        )
        
        Divider()
        
        RouteCallouts(
            highlights: ["🌳 72% shaded", "🛡️ Safe route", "🌿 Through park"],
            warnings: ["☀️ Full sun for 150m"]
        )
    }
    .padding()
}
