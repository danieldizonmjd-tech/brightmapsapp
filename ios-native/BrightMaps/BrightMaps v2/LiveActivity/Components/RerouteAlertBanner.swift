import SwiftUI

struct RerouteAlertBanner: View {
    let label: String
    let detail: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color(hex: "#D4A843"))
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.custom("Plus Jakarta Sans", size: 12).weight(.semibold))
                    .foregroundStyle(Color.primary)
                Text(detail)
                    .font(.custom("Plus Jakarta Sans", size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(Color(hex: "#D4A843").opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color(hex: "#D4A843").opacity(0.35), lineWidth: 0.5)
        )
    }
}

#Preview {
    RerouteAlertBanner(label: "AQI rising ahead", detail: "Shadier route available")
        .padding()
}

