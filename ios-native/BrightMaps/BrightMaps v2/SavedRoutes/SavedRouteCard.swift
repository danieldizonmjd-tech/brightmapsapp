import SwiftUI
import GoogleMaps
import CoreLocation

struct SavedRouteCard: View {
    let route: SavedRoute
    @EnvironmentObject var logStore: TripLogStore
    @State private var refreshedShadePercent: Double?
    @State private var refreshedShadeSource: ShadeSource = .none
    private let shadeAPIClient = ShadeAPIClient()

    private var displayShadePercent: Double {
        refreshedShadePercent ?? route.shadePercent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(route.name)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.bmText)
                    Text("\(route.originName) -> \(route.destinationName)")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(Color.bmTextSecond)
                }
                Spacer()
                Button {
                    withAnimation(.spring(duration: 0.2)) {
                        logStore.toggleFavorite(id: route.id)
                    }
                } label: {
                    Image(systemName: route.isFavorite ? "heart.fill" : "heart")
                        .font(.system(size: 16))
                        .foregroundStyle(route.isFavorite ? Color.bmDanger : Color.bmBorder)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                StatPill(value: route.distanceFormatted, label: "dist")
                StatPill(value: "\(route.estimatedMinutes)m", label: "est")
                StatPill(value: "\(Int(displayShadePercent.rounded()))%", label: refreshedShadeSource.normalized == .none ? "shade" : refreshedShadeSource.displayLabel, accent: true)
                StatPill(value: route.gradeLabel, label: "grade")
            }

            if !route.tags.isEmpty {
                HStack(spacing: 5) {
                    ForEach(route.tags, id: \.self) { tag in
                        Text(tag)
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(Color.bmGreen)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.bmGreenLight)
                            .clipShape(Capsule())
                    }
                }
            }

            Button {
                NotificationCenter.default.post(name: .startSavedRoute, object: route)
            } label: {
                Text("Navigate")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background(Color.bmGreen)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.bmBorder, lineWidth: 0.5))
        .contextMenu {
            Button(role: .destructive) {
                logStore.deleteRoute(id: route.id)
            } label: {
                Label("Delete route", systemImage: "trash")
            }
        }
        .task(id: route.id) {
            await refreshShade()
        }
    }

    private func refreshShade() async {
        guard let path = GMSPath(fromEncodedPath: route.encodedPolyline), path.count() >= 2 else { return }
        var coordinates: [CLLocationCoordinate2D] = []
        for index in UInt(0)..<path.count() {
            coordinates.append(path.coordinate(at: index))
        }
        coordinates = ShadeAPIClient.sampledCoordinates(coordinates, maxPoints: 80)
        guard coordinates.count >= 2 else { return }

        do {
            let response = try await shadeAPIClient.fetchRouteShade(coordinates: coordinates)
            let segments = response.segments
            guard !segments.isEmpty else { return }
            let average = segments.map(\.shadePercent).reduce(0, +) / Double(segments.count)
            let sources = segments.map { $0.shadeSource.normalized }
            let sourceCounts = Dictionary(grouping: sources, by: { $0 }).mapValues(\.count)
            await MainActor.run {
                refreshedShadePercent = average
                refreshedShadeSource = sourceCounts.max(by: { $0.value < $1.value })?.key ?? .none
            }
        } catch {
            // Stored saved-route shade remains the fallback.
        }
    }
}

extension Notification.Name {
    static let startSavedRoute = Notification.Name("brightmaps.startSavedRoute")
}

struct StatPill: View {
    let value: String
    let label: String
    var accent = false

    var body: some View {
        VStack(spacing: 1) {
            Text(value)
                .font(.system(size: 12, weight: .black, design: .rounded))
                .foregroundStyle(accent ? Color.bmGreen : Color.bmText)
                .minimumScaleFactor(0.65)
            Text(label)
                .font(.system(size: 8, weight: .medium, design: .rounded))
                .foregroundStyle(Color.bmTextSecond)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(accent ? Color.bmGreenLight : Color.bmBackground)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}
