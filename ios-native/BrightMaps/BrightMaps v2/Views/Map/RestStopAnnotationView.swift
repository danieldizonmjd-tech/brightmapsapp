import SwiftUI

struct RestStopAnnotationView: View {
    var body: some View {
        ZStack {
            Circle()
                .fill(.white)
                .frame(width: 28, height: 28)
                .overlay(Circle().stroke(Color(hex: "#0F6E56"), lineWidth: 2))
                .shadow(color: .black.opacity(0.16), radius: 6, y: 3)
            Image(systemName: "toilet")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color(hex: "#0F6E56"))
        }
    }
}

#Preview {
    RestStopAnnotationView()
        .padding()
        .background(Color(hex: "#F0F5F0"))
}

