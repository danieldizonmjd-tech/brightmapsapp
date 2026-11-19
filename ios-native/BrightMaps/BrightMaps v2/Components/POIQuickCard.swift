import SwiftUI

// MARK: - POIQuickCard
struct POIQuickCard: View {
    var place: Place
    var onDismiss: () -> Void
    var onNavigate: () -> Void

    @EnvironmentObject private var appState: AppState
    @Environment(\.openURL) private var openURL
    @State private var enrichment: PlaceEnrichment? = nil
    @State private var photoPageIndex: Int = 0
    @State private var isSaved: Bool = false
    @State private var saveScale: CGFloat = 1.0
    @State private var isLiked: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            photoStrip
            contentArea
            Divider().opacity(0.4)
            bottomBar
        }
        .frame(maxWidth: .infinity)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Radius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: ShadowToken.float.color, radius: ShadowToken.float.radius,
                x: ShadowToken.float.x, y: ShadowToken.float.y)
        .task(id: place.placeId) {
            isSaved = appState.savedPlaces.contains { $0.place.id == place.id }
        }
    }

    // MARK: - Photo strip
    @ViewBuilder
    private var photoStrip: some View {
        let refs = effectivePhotoRefs
        ZStack {
            if refs.isEmpty {
                categoryGradientPlaceholder
            } else {
                TabView(selection: $photoPageIndex) {
                    ForEach(refs.indices, id: \.self) { idx in
                        AsyncImage(url: BrightMapsAPI.placesPhotoURL(ref: refs[idx])) { img in
                            img.resizable().scaledToFill()
                        } placeholder: {
                            categoryGradientPlaceholder
                        }
                        .clipped()
                        .tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }

            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(.black.opacity(0.40), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(10)
                }
                Spacer()
                ZStack(alignment: .bottom) {
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.55)],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: 56)
                    if refs.count > 1 {
                        HStack(spacing: 4) {
                            ForEach(refs.indices, id: \.self) { i in
                                Circle()
                                    .fill(i == photoPageIndex ? Color.white : Color.white.opacity(0.45))
                                    .frame(width: 5, height: 5)
                            }
                        }
                        .padding(.bottom, 8)
                    }
                }
            }
        }
        .frame(height: 160)
        .clipped()
    }

    // MARK: - Content area
    private var contentArea: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text(place.name)
                .font(.brightHeadline)
                .foregroundStyle(Color.labelPrimary)

            // "Category · City, State >" subtitle
            Button {
                if let cs = cityState(from: place.address) {
                    appState.searchQuery = cs
                }
            } label: {
                HStack(spacing: 4) {
                    Text(locationSubtitle)
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.labelTertiary)
                }
            }
            .buttonStyle(.plain)

            actionButtonRow
            statsRow
            uniqueFieldView
        }
        .padding(.horizontal, Spacing.md)
        .padding(.top, 12)
        .padding(.bottom, 8)
    }

    // MARK: - 4-button action row (Drive / Call / Website / Order)
    private var actionButtonRow: some View {
        HStack(spacing: Spacing.sm) {
            let driveMins = appState.availableRoutes.first?.durationMinutes
            appleActionButton(
                icon: "arrow.triangle.turn.up.right.circle.fill",
                label: driveMins.map { "\($0) min" } ?? "Go",
                color: Color.accentColor, enabled: true,
                action: onNavigate
            )

            let effPhone = enrichment?.phone ?? place.phone
            let phoneEnabled = !(effPhone ?? "").isEmpty
            appleActionButton(
                icon: "phone.fill", label: "Call",
                color: phoneEnabled ? Color.accentColor : Color.labelTertiary,
                enabled: phoneEnabled,
                action: {
                    if let phone = effPhone {
                        let cleaned = phone.filter { $0.isNumber || $0 == "+" }
                        if let url = URL(string: "tel://\(cleaned)") { openURL(url) }
                    }
                }
            )

            let effWeb = enrichment?.website ?? place.website
            let webEnabled = !(effWeb ?? "").isEmpty
            appleActionButton(
                icon: "globe", label: "Website",
                color: webEnabled ? Color.accentColor : Color.labelTertiary,
                enabled: webEnabled,
                action: {
                    if let s = effWeb, let url = URL(string: s) { openURL(url) }
                }
            )

            let isFood = place.category.lowercased().contains("restaurant")
                || place.category.lowercased().contains("food")
                || place.category.lowercased().contains("meal")
                || place.category.lowercased().contains("cafe")
                || place.category.lowercased().contains("bakery")
                || place.category.lowercased().contains("coffee")
            appleActionButton(
                icon: "bag.fill", label: "Order",
                color: isFood ? Color.accentColor : Color.labelTertiary,
                enabled: isFood,
                action: {
                    let q = "order food \(place.name)"
                        .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                    if let url = URL(string: "https://www.google.com/search?q=\(q)") { openURL(url) }
                }
            )
        }
    }

    @ViewBuilder
    private func appleActionButton(
        icon: String, label: String, color: Color,
        enabled: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: enabled ? action : {}) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                Text(label)
                    .font(.brightMicro)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(enabled ? color : Color.labelTertiary)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(Color.cardBackground,
                        in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .strokeBorder((enabled ? color : Color.labelTertiary).opacity(0.18), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1.0 : 0.5)
    }

    // MARK: - Stats row (Hours | Ratings | Accepts | Distance)
    private var statsRow: some View {
        let rc = enrichment?.reviewCount ?? place.reviewCount ?? 0
        return HStack(spacing: 0) {
            statCell(label: "Hours") {
                if let isOpen = place.isOpen {
                    Text(isOpen ? "Open" : "Closed")
                        .font(.brightCaption.weight(.semibold))
                        .foregroundStyle(isOpen ? Color.safeGreen : Color.dangerRed)
                } else {
                    Text("Hours unavailable")
                        .font(.brightCaption.weight(.semibold))
                        .foregroundStyle(Color.labelTertiary)
                }
            }
            statDivider
            statCell(label: "Ratings") {
                HStack(spacing: 3) {
                    Image(systemName: "hand.thumbsup.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.accentColor)
                    Text(rc > 0 ? "\(rc)" : "No ratings")
                        .font(.brightCaption.weight(.semibold))
                        .foregroundStyle(Color.labelPrimary)
                }
            }
            statDivider
            statCell(label: "Accepts") {
                Image(systemName: "creditcard.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.labelPrimary)
            }
            statDivider
            statCell(label: "Distance") {
                HStack(spacing: 3) {
                    Image(systemName: "location.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.accentColor)
                    Text(place.distance > 0 ? String(format: "%.1f mi", place.distance) : "Nearby")
                        .font(.brightCaption.weight(.semibold))
                        .foregroundStyle(Color.labelPrimary)
                }
            }
        }
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
    }

    private var statDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.12))
            .frame(width: 1, height: 24)
    }

    @ViewBuilder
    private func statCell<C: View>(label: String, @ViewBuilder content: () -> C) -> some View {
        VStack(spacing: 3) {
            content()
            Text(label)
                .font(.brightMicro)
                .foregroundStyle(Color.labelTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    // MARK: - Bottom bar ([+Add] [★Save] [👍Like] [···More])
    private var bottomBar: some View {
        HStack(spacing: 0) {
            bottomBarBtn(icon: "plus", label: "Add") {}

            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.5)) { saveScale = 1.3 }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7).delay(0.1)) { saveScale = 1.0 }
                isSaved.toggle()
                if isSaved { appState.saveDestination(place) }
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: isSaved ? "star.fill" : "star")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(isSaved ? Color.accentColor : Color.labelSecondary)
                        .scaleEffect(saveScale)
                    Text("Save")
                        .font(.brightMicro)
                        .foregroundStyle(isSaved ? Color.accentColor : Color.labelSecondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 44)
            }
            .buttonStyle(.plain)

            bottomBarBtn(icon: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup", label: "Like") {
                isLiked.toggle()
            }

            ShareLink(item: "\(place.name)\n\(place.address)") {
                VStack(spacing: 3) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.labelSecondary)
                    Text("More")
                        .font(.brightMicro)
                        .foregroundStyle(Color.labelSecondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 44)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private func bottomBarBtn(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.labelSecondary)
                Text(label)
                    .font(.brightMicro)
                    .foregroundStyle(Color.labelSecondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 44)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Category-specific unique field
    @ViewBuilder
    private var uniqueFieldView: some View {
        let cat  = place.category.lowercased()
        let eff  = enrichment
        if cat.contains("gas") || cat.contains("fuel") || cat.contains("petrol") {
            HStack(spacing: 4) {
                Image(systemName: "fuelpump.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Color(red: 0.95, green: 0.62, blue: 0.08))
                Text(!place.description.isEmpty ? place.description : "See current prices")
                    .font(.brightCaption)
                    .foregroundStyle(Color.labelSecondary)
            }
        } else if cat.contains("restaurant") || cat.contains("food") || cat.contains("meal") ||
                  cat.contains("cafe") || cat.contains("coffee") || cat.contains("bakery") {
            let lvl = eff?.priceLevel ?? place.priceLevel
            HStack(spacing: 5) {
                if let l = lvl, l > 0 {
                    Text(String(repeating: "$", count: min(l, 4)))
                        .font(.brightCaption.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                }
                if !place.description.isEmpty {
                    Text(place.description)
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                }
            }
        } else if cat.contains("hotel") || cat.contains("lodging") || cat.contains("motel") || cat.contains("inn") {
            HStack(spacing: 3) {
                ForEach(0..<min(5, Int(place.rating.rounded(.down))), id: \.self) { _ in
                    Image(systemName: "star.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.yellow)
                }
                if let rc = eff?.reviewCount ?? place.reviewCount, rc > 0 {
                    Text("(\(rc))")
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                }
            }
        } else if cat.contains("hospital") || cat.contains("urgent_care") ||
                  cat.contains("pharmacy") || cat.contains("clinic") {
            let is24h = place.hours.lowercased().contains("24") || place.hours.lowercased().contains("always open")
            if is24h {
                HStack(spacing: 4) {
                    Image(systemName: "clock.badge.checkmark.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.safeGreen)
                    Text("Open 24 Hours")
                        .font(.brightCaption.weight(.semibold))
                        .foregroundStyle(Color.safeGreen)
                }
            }
        } else if cat.contains("park") || cat.contains("natural") {
            if !place.description.isEmpty {
                Text(place.description.components(separatedBy: ". ").first ?? place.description)
                    .font(.brightCaption)
                    .foregroundStyle(Color.labelSecondary)
            }
        } else if cat.contains("subway") || cat.contains("bus_station") || cat.contains("bus_stop") ||
                  cat.contains("train_station") || cat.contains("transit") {
            HStack(spacing: 4) {
                Image(systemName: "tram.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(Color(red: 0.38, green: 0.45, blue: 0.97))
                Text("Check schedules")
                    .font(.brightCaption)
                    .foregroundStyle(Color.labelSecondary)
            }
        } else if !place.description.isEmpty {
            Text(place.description.components(separatedBy: ". ").first ?? place.description)
                .font(.brightCaption)
                .foregroundStyle(Color.labelSecondary)
        }
    }

    // MARK: - Gradient placeholder
    @ViewBuilder
    private var categoryGradientPlaceholder: some View {
        let catColor = PlaceCategoryIcon.color(for: place.category)
        ZStack {
            LinearGradient(
                colors: [catColor.opacity(0.85), catColor.opacity(0.45)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            Image(systemName: PlaceCategoryIcon.symbol(for: place.category))
                .font(.system(size: 48, weight: .ultraLight))
                .foregroundStyle(.white.opacity(0.3))
        }
    }

    // MARK: - Helpers
    private var effectivePhotoRefs: [String] {
        if let fromEnrichment = enrichment?.photoReferences, !fromEnrichment.isEmpty {
            return fromEnrichment
        }
        return place.photoReferences ?? []
    }

    private var locationSubtitle: String {
        let cat = place.category.replacingOccurrences(of: "_", with: " ").capitalized
        if let cs = cityState(from: place.address) {
            return "\(cat) · \(cs)"
        }
        return cat
    }

    private func cityState(from address: String) -> String? {
        let parts = address.components(separatedBy: ", ")
        guard parts.count >= 3 else { return nil }
        let city = parts[parts.count - 2]
        let stateZip = parts[parts.count - 1]
        let state = stateZip.components(separatedBy: " ").first ?? stateZip
        return "\(city), \(state)"
    }
}
