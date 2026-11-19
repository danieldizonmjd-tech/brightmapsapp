import SwiftUI

struct WidgetLibrarySheet: View {
    @EnvironmentObject var appState: AppState
    @Binding var gridState: WidgetGridState
    @ObservedObject var navState: LiveNavState
    let preferredSlotIndex: Int?
    let visibleSlotCount: Int
    let onInteraction: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var isRequestingHealthAuthorization = false
    @State private var pendingHealthWidget: NavWidgetType?
    @State private var showAccount = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Tap a widget to add it to your navigation screen.")
                        .font(.bodyRegular)
                        .foregroundStyle(Color.textSecondary)
                        .brightWrappingText()
                        .padding(.horizontal)

                    let availableWidgets = visibleWidgets(availableWidgetsForCurrentLayout)
                    if !availableWidgets.isEmpty {
                        widgetSection(title: "Available", widgets: availableWidgets, placed: false)
                    }

                    let placedWidgets = visibleWidgets(visiblePlacedWidgets)
                    if !placedWidgets.isEmpty {
                        widgetSection(title: "On Screen", widgets: placedWidgets, placed: true)
                    }
                }
                .padding(.vertical)
            }
            .navigationTitle("Widget Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(.cardTitle)
                }
            }
        }
        .sheet(item: $pendingHealthWidget) { widgetType in
            HealthWidgetConnectSheet(
                widgetType: widgetType,
                isRequestingAuthorization: isRequestingHealthAuthorization,
                onCancel: {
                    pendingHealthWidget = nil
                },
                onConnect: {
                    connectHealthAndPlace(widgetType)
                }
            )
        }
        .sheet(isPresented: $showAccount) {
            AccountView().environmentObject(appState)
        }
    }

    private var visiblePlacedWidgets: [NavWidgetType] {
        Array(gridState.slots.prefix(max(0, min(visibleSlotCount, gridState.slots.count))))
            .compactMap { $0 }
    }

    private var availableWidgetsForCurrentLayout: [NavWidgetType] {
        let placed = Set(visiblePlacedWidgets)
        return NavWidgetType.allCases.filter { !placed.contains($0) && widgetAllowedForCurrentTier($0) }
    }

    private func visibleWidgets(_ widgets: [NavWidgetType]) -> [NavWidgetType] {
        let tierFiltered = widgets.filter(widgetAllowedForCurrentTier)
        return FeatureGate.comfortWidgets ? tierFiltered : tierFiltered.filter { !$0.isPremium }
    }

    private func widgetAllowedForCurrentTier(_ widget: NavWidgetType) -> Bool {
        FeatureGate.isEnabled(.shadeRouting) || widget != .shade
    }

    private func widgetSection(title: String, widgets: [NavWidgetType], placed: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.captionMedium)
                .foregroundStyle(Color.textSecondary)
                .padding(.horizontal)

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(widgets) { widgetType in
                    let isLocked = widgetType.isPremium && !FeatureGate.comfortWidgets
                    let requiresAccount = widgetType.requiresHealthKit && !appState.isSignedIn
                    let isUnavailable = !widgetType.isAvailable(in: navState)
                    let needsHealthAccess = widgetType.requiresHealthKit && (
                        !BrightMapsHealthStore.shared.authorizationGranted
                            || BrightMapsHealthStore.shared.authorizationNeedsUpdate
                    )
                    WidgetLibraryCard(
                        widgetType: widgetType,
                        navState: navState,
                        isPlaced: placed,
                        isLocked: isLocked,
                        isUnavailable: isUnavailable,
                        needsHealthAccess: needsHealthAccess
                    ) {
                        selectWidget(
                            widgetType,
                            placed: placed,
                            isLocked: isLocked,
                            requiresAccount: requiresAccount,
                            isUnavailable: isUnavailable
                        )
                    }
                }
            }
            .padding(.horizontal)
        }
    }

    private func selectWidget(
        _ widgetType: NavWidgetType,
        placed: Bool,
        isLocked: Bool,
        requiresAccount: Bool,
        isUnavailable: Bool
    ) {
        guard !placed else { return }
        guard !isUnavailable else { return }
        guard !isLocked else {
            NotificationCenter.default.post(name: .brightMapsShowPaywall, object: nil)
            dismiss()
            return
        }
        guard !requiresAccount else {
            showAccount = true
            return
        }

        if widgetType.requiresHealthKit && (
            !BrightMapsHealthStore.shared.authorizationGranted
                || BrightMapsHealthStore.shared.authorizationNeedsUpdate
        ) {
            pendingHealthWidget = widgetType
            return
        }

        placeWidget(widgetType)
    }

    private func connectHealthAndPlace(_ widgetType: NavWidgetType) {
        guard FeatureGate.healthKitIntegration, appState.isSignedIn else { return }
        guard !isRequestingHealthAuthorization else { return }
        isRequestingHealthAuthorization = true
        Task {
            let authorized = await BrightMapsHealthStore.shared.requestAuthorizationFromWidgetPicker()
            await MainActor.run {
                isRequestingHealthAuthorization = false
                navState.healthKitAuthorized = authorized
                navState.healthKitStatusLabel = authorized ? "Health connected" : "Health access needed"
                guard authorized else { return }
                pendingHealthWidget = nil
                placeWidget(widgetType)
            }
        }
    }

    private func placeWidget(_ widgetType: NavWidgetType) {
        onInteraction()
        let targetIndex = preferredSlotIndex.flatMap { index in
            gridState.slots.indices.contains(index) ? index : nil
        } ?? (0..<min(visibleSlotCount, gridState.slots.count)).first(where: { gridState.slots[$0] == nil })

        guard let targetIndex else {
            dismiss()
            return
        }

        withAnimation(.easeInOut(duration: 0.2)) {
            gridState.place(widgetType, at: targetIndex)
        }
        dismiss()
    }
}

private struct HealthWidgetConnectSheet: View {
    let widgetType: NavWidgetType
    let isRequestingAuthorization: Bool
    let onCancel: () -> Void
    let onConnect: () -> Void

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 12) {
                    Image(systemName: "heart.text.square.fill")
                        .font(.system(size: 42, weight: .bold))
                        .foregroundStyle(Color.proAccent)
                        .frame(width: 64, height: 64)
                        .background(Color.proAccent.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    Text("Connect Apple Health")
                        .font(.custom("Fraunces", size: 28).weight(.semibold))
                        .foregroundStyle(Color.textPrimary)
                        .brightWrappingText()

                    Text("\(widgetType.displayName) uses Apple Health data so the widget reflects your real activity instead of an estimate.")
                        .font(.bodyRegular)
                        .foregroundStyle(Color.textSecondary)
                        .brightWrappingText()
                }

                VStack(alignment: .leading, spacing: 13) {
                    healthRow(icon: "heart.fill", text: "Heart rate and zones stay current during live navigation.")
                    healthRow(icon: "flame.fill", text: "Active calories and steps use Health data after permission is granted.")
                    healthRow(icon: "lock.shield.fill", text: "BrightMaps only reads the Health categories needed for selected widgets.")
                }

                Spacer()

                Button {
                    onConnect()
                } label: {
                    HStack {
                        if isRequestingAuthorization {
                            ProgressView()
                                .tint(.white)
                        }
                        Text(isRequestingAuthorization ? "Connecting" : "Connect Apple Health")
                            .font(.cardTitle)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(Color.bmGreen, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .disabled(isRequestingAuthorization)

                Button("Not Now") {
                    onCancel()
                }
                .font(.bodyMedium)
                .foregroundStyle(Color.textSecondary)
                .frame(maxWidth: .infinity)
                .disabled(isRequestingAuthorization)
            }
            .padding(22)
            .background(Color.surfacePrimary.ignoresSafeArea())
            .navigationTitle("Apple Health")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { onCancel() }
                        .disabled(isRequestingAuthorization)
                }
            }
        }
    }

    private func healthRow(icon: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Color.bmGreen)
                .frame(width: 24, height: 24)
            Text(text)
                .font(.bodyRegular)
                .foregroundStyle(Color.textPrimary)
                .brightWrappingText()
        }
    }
}

struct WidgetLibraryCard: View {
    let widgetType: NavWidgetType
    @ObservedObject var navState: LiveNavState
    let isPlaced: Bool
    let isLocked: Bool
    let isUnavailable: Bool
    let needsHealthAccess: Bool
    let onTap: (() -> Void)?

    var body: some View {
        Button {
            onTap?()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(widgetType.navWidgetBackgroundColor)
                    NavWidgetSpecCard(
                        widgetType: widgetType,
                        navState: navState,
                        layoutPreference: .twoHalf
                    )
                    .allowsHitTesting(false)
                    .blur(radius: isLocked ? 5 : 0)

                    if isLocked {
                        VStack(spacing: 8) {
                            Image(systemName: "lock.fill")
                                .font(.navWidgetValue(size: 18, weight: .black))
                                .foregroundStyle(Color.proAccent)
                            Text("PRO")
                                .font(.navWidgetLabel())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.proAccent)
                                .clipShape(Capsule())
                        }
                    }

                    if needsHealthAccess && !isLocked {
                        Image(systemName: "heart.fill")
                            .font(.navWidgetLabel())
                            .foregroundStyle(.white)
                            .padding(7)
                            .background(Color.proAccent, in: Circle())
                            .padding(8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    }

                    if isUnavailable && !isLocked {
                        VStack(spacing: 8) {
                            Image(systemName: "slash.circle.fill")
                                .font(.navWidgetValue(size: 18, weight: .black))
                                .foregroundStyle(.white.opacity(0.90))
                            Text("OFF")
                                .font(.navWidgetLabel())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.black.opacity(0.24))
                                .clipShape(Capsule())
                        }
                    }
                }
                .aspectRatio(1.55, contentMode: .fit)
                .opacity(isPlaced || isUnavailable ? 0.42 : 1.0)

                Text(widgetType.displayName)
                    .font(.captionMedium)
                    .foregroundStyle(isPlaced || isUnavailable ? Color.textMuted : Color.textPrimary)
                    .padding(.top, 6)
                    .brightTwoLineFit()

                if isPlaced {
                    Text("On screen")
                        .font(.brightTiny)
                        .foregroundStyle(Color.textSecondary)
                        .brightSingleLineFit()
                } else if isLocked {
                    Text("BrightMaps Pro")
                        .font(.brightTiny.weight(.black))
                        .foregroundStyle(Color.proAccent)
                        .brightSingleLineFit()
                } else if needsHealthAccess {
                    Text("Health access")
                        .font(.brightTiny.weight(.black))
                        .foregroundStyle(Color.proAccent)
                        .brightSingleLineFit()
                } else if isUnavailable {
                    Text(widgetType.unavailableSummary(in: navState) ?? "Unavailable")
                        .font(.brightTiny.weight(.black))
                        .foregroundStyle(Color.textSecondary)
                        .brightSingleLineFit()
                } else {
                    Text(widgetType.purposeSummary)
                        .font(.brightTiny)
                        .foregroundStyle(Color.textSecondary)
                        .brightTwoLineFit()
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(isPlaced || isUnavailable)
        .draggable(widgetType) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(widgetType.navWidgetBackgroundColor)
                .frame(width: 86, height: 86)
                .overlay(
                    Image(systemName: widgetType.systemIconName)
                        .font(.navWidgetValue(size: 28, weight: .bold))
                        .foregroundStyle(widgetType.navWidgetValueColor)
                )
        }
    }
}
