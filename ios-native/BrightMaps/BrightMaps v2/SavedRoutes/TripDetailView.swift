import SwiftUI
import GoogleMaps

struct TripDetailView: View {
    let entry: TripLogEntry
    @EnvironmentObject var logStore: TripLogStore
    @Environment(\.dismiss) private var dismiss
    @State private var notes = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    TripMapPreview(encodedPolyline: entry.encodedPolyline)
                        .frame(height: 200)

                    VStack(alignment: .leading, spacing: 20) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.routeName)
                                .font(.system(size: 22, weight: .black, design: .rounded))
                                .foregroundStyle(Color.bmText)
                            Text(entry.startedAt.formatted(date: .complete, time: .shortened))
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundStyle(Color.bmTextSecond)
                        }

                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                            DetailStatCell(value: entry.distanceFormatted, label: "Distance")
                            DetailStatCell(value: entry.durationFormatted, label: "Duration")
                            DetailStatCell(value: "\(Int(entry.averageShadePercent.rounded()))%", label: "Avg shade", accent: true)
                            DetailStatCell(value: "\(entry.averageComfortScore)", label: "Comfort")
                            DetailStatCell(value: "\(entry.caloriesBurned) cal", label: "Calories")
                            DetailStatCell(value: String(format: "%.1f mph", entry.averageSpeedMPH), label: "Avg speed")
                        }

                        Divider().overlay(Color.bmBorder)

                        VStack(spacing: 0) {
                            TripDetailRow(label: "Peak grade", value: String(format: "%.1f%%", entry.peakGradePercent))
                            TripDetailRow(label: "Weather", value: entry.weatherSummary)
                            TripDetailRow(label: "Mode", value: entry.transportMode.capitalized)
                            TripDetailRow(label: "Origin", value: entry.originName)
                            if !entry.dominantShadeSource.isEmpty {
                                TripDetailRow(
                                    label: "Shade source",
                                    value: ShadeSource(rawValue: entry.dominantShadeSource)?.displayLabel ?? entry.dominantShadeSource
                                )
                            }
                            if entry.shadeDataConfidence < 0.55 {
                                TripDetailRow(label: "Data quality", value: "Estimated")
                            }
                            TripDetailRow(label: "Destination", value: entry.destinationName, isLast: true)
                        }
                        .background(Color.cardBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.bmBorder, lineWidth: 0.5))

                        VStack(alignment: .leading, spacing: 8) {
                            Text("Notes")
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundStyle(Color.bmText)
                            TextEditor(text: $notes)
                                .font(.system(size: 13, weight: .regular, design: .rounded))
                                .foregroundStyle(Color.bmText)
                                .frame(minHeight: 80)
                                .padding(10)
                                .background(Color.cardBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.bmBorder, lineWidth: 0.5))
                                .onChange(of: notes) { _, newValue in
                                    logStore.updateNotes(id: entry.id, notes: newValue)
                                }
                        }
                    }
                    .padding(20)
                }
            }
            .background(Color.bmBackground)
            .onAppear { notes = entry.notes }
            .navigationTitle("Trip detail")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.bmGreen, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
        }
    }
}

struct TripMapPreview: UIViewRepresentable {
    let encodedPolyline: String

    func makeUIView(context: Context) -> GMSMapView {
        let options = GMSMapViewOptions()
        let mapView = GMSMapView(options: options)
        mapView.isUserInteractionEnabled = false

        guard let path = GMSPath(fromEncodedPath: encodedPolyline), path.count() > 0 else {
            return mapView
        }

        let polyline = GMSPolyline(path: path)
        polyline.strokeColor = UIColor(hex: "#1A6E3A")
        polyline.strokeWidth = 4
        polyline.map = mapView

        let first = path.coordinate(at: 0)
        var bounds = GMSCoordinateBounds(coordinate: first, coordinate: first)
        for index in UInt(1)..<path.count() {
            bounds = bounds.includingCoordinate(path.coordinate(at: index))
        }
        mapView.moveCamera(GMSCameraUpdate.fit(bounds, withPadding: 30))
        return mapView
    }

    func updateUIView(_ uiView: GMSMapView, context: Context) {}
}

struct DetailStatCell: View {
    let value: String
    let label: String
    var accent = false

    var body: some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 16, weight: .black, design: .rounded))
                .foregroundStyle(accent ? Color.bmGreen : Color.bmText)
                .minimumScaleFactor(0.70)
            Text(label)
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .foregroundStyle(Color.bmTextSecond)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(accent ? Color.bmGreenLight : Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.bmBorder, lineWidth: 0.5))
    }
}

struct TripDetailRow: View {
    let label: String
    let value: String
    var isLast = false

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(Color.bmTextSecond)
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.bmText)
                .multilineTextAlignment(.trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .overlay(alignment: .bottom) {
            if !isLast {
                Rectangle().fill(Color.bmBorder).frame(height: 0.5)
            }
        }
    }
}
