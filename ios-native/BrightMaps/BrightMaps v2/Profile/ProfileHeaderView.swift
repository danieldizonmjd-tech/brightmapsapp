import SwiftUI

struct ProfileHeaderView: View {
    let initials: String
    let name: String
    let email: String

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.bmGreen
            VStack(alignment: .leading, spacing: 4) {
                ZStack {
                    Circle()
                        .fill(.white.opacity(0.20))
                        .frame(width: 64, height: 64)
                    Text(initials)
                        .font(.system(size: 22, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                }
                .padding(.bottom, 6)

                Text(name)
                    .font(.system(size: 20, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                if !email.isEmpty {
                    Text(email)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.62))
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity)
    }
}
