import Foundation

// MARK: - Snapshot & Events

public struct LookAheadTurn: Equatable, Sendable {
    public let distanceMeters: Double
    public let maneuver: ManeuverType
    public let roadName: String?

    public init(distanceMeters: Double, maneuver: ManeuverType, roadName: String?) {
        self.distanceMeters = distanceMeters
        self.maneuver = maneuver
        self.roadName = roadName
    }
}

public struct NavigationSnapshot: Equatable, Sendable {
    public let currentStepIndex: Int
    public let totalSteps: Int
    public let upcomingManeuver: ManeuverType
    public let onRoadName: String?
    public let toRoadName: String?
    public let destinationName: String
    public let distanceToTurnMeters: Double
    public let nextSegmentLengthMeters: Double?
    public let remainingRouteMeters: Double
    public let remainingDurationSeconds: Double
    public let speedMetersPerSecond: Double
    public let lookAheadTurn: LookAheadTurn?
    public let followingStepPreview: LookAheadTurn?
    public let isOffRoute: Bool
    public let prepareThresholdMeters: Double
    public let imminentThresholdMeters: Double
    public let snappedCoordinate: Coordinate?
    public let matchedRoadBearing: Double?
    public let matchedProgressMeters: Double?

    public init(
        currentStepIndex: Int,
        totalSteps: Int,
        upcomingManeuver: ManeuverType,
        onRoadName: String?,
        toRoadName: String?,
        destinationName: String,
        distanceToTurnMeters: Double,
        nextSegmentLengthMeters: Double?,
        remainingRouteMeters: Double,
        remainingDurationSeconds: Double,
        speedMetersPerSecond: Double,
        lookAheadTurn: LookAheadTurn?,
        followingStepPreview: LookAheadTurn? = nil,
        isOffRoute: Bool,
        prepareThresholdMeters: Double,
        imminentThresholdMeters: Double,
        snappedCoordinate: Coordinate? = nil,
        matchedRoadBearing: Double? = nil,
        matchedProgressMeters: Double? = nil
    ) {
        self.currentStepIndex = currentStepIndex
        self.totalSteps = totalSteps
        self.upcomingManeuver = upcomingManeuver
        self.onRoadName = onRoadName
        self.toRoadName = toRoadName
        self.destinationName = destinationName
        self.distanceToTurnMeters = distanceToTurnMeters
        self.nextSegmentLengthMeters = nextSegmentLengthMeters
        self.remainingRouteMeters = remainingRouteMeters
        self.remainingDurationSeconds = remainingDurationSeconds
        self.speedMetersPerSecond = speedMetersPerSecond
        self.lookAheadTurn = lookAheadTurn
        self.followingStepPreview = followingStepPreview
        self.isOffRoute = isOffRoute
        self.prepareThresholdMeters = prepareThresholdMeters
        self.imminentThresholdMeters = imminentThresholdMeters
        self.snappedCoordinate = snappedCoordinate
        self.matchedRoadBearing = matchedRoadBearing
        self.matchedProgressMeters = matchedProgressMeters
    }

    public var speedKmh: Double {
        max(0, speedMetersPerSecond * 3.6)
    }
}

public enum NavigationEvent: Equatable, Sendable {
    case started(NavigationSnapshot)
    case postTurnConfirmed(NavigationSnapshot)
    case prepare(NavigationSnapshot)
    case countdownUpdate(NavigationSnapshot)
    case imminent(NavigationSnapshot)
    case straightHeartbeat(NavigationSnapshot)
    case rerouteRequested(from: Coordinate)
    case gpsLost
    case arrived(destinationName: String, onRoad: String?)
    case idleAutoStopped(nearDestination: Bool)
}

public struct NavigationTickResult: Equatable, Sendable {
    public let snapshot: NavigationSnapshot
    public let events: [NavigationEvent]
}

// MARK: - TurnByTurnEngine (Google Maps / Mapbox Continuous 1D Viterbi Map-Matching)

/// Pure, deterministic state machine for Vietnamese motorbike turn-by-turn guidance.
public final class TurnByTurnEngine {

    public struct Constants {
        public static let prepareSeconds: Double = 18.0
        public static let prepareMinMeters: Double = 150.0
        public static let prepareMaxMeters: Double = 400.0

        public static let imminentSeconds: Double = 5.0
        public static let imminentMinMeters: Double = 45.0
        public static let imminentMaxMeters: Double = 110.0

        public static let doubleTurnLookAheadMeters: Double = 150.0
        public static let straightHeartbeatMinSegmentMeters: Double = 1500.0
        public static let activeCountdownStraightIntervalMeters: Double = 500.0
        public static let activeCountdownMinSegmentMeters: Double = 700.0
        public static let activeMidCountdownMeters: Double = 125.0
        public static let movingMinSpeedMps: Double = 1.2 // ~4.3 km/h (silent while stopped at red lights)

        public static let offRouteMinMeters: Double = 38.0
        public static let offRouteMaxMeters: Double = 65.0
        public static let offRouteRequiredConsecutiveFixes: Int = 3
        public static let wrongWayRequiredConsecutiveFixes: Int = 3
        public static let roadSnapMaxDistanceMeters: Double = 28.0
        public static let rerouteCooldownSeconds: TimeInterval = 20.0

        public static let arrivalRadiusMeters: Double = 22.0
        public static let arrivalSimulatedRadiusMeters: Double = 16.0
        public static let arrivalMaxRemainingRouteMeters: Double = 38.0
        public static let arrivalSimulatedMaxRemainingMeters: Double = 18.0
        public static let gpsLostTimeoutSeconds: TimeInterval = 30.0

        public static let idleAnchorRadiusMeters: Double = 20.0
        public static let idleSpeedThresholdMps: Double = 0.28 // ~1 km/h
        public static let idleNearDestinationDistanceMeters: Double = 120.0
        public static let idleNearDestinationDurationSeconds: TimeInterval = 180.0 // 3 min
        public static let idleAnywhereDurationSeconds: TimeInterval = 600.0 // 10 min
    }

    public private(set) var route: NavigationRoute
    public var settings: NavSettings

    public private(set) var currentStepIndex: Int = 0
    public private(set) var hasArrived: Bool = false
    public private(set) var hasAutoStopped: Bool = false

    private var geometryIndex: RouteGeometryIndex
    private var lastMatchedProgressMeters: Double?
    private var lastMatchResult: RouteMatchResult?

    private var hasStarted: Bool = false
    private var firedPostTurnForStep: Set<Int> = []
    private var firedPrepareForStep: Set<Int> = []
    private var firedMidCountdownForStep: Set<Int> = []
    private var firedImminentForStep: Set<Int> = []
    private var lastStraightHeartbeatRemaining: Double?

    private var consecutiveOffRouteCount: Int = 0
    private var consecutiveWrongWayCount: Int = 0
    private var lastRerouteRequestDate: Date?

    private var lastValidFixDate: Date?
    private var gpsLostAlertFired: Bool = false

    private var idleAnchorCoordinate: Coordinate?
    private var idleAnchorDate: Date?

    public init(route: NavigationRoute, settings: NavSettings = NavSettings()) {
        self.route = route
        self.settings = settings
        self.geometryIndex = RouteGeometryIndex(route: route)
        self.currentStepIndex = Self.firstRideableStepIndex(in: route)
    }

    /// Replace active route (e.g., after re-route) while preserving reroute cooldown timestamp.
    public func updateRoute(_ newRoute: NavigationRoute, now: Date = Date()) {
        self.route = newRoute
        self.geometryIndex = RouteGeometryIndex(route: newRoute)
        self.currentStepIndex = Self.firstRideableStepIndex(in: newRoute)
        self.lastMatchedProgressMeters = nil
        self.lastMatchResult = nil
        self.hasArrived = false
        self.hasAutoStopped = false
        self.hasStarted = false
        self.firedPostTurnForStep.removeAll()
        self.firedPrepareForStep.removeAll()
        self.firedMidCountdownForStep.removeAll()
        self.firedImminentForStep.removeAll()
        self.lastStraightHeartbeatRemaining = nil
        self.consecutiveOffRouteCount = 0
        self.consecutiveWrongWayCount = 0
        self.lastRerouteRequestDate = now
    }

    /// Repositions engine progress forward OR backward during interactive route simulation
    /// (scrubber, previous/next turn buttons, or tapping a step in TurnListSheet),
    /// re-arming all turn alerts from `targetStepIndex` onward without re-firing `.started`.
    public func repositionForSimulation(
        toStepIndex targetStepIndex: Int,
        progressMeters: Double,
        now: Date = Date()
    ) {
        let clampedStep = max(0, min(max(0, route.steps.count - 1), targetStepIndex))
        let clampedProgress = max(0.0, min(geometryIndex.totalLengthMeters, progressMeters))

        self.currentStepIndex = clampedStep
        self.lastMatchedProgressMeters = clampedProgress
        self.lastMatchResult = nil
        self.hasArrived = false
        self.hasAutoStopped = false
        self.hasStarted = true
        self.consecutiveOffRouteCount = 0
        self.consecutiveWrongWayCount = 0
        self.lastStraightHeartbeatRemaining = nil
        self.lastValidFixDate = now
        self.gpsLostAlertFired = false
        self.idleAnchorCoordinate = nil
        self.idleAnchorDate = nil

        // Keep prior steps (< clampedStep) marked fired, and re-arm all steps >= clampedStep
        self.firedPostTurnForStep = Set(0..<clampedStep)
        self.firedPrepareForStep = Set(0..<clampedStep)
        self.firedMidCountdownForStep = Set(0..<clampedStep)
        self.firedImminentForStep = Set(0..<clampedStep)
    }

    /// Fast-forwards the GPS watchdog clock past 30s to test real tunnel GPS-loss alert delivery cleanly.
    public func simulateTunnelGPSLoss(now: Date = Date()) -> NavigationEvent? {
        guard !hasArrived, !hasAutoStopped else { return nil }
        hasStarted = true
        gpsLostAlertFired = false
        lastValidFixDate = now.addingTimeInterval(-(Constants.gpsLostTimeoutSeconds + 1.5))
        return checkGPSWatchdog(now: now)
    }

    /// Computes speed-adaptive or fixed (prepare, imminent) thresholds in meters.
    public func thresholds(forSpeedMps speedMps: Double) -> (prepare: Double, imminent: Double) {
        if !settings.speedAdaptiveMilestones {
            return (settings.fixedPrepareMeters, settings.fixedImminentMeters)
        }
        let effectiveSpeed = speedMps > 1.5 ? speedMps : 8.33
        let prepare = max(
            Constants.prepareMinMeters,
            min(Constants.prepareMaxMeters, effectiveSpeed * Constants.prepareSeconds)
        )
        let imminent = max(
            Constants.imminentMinMeters,
            min(Constants.imminentMaxMeters, effectiveSpeed * Constants.imminentSeconds)
        )
        return (prepare, imminent)
    }

    /// Build initial snapshot when starting navigation before the first GPS fix moves.
    public func startSnapshot() -> NavigationSnapshot {
        let startIdx = min(currentStepIndex, max(0, route.steps.count - 1))
        let firstCoord = route.steps.indices.contains(startIdx)
            ? route.steps[startIdx].startCoordinate
            : route.destinationCoordinate
        let initialMatch = geometryIndex.match(
            coordinate: firstCoord,
            courseDegrees: -1.0,
            speedMps: 8.33,
            lastProgressMeters: nil,
            lastStepIndex: startIdx,
            elapsedSeconds: 1.0
        )
        return buildSnapshot(
            at: firstCoord,
            match: initialMatch,
            speedMps: 8.33,
            isOffRoute: false
        )
    }

    /// Process a live or simulated GPS fix using Google Maps / Mapbox-style Viterbi map-matching.
    public func processLocation(
        _ coordinate: Coordinate,
        speedMetersPerSecond rawSpeed: Double,
        courseDegrees: Double = -1.0,
        horizontalAccuracy: Double = 10.0,
        timestamp: Date = Date()
    ) -> NavigationTickResult {
        let speedMps = max(0.0, rawSpeed)
        let elapsedSinceLastFix = lastValidFixDate.map { max(0.2, timestamp.timeIntervalSince($0)) } ?? 1.0

        // Ignore wildly inaccurate fixes (> 65m), unless we have never started yet
        if horizontalAccuracy > 65.0 && hasStarted {
            let snap = buildSnapshot(
                at: coordinate,
                match: lastMatchResult,
                speedMps: speedMps,
                isOffRoute: consecutiveOffRouteCount > 0
            )
            return NavigationTickResult(snapshot: snap, events: [])
        }

        lastValidFixDate = timestamp
        gpsLostAlertFired = false

        if hasArrived || hasAutoStopped || route.steps.isEmpty {
            let snap = buildSnapshot(at: coordinate, match: lastMatchResult, speedMps: speedMps, isOffRoute: false)
            return NavigationTickResult(snapshot: snap, events: [])
        }

        var events: [NavigationEvent] = []

        // 1. Check Idle Auto-Stop first (prevent battery drain when parked near destination or idle too long)
        let distToDestination = coordinate.distance(to: route.destinationCoordinate)
        if let idleEvent = evaluateIdleAutoStop(
            coordinate: coordinate,
            speedMps: speedMps,
            distanceToDestination: distToDestination,
            timestamp: timestamp
        ) {
            hasAutoStopped = true
            let snap = buildSnapshot(at: coordinate, match: lastMatchResult, speedMps: speedMps, isOffRoute: false)
            events.append(idleEvent)
            return NavigationTickResult(snapshot: snap, events: events)
        }

        // 2. Continuous 1D Viterbi Map-Matching (distance + heading + physical continuity)
        let match = geometryIndex.match(
            coordinate: coordinate,
            courseDegrees: courseDegrees,
            speedMps: speedMps,
            lastProgressMeters: lastMatchedProgressMeters,
            lastStepIndex: currentStepIndex,
            elapsedSeconds: elapsedSinceLastFix
        )

        // 3. Synchronized arrival check: requires BOTH close crow-flies distance AND short remaining route
        //    so passing behind a block on a loop street or simulating far from the red pin NEVER triggers early!
        let isHighPrecisionSim = horizontalAccuracy <= 5.5
        let effectiveArrivalRadius = isHighPrecisionSim ? Constants.arrivalSimulatedRadiusMeters : Constants.arrivalRadiusMeters
        let effectiveRemainingLimit = isHighPrecisionSim ? Constants.arrivalSimulatedMaxRemainingMeters : Constants.arrivalMaxRemainingRouteMeters
        if distToDestination <= effectiveArrivalRadius &&
            match.remainingRouteMeters <= effectiveRemainingLimit &&
            (match.stepIndex >= max(0, route.steps.count - 2) || route.distanceMeters <= 120) {
            hasArrived = true
            currentStepIndex = max(currentStepIndex, match.stepIndex)
            lastMatchedProgressMeters = match.progressMeters
            lastMatchResult = match
            let onRoad = route.steps.last?.roadName
            let snap = buildSnapshot(at: route.destinationCoordinate, match: match, speedMps: speedMps, isOffRoute: false)
            events.append(.arrived(destinationName: route.destinationName, onRoad: onRoad))
            return NavigationTickResult(snapshot: snap, events: events)
        }

        // 4. Dynamic accuracy-adaptive off-route threshold (Google Maps style: 38m..65m)
        let dynamicOffRouteThreshold = max(
            Constants.offRouteMinMeters,
            min(Constants.offRouteMaxMeters, max(0.0, horizontalAccuracy) * 1.5 + 22.0)
        )
        let isOffRoute = match.crossTrackMeters > dynamicOffRouteThreshold

        if isOffRoute {
            consecutiveOffRouteCount += 1
            consecutiveWrongWayCount = 0

            if !hasStarted {
                hasStarted = true
                let startSnap = buildSnapshot(at: coordinate, match: match, speedMps: speedMps, isOffRoute: true)
                events.append(.started(startSnap))
            }

            if consecutiveOffRouteCount >= Constants.offRouteRequiredConsecutiveFixes && canReroute(now: timestamp) {
                lastRerouteRequestDate = timestamp
                consecutiveOffRouteCount = 0
                events.append(.rerouteRequested(from: coordinate))
            }

            let snap = buildSnapshot(at: coordinate, match: match, speedMps: speedMps, isOffRoute: true)
            return NavigationTickResult(snapshot: snap, events: events)
        } else {
            consecutiveOffRouteCount = 0
        }

        // 5. Wrong-way detection (riding >= 12.6 km/h opposite > 135 deg along route for 3 fixes -> auto-reroute!)
        if match.isWrongWay {
            consecutiveWrongWayCount += 1
            if !hasStarted {
                hasStarted = true
                let startSnap = buildSnapshot(at: coordinate, match: match, speedMps: speedMps, isOffRoute: false)
                events.append(.started(startSnap))
            }
            if consecutiveWrongWayCount >= Constants.wrongWayRequiredConsecutiveFixes && canReroute(now: timestamp) {
                lastRerouteRequestDate = timestamp
                consecutiveWrongWayCount = 0
                events.append(.rerouteRequested(from: coordinate))
            }
            let snap = buildSnapshot(at: coordinate, match: match, speedMps: speedMps, isOffRoute: false)
            return NavigationTickResult(snapshot: snap, events: events)
        } else {
            consecutiveWrongWayCount = 0
        }

        // 6. Commit monotonic Viterbi progress & step index BEFORE emitting start/turn events
        let justStarted = !hasStarted
        let previousStepIndex = currentStepIndex
        let nextStepIdx = max(currentStepIndex, match.stepIndex)
        let didAdvanceStep = nextStepIdx > previousStepIndex

        currentStepIndex = nextStepIdx
        lastMatchedProgressMeters = match.progressMeters
        lastMatchResult = match
        if didAdvanceStep {
            lastStraightHeartbeatRemaining = nil
        }

        let snapshot = buildSnapshot(at: coordinate, match: match, speedMps: speedMps, isOffRoute: false)

        if justStarted {
            hasStarted = true
            events.append(.started(snapshot))
            let minSeg = settings.activeTrackingCountdown
                ? Constants.activeCountdownMinSegmentMeters
                : Constants.straightHeartbeatMinSegmentMeters
            if snapshot.distanceToTurnMeters >= minSeg {
                lastStraightHeartbeatRemaining = snapshot.distanceToTurnMeters
            }
        }

        // 7. Trigger turn milestones, post-turn confirmation, and active movement countdown
        let stepIdx = currentStepIndex
        let distToTurn = snapshot.distanceToTurnMeters
        let isMoving = speedMps >= Constants.movingMinSpeedMps

        if distToTurn <= snapshot.imminentThresholdMeters {
            if !firedImminentForStep.contains(stepIdx) {
                firedImminentForStep.insert(stepIdx)
                firedMidCountdownForStep.insert(stepIdx)
                firedPrepareForStep.insert(stepIdx)
                firedPostTurnForStep.insert(stepIdx)
                events.append(.imminent(snapshot))
            }
        } else if distToTurn <= snapshot.prepareThresholdMeters {
            if !firedPrepareForStep.contains(stepIdx) {
                firedPrepareForStep.insert(stepIdx)
                firedPostTurnForStep.insert(stepIdx)
                events.append(.prepare(snapshot))
            } else if settings.activeTrackingCountdown &&
                        isMoving &&
                        !firedMidCountdownForStep.contains(stepIdx) &&
                        distToTurn <= Constants.activeMidCountdownMeters &&
                        distToTurn > snapshot.imminentThresholdMeters + 25.0 {
                firedMidCountdownForStep.insert(stepIdx)
                events.append(.countdownUpdate(snapshot))
            }
        } else if didAdvanceStep &&
                    !justStarted &&
                    settings.postTurnConfirmEnabled &&
                    !firedPostTurnForStep.contains(stepIdx) {
            firedPostTurnForStep.insert(stepIdx)
            lastStraightHeartbeatRemaining = distToTurn
            events.append(.postTurnConfirmed(snapshot))
        } else {
            let wantHeartbeat = settings.straightHeartbeatEnabled || settings.activeTrackingCountdown
            let bufferAbovePrepare = settings.activeTrackingCountdown ? 140.0 : 250.0
            if wantHeartbeat && distToTurn > snapshot.prepareThresholdMeters + bufferAbovePrepare {
                let stepLength = route.steps[stepIdx].distanceMeters
                let minSegment = settings.activeTrackingCountdown
                    ? Constants.activeCountdownMinSegmentMeters
                    : Constants.straightHeartbeatMinSegmentMeters
                let interval = settings.activeTrackingCountdown
                    ? min(settings.straightHeartbeatMeters, Constants.activeCountdownStraightIntervalMeters)
                    : settings.straightHeartbeatMeters

                if stepLength >= minSegment {
                    if let lastRem = lastStraightHeartbeatRemaining {
                        if isMoving && (lastRem - distToTurn) >= interval {
                            lastStraightHeartbeatRemaining = distToTurn
                            events.append(.straightHeartbeat(snapshot))
                        }
                    } else {
                        lastStraightHeartbeatRemaining = distToTurn
                    }
                }
            }
        }

        return NavigationTickResult(snapshot: snapshot, events: events)
    }

    /// Periodic watchdog (called every ~5s by ViewModel) to detect GPS loss in tunnels (> 30s without a fix).
    public func checkGPSWatchdog(now: Date = Date()) -> NavigationEvent? {
        guard hasStarted, !hasArrived, !hasAutoStopped else { return nil }
        guard let lastFix = lastValidFixDate else { return nil }
        if !gpsLostAlertFired && now.timeIntervalSince(lastFix) >= Constants.gpsLostTimeoutSeconds {
            gpsLostAlertFired = true
            return .gpsLost
        }
        return nil
    }

    // MARK: - Internal Helpers

    private static func firstRideableStepIndex(in route: NavigationRoute) -> Int {
        for (i, step) in route.steps.enumerated() {
            if step.distanceMeters >= 5.0 || i == route.steps.count - 1 {
                return i
            }
        }
        return 0
    }

    private func canReroute(now: Date) -> Bool {
        guard let last = lastRerouteRequestDate else { return true }
        return now.timeIntervalSince(last) >= Constants.rerouteCooldownSeconds
    }

    private func evaluateIdleAutoStop(
        coordinate: Coordinate,
        speedMps: Double,
        distanceToDestination: Double,
        timestamp: Date
    ) -> NavigationEvent? {
        guard let anchor = idleAnchorCoordinate, let anchorTime = idleAnchorDate else {
            idleAnchorCoordinate = coordinate
            idleAnchorDate = timestamp
            return nil
        }

        let moved = anchor.distance(to: coordinate)
        if moved > Constants.idleAnchorRadiusMeters || speedMps > Constants.idleSpeedThresholdMps {
            idleAnchorCoordinate = coordinate
            idleAnchorDate = timestamp
            return nil
        }

        let elapsed = timestamp.timeIntervalSince(anchorTime)
        if distanceToDestination <= Constants.idleNearDestinationDistanceMeters &&
            elapsed >= Constants.idleNearDestinationDurationSeconds {
            return .idleAutoStopped(nearDestination: true)
        }
        if elapsed >= Constants.idleAnywhereDurationSeconds {
            return .idleAutoStopped(nearDestination: false)
        }
        return nil
    }

    private func buildSnapshot(
        at coordinate: Coordinate,
        match: RouteMatchResult?,
        speedMps: Double,
        isOffRoute: Bool
    ) -> NavigationSnapshot {
        let th = thresholds(forSpeedMps: speedMps)
        guard !route.steps.isEmpty else {
            let d = coordinate.distance(to: route.destinationCoordinate)
            return NavigationSnapshot(
                currentStepIndex: 0,
                totalSteps: 0,
                upcomingManeuver: .arrive,
                onRoadName: nil,
                toRoadName: route.destinationName,
                destinationName: route.destinationName,
                distanceToTurnMeters: d,
                nextSegmentLengthMeters: nil,
                remainingRouteMeters: d,
                remainingDurationSeconds: d / 8.33,
                speedMetersPerSecond: speedMps,
                lookAheadTurn: nil,
                isOffRoute: isOffRoute,
                prepareThresholdMeters: th.prepare,
                imminentThresholdMeters: th.imminent,
                snappedCoordinate: coordinate,
                matchedRoadBearing: nil
            )
        }

        let idx = min(currentStepIndex, route.steps.count - 1)
        let currentStep = route.steps[idx]

        let distToTurn: Double
        let remainingRoute: Double
        let snapped: Coordinate
        let roadBearing: Double?

        if let m = match, m.stepIndex == idx {
            distToTurn = max(0.0, m.distanceToStepEndMeters)
            remainingRoute = max(distToTurn, m.remainingRouteMeters)
            let shouldSnap = !isOffRoute && m.crossTrackMeters <= Constants.roadSnapMaxDistanceMeters
            snapped = shouldSnap ? m.snappedCoordinate : coordinate
            roadBearing = shouldSnap ? m.roadBearing : nil
        } else {
            let curProj = PolylineDecoder.project(coordinate, onto: currentStep.polyline)
            distToTurn = max(0.0, curProj.remainingDistanceMeters)
            var rem = distToTurn
            if idx + 1 < route.steps.count {
                for j in (idx + 1)..<route.steps.count {
                    rem += route.steps[j].distanceMeters
                }
            }
            remainingRoute = rem
            snapped = coordinate
            roadBearing = nil
        }

        var remainingDuration = currentStep.durationSeconds * geometryIndex.stepDurationFractionRemaining(
            stepIndex: idx,
            distanceToStepEnd: distToTurn
        )
        if idx + 1 < route.steps.count {
            for j in (idx + 1)..<route.steps.count {
                remainingDuration += route.steps[j].durationSeconds
            }
        }

        let upcomingManeuver: ManeuverType
        let toRoadName: String?
        let nextSegmentLength: Double?
        var lookAhead: LookAheadTurn?
        var followingPreview: LookAheadTurn?

        if idx + 1 < route.steps.count {
            let nextStep = route.steps[idx + 1]
            upcomingManeuver = nextStep.maneuver
            toRoadName = nextStep.roadName ?? (idx + 1 == route.steps.count - 1 ? route.destinationName : nil)
            nextSegmentLength = nextStep.distanceMeters

            if idx + 2 < route.steps.count {
                let afterNext = route.steps[idx + 2]
                let preview = LookAheadTurn(
                    distanceMeters: nextStep.distanceMeters,
                    maneuver: afterNext.maneuver,
                    roadName: afterNext.roadName
                )
                followingPreview = preview
                if nextStep.distanceMeters < Constants.doubleTurnLookAheadMeters {
                    lookAhead = preview
                }
            }
        } else {
            upcomingManeuver = .arrive
            toRoadName = route.destinationName
            nextSegmentLength = nil
        }

        let matchedProgress: Double = {
            if let m = match, m.stepIndex == idx {
                return m.progressMeters
            }
            if idx < geometryIndex.stepEndOffsets.count {
                return max(0.0, geometryIndex.stepEndOffsets[idx] - distToTurn)
            }
            return max(0.0, geometryIndex.totalLengthMeters - remainingRoute)
        }()

        return NavigationSnapshot(
            currentStepIndex: idx,
            totalSteps: route.steps.count,
            upcomingManeuver: upcomingManeuver,
            onRoadName: currentStep.roadName,
            toRoadName: toRoadName,
            destinationName: route.destinationName,
            distanceToTurnMeters: distToTurn,
            nextSegmentLengthMeters: nextSegmentLength,
            remainingRouteMeters: remainingRoute,
            remainingDurationSeconds: remainingDuration,
            speedMetersPerSecond: speedMps,
            lookAheadTurn: lookAhead,
            followingStepPreview: followingPreview,
            isOffRoute: isOffRoute,
            prepareThresholdMeters: th.prepare,
            imminentThresholdMeters: th.imminent,
            snappedCoordinate: snapped,
            matchedRoadBearing: roadBearing,
            matchedProgressMeters: matchedProgress
        )
    }
}
