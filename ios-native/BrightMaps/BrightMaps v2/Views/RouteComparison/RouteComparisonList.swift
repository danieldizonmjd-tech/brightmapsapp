import SwiftUI

// MARK: - RouteComparisonList
/// Horizontal scrollable list of route comparison cards
struct RouteComparisonList: View {
    let routes: [ComfortRoute]
    @Binding var selectedRouteId: String?
    var onRouteSelected: ((ComfortRoute) -> Void)?
    
    @Namespace private var animation
    
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(routes) { route in
                    RouteComparisonCard(
                        route: route,
                        isSelected: route.id == selectedRouteId,
                        onTap: {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                                selectedRouteId = route.id
                            }
                            onRouteSelected?(route)
                        }
                    )
                    .frame(width: 280)
                    .id(route.id)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .scrollTargetBehavior(.viewAligned)
    }
}

// MARK: - RouteComparisonVerticalList
/// Vertical scrollable list of route comparison cards (for full-screen view)
struct RouteComparisonVerticalList: View {
    let routes: [ComfortRoute]
    @Binding var selectedRouteId: String?
    var onRouteSelected: ((ComfortRoute) -> Void)?
    
    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 14) {
                ForEach(routes) { route in
                    RouteComparisonCard(
                        route: route,
                        isSelected: route.id == selectedRouteId,
                        onTap: {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                                selectedRouteId = route.id
                            }
                            onRouteSelected?(route)
                        }
                    )
                    .id(route.id)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }
}

// MARK: - RouteComparisonSheet
/// Bottom sheet container for route comparison
struct RouteComparisonSheet: View {
    let routes: [ComfortRoute]
    @Binding var selectedRouteId: String?
    var onRouteSelected: ((ComfortRoute) -> Void)?
    var onStartNavigation: ((ComfortRoute) -> Void)?
    var onDismiss: (() -> Void)?
    
    @State private var sheetDetent: PresentationDetent = .medium
    
    private var selectedRoute: ComfortRoute? {
        routes.first { $0.id == selectedRouteId }
    }
    
    var body: some View {
        VStack(spacing: 0) {
            // Header
            sheetHeader
            
            Divider()
            
            // Route list
            RouteComparisonVerticalList(
                routes: routes,
                selectedRouteId: $selectedRouteId,
                onRouteSelected: onRouteSelected
            )
            
            // Start button
            if let route = selectedRoute {
                startButton(for: route)
            }
        }
        .background(Color.sheetBackground)
        .presentationDetents([.medium, .large], selection: $sheetDetent)
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
    }
    
    // MARK: - Sheet Header
    private var sheetHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Choose Route")
                    .font(.brightHeadline)
                    .foregroundStyle(Color.labelPrimary)
                
                Text("\(routes.count) routes available")
                    .font(.brightCaption)
                    .foregroundStyle(Color.labelSecondary)
            }
            
            Spacer()
            
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(Color.labelTertiary)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
    }
    
    // MARK: - Start Button
    private func startButton(for route: ComfortRoute) -> some View {
        Button {
            onStartNavigation?(route)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "arrow.triangle.turn.up.right.circle.fill")
                    .font(.system(size: 20, weight: .semibold))
                
                Text("Start")
                    .font(.brightSubhead)
                    .fontWeight(.semibold)
                
                Spacer()
                
                Text(route.analytics.duration_minutes.formattedDuration)
                    .font(.brightCaption)
                    .fontWeight(.medium)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.2))
                    )
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [.forestGreen, .forestGreen.opacity(0.9)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .shadow(color: .forestGreen.opacity(0.4), radius: 8, x: 0, y: 4)
            )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.sheetBackground)
    }
}

// MARK: - Preview
#Preview("Horizontal List") {
    VStack {
        Spacer()
        
        RouteComparisonList(
            routes: ComfortRoute.sampleRoutes,
            selectedRouteId: .constant("route_1")
        )
        .frame(height: 350)
        .background(Color.sheetBackground)
    }
}

#Preview("Sheet") {
    Color.gray.opacity(0.3)
        .ignoresSafeArea()
        .sheet(isPresented: .constant(true)) {
            RouteComparisonSheet(
                routes: ComfortRoute.sampleRoutes,
                selectedRouteId: .constant("route_1"),
                onStartNavigation: { _ in }
            )
        }
}
