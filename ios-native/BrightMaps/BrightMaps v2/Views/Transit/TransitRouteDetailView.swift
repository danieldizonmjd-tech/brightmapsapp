import MapKit
import SwiftUI

struct TransitRouteDetailView: View {
    let route: TransitRoute
    let canStartNavigation: Bool
    let onStartNavigation: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var progress: Double = 0

    var body: some View {
        VStack(spacing: 0) {
            routeMap
                .frame(maxHeight: .infinity)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(route.summaryLabel)
                                .font(.custom("Fraunces", size: 24).weight(.bold))
                                .foregroundStyle(Color.bmText)
                            Text("\(route.totalDurationLabel) · \(route.localArrivalLabel)")
                                .font(.brightCaption.weight(.semibold))
                                .foregroundStyle(Color.bmTextSecond)
                        }
                        Spacer()
                        Button { dismiss() } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 26))
                                .foregroundStyle(Color.bmTextSecond.opacity(0.7))
                        }
                        .buttonStyle(.plain)
                    }

                    Slider(value: $progress)
                        .tint(Color(hex: "#0F6E56"))
                        .accessibilityLabel("Preview route progress")

                    ForEach(route.legs) { leg in
                        LegTimelineRow(
                            leg: leg,
                            showsIntermediateStops: FeatureGate.isEnabled(.transitIntermediateStops)
                        )
                    }

                    Button {
                        onStartNavigation()
                    } label: {
                        Text(canStartNavigation ? "Start Navigation" : "View Route")
                            .font(.brightSubhead.weight(.black))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(Color(hex: "#0F6E56"), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(18)
            }
            .frame(maxHeight: .infinity)
            .background(Color.bmBackground)
        }
        .ignoresSafeArea(edges: .top)
    }

    private var routeMap: some View {
        Map {
            ForEach(route.legs) { leg in
                let coords = leg.coordinates
                if coords.count >= 2 {
                    MapPolyline(coordinates: coords)
                        .stroke(
                            leg.legType == "transit"
                                ? Color(hex: leg.transitDetail?.lineColor ?? "#0F6E56")
                                : Color(hex: "#5A9E87"),
                            style: StrokeStyle(
                                lineWidth: leg.legType == "transit" ? 6 : 4,
                                lineCap: .round,
                                lineJoin: .round,
                                dash: leg.legType == "transit" ? [] : [7, 6]
                            )
                        )
                    if let first = coords.first, let detail = leg.transitDetail {
                        Annotation(detail.departureStopName, coordinate: first) {
                            stopPin(color: Color(hex: detail.lineColor), isMajor: true)
                        }
                    }
                    if let last = coords.last, let detail = leg.transitDetail {
                        Annotation(detail.arrivalStopName, coordinate: last) {
                            stopPin(color: Color(hex: detail.lineColor), isMajor: true)
                        }
                    }
                }
            }
        }
        .mapStyle(.standard(elevation: .flat))
        .overlay(alignment: .topLeading) {
            Text(route.totalDurationLabel)
                .font(.custom("Fraunces", size: 20).italic())
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color(hex: "#1C3A2B").opacity(0.88), in: Capsule())
                .padding(.top, 54)
                .padding(.leading, 16)
        }
    }

    private func stopPin(color: Color, isMajor: Bool) -> some View {
        Circle()
            .fill(color)
            .frame(width: isMajor ? 24 : 12, height: isMajor ? 24 : 12)
            .overlay(Circle().stroke(.white, lineWidth: isMajor ? 3 : 1.5))
            .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
    }
}

#Preview {
    TransitRouteDetailView(
        route: TransitMockData.oneTransfer,
        canStartNavigation: true,
        onStartNavigation: {}
    )
}
