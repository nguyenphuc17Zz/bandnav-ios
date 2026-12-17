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
    public let isOffRoute: Bool
    public let prepareThresholdMeters: Double
    public let imminentThresholdMeters: Double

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

// MARK: - TurnByTurnEngine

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

        public static let offRouteDistanceMeters: Double = 55.0
        public static let offRouteRequiredConsecutiveFixes: Int = 3
        public static let rerouteCooldownSeconds: TimeInterval = 20.0

        public static let arrivalRadiusMeters: Double = 25.0
        public static let stepAdvanceEndRadiusMeters: Double = 28.0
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

    private var hasStarted: Bool = false
    private var firedPostTurnForStep: Set<Int> = []
    private var firedPrepareForStep: Set<Int> = []
    private var firedMidCountdownForStep: Set<Int> = []
    private var firedImminentForStep: Set<Int> = []
    private var lastStraightHeartbeatRemaining: Double?

    private var consecutiveOffRouteCount: Int = 0
    private var lastRerouteRequestDate: Date?

    private var lastValidFixDate: Date?
    private var gpsLostAlertFired: Bool = false

    private var idleAnchorCoordinate: Coordinate?
    private var idleAnchorDate: Date?

    public init(route: NavigationRoute, settings: NavSettings = NavSettings()) {
        self.route = route
        self.settings = settings
    }

    /// Replace active route (e.g., after re-route) while preserving reroute cooldown timestamp.
    public func updateRoute(_ newRoute: NavigationRoute, now: Date = Date()) {
        self.route = newRoute
        self.currentStepIndex = 0
        self.hasArrived = false
        self.hasAutoStopped = false
        self.hasStarted = false
        self.firedPostTurnForStep.removeAll()
        self.firedPrepareForStep.removeAll()
        self.firedMidCountdownForStep.removeAll()
        self.firedImminentForStep.removeAll()
        self.lastStraightHeartbeatRemaining = nil
        self.consecutiveOffRouteCount = 0
        self.lastRerouteRequestDate = now
    }

    /// Computes speed-adaptive or fixed (prepare, imminent) thresholds in meters.
    public func thresholds(forSpeedMps speedMps: Double) -> (prepare: Double, imminent: Double) {
        if !settings.speedAdaptiveMilestones {
            return (settings.fixedPrepareMeters, settings.fixedImminentMeters)
        }
        // When speed is unknown (<0) or stationary (~0), fall back cleanly to sensible urban scooter speed (~30 km/h)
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
        let firstCoord = route.steps.first?.startCoordinate ?? route.destinationCoordinate
        return buildSnapshot(
            at: firstCoord,
            speedMps: 8.33,
            isOffRoute: false
        )
    }

    /// Process a live or simulated GPS fix.
    public func processLocation(
        _ coordinate: Coordinate,
        speedMetersPerSecond rawSpeed: Double,
        horizontalAccuracy: Double = 10.0,
        timestamp: Date = Date()
    ) -> NavigationTickResult {
        let speedMps = max(0.0, rawSpeed)

        // Ignore wildly inaccurate fixes (> 65m), unless we have never started yet
        if horizontalAccuracy > 65.0 && hasStarted {
            let snap = buildSnapshot(at: coordinate, speedMps: speedMps, isOffRoute: consecutiveOffRouteCount > 0)
            return NavigationTickResult(snapshot: snap, events: [])
        }

        lastValidFixDate = timestamp
        gpsLostAlertFired = false

        if hasArrived || hasAutoStopped || route.steps.isEmpty {
            let snap = buildSnapshot(at: coordinate, speedMps: speedMps, isOffRoute: false)
            return NavigationTickResult(snapshot: snap, events: [])
        }

        var events: [NavigationEvent] = []

        // 1. Check arrival at destination first
        let distToDestination = coordinate.distance(to: route.destinationCoordinate)
        if distToDestination <= Constants.arrivalRadiusMeters &&
            (currentStepIndex >= max(0, route.steps.count - 2) || route.distanceMeters <= 120) {
            hasArrived = true
            let onRoad = route.steps.last?.roadName
            let snap = buildSnapshot(at: coordinate, speedMps: speedMps, isOffRoute: false)
            events.append(.arrived(destinationName: route.destinationName, onRoad: onRoad))
            return NavigationTickResult(snapshot: snap, events: events)
        }

        // 2. Check Idle Auto-Stop (prevent battery drain when parked near destination or idle too long)
        if let idleEvent = evaluateIdleAutoStop(
            coordinate: coordinate,
            speedMps: speedMps,
            distanceToDestination: distToDestination,
            timestamp: timestamp
        ) {
            hasAutoStopped = true
            let snap = buildSnapshot(at: coordinate, speedMps: speedMps, isOffRoute: false)
            events.append(idleEvent)
            return NavigationTickResult(snapshot: snap, events: events)
        }

        // 3. Snap/advance step BEFORE emitting start announcement so we never announce a stale turn already behind the rider
        let justStarted = !hasStarted
        let previousStepIndex = currentStepIndex
        advanceStepIfNeeded(for: coordinate)
        let didAdvanceStep = currentStepIndex > previousStepIndex

        // 4. Emit start announcement on first fix (reflecting the actual current step!)
        if justStarted {
            hasStarted = true
            let startSnap = buildSnapshot(at: coordinate, speedMps: speedMps, isOffRoute: false)
            events.append(.started(startSnap))
            // Initialize straight heartbeat anchor so we don't immediately re-fire
            let minSeg = settings.activeTrackingCountdown
                ? Constants.activeCountdownMinSegmentMeters
                : Constants.straightHeartbeatMinSegmentMeters
            if startSnap.distanceToTurnMeters >= minSeg {
                lastStraightHeartbeatRemaining = startSnap.distanceToTurnMeters
            }
        }

        // 5. Evaluate off-route against entire route polyline
        let routeProjection = PolylineDecoder.project(coordinate, onto: route.polyline)
        let isOffRoute = routeProjection.distanceMeters > Constants.offRouteDistanceMeters

        if isOffRoute {
            consecutiveOffRouteCount += 1
            if consecutiveOffRouteCount >= Constants.offRouteRequiredConsecutiveFixes {
                let canReroute: Bool
                if let last = lastRerouteRequestDate {
                    canReroute = timestamp.timeIntervalSince(last) >= Constants.rerouteCooldownSeconds
                } else {
                    canReroute = true
                }
                if canReroute {
                    lastRerouteRequestDate = timestamp
                    consecutiveOffRouteCount = 0
                    events.append(.rerouteRequested(from: coordinate))
                }
            }
            let snap = buildSnapshot(at: coordinate, speedMps: speedMps, isOffRoute: true)
            return NavigationTickResult(snapshot: snap, events: events)
        } else {
            consecutiveOffRouteCount = 0
        }

        // 6. Build live snapshot & trigger milestones
        let snapshot = buildSnapshot(at: coordinate, speedMps: speedMps, isOffRoute: false)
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
                // Active tracking mid-turn countdown (~120m) only while moving
                firedMidCountdownForStep.insert(stepIdx)
                events.append(.countdownUpdate(snapshot))
            }
        } else if didAdvanceStep &&
                    !justStarted &&
                    settings.postTurnConfirmEnabled &&
                    !firedPostTurnForStep.contains(stepIdx) {
            // Instant post-turn confirmation right after entering the new road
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

    private func advanceStepIfNeeded(for coordinate: Coordinate) {
        // Phase A: Tight sequential step transitions (and instant skip of < 5m stub steps)
        while currentStepIndex + 1 < route.steps.count {
            let currentStep = route.steps[currentStepIndex]
            let nextStep = route.steps[currentStepIndex + 1]

            if currentStep.distanceMeters < 5.0 {
                currentStepIndex += 1
                lastStraightHeartbeatRemaining = nil
                continue
            }

            let curProj = PolylineDecoder.project(coordinate, onto: currentStep.polyline)
            let nextProj = PolylineDecoder.project(coordinate, onto: nextStep.polyline)

            let clearlyCloserToNext = nextProj.distanceMeters <= 32.0 &&
                (nextProj.distanceMeters + 8.0 < curProj.distanceMeters)
            let clearedCornerOntoNext = curProj.remainingDistanceMeters <= 12.0 &&
                nextProj.distanceMeters <= 35.0 &&
                nextProj.distanceMeters <= curProj.distanceMeters + 5.0

            if clearlyCloserToNext || clearedCornerOntoNext {
                currentStepIndex += 1
                lastStraightHeartbeatRemaining = nil
            } else {
                break
            }
        }

        // Phase B: Global forward catch-up across remaining steps.
        // Prevents ever freezing on a passed micro-step (e.g. "10m Quẹo trái") when the rider is already
        // riding along a later segment (e.g. step[i+2] approaching "Quẹo phải") after GPS lag or cutting an alley!
        guard currentStepIndex + 1 < route.steps.count else { return }
        let curStep = route.steps[currentStepIndex]
        let curProj = PolylineDecoder.project(coordinate, onto: curStep.polyline)

        guard curProj.distanceMeters > 28.0 || curProj.remainingDistanceMeters <= 12.0 else {
            return
        }

        var bestDistance = Double.greatestFiniteMagnitude
        var candidateDistances: [(index: Int, distance: Double)] = []

        for j in (currentStepIndex + 1)..<route.steps.count {
            let proj = PolylineDecoder.project(coordinate, onto: route.steps[j].polyline)
            if proj.distanceMeters <= 38.0 && proj.distanceMeters + 10.0 < curProj.distanceMeters {
                candidateDistances.append((j, proj.distanceMeters))
                if proj.distanceMeters < bestDistance {
                    bestDistance = proj.distanceMeters
                }
            }
        }

        // Pick the earliest future step within 8m of the closest match (protects loop/out-and-back routes)
        if let matched = candidateDistances.first(where: { $0.distance <= bestDistance + 8.0 }) {
            currentStepIndex = matched.index
            lastStraightHeartbeatRemaining = nil
        }
    }

    private func buildSnapshot(
        at coordinate: Coordinate,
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
                imminentThresholdMeters: th.imminent
            )
        }

        let idx = min(currentStepIndex, route.steps.count - 1)
        let currentStep = route.steps[idx]
        let curProj = PolylineDecoder.project(coordinate, onto: currentStep.polyline)
        let distToTurn = max(0.0, curProj.remainingDistanceMeters)

        // Remaining route distance & estimated remaining duration
        var remainingRoute = distToTurn
        var remainingDuration = currentStep.distanceMeters > 0
            ? currentStep.durationSeconds * min(1.0, distToTurn / currentStep.distanceMeters)
            : 0.0
        if idx + 1 < route.steps.count {
            for j in (idx + 1)..<route.steps.count {
                remainingRoute += route.steps[j].distanceMeters
                remainingDuration += route.steps[j].durationSeconds
            }
        }

        let upcomingManeuver: ManeuverType
        let toRoadName: String?
        let nextSegmentLength: Double?
        var lookAhead: LookAheadTurn?

        if idx + 1 < route.steps.count {
            let nextStep = route.steps[idx + 1]
            upcomingManeuver = nextStep.maneuver
            toRoadName = nextStep.roadName ?? (idx + 1 == route.steps.count - 1 ? route.destinationName : nil)
            nextSegmentLength = nextStep.distanceMeters

            // Check double-turn look-ahead (< 150m after this turn)
            if nextStep.distanceMeters < Constants.doubleTurnLookAheadMeters,
               idx + 2 < route.steps.count {
                let afterNext = route.steps[idx + 2]
                lookAhead = LookAheadTurn(
                    distanceMeters: nextStep.distanceMeters,
                    maneuver: afterNext.maneuver,
                    roadName: afterNext.roadName
                )
            }
        } else {
            upcomingManeuver = .arrive
            toRoadName = route.destinationName
            nextSegmentLength = nil
        }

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
            isOffRoute: isOffRoute,
            prepareThresholdMeters: th.prepare,
            imminentThresholdMeters: th.imminent
        )
    }
}
