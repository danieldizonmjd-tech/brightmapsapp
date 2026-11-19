import SwiftUI

struct BadgeDetailSheet: View {
    let classification: RouteClassification
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.secondary.opacity(0.30))
                .frame(width: 36, height: 4)
                .padding(.top, 12)
                .padding(.bottom, 20)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(spacing: 16) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(classification.badgeColor.opacity(0.14))
                                .frame(width: 56, height: 56)
                            Image(systemName: classification.badgeIcon)
                                .font(.system(size: 25, weight: .semibold))
                                .foregroundStyle(classification.badgeColor)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            Text(classification.displayLabel)
                                .font(.brightHeadline.weight(.bold))
                                .foregroundStyle(Color.labelPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                            if let sublabel = classification.displaySublabel {
                                Text(sublabel)
                                    .font(.brightCaption)
                                    .foregroundStyle(Color.labelSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }

                    Divider()

                    Text(classification.key.plainLanguageExplanation)
                        .font(.brightBody)
                        .foregroundStyle(Color.labelPrimary)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("How we know this")
                            .font(.brightCaption.weight(.bold))
                            .foregroundStyle(Color.labelSecondary)
                            .textCase(.uppercase)
                            .tracking(0.5)

                        Text(classification.key.dataSourceExplanation)
                            .font(.brightCaption)
                            .foregroundStyle(Color.labelSecondary)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14)
                    .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.bmBorder.opacity(0.7), lineWidth: 0.5)
                    )

                    if classification.isTimeSensitive,
                       let time = classification.validForDepartureTime {
                        HStack(spacing: 8) {
                            Image(systemName: "clock.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Color.brightAmber)
                            Text("Based on your \(time.formatted(.dateTime.hour().minute())) departure")
                                .font(.brightCaption)
                                .foregroundStyle(Color.labelSecondary)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 40)
            }
        }
        .background(Color.sheetBackground.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.hidden)
        .presentationCornerRadius(20)
    }
}
