import SwiftUI

struct StandByConditionRow: View {
    let icon: String
    let label: String
    let severity: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(severityColor(severity))
            Text(label)
                .font(.custom("Plus Jakarta Sans", size: 13).weight(.medium))
                .foregroundStyle(.white.opacity(0.82))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }
}

