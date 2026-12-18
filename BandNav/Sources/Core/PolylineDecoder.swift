import Foundation

public struct PolylineProjection: Equatable, Sendable {
    /// Perpendicular distance (meters) from the user's coordinate to the closest segment.
    public let distanceMeters: Double
    /// Index of the closest segment start vertex (`0 ... polyline.count - 2`).
    public let segmentIndex: Int
    /// Fractional position `[0, 1]` along that segment.
    public let segmentFraction: Double
    /// Remaining route distance (meters) from the projected point to the end of the polyline.
    public let remainingDistanceMeters: Double
    /// Total length (meters) of the polyline.
    public let totalDistanceMeters: Double

    public var progressFraction: Double {
        guard totalDistanceMeters > 0 else { return 1.0 }
        return max(0.0, min(1.0, 1.0 - (remainingDistanceMeters / totalDistanceMeters)))
    }
}

public enum PolylineDecoder {

    /// Decodes a Google Encoded Polyline string (precision 1e-5) into coordinates.
    public static func decode(_ encoded: String, precision: Double = 1e5) -> [Coordinate] {
        guard !encoded.isEmpty else { return [] }
        var coordinates: [Coordinate] = []
        let bytes = Array(encoded.utf8)
        var index = 0
        var lat = 0
        var lon = 0

        while index < bytes.count {
            guard let dLat = nextDelta(bytes: bytes, index: &index),
                  let dLon = nextDelta(bytes: bytes, index: &index) else {
                break
            }
            lat += dLat
            lon += dLon
            coordinates.append(Coordinate(
                latitude: Double(lat) / precision,
                longitude: Double(lon) / precision
            ))
        }
        return coordinates
    }

    private static func nextDelta(bytes: [UInt8], index: inout Int) -> Int? {
        var result = 0
        var shift = 0
        while index < bytes.count {
            let raw = Int(bytes[index]) - 63
            index += 1
            if raw < 0 { return nil }
            result |= (raw & 0x1F) << shift
            shift += 5
            if raw < 0x20 {
                return (result & 1) != 0 ? ~(result >> 1) : (result >> 1)
            }
            if shift > 35 { return nil }
        }
        return nil
    }

    /// Computes total length in meters of a polyline.
    public static func totalLength(_ polyline: [Coordinate]) -> Double {
        guard polyline.count >= 2 else { return 0 }
        var sum = 0.0
        for i in 0..<(polyline.count - 1) {
            sum += polyline[i].distance(to: polyline[i + 1])
        }
        return sum
    }

    /// Projects a coordinate onto a polyline, returning cross-track distance and remaining distance to the polyline's end.
    public static func project(_ point: Coordinate, onto polyline: [Coordinate]) -> PolylineProjection {
        guard !polyline.isEmpty else {
            return PolylineProjection(
                distanceMeters: .greatestFiniteMagnitude,
                segmentIndex: 0,
                segmentFraction: 0,
                remainingDistanceMeters: 0,
                totalDistanceMeters: 0
            )
        }
        if polyline.count == 1 {
            let d = point.distance(to: polyline[0])
            return PolylineProjection(
                distanceMeters: d,
                segmentIndex: 0,
                segmentFraction: 0,
                remainingDistanceMeters: d,
                totalDistanceMeters: 0
            )
        }

        // Precompute segment lengths
        var segLengths = [Double](repeating: 0, count: polyline.count - 1)
        var total = 0.0
        for i in 0..<(polyline.count - 1) {
            let len = polyline[i].distance(to: polyline[i + 1])
            segLengths[i] = len
            total += len
        }

        var bestDist = Double.greatestFiniteMagnitude
        var bestSeg = 0
        var bestFrac = 0.0

        for i in 0..<(polyline.count - 1) {
            let (d, frac) = point.distanceToSegment(a: polyline[i], b: polyline[i + 1])
            if d < bestDist {
                bestDist = d
                bestSeg = i
                bestFrac = frac
            }
        }

        // Remaining distance from projected point to polyline end
        var remaining = (1.0 - bestFrac) * segLengths[bestSeg]
        if bestSeg + 1 < segLengths.count {
            for j in (bestSeg + 1)..<segLengths.count {
                remaining += segLengths[j]
            }
        }

        return PolylineProjection(
            distanceMeters: bestDist,
            segmentIndex: bestSeg,
            segmentFraction: bestFrac,
            remainingDistanceMeters: remaining,
            totalDistanceMeters: total
        )
    }

    /// Samples a coordinate at `distanceAlongMeters` from the start of the polyline (used by the 4x Route Simulator).
    public static func coordinate(atDistance distanceAlongMeters: Double, along polyline: [Coordinate]) -> (coordinate: Coordinate, bearing: Double)? {
        guard !polyline.isEmpty else { return nil }
        if polyline.count == 1 { return (polyline[0], 0) }
        if distanceAlongMeters <= 0 {
            return (polyline[0], polyline[0].bearing(to: polyline[1]))
        }

        var traversed = 0.0
        for i in 0..<(polyline.count - 1) {
            let a = polyline[i]
            let b = polyline[i + 1]
            let len = a.distance(to: b)
            if traversed + len >= distanceAlongMeters && len > 0.001 {
                let frac = (distanceAlongMeters - traversed) / len
                let lat = a.latitude + (b.latitude - a.latitude) * frac
                let lon = a.longitude + (b.longitude - a.longitude) * frac
                return (Coordinate(latitude: lat, longitude: lon), a.bearing(to: b))
            }
            traversed += len
        }

        let last = polyline[polyline.count - 1]
        let prev = polyline[polyline.count - 2]
        return (last, prev.bearing(to: last))
    }

    /// Splits a polyline cleanly at `distanceAlongMeters` into `(traveled, remaining)` segments
    /// with an exact interpolated junction vertex so 2-tone route lines meet seamlessly under the rider!
    public static func split(
        polyline: [Coordinate],
        atDistance distanceAlongMeters: Double
    ) -> (traveled: [Coordinate], remaining: [Coordinate]) {
        guard polyline.count >= 2 else { return ([], polyline) }
        if distanceAlongMeters <= 0.5 {
            return ([], polyline)
        }

        var traversed = 0.0
        var traveled: [Coordinate] = [polyline[0]]

        for i in 0..<(polyline.count - 1) {
            let a = polyline[i]
            let b = polyline[i + 1]
            let len = a.distance(to: b)
            if traversed + len >= distanceAlongMeters && len > 0.001 {
                let frac = max(0.0, min(1.0, (distanceAlongMeters - traversed) / len))
                let splitPoint = Coordinate(
                    latitude: a.latitude + (b.latitude - a.latitude) * frac,
                    longitude: a.longitude + (b.longitude - a.longitude) * frac
                )
                if traveled.last?.distance(to: splitPoint) ?? 1.0 > 0.1 {
                    traveled.append(splitPoint)
                }
                var remaining: [Coordinate] = [splitPoint]
                if splitPoint.distance(to: b) > 0.1 {
                    remaining.append(b)
                }
                if i + 2 < polyline.count {
                    remaining.append(contentsOf: polyline[(i + 2)...])
                }
                return (traveled, remaining)
            }
            traversed += len
            traveled.append(b)
        }

        return (polyline, [])
    }
}

// MARK: - Continuous 1D Viterbi Map-Matching Route Index (Google Maps / Mapbox Style)

public struct IndexedRouteSegment: Equatable, Sendable {
    public let stepIndex: Int
    public let start: Coordinate
    public let end: Coordinate
    public let lengthMeters: Double
    public let bearing: Double
    public let startOffsetMeters: Double
    public let endOffsetMeters: Double
}

public struct RouteMatchResult: Equatable, Sendable {
    public let stepIndex: Int
    public let progressMeters: Double
    public let remainingRouteMeters: Double
    public let distanceToStepEndMeters: Double
    public let crossTrackMeters: Double
    public let snappedCoordinate: Coordinate
    public let roadBearing: Double
    public let headingDeltaDegrees: Double?
    public let isWrongWay: Bool
}

/// Precomputed 1D distance-indexed geometry across all `NavigationRoute.steps`.
/// Enables bounded forward Viterbi map-matching (spatial + heading + physical continuity cost),
/// exact road snapping, instant heading-aware corner flipping, and wrong-way detection.
public struct RouteGeometryIndex: Sendable {
    public let segments: [IndexedRouteSegment]
    public let stepStartOffsets: [Double]
    public let stepEndOffsets: [Double]
    public let totalLengthMeters: Double
    public let fallbackDestination: Coordinate

    public init(route: NavigationRoute) {
        var builtSegments: [IndexedRouteSegment] = []
        var starts: [Double] = []
        var ends: [Double] = []
        var runningOffset = 0.0

        for (stepIdx, step) in route.steps.enumerated() {
            starts.append(runningOffset)
            let pts = step.polyline
            if pts.count >= 2 {
                for i in 0..<(pts.count - 1) {
                    let a = pts[i]
                    let b = pts[i + 1]
                    let len = a.distance(to: b)
                    if len >= 0.25 {
                        builtSegments.append(IndexedRouteSegment(
                            stepIndex: stepIdx,
                            start: a,
                            end: b,
                            lengthMeters: len,
                            bearing: a.bearing(to: b),
                            startOffsetMeters: runningOffset,
                            endOffsetMeters: runningOffset + len
                        ))
                        runningOffset += len
                    }
                }
            }
            ends.append(runningOffset)
        }

        self.segments = builtSegments
        self.stepStartOffsets = starts
        self.stepEndOffsets = ends
        self.totalLengthMeters = runningOffset
        self.fallbackDestination = route.destinationCoordinate
    }

    public func stepDurationFractionRemaining(stepIndex: Int, distanceToStepEnd: Double) -> Double {
        guard stepIndex >= 0, stepIndex < stepStartOffsets.count else { return 0 }
        let len = stepEndOffsets[stepIndex] - stepStartOffsets[stepIndex]
        guard len > 0.1 else { return 0 }
        return max(0.0, min(1.0, distanceToStepEnd / len))
    }

    /// Maps an arbitrary progress distance (meters) along the route to its step index (used for simulator scrubbing).
    public func stepIndex(forProgressMeters meters: Double) -> Int {
        guard !stepEndOffsets.isEmpty else { return 0 }
        let clamped = max(0.0, min(totalLengthMeters, meters))
        for (idx, end) in stepEndOffsets.enumerated() {
            if clamped <= end + 0.5 || idx == stepEndOffsets.count - 1 {
                return idx
            }
        }
        return max(0, stepEndOffsets.count - 1)
    }

    /// Online Viterbi map-matching scoring candidate segments by:
    ///   cost = crossTrackDistance + headingMismatchPenalty(course, bearing) + physicalTransitionPenalty
    public func match(
        coordinate: Coordinate,
        courseDegrees: Double,
        speedMps: Double,
        lastProgressMeters: Double?,
        lastStepIndex: Int,
        elapsedSeconds: TimeInterval
    ) -> RouteMatchResult {
        guard !segments.isEmpty else {
            let d = coordinate.distance(to: fallbackDestination)
            return RouteMatchResult(
                stepIndex: 0,
                progressMeters: 0,
                remainingRouteMeters: d,
                distanceToStepEndMeters: d,
                crossTrackMeters: d,
                snappedCoordinate: coordinate,
                roadBearing: coordinate.bearing(to: fallbackDestination),
                headingDeltaDegrees: nil,
                isWrongWay: false
            )
        }

        let hasReliableCourse = courseDegrees >= 0.0 && courseDegrees <= 360.0 && speedMps >= 2.2
        let clampedDt = max(0.5, min(15.0, elapsedSeconds))

        // Pass 1: Bounded forward window (prevents jumping across loops while smoothly crossing short turns)
        let windowMin: Double
        let windowMax: Double
        if let lastS = lastProgressMeters {
            windowMin = max(0.0, lastS - 25.0)
            let nearDestAtEnd = coordinate.distance(to: fallbackDestination) <= 30.0 &&
                lastStepIndex >= max(0, stepStartOffsets.count - 2)
            let maxForward = max(180.0, speedMps * clampedDt * 3.5 + 80.0)
            windowMax = nearDestAtEnd ? totalLengthMeters : min(totalLengthMeters, lastS + maxForward)
        } else {
            // Startup fix: scan entire route so rider already down the street locks on immediately!
            windowMin = 0.0
            windowMax = totalLengthMeters
        }

        var best = evaluateWindow(
            coordinate: coordinate,
            courseDegrees: courseDegrees,
            hasReliableCourse: hasReliableCourse,
            speedMps: speedMps,
            lastProgressMeters: lastProgressMeters,
            minStepIndex: lastStepIndex,
            minOffset: windowMin,
            maxOffset: windowMax,
            elapsedSeconds: clampedDt
        )

        // Pass 2: Full forward recovery if rider emerged from a long tunnel or jumped past the bounded window
        if let currentBest = best, currentBest.crossTrack > 55.0, let lastS = lastProgressMeters {
            if let recovery = evaluateWindow(
                coordinate: coordinate,
                courseDegrees: courseDegrees,
                hasReliableCourse: hasReliableCourse,
                speedMps: speedMps,
                lastProgressMeters: lastS,
                minStepIndex: lastStepIndex,
                minOffset: max(0.0, lastS - 10.0),
                maxOffset: totalLengthMeters,
                elapsedSeconds: clampedDt
            ), recovery.crossTrack <= 45.0 && recovery.crossTrack + 15.0 < currentBest.crossTrack {
                best = recovery
            }
        }

        // Fallback if window was unexpectedly empty (e.g., at very end of route)
        let chosen = best ?? evaluateWindow(
            coordinate: coordinate,
            courseDegrees: courseDegrees,
            hasReliableCourse: hasReliableCourse,
            speedMps: speedMps,
            lastProgressMeters: lastProgressMeters,
            minStepIndex: lastStepIndex,
            minOffset: 0.0,
            maxOffset: totalLengthMeters,
            elapsedSeconds: clampedDt
        )!

        let matchedStep = chosen.segment.stepIndex
        let progress = chosen.progress
        let distToStepEnd = matchedStep < stepEndOffsets.count
            ? max(0.0, stepEndOffsets[matchedStep] - progress)
            : 0.0
        let remainingRoute = max(0.0, totalLengthMeters - progress)

        let rawHeadingDelta: Double? = (courseDegrees >= 0.0 && courseDegrees <= 360.0)
            ? Coordinate.angleDifference(courseDegrees, chosen.segment.bearing)
            : nil
        let isWrongWay = speedMps >= 3.5 &&
            chosen.crossTrack <= 35.0 &&
            (rawHeadingDelta ?? 0.0) >= 135.0

        return RouteMatchResult(
            stepIndex: matchedStep,
            progressMeters: progress,
            remainingRouteMeters: remainingRoute,
            distanceToStepEndMeters: distToStepEnd,
            crossTrackMeters: chosen.crossTrack,
            snappedCoordinate: chosen.snapped,
            roadBearing: chosen.segment.bearing,
            headingDeltaDegrees: rawHeadingDelta,
            isWrongWay: isWrongWay
        )
    }

    private struct CandidateScore {
        let segment: IndexedRouteSegment
        let progress: Double
        let crossTrack: Double
        let snapped: Coordinate
        let totalCost: Double
    }

    private func evaluateWindow(
        coordinate: Coordinate,
        courseDegrees: Double,
        hasReliableCourse: Bool,
        speedMps: Double,
        lastProgressMeters: Double?,
        minStepIndex: Int,
        minOffset: Double,
        maxOffset: Double,
        elapsedSeconds: TimeInterval
    ) -> CandidateScore? {
        var best: CandidateScore?

        for seg in segments {
            if seg.stepIndex < minStepIndex { continue }
            if seg.endOffsetMeters < minOffset || seg.startOffsetMeters > maxOffset { continue }

            let proj = coordinate.projectOntoSegment(a: seg.start, b: seg.end)
            let s = seg.startOffsetMeters + proj.fraction * seg.lengthMeters

            let spatialCost = proj.distanceMeters

            var headingCost = 0.0
            if hasReliableCourse {
                let delta = Coordinate.angleDifference(courseDegrees, seg.bearing)
                if delta > 25.0 {
                    headingCost = ((delta - 25.0) / 155.0) * 42.0
                }
            }

            var transitionCost = 0.0
            if let lastS = lastProgressMeters {
                let ds = s - lastS
                let expectedDs = max(0.0, speedMps * min(elapsedSeconds, 10.0))
                if ds < -4.0 {
                    transitionCost = abs(ds) * 0.65
                } else if ds > expectedDs + 45.0 {
                    transitionCost = (ds - (expectedDs + 45.0)) * 0.15
                }
            }

            let totalCost = spatialCost + headingCost + transitionCost
            let candidate = CandidateScore(
                segment: seg,
                progress: s,
                crossTrack: proj.distanceMeters,
                snapped: proj.projectedCoordinate,
                totalCost: totalCost
            )

            if let current = best {
                // On a near-tie (< 0.5m) without heading dominance, prefer the earlier step so we never jump early
                if candidate.totalCost + 0.5 < current.totalCost {
                    best = candidate
                }
            } else {
                best = candidate
            }
        }

        return best
    }
}
