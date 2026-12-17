import Foundation
import Combine

/// Simulates riding along a real route polyline at 4x motorbike speed so the user can lock the iPhone
/// at home on the sofa and verify Band 11 Pro ANCS vibration (1x / 2x pulse) & Vietnamese voice output.
@MainActor
final class RouteSimulatorService: ObservableObject {
    @Published private(set) var isRunning: Bool = false

    private var timer: Timer?
    private var polyline: [Coordinate] = []
    private var totalLength: Double = 0
    private var traversedMeters: Double = 0

    /// Simulated speed in m/s passed to `TurnByTurnEngine` (~36 km/h urban scooter), advanced at 4x real time!
    private let reportedSpeedMps: Double = 10.0
    private let speedMultiplier: Double = 4.0
    private let tickIntervalSeconds: TimeInterval = 0.5

    var onSimulatedFix: ((Coordinate, Double, Double, Date) -> Void)?
    var onFinished: (() -> Void)?

    func start(route: NavigationRoute) {
        stop()
        let poly = route.polyline.count >= 2 ? route.polyline : route.steps.flatMap(\.polyline)
        guard poly.count >= 2 else { return }

        self.polyline = poly
        self.totalLength = PolylineDecoder.totalLength(poly)
        self.traversedMeters = 0
        self.isRunning = true

        // Emit initial position immediately
        if let first = PolylineDecoder.coordinate(atDistance: 0, along: poly) {
            onSimulatedFix?(first.coordinate, reportedSpeedMps, first.bearing, Date())
        }

        timer = Timer.scheduledTimer(withTimeInterval: tickIntervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.stepForward()
            }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        isRunning = false
    }

    private func stepForward() {
        guard isRunning else { return }
        // Advance 4x faster than real time: 10 m/s * 0.5s * 4 = 20m per 0.5s tick (~40m/sec real time)
        traversedMeters += reportedSpeedMps * tickIntervalSeconds * speedMultiplier

        let clamped = min(traversedMeters, totalLength)
        if let sample = PolylineDecoder.coordinate(atDistance: clamped, along: polyline) {
            onSimulatedFix?(sample.coordinate, reportedSpeedMps, sample.bearing, Date())
        }

        if traversedMeters >= totalLength {
            stop()
            onFinished?()
        }
    }
}
