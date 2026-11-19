import SwiftUI

// MARK: - PlaceDetailView
struct PlaceDetailView: View {
    @EnvironmentObject var appState: AppState
    var place: Place

    @State private var isSaved = false
    @State private var saveScale: CGFloat = 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Photo area
            ZStack(alignment: .bottomLeading) {
                MeshGradientPlaceholder()
                    .frame(height: 160)

                // Bottom fade
                LinearGradient(
                    colors: [.clear, .black.opacity(0.55)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 80)

                Text(place.name)
                    .font(.brightHeadline)
                    .foregroundStyle(Color.warmIvory)
                    .padding(.horizontal, Spacing.md)
                    .padding(.bottom, 12)
            }
            .frame(height: 160)
            .clipShape(Rectangle())

            // Category + distance
            HStack(spacing: 8) {
                PlaceCategoryIcon(category: place.category, size: 28)

                Text(place.category.capitalized)
                    .font(.brightCaption)
                    .foregroundStyle(Color.labelSecondary)

                Spacer()

                if place.distance > 0 {
                    Label(String(format: "%.1f mi", place.distance), systemImage: "figure.walk")
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                }
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, 12)

            Divider()

            // Rating
            HStack(spacing: 6) {
                HStack(spacing: 3) {
                    ForEach(0..<5, id: \.self) { i in
                        Circle()
                            .fill(Double(i) < place.rating ? Color.brightAmber : Color(UIColor.separator))
                            .frame(width: 8, height: 8)
                    }
                }
                Text(String(format: "%.1f", place.rating))
                    .font(.brightCaption)
                    .foregroundStyle(Color.labelSecondary)
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, 10)

            Divider()

            // Hours
            HStack(spacing: 8) {
                Image(systemName: "clock")
                    .font(.system(size: 13))
                    .foregroundStyle(place.isOpen ? Color.safeGreen : Color.dangerRed)

                Text(place.isOpen ? "Open · \(place.hours)" : "Closed")
                    .font(.brightCaption)
                    .foregroundStyle(place.isOpen ? Color.safeGreen : Color.dangerRed)
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, 10)

            Divider()

            // Address
            HStack(spacing: 8) {
                Image(systemName: "mappin")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.labelSecondary)
                Text(place.address)
                    .font(.brightCaption)
                    .foregroundStyle(Color.labelSecondary)
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, 10)

            Divider()

            // Description
            Text(place.description)
                .font(.brightBody)
                .foregroundStyle(Color.labelSecondary)
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, 12)

            Divider()

            // Action buttons
            HStack(spacing: 12) {
                // Directions
                Button {
                    appState.selectedDestination = place
                    Task {
                        await appState.fetchRoutes(
                            from: appState.cameraPosition.toCoordinate,
                            to: place.coordinate
                        )
                    }
                } label: {
                    Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                        .font(.brightSubhead)
                        .fontWeight(.semibold)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color.forestGreen)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                }

                // Save
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.5)) {
                        saveScale = 1.35
                    }
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7).delay(0.1)) {
                        saveScale = 1.0
                        isSaved.toggle()
                    }
                    if !isSaved { appState.saveDestination(place) }
                } label: {
                    Label(isSaved ? "Saved" : "Save",
                          systemImage: isSaved ? "bookmark.fill" : "bookmark")
                        .font(.brightSubhead)
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.forestGreen)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color.cardBackground)
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                                .strokeBorder(Color.forestGreen, lineWidth: 1.5)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
                        .scaleEffect(saveScale)
                }
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.md)
        }
        .onAppear {
            isSaved = appState.savedPlaces.contains { $0.place.id == place.id }
        }
    }
}

// MARK: - Mesh Gradient Placeholder
private struct MeshGradientPlaceholder: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color(hex: "C8D8B4"),
                    Color(hex: "8BAF6B"),
                    Color(hex: "B8D4E8")
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Organic blobs
            Circle()
                .fill(Color(hex: "1B4332").opacity(0.15))
                .frame(width: 120, height: 120)
                .offset(x: -60, y: -20)
                .blur(radius: 30)

            Circle()
                .fill(Color(hex: "E8A435").opacity(0.12))
                .frame(width: 100, height: 100)
                .offset(x: 80, y: 20)
                .blur(radius: 25)
        }
    }
}

#Preview {
    PlaceDetailView(place: Place.hardcodedPlaces[0])
        .environmentObject(AppState())
        .background(Color.sheetBackground)
}
