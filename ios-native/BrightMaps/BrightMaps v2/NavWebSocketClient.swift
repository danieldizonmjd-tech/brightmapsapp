import Foundation
import CoreLocation
import Combine

// MARK: - NavWebSocketClient

@MainActor
final class NavWebSocketClient: NSObject, ObservableObject {

    @Published var connectionState: ConnectionState = .disconnected
    @Published var lastUpdate: NavUpdate? = nil
    @Published var activeAlerts: [NavComfortAlert] = []
    @Published var currentComfortScore: Double = 80.0
    @Published var currentSegmentIndex: Int = 0
    @Published var rerouteProposal: NavRerouteProposal? = nil
    @Published var sessionId: String? = nil
    @Published var hasArrived: Bool = false
    @Published var distanceToDestinationMeters: Double? = nil
    @Published var routeProgress: Double = 0.0
    @Published var sessionSegments: [NavSegmentScore] = []

    enum ConnectionState: Equatable {
        case disconnected
        case connecting
        case connected
        case error(String)
    }

    private var webSocketTask: URLSessionWebSocketTask?
    private var listenTask: Task<Void, Never>? = nil
    private let baseURL: String

    init(baseURL: String = "") {
        // Reuse BrightMapsAPI's backendURL() which already handles Info.plist,
        // $(VAR) expansion guard, and DEBUG vs Release fallback.
        self.baseURL = baseURL.isEmpty ? BrightMapsAPI.backendURL() : baseURL
    }

    // MARK: - Session lifecycle

    /// Creates a nav session on the backend and connects the WebSocket.
    func startSession(
        origin: CLLocationCoordinate2D,
        destination: CLLocationCoordinate2D,
        mode: String,
        routeID: String? = nil,
        segments: [NavSegmentScore] = [],
        preferences: NavRoutePreferences? = nil
    ) async throws -> String {
        let preferences = preferences ?? NavRoutePreferences()
        hasArrived = false
        rerouteProposal = nil
        activeAlerts = []
        currentSegmentIndex = 0
        routeProgress = 0.0
        distanceToDestinationMeters = nil
        sessionSegments = segments
        let endpointURL = "\(baseURL)/api/nav/session/start"
        guard let url = URL(string: endpointURL) else {
            throw URLError(.badURL)
        }

        var request = BrightMapsDeviceIdentity.request(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        var body: [String: Any] = [
            "mode": mode,
            "origin": ["lat": origin.latitude, "lng": origin.longitude],
            "destination": ["lat": destination.latitude, "lng": destination.longitude],
            "preferences": try JSONSerialization.jsonObject(
                with: JSONEncoder().encode(preferences)
            ),
            "segments": try JSONSerialization.jsonObject(
                with: JSONEncoder().encode(segments)
            )
        ]
        if let routeID, !routeID.isEmpty {
            body["route_id"] = routeID
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            throw URLError(.badServerResponse)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let session = try decoder.decode(LiveNavSession.self, from: data)
        let sid = session.sessionId
        await connect(sessionId: sid)
        return sid
    }

    /// Establishes the WebSocket connection for an existing session.
    func connect(sessionId: String) async {
        self.sessionId = sessionId
        connectionState = .connecting

        // Derive WebSocket URL from baseURL scheme
        let wsBase: String
        if baseURL.hasPrefix("https://") {
            wsBase = "wss://" + baseURL.dropFirst("https://".count)
        } else if baseURL.hasPrefix("http://") {
            wsBase = "ws://" + baseURL.dropFirst("http://".count)
        } else {
            wsBase = baseURL  // already ws:// or wss://
        }

        let wsURLString = "\(wsBase)/api/nav/session/\(sessionId)/stream"
        guard let wsURL = URL(string: wsURLString) else {
            connectionState = .error("Invalid WebSocket URL: \(wsURLString)")
            return
        }

        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        let request = BrightMapsDeviceIdentity.request(url: wsURL)
        let task = session.webSocketTask(with: request)
        webSocketTask = task
        task.resume()
        startListening()
    }

    func disconnect() {
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        listenTask?.cancel()
        listenTask = nil
        connectionState = .disconnected
        sessionId = nil
        currentSegmentIndex = 0
        currentComfortScore = 80.0
        distanceToDestinationMeters = nil
        routeProgress = 0.0
        sessionSegments = []
    }

    // MARK: - Position updates

    /// Sends a GPS position update to the server.
    func sendPosition(_ location: CLLocation) async {
        guard let sessionId, connectionState == .connected else { return }
        let iso = ISO8601DateFormatter().string(from: location.timestamp)
        let update = NavPositionUpdate(
            sessionId: sessionId,
            position: NavLatLng(location.coordinate),
            heading: location.course,
            speedMps: max(location.speed, 0),
            timestamp: iso,
            horizontalAccuracy: location.horizontalAccuracy >= 0 ? location.horizontalAccuracy : nil
        )
        guard let json = try? JSONEncoder().encode(update),
              let str = String(data: json, encoding: .utf8) else { return }
        try? await webSocketTask?.send(.string(str))
    }

    // MARK: - Message receiving

    private func startListening() {
        listenTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while self.connectionState == .connected ||
                  self.connectionState == .connecting {
                do {
                    guard let task = self.webSocketTask else { break }
                    let message = try await task.receive()
                    self.handleMessage(message)
                } catch {
                    if self.connectionState == .connected ||
                       self.connectionState == .connecting {
                        self.connectionState = .error(error.localizedDescription)
                    }
                    break
                }
            }
        }
    }

    @MainActor
    private func handleMessage(_ message: URLSessionWebSocketTask.Message) {
        var data: Data?
        switch message {
        case .string(let str): data = str.data(using: .utf8)
        case .data(let d):     data = d
        @unknown default:      return
        }
        guard let data else { return }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let update = try? decoder.decode(NavUpdate.self, from: data) else { return }

        lastUpdate = update

        switch update.type {
        case .sessionStarted:
            connectionState = .connected
            if let session = update.payload.session() {
                currentSegmentIndex = session.currentSegmentIndex
                currentComfortScore = session.currentComfortScore
                activeAlerts = session.activeAlerts
                sessionSegments = session.segments
            }

        case .segmentAdvance:
            if let idx = update.payload.segmentIndex() {
                currentSegmentIndex = idx
            }
            applyLiveMetrics(from: update.payload)

        case .comfortUpdate:
            applyLiveMetrics(from: update.payload)

        case .alert:
            if let alert = update.payload.alert() {
                guard !activeAlerts.contains(where: { $0.alertId == alert.alertId }) else { break }
                activeAlerts.append(alert)
                // Auto-dismiss info-level alerts after 6 s
                if alert.severity == .info {
                    Task {
                        try? await Task.sleep(nanoseconds: 6_000_000_000)
                        await MainActor.run {
                            self.activeAlerts.removeAll { $0.alertId == alert.alertId }
                        }
                    }
                }
            }

        case .rerouteAvailable, .rerouteForced:
            rerouteProposal = update.payload.rerouteProposal()

        case .arrival:
            hasArrived = true
            routeProgress = 1.0
            disconnect()

        case .positionAck:
            applyLiveMetrics(from: update.payload)

        case .error:
            connectionState = .error("Server error")
        }
    }

    // MARK: - Alert / reroute actions

    func dismissAlert(_ alertId: String) {
        activeAlerts.removeAll { $0.alertId == alertId }
    }

    func acceptReroute() async {
        rerouteProposal = nil
    }

    func dismissReroute() {
        rerouteProposal = nil
    }

    private func applyLiveMetrics(from payload: NavUpdatePayload) {
        if let score = payload.comfortScore() {
            currentComfortScore = score
        }
        if let idx = payload.segmentIndex() {
            currentSegmentIndex = idx
        }
        if let distance = payload.distanceToDestinationMeters() {
            distanceToDestinationMeters = distance
        }
        if let progress = payload.routeProgress() {
            routeProgress = min(1.0, max(0.0, progress))
        }
    }
}

// MARK: - URLSessionWebSocketDelegate

extension NavWebSocketClient: URLSessionWebSocketDelegate {
    nonisolated func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        Task { @MainActor [weak self] in
            // Mark connected once the handshake completes.
            // sessionStarted server event will confirm, but we set .connected here
            // so the listen loop doesn't exit prematurely.
            if self?.connectionState == .connecting {
                self?.connectionState = .connected
            }
        }
    }

    nonisolated func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if connectionState == .connected {
                connectionState = .disconnected
            }
        }
    }
}
