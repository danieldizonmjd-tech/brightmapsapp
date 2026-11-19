#if DEBUG
import SwiftUI

@Observable
final class APIUsageDebugOverlayController {
    static let shared = APIUsageDebugOverlayController()

    var isVisible = false

    private init() {}

    func toggle() {
        isVisible.toggle()
    }
}

struct APIUsageDebugOverlay: View {
    @State private var isExpanded = false
    private let tracker = APIUsageTracker.shared
    private let controller = APIUsageDebugOverlayController.shared

    var body: some View {
        if controller.isVisible {
            VStack(alignment: .trailing, spacing: 0) {
                Button {
                    withAnimation(.spring(response: 0.3)) { isExpanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(tracker.estimatedSessionCost > 0.10 ? Color.red : Color.green)
                            .frame(width: 8, height: 8)
                        Text(String(format: "$%.4f", tracker.estimatedSessionCost))
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.black.opacity(0.75))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                if isExpanded {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("API Usage - This Session")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white.opacity(0.6))
                            .padding(.bottom, 2)

                        ForEach(TrackedAPI.allCases, id: \.self) { api in
                            let count = tracker.callCounts[api] ?? 0
                            if count > 0 {
                                HStack {
                                    Text(api.rawValue)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(api.isFree ? .green : .white)
                                    Spacer()
                                    Text("\(count)x")
                                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                                        .foregroundStyle(.white)
                                }
                            }
                        }

                        Divider().background(Color.white.opacity(0.3))

                        HStack {
                            Text("Est. cost")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.7))
                            Spacer()
                            Text(String(format: "$%.5f", tracker.estimatedSessionCost))
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(tracker.estimatedSessionCost > 0.10 ? .red : .green)
                        }

                        Button("Reset") { tracker.reset() }
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.5))
                            .padding(.top, 4)
                    }
                    .padding(12)
                    .background(Color.black.opacity(0.85))
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .frame(width: 240)
                }
            }
            .padding(.trailing, 12)
            .padding(.top, 60)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .allowsHitTesting(true)
            .animation(.spring(response: 0.3), value: isExpanded)
            .transition(.opacity)
        }
    }
}
#endif
