import SwiftUI

struct ComfortProfileFlow: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var appState: AppState
    @State private var viewModel = ComfortProfileViewModel()
    @State private var step = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Spacer(minLength: 10)

            Text(title)
                .font(.custom("Fraunces", size: 30).weight(.semibold))
                .foregroundStyle(Color(hex: "#1C3A2B"))
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 12) {
                cards
            }

            Spacer()

            Button(step == 3 ? "Finish" : "Continue") {
                if step == 3 {
                    Task {
                        await viewModel.save(authToken: appState.sessionToken)
                        dismiss()
                    }
                } else {
                    withAnimation(.spring(response: 0.28)) { step += 1 }
                }
            }
            .font(.custom("Plus Jakarta Sans", size: 16).weight(.bold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Color(hex: "#0F6E56"), in: RoundedRectangle(cornerRadius: 14))
        }
        .padding(22)
        .background(Color(hex: "#F0F5F0").ignoresSafeArea())
        .task { await viewModel.load(authToken: appState.sessionToken) }
    }

    private var title: String {
        switch step {
        case 0: return "How do you feel about heat?"
        case 1: return "Any sensitivities we should know about?"
        case 2: return "Who's walking with you?"
        default: return "What matters most to you?"
        }
    }

    @ViewBuilder
    private var cards: some View {
        switch step {
        case 0:
            ComfortProfileCard(icon: "🌡️", title: "I overheat easily", subtitle: "Shade matters a lot to me", isSelected: viewModel.profile.overheatsEasily) {
                viewModel.profile.overheatsEasily.toggle()
            }
            ComfortProfileCard(icon: "☀️", title: "I'm generally fine", subtitle: "Balanced comfort works for me", isSelected: !viewModel.profile.overheatsEasily) {
                viewModel.profile.overheatsEasily = false
            }
        case 1:
            ComfortProfileCard(icon: "💨", title: "Respiratory sensitivity", subtitle: "Air quality should matter more", isSelected: viewModel.profile.hasRespiratorySensitivity) {
                viewModel.profile.hasRespiratorySensitivity.toggle()
            }
            ComfortProfileCard(icon: "🌸", title: "Pollen allergies", subtitle: "Pollen should shape my route", isSelected: viewModel.profile.hasPollenAllergy) {
                viewModel.profile.hasPollenAllergy.toggle()
            }
        case 2:
            ComfortProfileCard(icon: "🧒", title: "I often walk with children", subtitle: "Safer, calmer paths matter", isSelected: viewModel.profile.walksWithChildren) {
                viewModel.profile.walksWithChildren.toggle()
            }
            ComfortProfileCard(icon: "♿", title: "Accessibility needs", subtitle: "Infrastructure should matter more", isSelected: viewModel.profile.accessibilityNeeds) {
                viewModel.profile.accessibilityNeeds.toggle()
            }
        default:
            ComfortProfileCard(icon: "🔇", title: "I prefer quiet routes", subtitle: "Keep me away from noisier corridors", isSelected: viewModel.profile.prefersQuiet) {
                viewModel.profile.prefersQuiet.toggle()
            }
            ComfortProfileCard(icon: "🌿", title: "I love green spaces", subtitle: "Favor parks and calmer greenery", isSelected: false) {}
        }
    }
}

#Preview {
    ComfortProfileFlow()
        .environmentObject(AppState())
}
