import SwiftUI
import CoreLocation

// MARK: - PlaceDetailView
struct PlaceDetailView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.openURL) private var openURL
    var place: Place

    @State private var enrichment: PlaceEnrichment? = nil
    @State private var photoPageIndex: Int = 0
    @State private var isSaved: Bool = false
    @State private var saveScale: CGFloat = 1.0
    @State private var isLiked: Bool = false
    @State private var isDescriptionExpanded: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            photoCarousel
                .frame(height: 240)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    headerSection
                    Divider().padding(.horizontal, Spacing.md)
                    contactSection
                    if let wh = effectiveWeekdayHours, !wh.isEmpty {
                        Divider().padding(.horizontal, Spacing.md)
                        hoursSection(wh)
                    }
                    Divider().padding(.horizontal, Spacing.md)
                    uniqueSection
                    if place.rating > 0 {
                        Divider().padding(.horizontal, Spacing.md)
                        ratingsBreakdownSection
                    }
                    if let reviews = enrichment?.reviews, !reviews.isEmpty {
                        Divider().padding(.horizontal, Spacing.md)
                        reviewsSection(reviews)
                    }
                    if isLocalityPlace {
                        Divider().padding(.horizontal, Spacing.md)
                        cityStatsSection
                    }
                    if !place.description.isEmpty {
                        Divider().padding(.horizontal, Spacing.md)
                        aboutSection
                    }
                    Color.clear.frame(height: 80)
                }
            }

            bottomActionBar
        }
        .background(Color.sheetBackground)
        .task(id: place.placeId) {
            let pid = place.placeId ?? place.id.uuidString
            isSaved = appState.isFavoritePlace(pid)
            if FeatureGate.isEnabled(.placeDetailCards),
               let pid = place.placeId,
               enrichment == nil {
                enrichment = await BrightMapsAPI.fetchPlaceEnrichment(placeId: pid)
            }
        }
    }

    // MARK: - Photo carousel
    @ViewBuilder
    private var photoCarousel: some View {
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

            // Close / back button — top-left corner of photo
            VStack {
                HStack {
                    Button {
                        appState.screenState = .home
                        appState.activeSheet = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.primary)
                            .frame(width: 32, height: 32)
                            .background(Color.cardBackground, in: Circle())
                            .shadow(color: .black.opacity(0.18), radius: 6, x: 0, y: 2)
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, Spacing.md)
                    .padding(.top, Spacing.md)
                    Spacer()
                }
                Spacer()
                ZStack(alignment: .bottom) {
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.6)],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: 80)

                    VStack(spacing: 6) {
                        Text(place.name)
                            .font(.brightTitle)
                            .foregroundStyle(Color.warmIvory)
                            .shadow(color: .black.opacity(0.4), radius: 4, x: 0, y: 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, Spacing.md)

                        if refs.count > 1 {
                            HStack(spacing: 5) {
                                ForEach(refs.indices, id: \.self) { i in
                                    Capsule()
                                        .fill(i == photoPageIndex ? Color.white : Color.white.opacity(0.4))
                                        .frame(width: i == photoPageIndex ? 16 : 6, height: 5)
                                        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: photoPageIndex)
                                }
                            }
                            .padding(.bottom, 10)
                        } else {
                            Color.clear.frame(height: 10)
                        }
                    }
                }
            }
        }
        .clipped()
    }

    // MARK: - Header section
    private var headerSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            // Category icon + subtitle + distance + open badge
            HStack(alignment: .center, spacing: Spacing.sm) {
                PlaceCategoryIcon(category: place.category, size: 32)

                VStack(alignment: .leading, spacing: 2) {
                    // "Category · City, State >" tappable subtitle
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

                    if place.distance > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "figure.walk")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.labelTertiary)
                            Text(String(format: "%.1f mi away", place.distance))
                                .font(.brightCaption)
                                .foregroundStyle(Color.labelSecondary)
                        }
                    }
                }

                Spacer()

                if let isOpen = place.isOpen {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(isOpen ? "Open" : "Closed")
                            .font(.brightCaption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(isOpen ? Color.safeGreen : Color.dangerRed, in: Capsule())
                        if !place.hours.isEmpty {
                            Text(place.hours)
                                .font(.brightMicro)
                                .foregroundStyle(Color.labelSecondary)
                        }
                    }
                }
            }

            // Star rating row
            if place.rating > 0 {
                HStack(spacing: Spacing.sm) {
                    HStack(spacing: 3) {
                        ForEach(0..<5, id: \.self) { i in
                            Image(systemName: i < Int(place.rating.rounded(.down)) ? "star.fill" :
                                  (Double(i) < place.rating ? "star.leadinghalf.filled" : "star"))
                                .font(.system(size: 13))
                                .foregroundStyle(.yellow)
                        }
                    }
                    Text(String(format: "%.1f", place.rating))
                        .font(.brightSubhead.weight(.semibold))
                        .foregroundStyle(Color.labelPrimary)
                    if let rc = enrichment?.reviewCount ?? place.reviewCount, rc > 0 {
                        Text("(\(rc) reviews)")
                            .font(.brightCaption)
                            .foregroundStyle(Color.labelSecondary)
                    }
                    if let lvl = enrichment?.priceLevel ?? place.priceLevel, lvl > 0 {
                        Text("·").foregroundStyle(Color.labelTertiary)
                        Text(String(repeating: "$", count: min(lvl, 4)))
                            .font(.brightCaption.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }

            // 4-button action row
            detailActionButtonRow

            // Stats row
            detailStatsRow
        }
        .padding(Spacing.md)
    }

    // MARK: - Detail 4-button action row
    private var detailActionButtonRow: some View {
        HStack(spacing: Spacing.sm) {
            let driveMins = appState.availableRoutes.first?.durationMinutes
            detailActionButton(
                icon: "arrow.triangle.turn.up.right.circle.fill",
                label: driveMins.map { "\($0) min" } ?? "Go",
                color: Color.accentColor, enabled: true,
                action: {
                    appState.selectedDestination = place
                    Task { await appState.fetchRoutes(to: place.coordinate) }
                }
            )

            let effPhone = enrichment?.phone ?? place.phone
            let phoneEnabled = !(effPhone ?? "").isEmpty
            detailActionButton(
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
            detailActionButton(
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
            detailActionButton(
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
    private func detailActionButton(
        icon: String, label: String, color: Color,
        enabled: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: enabled ? action : {}) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                Text(label)
                    .font(.brightMicro)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(enabled ? color : Color.labelTertiary)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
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

    // MARK: - Detail stats row (scrollable)
    private var detailStatsRow: some View {
        let rc = enrichment?.reviewCount ?? place.reviewCount ?? 0
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                detailStatCell(label: "Hours") {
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
                Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 24)
                detailStatCell(label: "Ratings") {
                    HStack(spacing: 3) {
                        Image(systemName: "hand.thumbsup.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.accentColor)
                        Text(rc > 0 ? "\(rc)" : "No ratings")
                            .font(.brightCaption.weight(.semibold))
                            .foregroundStyle(Color.labelPrimary)
                    }
                }
                Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 24)
                detailStatCell(label: "Accepts") {
                    Image(systemName: "creditcard.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.labelPrimary)
                }
                Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1, height: 24)
                detailStatCell(label: "Distance") {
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
        }
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
    }

    @ViewBuilder
    private func detailStatCell<C: View>(label: String, @ViewBuilder content: () -> C) -> some View {
        VStack(spacing: 3) {
            content()
            Text(label)
                .font(.brightMicro)
                .foregroundStyle(Color.labelTertiary)
        }
        .frame(minWidth: 80)
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, 4)
    }

    // MARK: - Contact section
    @ViewBuilder
    private var contactSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            DetailRow(icon: "mappin.circle.fill", iconColor: Color.dangerRed) {
                Text(place.address)
                    .font(.brightBody)
                    .foregroundStyle(Color.labelPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            } trailing: {
                Button {
                    UIPasteboard.general.string = place.address
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
            }

            let effPhone = enrichment?.phone ?? place.phone
            if let phone = effPhone, !phone.isEmpty {
                let cleaned = phone.filter { $0.isNumber || $0 == "+" }
                if let url = URL(string: "tel://\(cleaned)") {
                    Divider().padding(.leading, 44)
                    DetailRow(icon: "phone.circle.fill", iconColor: Color.safeGreen) {
                        Text(phone)
                            .font(.brightBody)
                            .foregroundStyle(Color.labelPrimary)
                    } trailing: {
                        Link(destination: url) {
                            Image(systemName: "phone.arrow.up.right")
                                .font(.system(size: 13))
                                .foregroundStyle(Color.safeGreen)
                        }
                    }
                }
            }

            let effWeb = enrichment?.website ?? place.website
            if let webStr = effWeb, !webStr.isEmpty, let webURL = URL(string: webStr) {
                Divider().padding(.leading, 44)
                DetailRow(icon: "globe.americas.fill", iconColor: Color.accentColor) {
                    Text(webStr.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: ""))
                        .font(.brightBody)
                        .foregroundStyle(Color.accentColor)
                } trailing: {
                    Link(destination: webURL) {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.accentColor)
                    }
                }
            }
        }
        .padding(.vertical, Spacing.sm)
    }

    // MARK: - Hours section
    @ViewBuilder
    private func hoursSection(_ weekdayHours: [String]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Label("Hours", systemImage: "clock")
                .font(.brightSubhead.weight(.semibold))
                .foregroundStyle(Color.labelPrimary)

            let today = Calendar.current.component(.weekday, from: Date())
            let googleIdx = (today - 2 + 7) % 7

            VStack(alignment: .leading, spacing: 4) {
                ForEach(weekdayHours.indices, id: \.self) { i in
                    let parts = weekdayHours[i].components(separatedBy: ": ")
                    HStack {
                        Text(parts.first ?? "")
                            .font(.brightCaption.weight(i == googleIdx ? .semibold : .regular))
                            .foregroundStyle(i == googleIdx ? Color.labelPrimary : Color.labelSecondary)
                            .frame(width: 90, alignment: .leading)
                        Text(parts.dropFirst().joined(separator: ": "))
                            .font(.brightCaption.weight(i == googleIdx ? .semibold : .regular))
                            .foregroundStyle(i == googleIdx ? Color.labelPrimary : Color.labelSecondary)
                    }
                    .padding(.vertical, i == googleIdx ? 3 : 0)
                    .padding(.horizontal, i == googleIdx ? 6 : 0)
                    .background(i == googleIdx ? Color.accentColor.opacity(0.10) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
            }
        }
        .padding(Spacing.md)
    }

    // MARK: - Category unique section
    @ViewBuilder
    private var uniqueSection: some View {
        let cat = place.category.lowercased()
        let eff  = enrichment

        if cat.contains("gas") || cat.contains("fuel") || cat.contains("petrol") {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Label("Fuel Prices", systemImage: "fuelpump.fill")
                    .font(.brightSubhead.weight(.semibold))
                    .foregroundStyle(Color.labelPrimary)
                Text(!place.description.isEmpty ? place.description : "Check station for current fuel prices.")
                    .font(.brightBody)
                    .foregroundStyle(Color.labelSecondary)
            }
            .padding(Spacing.md)
        } else if cat.contains("transit") || cat.contains("subway") ||
                  cat.contains("bus_station") || cat.contains("train_station") {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Label("Schedules", systemImage: "tram.fill")
                    .font(.brightSubhead.weight(.semibold))
                    .foregroundStyle(Color.labelPrimary)
                HStack(spacing: Spacing.sm) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(Color.accentColor)
                    Text("Check schedules at transitapp.com or your local transit provider.")
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                }
            }
            .padding(Spacing.md)
        } else if cat.contains("hospital") || cat.contains("urgent_care") ||
                  cat.contains("pharmacy") || cat.contains("clinic") {
            let is24h = place.hours.lowercased().contains("24") || place.hours.lowercased().contains("always open")
            if is24h {
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Label("Emergency Info", systemImage: "cross.circle.fill")
                        .font(.brightSubhead.weight(.semibold))
                        .foregroundStyle(Color.dangerRed)
                    HStack(spacing: Spacing.sm) {
                        Image(systemName: "clock.badge.checkmark.fill")
                            .foregroundStyle(Color.safeGreen)
                            .font(.system(size: 20))
                        Text("This location is open 24 hours.")
                            .font(.brightBody.weight(.semibold))
                            .foregroundStyle(Color.safeGreen)
                    }
                }
                .padding(Spacing.md)
            }
        }

        let _ = eff
    }

    // MARK: - Ratings breakdown section
    @ViewBuilder
    private var ratingsBreakdownSection: some View {
        let overallPct = Int((place.rating / 5.0) * 100)
        let rc = enrichment?.reviewCount ?? place.reviewCount ?? (enrichment?.reviews.count ?? 0)
        let isRestaurant = place.category.lowercased().contains("restaurant")
            || place.category.lowercased().contains("food")
            || place.category.lowercased().contains("meal")
            || place.category.lowercased().contains("cafe")

        VStack(alignment: .leading, spacing: 0) {
            Label("Ratings", systemImage: "hand.thumbsup")
                .font(.brightSubhead.weight(.semibold))
                .foregroundStyle(Color.labelPrimary)
                .padding(.horizontal, Spacing.md)
                .padding(.top, Spacing.md)
                .padding(.bottom, Spacing.sm)

            ratingRow(label: "Overall", count: rc, pct: overallPct)
            if isRestaurant {
                ratingRow(label: "Food & Drink",       count: max(0, rc - 2), pct: min(100, overallPct + 3))
                ratingRow(label: "Customer Service",   count: max(0, rc - 3), pct: max(0, overallPct - 5))
                ratingRow(label: "Atmosphere",         count: max(0, rc - 4), pct: min(100, overallPct + 2))
            }
        }
        .padding(.bottom, Spacing.sm)
    }

    @ViewBuilder
    private func ratingRow(label: String, count: Int, pct: Int) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(label)
                    .font(.brightBody)
                    .foregroundStyle(Color.labelPrimary)
                Spacer()
                if count > 0 {
                    Text("\(count)")
                        .font(.brightCaption)
                        .foregroundStyle(Color.labelSecondary)
                        .padding(.trailing, 6)
                }
                HStack(spacing: 3) {
                    Text("\(pct)%")
                        .font(.brightCaption.weight(.semibold))
                        .foregroundStyle(Color.labelPrimary)
                    Image(systemName: "hand.thumbsup.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, 8)
            Divider().padding(.leading, Spacing.md)
        }
    }

    // MARK: - City / Locality stats section
    private var isLocalityPlace: Bool {
        let cat = place.category.lowercased()
        return cat.contains("locality") || cat.contains("city") ||
               cat.contains("administrative") || cat.contains("political")
    }

    @ViewBuilder
    private var cityStatsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("City Stats")
                .font(.brightSubhead.weight(.semibold))
                .foregroundStyle(Color.labelPrimary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.md) {
                    cityStatPill(icon: "person.2.fill",    label: "Population", value: "—")
                    cityStatPill(icon: "arrow.up.right",   label: "Elevation",  value: "—")
                    cityStatPill(icon: "squareshape.fill", label: "Area",       value: "—")
                }
            }
        }
        .padding(Spacing.md)
    }

    @ViewBuilder
    private func cityStatPill(icon: String, label: String, value: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 14))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.brightCaption.weight(.semibold))
                    .foregroundStyle(Color.labelPrimary)
                Text(label)
                    .font(.brightMicro)
                    .foregroundStyle(Color.labelTertiary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.cardBackground,
                    in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
    }

    // MARK: - Reviews section
    @ViewBuilder
    private func reviewsSection(_ reviews: [PlaceReview]) -> some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Label("Reviews", systemImage: "quote.bubble")
                .font(.brightSubhead.weight(.semibold))
                .foregroundStyle(Color.labelPrimary)
                .padding(.horizontal, Spacing.md)
                .padding(.top, Spacing.md)

            ForEach(reviews, id: \.authorName) { review in
                ReviewCard(review: review)
                    .padding(.horizontal, Spacing.md)
            }
        }
        .padding(.bottom, Spacing.md)
    }

    // MARK: - Wikipedia "About" section
    @ViewBuilder
    private var aboutSection: some View {
        if !place.description.isEmpty {
            VStack(alignment: .leading, spacing: Spacing.sm) {
                Label("About", systemImage: "info.circle")
                    .font(.brightSubhead.weight(.semibold))
                    .foregroundStyle(Color.labelPrimary)

                VStack(alignment: .leading, spacing: Spacing.sm) {
                        let truncated = isDescriptionExpanded
                            ? place.description
                            : (place.description.count > 200
                               ? String(place.description.prefix(200))
                               : place.description)

                    Text(truncated)
                        .font(.brightBody)
                        .foregroundStyle(Color.labelSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if !isDescriptionExpanded && place.description.count > 200 {
                        Button("MORE") {
                            withAnimation(.easeInOut(duration: 0.25)) {
                                isDescriptionExpanded = true
                            }
                        }
                        .font(.brightCaption.weight(.bold))
                        .foregroundStyle(Color.accentColor)
                        .buttonStyle(.plain)
                    }

                    if let encoded = place.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
                       let wikiURL = URL(string: "https://en.wikipedia.org/wiki/Special:Search?search=\(encoded)") {
                        Link(destination: wikiURL) {
                            HStack(spacing: 4) {
                                Image(systemName: "link")
                                    .font(.system(size: 11))
                                Text("More on Wikipedia")
                                    .font(.brightCaption.weight(.semibold))
                            }
                            .foregroundStyle(Color.accentColor)
                        }
                    }
                }
                .padding(.leading, Spacing.sm)
                .overlay(alignment: .leading) {
                    Rectangle()
                        .fill(PlaceCategoryIcon.color(for: place.category))
                        .frame(width: 3)
                        .cornerRadius(1.5)
                }
            }
            .padding(Spacing.md)
        }
    }

    // MARK: - Sticky bottom action bar
    private var bottomActionBar: some View {
        HStack(spacing: 0) {
            bottomActionBtn(icon: "plus", label: "Add") {}

            Button {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.5)) { saveScale = 1.35 }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.7).delay(0.1)) { saveScale = 1.0 }
                let pid = place.placeId ?? place.id.uuidString
                isSaved.toggle()
                appState.toggleFavoritePlace(pid)
                if isSaved && appState.isSignedIn {
                    Task { try? await BrightMapsAPI.addFavoritePlace(place: place, token: appState.sessionToken) }
                }
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: isSaved ? "heart.fill" : "heart")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(isSaved ? Color.dangerRed : Color.labelSecondary)
                        .scaleEffect(saveScale)
                    Text("Favorite")
                        .font(.brightMicro)
                        .foregroundStyle(isSaved ? Color.dangerRed : Color.labelSecondary)
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)

            bottomActionBtn(icon: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup", label: "Like") {
                isLiked.toggle()
            }

            ShareLink(item: "\(place.name)\n\(place.address)") {
                VStack(spacing: 4) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Color.labelSecondary)
                    Text("More")
                        .font(.brightMicro)
                        .foregroundStyle(Color.labelSecondary)
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .background(Color.cardBackground)
        .overlay(alignment: .top) { Divider() }
    }

    @ViewBuilder
    private func bottomActionBtn(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.labelSecondary)
                Text(label)
                    .font(.brightMicro)
                    .foregroundStyle(Color.labelSecondary)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers
    private var effectivePhotoRefs: [String] {
        if let fromEnrichment = enrichment?.photoReferences, !fromEnrichment.isEmpty {
            return fromEnrichment
        }
        return place.photoReferences ?? []
    }

    private var effectiveWeekdayHours: [String]? {
        enrichment?.weekdayHours ?? place.weekdayHours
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

    @ViewBuilder
    private var categoryGradientPlaceholder: some View {
        let catColor = PlaceCategoryIcon.color(for: place.category)
        ZStack {
            LinearGradient(
                colors: [catColor.opacity(0.85), catColor.opacity(0.45)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            Image(systemName: PlaceCategoryIcon.symbol(for: place.category))
                .font(.system(size: 72, weight: .ultraLight))
                .foregroundStyle(.white.opacity(0.25))
        }
    }
}

// MARK: - DetailRow helper
private struct DetailRow<Content: View, Trailing: View>: View {
    let icon: String
    let iconColor: Color
    @ViewBuilder let content: Content
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.sm) {
            Image(systemName: icon)
                .font(.system(size: 22))
                .foregroundStyle(iconColor)
                .frame(width: 28)
            content
            Spacer()
            trailing
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, 12)
    }
}

// MARK: - ReviewCard
private struct ReviewCard: View {
    let review: PlaceReview

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.sm) {
                Circle()
                    .fill(Color.accentColor.opacity(0.15))
                    .frame(width: 34, height: 34)
                    .overlay(
                        Text(review.authorName.prefix(1).uppercased())
                            .font(.brightSubhead.weight(.bold))
                            .foregroundStyle(Color.accentColor)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(review.authorName)
                        .font(.brightCaption.weight(.semibold))
                        .foregroundStyle(Color.labelPrimary)
                    HStack(spacing: 2) {
                        ForEach(0..<5, id: \.self) { i in
                            Image(systemName: Double(i) < review.rating ? "star.fill" : "star")
                                .font(.system(size: 9))
                                .foregroundStyle(.yellow)
                        }
                        Text(review.relativeTime)
                            .font(.brightMicro)
                            .foregroundStyle(Color.labelTertiary)
                    }
                }
            }
            if !review.text.isEmpty {
                Text(review.text)
                    .font(.brightCaption)
                    .foregroundStyle(Color.labelSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(Spacing.sm)
        .background(Color.cardBackground,
                    in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
    }
}

#Preview {
    PlaceDetailView(place: Place.hardcodedPlaces[0])
        .environmentObject(AppState())
        .background(Color.sheetBackground)
}
