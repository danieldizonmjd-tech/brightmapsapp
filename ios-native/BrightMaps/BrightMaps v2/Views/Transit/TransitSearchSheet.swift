import SwiftUI

struct TransitSearchSheet: View {
    @Binding var departureDate: Date?
    @Binding var firstLastMileMode: TransitFirstLastMileMode
    @Binding var selectedModes: Set<TransitModeFilter>
    let originTitle: String
    let destinationTitle: String
    let onFindRoutes: () -> Void

    @State private var plannedDate = Date()
    @State private var usesArrivalTime = false

    private var canUseDeparturePicker: Bool {
        FeatureGate.isEnabled(.transitDepartureTimePicker)
    }

    private var canBikeToTransit: Bool {
        FeatureGate.isEnabled(.transitBikeFirstLastMile)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    fieldBlock
                    departureBlock
                    firstLastMileBlock
                    filterBlock

                    Button(action: onFindRoutes) {
                        Text("Find routes")
                            .font(.brightSubhead.weight(.black))
                            .foregroundStyle(Color(hex: "#1C3A2B"))
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(Color(hex: "#D4A843"), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                .padding(20)
            }
            .background(Color.bmBackground)
            .navigationTitle("Transit")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var fieldBlock: some View {
        VStack(spacing: 10) {
            transitField(title: "From", value: originTitle.isEmpty ? "Current location" : originTitle, icon: "location.fill")
            transitField(title: "To", value: destinationTitle.isEmpty ? "Choose destination" : destinationTitle, icon: "mappin.circle.fill")
        }
    }

    private func transitField(title: String, value: String, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(Color(hex: "#0F6E56"))
            VStack(alignment: .leading, spacing: 2) {
                Text(title.uppercased())
                    .font(.brightNano.weight(.black))
                    .tracking(0.8)
                    .foregroundStyle(Color.bmTextSecond)
                Text(value)
                    .font(.brightLabel.weight(.semibold))
                    .foregroundStyle(Color.bmText)
            }
            Spacer()
        }
        .padding(14)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.bmBorder, lineWidth: 0.5))
    }

    @ViewBuilder
    private var departureBlock: some View {
        if canUseDeparturePicker {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(usesArrivalTime ? "Arrive by" : "Leave at")
                        .font(.custom("Fraunces", size: 18).weight(.semibold))
                    Spacer()
                    Button("Now") {
                        departureDate = nil
                        plannedDate = Date()
                    }
                    .font(.brightCaption.weight(.black))
                    .foregroundStyle(Color(hex: "#0F6E56"))
                }
                Toggle("Arrive by this time", isOn: $usesArrivalTime)
                    .font(.brightCaption.weight(.semibold))
                DatePicker("", selection: $plannedDate, displayedComponents: [.date, .hourAndMinute])
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .onChange(of: plannedDate) { _, value in departureDate = value }
            }
            .padding(14)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 14))
        } else {
            HStack {
                Image(systemName: "lock.fill")
                    .foregroundStyle(Color(hex: "#BA7517"))
                Text("Leaving now")
                    .font(.brightLabel.weight(.semibold))
                Spacer()
                Text("Pro plans future trips")
                    .font(.brightCaption)
                    .foregroundStyle(Color.bmTextSecond)
            }
            .padding(14)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var firstLastMileBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("TO THE STOP")
                .font(.brightNano.weight(.black))
                .tracking(0.8)
                .foregroundStyle(Color.bmTextSecond)
            HStack(spacing: 8) {
                ForEach(TransitFirstLastMileMode.allCases) { mode in
                    let disabled = mode == .bike && !canBikeToTransit
                    Button {
                        if disabled {
                            PaywallCoordinator.shared.present()
                        } else {
                            firstLastMileMode = mode
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: mode.icon)
                            Text(mode.title)
                            if disabled { Image(systemName: "lock.fill") }
                        }
                        .font(.brightCaption.weight(.black))
                        .foregroundStyle(firstLastMileMode == mode ? .white : Color(hex: "#0F6E56"))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(firstLastMileMode == mode ? Color(hex: "#0F6E56") : Color.bmGreenLight, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var filterBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("TRANSIT TYPES")
                .font(.brightNano.weight(.black))
                .tracking(0.8)
                .foregroundStyle(Color.bmTextSecond)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(TransitModeFilter.allCases) { filter in
                        let selected = selectedModes.isEmpty && filter == .all || selectedModes.contains(filter)
                        Button {
                            if filter == .all {
                                selectedModes = []
                            } else if selectedModes.contains(filter) {
                                selectedModes.remove(filter)
                            } else {
                                selectedModes.insert(filter)
                            }
                        } label: {
                            Text(filter.title)
                                .font(.brightCaption.weight(.black))
                                .foregroundStyle(selected ? .white : Color.bmText)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(selected ? Color(hex: "#0F6E56") : Color.white, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

enum TransitFirstLastMileMode: String, CaseIterable, Identifiable {
    case walk
    case bike

    var id: String { rawValue }
    var title: String { self == .walk ? "Walk" : "Bike" }
    var icon: String { self == .walk ? "figure.walk" : "bicycle" }
}

enum TransitModeFilter: String, CaseIterable, Identifiable {
    case all
    case subway
    case bus
    case rail
    case ferry

    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "All"
        case .subway: return "Subway"
        case .bus: return "Bus"
        case .rail: return "Rail"
        case .ferry: return "Ferry"
        }
    }

    var backendModes: [String] {
        switch self {
        case .all: return []
        case .subway: return ["SUBWAY"]
        case .bus: return ["BUS"]
        case .rail: return ["TRAIN", "RAIL", "LIGHT_RAIL", "TRAM"]
        case .ferry: return ["FERRY"]
        }
    }
}

#Preview {
    @Previewable @State var departureDate: Date?
    @Previewable @State var firstLastMile = TransitFirstLastMileMode.walk
    @Previewable @State var filters: Set<TransitModeFilter> = [.subway]
    TransitSearchSheet(
        departureDate: $departureDate,
        firstLastMileMode: $firstLastMile,
        selectedModes: $filters,
        originTitle: "Current location",
        destinationTitle: "Civic Center Station",
        onFindRoutes: {}
    )
}
