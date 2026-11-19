import SwiftUI

struct TripLogbookView: View {
    @EnvironmentObject var logStore: TripLogStore
    @State private var selectedEntry: TripLogEntry?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 10, pinnedViews: .sectionHeaders) {
                if logStore.entries.isEmpty {
                    EmptyStateView(
                        icon: "clock.arrow.circlepath",
                        title: "No trips yet",
                        subtitle: "Complete a navigation session to log your first trip."
                    )
                    .padding(.top, 60)
                } else {
                    ForEach(logStore.entriesGroupedByDay, id: \.date) { group in
                        Section {
                            ForEach(group.entries) { entry in
                                TripLogRow(entry: entry)
                                    .padding(.horizontal, 16)
                                    .onTapGesture { selectedEntry = entry }
                            }
                        } header: {
                            SectionPill(label: group.date.formatted(date: .abbreviated, time: .omitted))
                        }
                    }
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .sheet(item: $selectedEntry) { entry in
            TripDetailView(entry: entry)
        }
    }
}

struct TripLogRow: View {
    let entry: TripLogEntry
    @EnvironmentObject var logStore: TripLogStore

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.bmGreenLight)
                    .frame(width: 40, height: 40)
                Image(systemName: transportIcon)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.bmGreen)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.routeName)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.bmText)
                Text("\(entry.distanceFormatted) - \(entry.durationFormatted) - \(entry.startedAt.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.bmTextSecond)
            }
            Spacer()

            VStack(spacing: 1) {
                Text("\(entry.averageComfortScore)")
                    .font(.system(size: 14, weight: .black, design: .rounded))
                    .foregroundStyle(comfortColor)
                Text("comfort")
                    .font(.system(size: 8, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.bmTextSecond)
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.bmBorder)
        }
        .padding(12)
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.bmBorder, lineWidth: 0.5))
        .contextMenu {
            Button(role: .destructive) {
                logStore.deleteEntry(id: entry.id)
            } label: {
                Label("Delete trip", systemImage: "trash")
            }
        }
    }

    private var transportIcon: String {
        switch entry.transportMode {
        case "cycling", "bicycling": return "bicycle"
        case "transit": return "bus.fill"
        default: return "figure.walk"
        }
    }

    private var comfortColor: Color {
        switch entry.averageComfortScore {
        case 75...: return Color.bmGreen
        case 50..<75: return Color.bmGreenMid
        case 35..<50: return Color.bmAmber
        default: return Color.bmDanger
        }
    }
}
