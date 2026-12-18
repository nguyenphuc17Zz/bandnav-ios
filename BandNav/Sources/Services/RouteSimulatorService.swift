import Foundation
import Combine
import AVFoundation
import UIKit

enum SimulatorSpeedMode: String, CaseIterable, Equatable {
    case auto
    case x1
    case x2
    case x4
    case x8

    var shortLabel: String {
        switch self {
        case .auto: return "Auto"
        case .x1: return "1x"
        case .x2: return "2x"
        case .x4: return "4x"
        case .x8: return "8x"
        }
    }

    var next: SimulatorSpeedMode {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .auto }
        return all[(idx + 1) % all.count]
    }
}

/// Interactive 4 Hz motorbike route simulator with:
/// - Smart Auto-Cruise (`Auto`: 6x-8x on straightaways -> anti-overshoot brake to true 1x <= 280m before turns)
/// - 4.5s / 5.2s Band Alert Read Pacing (skippable, never pauses on straight-road heartbeats)
/// - 4-second Lock-Screen Countdown with `silence.wav` background keep-alive active before locking
/// - Video-style Timeline Scrubber, Prev/Next Turn Jump, Tap-Any-Step Jump
/// - Stress Tests: Red-Light Pause, Saigon Alley GPS Jitter (±12–22m), Tunnel GPS Blackout (3s), Off-Route 75m, Wrong-Way 180°
@MainActor
final class RouteSimulatorService: ObservableObject {
    @Published private(set) var isRunning: Bool = false
    @Published var speedMode: SimulatorSpeedMode = .auto
    @Published var isPausedRedLight: Bool = false
    @Published var isGPSJitterEnabled: Bool = false
    @Published private(set) var isSlowingForCorner: Bool = false
    @Published private(set) var isAlertReadPacing: Bool = false
    @Published private(set) var alertReadRemainingSeconds: Double = 0
    @Published private(set) var alertReadTotalSeconds: Double = 4.5
    @Published private(set) var activeEffectiveMultiplier: Int = 1
    @Published private(set) var lockCountdownRemaining: Int = 0
    @Published private(set) var tunnelRemainingSeconds: Double = 0
    @Published private(set) var progressMeters: Double = 0
    @Published private(set) var totalRouteMeters: Double = 0
    @Published private(set) var turnMarkerFractions: [Double] = []
    @Published private(set) var lastRawSimulatedCoordinate: Coordinate?

    private var timer: Timer?
    private var keepAlivePlayer: AVAudioPlayer?
    private var ownsAudioSession: Bool = false

    private var polyline: [Coordinate] = []
    private var stepStartOffsets: [Double] = []
    private var stepEndOffsets: [Double] = []
    private var totalLength: Double = 0
    private var traversedMeters: Double = 0
    private var pausedTickCounter: Int = 0
    private var jitterTickPhase: Double = 0
    private var alertReadWindowEnd: Date = .distantPast
    private var lockCountdownEnd: Date = .distantPast
    private var tunnelEndDate: Date = .distantPast
    private var hasEmittedInitialFix: Bool = false

    // Fault injection queues (3 consecutive ticks for off-route or wrong-way verification)
    private var remainingOffRouteTicks: Int = 0
    private var remainingWrongWayTicks: Int = 0

    /// Realistic Saigon motorbike cruise speed (~34 km/h on straightaways, ~29 km/h through turn zones).
    private let straightCruiseSpeedMps: Double = 9.5
    private let cornerApproachSpeedMps: Double = 8.0
    private let cornerBrakeZoneMeters: Double = 280.0
    private let postCornerCalmMeters: Double = 50.0
    private let tickIntervalSeconds: TimeInterval = 0.25

    /// `(coordinate, speedMps, bearingDegrees, horizontalAccuracy, timestamp)`
    var onSimulatedFix: ((Coordinate, Double, Double, Double, Date) -> Void)?
    var onTunnelGPSLossTriggered: (() -> Void)?
    var onFinished: (() -> Void)?

    var progressFraction: Double {
        guard totalRouteMeters > 0.1 else { return 0 }
        return max(0.0, min(1.0, progressMeters / totalRouteMeters))
    }

    func start(
        route: NavigationRoute,
        remoteControlActive: Bool = false,
        lockCountdownSeconds: Int = 0
    ) {
        stop()

        guard loadGeometry(from: route) else { return }

        self.traversedMeters = 0
        self.progressMeters = 0
        self.isPausedRedLight = false
        self.isSlowingForCorner = false
        self.isAlertReadPacing = false
        self.alertReadRemainingSeconds = 0
        self.alertReadWindowEnd = .distantPast
        self.tunnelEndDate = .distantPast
        self.tunnelRemainingSeconds = 0
        self.pausedTickCounter = 0
        self.jitterTickPhase = 0
        self.remainingOffRouteTicks = 0
        self.remainingWrongWayTicks = 0
        self.lastRawSimulatedCoordinate = nil
        self.isRunning = true

        if !remoteControlActive {
            startBackgroundKeepAlive()
        }

        if lockCountdownSeconds > 0 {
            self.hasEmittedInitialFix = false
            self.lockCountdownRemaining = lockCountdownSeconds
            self.lockCountdownEnd = Date().addingTimeInterval(TimeInterval(lockCountdownSeconds))
        } else {
            self.hasEmittedInitialFix = true
            self.lockCountdownRemaining = 0
            self.lockCountdownEnd = .distantPast
            emitFixAtCurrentPosition(speedMps: straightCruiseSpeedMps, now: Date())
        }

        timer = Timer.scheduledTimer(withTimeInterval: tickIntervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.stepForward()
            }
        }
    }

    func cancelLockCountdownAndStartNow() {
        guard isRunning, lockCountdownRemaining > 0 else { return }
        lockCountdownEnd = .distantPast
        lockCountdownRemaining = 0
        if !hasEmittedInitialFix {
            hasEmittedInitialFix = true
            emitFixAtCurrentPosition(speedMps: straightCruiseSpeedMps, now: Date())
        }
    }

    /// Called by `NavigationViewModel` whenever an ANCS alert is fired during simulation.
    /// Turn/arrival alerts gently pace for 4.5s (5.2s for double-pulse) so consecutive Band cards NEVER collide.
    /// Straight-road heartbeats on open straights do NOT brake the 6x-8x Auto-Tua cruise!
    func notifyBandAlertDelivered(doublePulse: Bool, isStraightHeartbeat: Bool) {
        guard isRunning else { return }
        if isStraightHeartbeat && !isSlowingForCorner {
            return
        }
        let readSeconds: TimeInterval = doublePulse ? 5.2 : 4.5
        let targetEnd = Date().addingTimeInterval(readSeconds)
        if targetEnd > alertReadWindowEnd {
            alertReadWindowEnd = targetEnd
            alertReadTotalSeconds = readSeconds
        }
        alertReadRemainingSeconds = max(0, alertReadWindowEnd.timeIntervalSinceNow)
        isAlertReadPacing = true
    }

    func skipAlertReadPacing() {
        alertReadWindowEnd = .distantPast
        alertReadRemainingSeconds = 0
        isAlertReadPacing = false
    }

    /// Seamlessly updates simulated route after a live simulated reroute (keeping background audio & speed alive).
    func switchToReroutedRoute(_ route: NavigationRoute) {
        guard isRunning else { return }
        guard loadGeometry(from: route) else { return }
        self.traversedMeters = 0
        self.progressMeters = 0
        self.remainingOffRouteTicks = 0
        self.remainingWrongWayTicks = 0
        self.tunnelEndDate = .distantPast
        self.tunnelRemainingSeconds = 0
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        isRunning = false
        isPausedRedLight = false
        isSlowingForCorner = false
        isAlertReadPacing = false
        alertReadRemainingSeconds = 0
        alertReadWindowEnd = .distantPast
        lockCountdownEnd = .distantPast
        lockCountdownRemaining = 0
        tunnelEndDate = .distantPast
        tunnelRemainingSeconds = 0
        remainingOffRouteTicks = 0
        remainingWrongWayTicks = 0
        lastRawSimulatedCoordinate = nil
        stopBackgroundKeepAlive()
    }

    func cycleSpeedMode() {
        speedMode = speedMode.next
    }

    func toggleRedLightPause() {
        isPausedRedLight.toggle()
        pausedTickCounter = 0
    }

    func toggleGPSJitter() {
        isGPSJitterEnabled.toggle()
        if !isGPSJitterEnabled {
            lastRawSimulatedCoordinate = nil
        }
    }

    // MARK: - Video-Style Scrubbing & Turn Jumping

    /// Scrubs to an exact fraction `[0, 1]` along the route, returning `(targetStepIndex, progressMeters)` for engine re-arming.
    @discardableResult
    func scrub(toFraction fraction: Double) -> (stepIndex: Int, meters: Double) {
        let clampedFrac = max(0.0, min(0.995, fraction))
        let targetMeters = clampedFrac * totalLength
        return seek(toMeters: targetMeters)
    }

    /// Jumps backward to replay the current corner (if already inside it) or ~235m before the previous corner.
    @discardableResult
    func jumpToPreviousTurn(currentStepIndex: Int) -> (stepIndex: Int, meters: Double) {
        guard isRunning, totalLength > 0, !stepEndOffsets.isEmpty else {
            return (0, 0)
        }
        let safeIdx = max(0, min(stepEndOffsets.count - 1, currentStepIndex))
        let curStart = stepStartOffsets[safeIdx]
        let curEnd = stepEndOffsets[safeIdx]

        // If already close to or partway past this step's corner approach, replay this step's approach
        if traversedMeters > curStart + 60.0 && (curEnd - traversedMeters) < 210.0 {
            let target = max(curStart, curEnd - 235.0)
            return seek(toMeters: target)
        }
        let prevIdx = max(0, safeIdx - 1)
        let prevStart = stepStartOffsets[prevIdx]
        let prevEnd = stepEndOffsets[prevIdx]
        let target = prevIdx == 0 && (prevEnd - prevStart) <= 240.0
            ? 0.0
            : max(prevStart, prevEnd - 235.0)
        return seek(toMeters: target)
    }

    /// Jumps forward to ~235m before the upcoming turn (or just past it if already inside the corner).
    @discardableResult
    func jumpToNextTurn(currentStepIndex: Int) -> (stepIndex: Int, meters: Double) {
        guard isRunning, totalLength > 0 else { return (0, 0) }

        let targetMeters: Double
        if stepEndOffsets.indices.contains(currentStepIndex) {
            let endOffset = stepEndOffsets[currentStepIndex]
            let distRemainingOnStep = endOffset - traversedMeters
            if distRemainingOnStep > 250.0 {
                targetMeters = max(traversedMeters, endOffset - 235.0)
            } else if currentStepIndex + 1 < stepEndOffsets.count {
                let nextEnd = stepEndOffsets[currentStepIndex + 1]
                let nextStart = stepStartOffsets[currentStepIndex + 1]
                let nextLen = nextEnd - nextStart
                targetMeters = nextLen > 260.0
                    ? max(nextStart + 10.0, nextEnd - 235.0)
                    : min(totalLength - 15.0, nextStart + 10.0)
            } else {
                targetMeters = max(traversedMeters, totalLength - 65.0)
            }
        } else {
            targetMeters = min(totalLength - 15.0, traversedMeters + 250.0)
        }
        return seek(toMeters: targetMeters)
    }

    /// Jumps right before a tapped turn in `TurnListSheet`: tapping step `k > 0` places the bike
    /// ~235m before the corner INTO step `k` so all turn alerts for step `k` fire cleanly!
    @discardableResult
    func jumpToTurnStep(_ tappedStepIndex: Int) -> (stepIndex: Int, meters: Double) {
        guard isRunning, totalLength > 0, !stepEndOffsets.isEmpty else { return (0, 0) }
        if tappedStepIndex <= 0 {
            return seek(toMeters: 0.0)
        }
        let approachStepIdx = max(0, min(stepEndOffsets.count - 1, tappedStepIndex - 1))
        let startOffset = stepStartOffsets[approachStepIdx]
        let endOffset = stepEndOffsets[approachStepIdx]
        let target = max(startOffset + 2.0, endOffset - 235.0)
        return seek(toMeters: target)
    }

    /// Emits a single immediate fix at the current sought position (called AFTER ViewModel re-arms engine).
    func emitCurrentSeekFix() {
        guard isRunning else { return }
        emitFixAtCurrentPosition(speedMps: cornerApproachSpeedMps, now: Date())
    }

    private func seek(toMeters meters: Double) -> (stepIndex: Int, meters: Double) {
        isPausedRedLight = false
        skipAlertReadPacing()
        lockCountdownEnd = .distantPast
        lockCountdownRemaining = 0
        hasEmittedInitialFix = true
        tunnelEndDate = .distantPast
        tunnelRemainingSeconds = 0
        remainingOffRouteTicks = 0
        remainingWrongWayTicks = 0

        let clamped = max(0.0, min(max(0.0, totalLength - 5.0), meters))
        traversedMeters = clamped
        progressMeters = clamped

        let stepIdx = stepIndexForOffset(clamped)
        return (stepIdx, clamped)
    }

    // MARK: - Stress-Test Injectors

    /// Injects 3 consecutive fixes shifted 75m sideways to test real off-route detection & rerouting on the sofa.
    func injectOffRouteTest() {
        guard isRunning else { return }
        cancelLockCountdownAndStartNow()
        isPausedRedLight = false
        skipAlertReadPacing()
        tunnelEndDate = .distantPast
        tunnelRemainingSeconds = 0
        remainingWrongWayTicks = 0
        remainingOffRouteTicks = 3
    }

    /// Injects 3 consecutive fixes heading opposite (+180 deg) to test Viterbi wrong-way rerouting on the sofa.
    func injectWrongWayTest() {
        guard isRunning else { return }
        cancelLockCountdownAndStartNow()
        isPausedRedLight = false
        skipAlertReadPacing()
        tunnelEndDate = .distantPast
        tunnelRemainingSeconds = 0
        remainingOffRouteTicks = 0
        remainingWrongWayTicks = 3
    }

    /// Simulates a 3-second tunnel GPS blackout (fast-forwarding the 30s GPS watchdog immediately).
    func injectTunnelBlackout() {
        guard isRunning else { return }
        cancelLockCountdownAndStartNow()
        isPausedRedLight = false
        skipAlertReadPacing()
        remainingOffRouteTicks = 0
        remainingWrongWayTicks = 0
        tunnelEndDate = Date().addingTimeInterval(3.0)
        tunnelRemainingSeconds = 3.0
        onTunnelGPSLossTriggered?()
    }

    // MARK: - Tick Loop (4 Hz), Smart Auto-Cruise, Anti-Overshoot Clamping & Read Pacing

    private func stepForward() {
        guard isRunning else { return }
        let now = Date()

        // 0. Lock-Screen Countdown (4 -> 3 -> 2 -> 1 -> GO!)
        if now < lockCountdownEnd {
            let rem = max(1, Int(ceil(lockCountdownEnd.timeIntervalSince(now))))
            if rem != lockCountdownRemaining {
                lockCountdownRemaining = rem
                let gen = UIImpactFeedbackGenerator(style: .light)
                gen.impactOccurred()
            }
            return
        } else if lockCountdownRemaining > 0 || !hasEmittedInitialFix {
            lockCountdownRemaining = 0
            lockCountdownEnd = .distantPast
            hasEmittedInitialFix = true
            let gen = UIImpactFeedbackGenerator(style: .medium)
            gen.impactOccurred()
            emitFixAtCurrentPosition(speedMps: straightCruiseSpeedMps, now: now)
            return
        }

        // 1. Tunnel GPS Blackout (suppresses fixes for 3s while creeping slightly forward inside tunnel)
        if now < tunnelEndDate {
            tunnelRemainingSeconds = max(0, tunnelEndDate.timeIntervalSince(now))
            traversedMeters = min(max(0, totalLength - 25.0), traversedMeters + 2.0)
            progressMeters = traversedMeters
            return
        } else if tunnelRemainingSeconds > 0 {
            tunnelRemainingSeconds = 0
            tunnelEndDate = .distantPast
        }

        // 2. Off-route fault injection (75m perpendicular shift for 3 fixes)
        if remainingOffRouteTicks > 0 {
            remainingOffRouteTicks -= 1
            if let sample = PolylineDecoder.coordinate(atDistance: min(traversedMeters, totalLength), along: polyline) {
                let perpBearing = (sample.bearing + 90.0).truncatingRemainder(dividingBy: 360.0)
                let shifted = Self.offsetCoordinate(sample.coordinate, meters: 75.0, bearingDegrees: perpBearing)
                lastRawSimulatedCoordinate = shifted
                onSimulatedFix?(shifted, straightCruiseSpeedMps, perpBearing, 5.0, now)
            }
            return
        }

        // 3. Wrong-way fault injection (opposite 180 deg bearing at 32 km/h for 3 fixes)
        if remainingWrongWayTicks > 0 {
            remainingWrongWayTicks -= 1
            traversedMeters = max(0.0, traversedMeters - 12.0)
            progressMeters = traversedMeters
            if let sample = PolylineDecoder.coordinate(atDistance: min(traversedMeters, totalLength), along: polyline) {
                let reverseBearing = (sample.bearing + 180.0).truncatingRemainder(dividingBy: 360.0)
                onSimulatedFix?(sample.coordinate, 9.0, reverseBearing, 5.0, now)
            }
            return
        }

        // 4. Red-light pause: emit stationary 0 km/h fix every 1.0s (proves Band stays 100% silent at red lights!)
        if isPausedRedLight {
            isSlowingForCorner = false
            isAlertReadPacing = false
            alertReadRemainingSeconds = 0
            activeEffectiveMultiplier = 0
            pausedTickCounter += 1
            if pausedTickCounter % 4 == 0 {
                emitFixAtCurrentPosition(speedMps: 0.0, now: now)
            }
            return
        }

        // 5. Smart Auto-Cruise (6x-8x straights) + Anti-Overshoot Corner Brake (1x <= 280m) + 4.5s Read Pacing
        let (distToNextCorner, distSincePrevCorner) = cornerProximity(at: traversedMeters)
        let nearCorner = (distToNextCorner <= cornerBrakeZoneMeters) || (distSincePrevCorner <= postCornerCalmMeters)
        let inAlertReadWindow = now < alertReadWindowEnd

        if isSlowingForCorner != nearCorner {
            isSlowingForCorner = nearCorner
        }
        if inAlertReadWindow {
            isAlertReadPacing = true
            alertReadRemainingSeconds = max(0, alertReadWindowEnd.timeIntervalSince(now))
        } else if isAlertReadPacing {
            isAlertReadPacing = false
            alertReadRemainingSeconds = 0
        }

        let effectiveReportedSpeed: Double
        let metersAdvanceThisTick: Double

        if inAlertReadWindow {
            // Gentle glide while Band vibrates & rider reads card — never rushes across a corner into the next card!
            let gentleSpeed: Double
            if distToNextCorner <= 16.0 {
                gentleSpeed = 0.8
            } else if distToNextCorner <= 40.0 {
                gentleSpeed = 2.0
            } else {
                gentleSpeed = 3.6
            }
            effectiveReportedSpeed = cornerApproachSpeedMps
            metersAdvanceThisTick = gentleSpeed * tickIntervalSeconds
            activeEffectiveMultiplier = 1
        } else if nearCorner || speedMode == .x1 {
            // True 1x motorbike speed through every turn zone (<= 280m)
            effectiveReportedSpeed = cornerApproachSpeedMps
            metersAdvanceThisTick = cornerApproachSpeedMps * tickIntervalSeconds
            activeEffectiveMultiplier = 1
        } else {
            // Open straightaway: fly fast at Auto (6x-8x) or chosen multiplier, with anti-overshoot corner gate!
            let straightMult: Double
            switch speedMode {
            case .auto:
                straightMult = distToNextCorner > 650.0 ? 8.0 : 6.0
            case .x1:
                straightMult = 1.0
            case .x2:
                straightMult = 2.0
            case .x4:
                straightMult = 4.0
            case .x8:
                straightMult = 8.0
            }

            let rawAdvance = straightCruiseSpeedMps * tickIntervalSeconds * straightMult
            let safeAdvance: Double
            if distToNextCorner > cornerBrakeZoneMeters &&
                (distToNextCorner - rawAdvance) < (cornerBrakeZoneMeters - 10.0) {
                // Clamp right onto the braking gate (~272m before corner) so 250m/120m/50m are NEVER skipped!
                safeAdvance = max(2.0, distToNextCorner - (cornerBrakeZoneMeters - 8.0))
            } else {
                safeAdvance = rawAdvance
            }

            effectiveReportedSpeed = straightCruiseSpeedMps
            metersAdvanceThisTick = safeAdvance
            activeEffectiveMultiplier = Int(straightMult)
        }

        traversedMeters += metersAdvanceThisTick
        progressMeters = min(traversedMeters, totalLength)

        emitFixAtCurrentPosition(speedMps: effectiveReportedSpeed, now: now)

        if traversedMeters >= totalLength {
            stop()
            onFinished?()
        }
    }

    private func emitFixAtCurrentPosition(speedMps: Double, now: Date) {
        let clamped = min(traversedMeters, totalLength)
        guard let sample = PolylineDecoder.coordinate(atDistance: clamped, along: polyline) else { return }

        if isGPSJitterEnabled && speedMps > 0.1 {
            jitterTickPhase += 0.55
            // Realistic Saigon narrow-alley multipath jitter (±12..21m lateral + ±14° course wobble)
            let wave = sin(jitterTickPhase) * 14.0 + Double.random(in: -7.0...7.0)
            let sideBearing = (sample.bearing + (wave >= 0 ? 90.0 : -90.0) + 360.0).truncatingRemainder(dividingBy: 360.0)
            let jitteredCoord = Self.offsetCoordinate(sample.coordinate, meters: abs(wave), bearingDegrees: sideBearing)
            let jitteredBearing = (sample.bearing + Double.random(in: -14.0...14.0) + 360.0).truncatingRemainder(dividingBy: 360.0)
            let accuracy = Double.random(in: 16.0...25.0)
            lastRawSimulatedCoordinate = jitteredCoord
            onSimulatedFix?(jitteredCoord, speedMps, jitteredBearing, accuracy, now)
        } else {
            lastRawSimulatedCoordinate = nil
            onSimulatedFix?(sample.coordinate, speedMps, sample.bearing, 5.0, now)
        }
    }

    // MARK: - Geometry & Step Offsets

    private func loadGeometry(from route: NavigationRoute) -> Bool {
        var poly = Self.flattenStepPolylines(route.steps)
        if poly.count < 2 {
            poly = route.polyline
        }
        guard poly.count >= 2 else { return false }

        // Ensure simulated path physically reaches the exact destination pin (zero early gap!)
        if let last = poly.last, last.distance(to: route.destinationCoordinate) > 2.0 {
            poly.append(route.destinationCoordinate)
        }

        let geo = RouteGeometryIndex(route: route)
        self.polyline = poly
        self.stepStartOffsets = geo.stepStartOffsets
        self.stepEndOffsets = geo.stepEndOffsets
        self.totalLength = PolylineDecoder.totalLength(poly)
        self.totalRouteMeters = self.totalLength

        if totalLength > 1.0 && geo.stepEndOffsets.count >= 2 {
            self.turnMarkerFractions = geo.stepEndOffsets.dropLast().map {
                max(0.02, min(0.98, $0 / totalLength))
            }
        } else {
            self.turnMarkerFractions = []
        }
        return true
    }

    private func cornerProximity(at offset: Double) -> (toNext: Double, sincePrev: Double) {
        var prevEnd: Double = -9999.0
        for end in stepEndOffsets {
            if end > offset + 0.5 {
                return (end - offset, offset - prevEnd)
            }
            prevEnd = end
        }
        return (max(0.0, totalLength - offset), offset - prevEnd)
    }

    private func stepIndexForOffset(_ offset: Double) -> Int {
        guard !stepEndOffsets.isEmpty else { return 0 }
        for (idx, end) in stepEndOffsets.enumerated() {
            if offset <= end + 0.5 || idx == stepEndOffsets.count - 1 {
                return idx
            }
        }
        return max(0, stepEndOffsets.count - 1)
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
