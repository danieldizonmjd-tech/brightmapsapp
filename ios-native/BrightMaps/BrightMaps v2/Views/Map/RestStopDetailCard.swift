import MapKit
import SwiftUI

struct RestStopDetailCard: View {
    let stop: RestStopRouteStop
    let onRemove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "toilet")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color(hex: "#0F6E56"))
                    .frame(width: 28, height: 28)
                    .background(Color(hex: "#0F6E56").opacity(0.10), in: Circle())

                VStack(alignment: .leading, spacing: 3) {
                    Text(stop.name)
                        .font(.custom("Fraunces", size: 18).weight(.medium))
                        .foregroundStyle(Color(hex: "#1C3A2B"))
                    Text(stop.placeTypeLabel)
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                }

                Spacer()

                Text(stop.targetElapsedLabel)
                    .font(.brightCaption)
                    .foregroundStyle(Color.labelSecondary)
                    .multilineTextAlignment(.trailing)
            }

            VStack(alignment: .leading, spacing: 8) {
                attributeRow(stop.walkingDetourLabel)
                if let openingHoursLabel = stop.openingHoursLabel {
                    attributeRow(openingHoursLabel)
                }
                if let feeLabel = stop.feeLabel {
                    attributeRow(feeLabel)
                }
                if let accessibilityLabel = stop.accessibilityLabel {
                    attributeRow(accessibilityLabel)
                }
            }

            Divider()

            HStack(spacing: 12) {
                Button(action: onRemove) {
                    Text("Remove this stop")
                        .font(.brightCaption.weight(.black))
                        .foregroundStyle(Color(hex: "#BA7517"))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)

                Spacer()

                Button {
                    openInAppleMaps()
                } label: {
                    Text("Get directions here")
                        .font(.brightCaption.weight(.black))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(Color(hex: "#0F6E56"), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(18)
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.10), radius: 14, y: 6)
        .padding(.horizontal, 16)
    }

    private func attributeRow(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark")
                .font(.system(size: 12, weight: .black))
                .foregroundStyle(Color(hex: "#0F6E56"))
            Text(text)
                .font(.brightLabel)
                .foregroundStyle(Color.labelPrimary)
        }
    }

    private func openInAppleMaps() {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: stop.coordinate))
        item.name = stop.name
        item.openInMaps(launchOptions: [
            MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking
        ])
    }
}

#Preview {
    RestStopDetailCard(stop: .preview, onRemove: {})
        .background(Color.sheetBackground)
}
