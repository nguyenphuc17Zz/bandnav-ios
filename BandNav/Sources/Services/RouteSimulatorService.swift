import Foundation
import Combine
import AVFoundation

/// Interactive 4 Hz motorbike route simulator with locked-screen background keep-alive (`silence.wav`),
/// live speed switching (`1x / 2x / 4x / 8x`), red-light pause (`0 km/h`), jump-to-next-turn, and
/// off-route / wrong-way fault injection so every Band 11 Pro feature can be tested on the sofa.
@MainActor
final class RouteSimulatorService: ObservableObject {
    @Published private(set) var isRunning: Bool = false
    @Published var speedMultiplier: Double = 4.0
    @Published var isPausedRedLight: Bool = false

    private var timer: Timer?
    private var keepAlivePlayer: AVAudioPlayer?
    private var ownsAudioSession: Bool = false

    private var polyline: [Coordinate] = []
    private var stepEndOffsets: [Double] = []
    private var totalLength: Double = 0
    private var traversedMeters: Double = 0
    private var pausedTickCounter: Int = 0

    // Fault injection queues (3 consecutive ticks for off-route or wrong-way verification)
    private var remainingOffRouteTicks: Int = 0
    private var remainingWrongWayTicks: Int = 0

    /// Base simulated urban scooter speed (~36 km/h = 10 m/s), scaled by `speedMultiplier` (`1x / 2x / 4x / 8x`).
    private let reportedSpeedMps: Double = 10.0
    private let tickIntervalSeconds: TimeInterval = 0.25

    var onSimulatedFix: ((Coordinate, Double, Double, Date) -> Void)?
    var onFinished: (() -> Void)?

    func start(route: NavigationRoute, remoteControlActive: Bool = false) {
        stop()

        let stepPoly = Self.flattenStepPolylines(route.steps)
        let poly = stepPoly.count >= 2 ? stepPoly : route.polyline
        guard poly.count >= 2 else { return }

        let geo = RouteGeometryIndex(route: route)
        self.polyline = poly
        self.stepEndOffsets = geo.stepEndOffsets
        self.totalLength = PolylineDecoder.totalLength(poly)
        self.traversedMeters = 0
        self.isPausedRedLight = false
        self.pausedTickCounter = 0
        self.remainingOffRouteTicks = 0
        self.remainingWrongWayTicks = 0
        self.isRunning = true

        if !remoteControlActive {
            startBackgroundKeepAlive()
        }

        // Emit initial fix immediately
        if let first = PolylineDecoder.coordinate(atDistance: 0, along: poly) {
            onSimulatedFix?(first.coordinate, reportedSpeedMps, first.bearing, Date())
        }

        timer = Timer.scheduledTimer(withTimeInterval: tickIntervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.stepForward()
            }
        }
    }

    /// Seamlessly updates simulated route after a live simulated reroute (keeping background audio & speed alive).
    func switchToReroutedRoute(_ route: NavigationRoute) {
        guard isRunning else { return }
        let stepPoly = Self.flattenStepPolylines(route.steps)
        let poly = stepPoly.count >= 2 ? stepPoly : route.polyline
        guard poly.count >= 2 else { return }

        let geo = RouteGeometryIndex(route: route)
        self.polyline = poly
        self.stepEndOffsets = geo.stepEndOffsets
        self.totalLength = PolylineDecoder.totalLength(poly)
        self.traversedMeters = 0
        self.remainingOffRouteTicks = 0
        self.remainingWrongWayTicks = 0
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        isRunning = false
        isPausedRedLight = false
        remainingOffRouteTicks = 0
        remainingWrongWayTicks = 0
        stopBackgroundKeepAlive()
    }

    func cycleSpeedMultiplier() {
        let presets: [Double] = [1.0, 2.0, 4.0, 8.0]
        if let idx = presets.firstIndex(where: { abs($0 - speedMultiplier) < 0.1 }) {
            speedMultiplier = presets[(idx + 1) % presets.count]
        } else {
            speedMultiplier = 4.0
        }
    }

    func toggleRedLightPause() {
        isPausedRedLight.toggle()
        pausedTickCounter = 0
    }

    /// Jumps straight to ~275m before the upcoming turn (or clears a short turn to preview the next one).
    func jumpToNextTurn(currentStepIndex: Int) {
        guard isRunning, totalLength > 0 else { return }
        isPausedRedLight = false
        remainingOffRouteTicks = 0
        remainingWrongWayTicks = 0

        if stepEndOffsets.indices.contains(currentStepIndex) {
            let endOffset = stepEndOffsets[currentStepIndex]
            let distRemainingOnStep = endOffset - traversedMeters
            if distRemainingOnStep > 290.0 {
                traversedMeters = max(traversedMeters, endOffset - 275.0)
            } else if currentStepIndex + 1 < stepEndOffsets.count {
                // Already close to this corner -> step just past it to test post-turn confirmation & next turn
                traversedMeters = min(totalLength - 10.0, endOffset + 15.0)
            } else {
                // Final segment -> jump to ~65m before destination
                traversedMeters = max(traversedMeters, totalLength - 65.0)
            }
        } else {
            traversedMeters = min(totalLength, traversedMeters + 250.0)
        }

        if let sample = PolylineDecoder.coordinate(atDistance: min(traversedMeters, totalLength), along: polyline) {
            onSimulatedFix?(sample.coordinate, reportedSpeedMps, sample.bearing, Date())
        }
    }

    /// Injects 3 consecutive fixes shifted 75m sideways to test real off-route detection & rerouting on the sofa.
    func injectOffRouteTest() {
        guard isRunning else { return }
        isPausedRedLight = false
        remainingWrongWayTicks = 0
        remainingOffRouteTicks = 3
    }

    /// Injects 3 consecutive fixes heading opposite (+180 deg) to test Viterbi wrong-way rerouting on the sofa.
    func injectWrongWayTest() {
        guard isRunning else { return }
        isPausedRedLight = false
        remainingOffRouteTicks = 0
        remainingWrongWayTicks = 3
    }

    // MARK: - Tick Loop & Fault Injection

    private func stepForward() {
        guard isRunning else { return }

        // 1. Off-route fault injection (75m perpendicular shift for 3 fixes)
        if remainingOffRouteTicks > 0 {
            remainingOffRouteTicks -= 1
            if let sample = PolylineDecoder.coordinate(atDistance: min(traversedMeters, totalLength), along: polyline) {
                let perpBearing = (sample.bearing + 90.0).truncatingRemainder(dividingBy: 360.0)
                let shifted = Self.offsetCoordinate(sample.coordinate, meters: 75.0, bearingDegrees: perpBearing)
                onSimulatedFix?(shifted, reportedSpeedMps, perpBearing, Date())
            }
            return
        }

        // 2. Wrong-way fault injection (opposite 180 deg bearing at 32 km/h for 3 fixes)
        if remainingWrongWayTicks > 0 {
            remainingWrongWayTicks -= 1
            traversedMeters = max(0.0, traversedMeters - 12.0)
            if let sample = PolylineDecoder.coordinate(atDistance: min(traversedMeters, totalLength), along: polyline) {
                let reverseBearing = (sample.bearing + 180.0).truncatingRemainder(dividingBy: 360.0)
                onSimulatedFix?(sample.coordinate, 9.0, reverseBearing, Date())
            }
            return
        }

        // 3. Red-light pause: emit stationary 0 km/h fix every 1.0s (proves Band stays 100% silent at red lights!)
        if isPausedRedLight {
            pausedTickCounter += 1
            if pausedTickCounter % 4 == 0,
               let sample = PolylineDecoder.coordinate(atDistance: min(traversedMeters, totalLength), along: polyline) {
                onSimulatedFix?(sample.coordinate, 0.0, sample.bearing, Date())
            }
            return
        }

        // 4. Normal 4 Hz forward progress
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

    // MARK: - Background Keep-Alive (`silence.wav` with `.mixWithOthers`)

    private func startBackgroundKeepAlive() {
        guard keepAlivePlayer == nil else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            ownsAudioSession = true

            if let url = Bundle.main.url(forResource: "silence", withExtension: "wav") {
                let player = try AVAudioPlayer(contentsOf: url)
                player.numberOfLoops = -1
                player.volume = 0.0
                player.prepareToPlay()
                player.play()
                keepAlivePlayer = player
            }
        } catch {
            ownsAudioSession = false
        }
    }

    private func stopBackgroundKeepAlive() {
        keepAlivePlayer?.stop()
        keepAlivePlayer = nil
        if ownsAudioSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            ownsAudioSession = false
        }
    }

    // MARK: - Geometry Helpers

    private static func flattenStepPolylines(_ steps: [RouteStep]) -> [Coordinate] {
        var result: [Coordinate] = []
        for step in steps {
            for pt in step.polyline {
                if let last = result.last, last.distance(to: pt) < 0.25 { continue }
                result.append(pt)
            }
        }
        return result
    }

    private static func offsetCoordinate(_ coord: Coordinate, meters: Double, bearingDegrees: Double) -> Coordinate {
        let rad = bearingDegrees * .pi / 180.0
        let dLat = (meters * cos(rad)) / 111_132.92
        let dLon = (meters * sin(rad)) / max(1.0, 111_319.49 * cos(coord.latitude * .pi / 180.0))
        return Coordinate(latitude: coord.latitude + dLat, longitude: coord.longitude + dLon)
    }
}
