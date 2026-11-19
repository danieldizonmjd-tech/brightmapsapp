import SwiftUI

struct RestStopIntervalPicker: View {
    let intervals: [Int]
    let selectedInterval: Int
    let onSelect: (Int) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(intervals, id: \.self) { minutes in
                    let selected = selectedInterval == minutes
                    Button {
                        onSelect(minutes)
                    } label: {
                        Text("Every \(minutes) min")
                            .font(.brightCaption.weight(.black))
                            .foregroundStyle(selected ? .white : Color(hex: "#1C3A2B"))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 9)
                            .background(selected ? Color(hex: "#0F6E56") : Color.clear, in: Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(selected ? Color.clear : Color(hex: "#1C3A2B").opacity(0.32), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Every \(minutes) minutes, \(selected ? "selected" : "unselected")")
                }
            }
            .padding(.vertical, 2)
        }
    }
}

#Preview {
    RestStopIntervalPicker(intervals: [20, 30, 45, 60], selectedInterval: 30) { _ in }
        .padding()
}

