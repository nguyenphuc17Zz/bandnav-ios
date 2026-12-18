import Foundation

// MARK: - Coordinate & Geometry

public struct Coordinate: Codable, Equatable, Hashable, Sendable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    public var isValid: Bool {
        latitude >= -90.0 && latitude <= 90.0 &&
        longitude >= -180.0 && longitude <= 180.0 &&
        !(latitude == 0 && longitude == 0)
    }

    /// Haversine distance in meters.
    public func distance(to other: Coordinate) -> Double {
        let earthRadius = 6_371_000.0
        let dLat = (other.latitude - latitude) * .pi / 180.0
        let dLon = (other.longitude - longitude) * .pi / 180.0
        let lat1 = latitude * .pi / 180.0
        let lat2 = other.latitude * .pi / 180.0

        let sinHalfLat = sin(dLat / 2.0)
        let sinHalfLon = sin(dLon / 2.0)
        let a = sinHalfLat * sinHalfLat + cos(lat1) * cos(lat2) * sinHalfLon * sinHalfLon
        let c = 2.0 * atan2(sqrt(a), sqrt(max(0.0, 1.0 - a)))
        return earthRadius * c
    }

    /// Initial compass bearing in degrees [0, 360).
    public func bearing(to other: Coordinate) -> Double {
        let lat1 = latitude * .pi / 180.0
        let lat2 = other.latitude * .pi / 180.0
        let dLon = (other.longitude - longitude) * .pi / 180.0
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let deg = atan2(y, x) * 180.0 / .pi
        return (deg + 360.0).truncatingRemainder(dividingBy: 360.0)
    }

    /// Signed turn angle in degrees (-180, 180]: positive = right, negative = left.
    public static func turnDelta(from inBearing: Double, to outBearing: Double) -> Double {
        var delta = (outBearing - inBearing).truncatingRemainder(dividingBy: 360.0)
        if delta > 180.0 { delta -= 360.0 }
        if delta <= -180.0 { delta += 360.0 }
        return delta
    }

    /// Unsigned smallest angular difference in degrees [0, 180].
    public static func angleDifference(_ a: Double, _ b: Double) -> Double {
        abs(turnDelta(from: a, to: b))
    }

    /// Shortest distance (meters) from `self` to line segment [a, b], plus fractional projection t in [0, 1].
    public func distanceToSegment(a: Coordinate, b: Coordinate) -> (distance: Double, fraction: Double) {
        let proj = projectOntoSegment(a: a, b: b)
        return (proj.distanceMeters, proj.fraction)
    }

    /// Exact projection of `self` onto segment [a, b] including road-snapped coordinate and segment bearing.
    public func projectOntoSegment(a: Coordinate, b: Coordinate) -> SegmentProjection {
        let refLatRad = ((a.latitude + b.latitude) * 0.5) * .pi / 180.0
        let metersPerDegLat = 111_132.92
        let metersPerDegLon = max(1.0, 111_319.49 * cos(refLatRad))

        let ax = 0.0
        let ay = 0.0
        let bx = (b.longitude - a.longitude) * metersPerDegLon
        let by = (b.latitude - a.latitude) * metersPerDegLat
        let px = (longitude - a.longitude) * metersPerDegLon
        let py = (latitude - a.latitude) * metersPerDegLat

        let abLenSq = bx * bx + by * by
        if abLenSq < 1e-6 {
            return SegmentProjection(
                distanceMeters: hypot(px - ax, py - ay),
                fraction: 0.0,
                projectedCoordinate: a,
                segmentBearing: 0.0
            )
        }
        let rawT = ((px - ax) * bx + (py - ay) * by) / abLenSq
        let t = max(0.0, min(1.0, rawT))
        let projX = ax + t * bx
        let projY = ay + t * by
        let snapped = Coordinate(
            latitude: a.latitude + t * (b.latitude - a.latitude),
            longitude: a.longitude + t * (b.longitude - a.longitude)
        )
        return SegmentProjection(
            distanceMeters: hypot(px - projX, py - projY),
            fraction: t,
            projectedCoordinate: snapped,
            segmentBearing: a.bearing(to: b)
        )
    }
}

public struct SegmentProjection: Equatable, Sendable {
    public let distanceMeters: Double
    public let fraction: Double
    public let projectedCoordinate: Coordinate
    public let segmentBearing: Double

    public init(distanceMeters: Double, fraction: Double, projectedCoordinate: Coordinate, segmentBearing: Double) {
        self.distanceMeters = distanceMeters
        self.fraction = fraction
        self.projectedCoordinate = projectedCoordinate
        self.segmentBearing = segmentBearing
    }
}

// MARK: - Maneuvers & Text Extractors

public enum ManeuverType: Codable, Equatable, Hashable, Sendable {
    case depart
    case straight
    case slightRight
    case right
    case sharpRight
    case slightLeft
    case left
    case sharpLeft
    case uTurnLeft
    case uTurnRight
    case roundabout(exit: Int?)
    case merge
    case arrive

    public var requiresDoublePulseAtImminent: Bool {
        switch self {
        case .left, .sharpLeft, .uTurnLeft, .uTurnRight:
            return true
        default:
            return false
        }
    }

    public var roundaboutExit: Int? {
        if case let .roundabout(exit) = self { return exit }
        return nil
    }

    /// Infer maneuver from Google Routes API v2 maneuver enum string + instruction text.
    public static func fromGoogle(maneuver: String?, instruction: String) -> ManeuverType {
        let exitNumber = RoundaboutExitParser.extractExitNumber(from: instruction)
        switch maneuver?.uppercased() {
        case "DEPART":
            return .depart
        case "STRAIGHT":
            return .straight
        case "TURN_SLIGHT_RIGHT", "RAMP_RIGHT", "FORK_RIGHT":
            return .slightRight
        case "TURN_RIGHT":
            return .right
        case "TURN_SHARP_RIGHT":
            return .sharpRight
        case "TURN_SLIGHT_LEFT", "RAMP_LEFT", "FORK_LEFT":
            return .slightLeft
        case "TURN_LEFT":
            return .left
        case "TURN_SHARP_LEFT":
            return .sharpLeft
        case "UTURN_LEFT":
            return .uTurnLeft
        case "UTURN_RIGHT":
            return .uTurnRight
        case "ROUNDABOUT_LEFT", "ROUNDABOUT_RIGHT":
            return .roundabout(exit: exitNumber)
        case "MERGE":
            return .merge
        case "NAME_CHANGE":
            return .straight
        default:
            return inferFromInstruction(instruction, turnDeltaDegrees: nil)
        }
    }

    /// Infer maneuver from instruction text and optional geometric bearing delta (used for Apple MapKit).
    /// Extracts the primary clause (before "rồi"/"sau đó"/"điểm đến") and checks first-occurring direction
    /// so compound instructions can never match the wrong side.
    public static func inferFromInstruction(_ instruction: String, turnDeltaDegrees: Double?) -> ManeuverType {
        let lower = instruction.lowercased()

        if lower.contains("vòng xuyến") || lower.contains("vòng xoay") || lower.contains("bùng binh") ||
            lower.contains("roundabout") || lower.contains("rotary") || lower.contains("traffic circle") {
            return .roundabout(exit: RoundaboutExitParser.extractExitNumber(from: instruction))
        }
        if lower.contains("quay đầu") || lower.contains("u-turn") || lower.contains("make a u") {
            if let d = turnDeltaDegrees, d > 0 { return .uTurnRight }
            return .uTurnLeft
        }
        if lower.contains("điểm đến") || lower.contains("đích") || lower.contains("destination") || lower.contains("đã đến") || lower.contains("arrive") {
            return .arrive
        }

        // Isolate primary maneuver clause before secondary follow-up clauses
        var primary = lower
        for splitter in [" rồi ", ", sau đó", " sau đó ", ". ", ";"] {
            if let r = primary.range(of: splitter) {
                primary = String(primary[..<r.lowerBound])
            }
        }

        // Compare earliest occurrence among directional keywords so first instruction wins
        let candidates: [(ManeuverType, [String])] = [
            (.sharpLeft, ["rẽ ngoặt trái", "rẽ ngoặt sang trái", "ngoặt trái", "rẽ gắt trái", "rẽ gắt sang trái", "sharp left"]),
            (.sharpRight, ["rẽ ngoặt phải", "rẽ ngoặt sang phải", "ngoặt phải", "rẽ gắt phải", "rẽ gắt sang phải", "sharp right"]),
            (.slightLeft, ["chếch sang trái", "chếch trái", "nhẹ sang trái", "nghiêng sang trái", "giữ làn trái", "giữ bên trái", "slight left", "keep left"]),
            (.slightRight, ["chếch sang phải", "chếch phải", "nhẹ sang phải", "nghiêng sang phải", "giữ làn phải", "giữ bên phải", "slight right", "keep right"]),
            (.left, ["rẽ trái", "quẹo trái", "sang trái", "turn left"]),
            (.right, ["rẽ phải", "quẹo phải", "sang phải", "turn right"])
        ]

        var bestMatch: (index: String.Index, maneuver: ManeuverType)?
        for (maneuver, phrases) in candidates {
            for phrase in phrases {
                if let range = primary.range(of: phrase) {
                    if bestMatch == nil || range.lowerBound < bestMatch!.index {
                        bestMatch = (range.lowerBound, maneuver)
                    }
                }
            }
        }
        if let matched = bestMatch {
            return matched.maneuver
        }

        if primary.contains("nhập vào") || primary.contains("merge") { return .merge }
        if primary.contains("đi thẳng") || primary.contains("tiếp tục") || primary.contains("continue") || primary.contains("head ") {
            if let d = turnDeltaDegrees {
                return classifyAngle(d)
            }
            return .straight
        }

        if let d = turnDeltaDegrees {
            return classifyAngle(d)
        }
        return .straight
    }

    /// Resolves maneuver from instruction text AND cross-checks Left vs Right against true map polyline geometry.
    /// If text says Left while the blue route line unmistakably bends Right (+45°..+145°) — or vice versa —
    /// trusts the true map geometry so Band notifications ALWAYS match the visual turn on the map!
    public static func resolveWithGeometry(
        instruction: String,
        turnDeltaDegrees: Double?
    ) -> (maneuver: ManeuverType, wasGeometryCorrected: Bool) {
        let inferred = inferFromInstruction(instruction, turnDeltaDegrees: turnDeltaDegrees)
        guard let delta = turnDeltaDegrees else {
            return (inferred, false)
        }

        // Preserve explicit non-left/right maneuvers (roundabouts, U-turns, arrival, depart)
        switch inferred {
        case .roundabout, .uTurnLeft, .uTurnRight, .arrive, .depart:
            return (inferred, false)
        default:
            break
        }

        let absDelta = abs(delta)
        // Clear unambiguous geometric turn (45°..145°)
        guard absDelta >= 45.0 && absDelta <= 145.0 else {
            return (inferred, false)
        }

        let isTextLeft: Bool = (inferred == .left || inferred == .slightLeft || inferred == .sharpLeft)
        let isTextRight: Bool = (inferred == .right || inferred == .slightRight || inferred == .sharpRight)

        if isTextLeft && delta >= 45.0 {
            return (classifyAngle(delta), true)
        }
        if isTextRight && delta <= -45.0 {
            return (classifyAngle(delta), true)
        }
        if (inferred == .straight || inferred == .merge) && absDelta >= 52.0 {
            return (classifyAngle(delta), true)
        }

        return (inferred, false)
    }

    public static func classifyAngle(_ delta: Double) -> ManeuverType {
        let absDelta = abs(delta)
        if absDelta < 22.0 { return .straight }
        if absDelta >= 152.0 { return delta >= 0 ? .uTurnRight : .uTurnLeft }
        if absDelta >= 120.0 { return delta >= 0 ? .sharpRight : .sharpLeft }
        if absDelta >= 48.0 { return delta >= 0 ? .right : .left }
        return delta >= 0 ? .slightRight : .slightLeft
    }

    public var isRealTurn: Bool {
        switch self {
        case .left, .right, .sharpLeft, .sharpRight, .uTurnLeft, .uTurnRight, .roundabout:
            return true
        default:
            return false
        }
    }
}

public enum PolylineBearingHelper {
    /// Bearing of the initial segment over a robust window (default 18m) to resist curb/lane-divider kinks.
    public static func initialBearing(of pts: [Coordinate], windowMeters: Double = 18.0) -> Double? {
        guard pts.count >= 2 else { return nil }
        let start = pts[0]
        var traversed = 0.0
        for i in 1..<pts.count {
            traversed += pts[i - 1].distance(to: pts[i])
            if traversed >= windowMeters && start.distance(to: pts[i]) >= 4.0 {
                return start.bearing(to: pts[i])
            }
        }
        let end = pts[pts.count - 1]
        guard start.distance(to: end) >= 1.0 else { return nil }
        return start.bearing(to: end)
    }

    /// Bearing leading into the end of a polyline over a robust window (default 18m).
    public static func finalBearing(of pts: [Coordinate], windowMeters: Double = 18.0) -> Double? {
        guard pts.count >= 2 else { return nil }
        let end = pts[pts.count - 1]
        var traversed = 0.0
        for i in stride(from: pts.count - 2, through: 0, by: -1) {
            traversed += pts[i].distance(to: pts[i + 1])
            if traversed >= windowMeters && pts[i].distance(to: end) >= 4.0 {
                return pts[i].bearing(to: end)
            }
        }
        let start = pts[0]
        guard start.distance(to: end) >= 1.0 else { return nil }
        return start.bearing(to: end)
    }
}

public enum RoundaboutExitParser {
    /// Extracts roundabout exit number from Vietnamese or English instruction text.
    public static func extractExitNumber(from instruction: String) -> Int? {
        let patterns = [
            #"(?:lối\s*ra|nhánh|ngã|cửa)\s*(?:thứ\s*)?(\d+)"#,
            #"ra\s*(?:tại|ở)\s*(?:lối|nhánh)\s*(?:thứ\s*)?(\d+)"#,
            #"(?:take\s+the\s+)?(\d+)(?:st|nd|rd|th)\s+exit"#,
            #"exit\s+(\d+)"#
        ]
        let lower = instruction.lowercased()
        let range = NSRange(lower.startIndex..., in: lower)
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
               let match = regex.firstMatch(in: lower, options: [], range: range),
               match.numberOfRanges >= 2,
               let numRange = Range(match.range(at: 1), in: lower),
               let value = Int(lower[numRange]),
               value >= 1 && value <= 12 {
                return value
            }
        }
        // Spoken Vietnamese ordinals (nhất, hai, ba, tư, năm, sáu)
        let wordMap: [(String, Int)] = [
            ("thứ nhất", 1), ("đầu tiên", 1), ("first exit", 1),
            ("thứ hai", 2), ("second exit", 2),
            ("thứ ba", 3), ("third exit", 3),
            ("thứ tư", 4), ("thứ bốn", 4), ("fourth exit", 4),
            ("thứ năm", 5), ("fifth exit", 5),
            ("thứ sáu", 6), ("sixth exit", 6)
        ]
        for (word, num) in wordMap where lower.contains(word) {
            return num
        }
        return nil
    }
}

public enum RoadNameExtractor {
    /// Extracts a clean, concise street/road name from a Vietnamese or English turn instruction.
    public static func extract(from instruction: String) -> String? {
        var cleaned = instruction
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }

        // Remove roundabout exit clauses first so "ra lối ra thứ 3 vào Đường X" doesn't swallow "vào Đường X"
        let stripPatterns = [
            #"(?:vào\s+)?(?:vòng\s*xuyến|vòng\s*xoay|bùng\s*binh)"#,
            #"(?:đi\s+)?ra\s+(?:tại\s+|ở\s+)?(?:lối\s*ra|lối|nhánh|ngã|cửa)\s*(?:thứ\s*)?(?:\d+|nhất|hai|ba|tư|bốn|năm|sáu)"#,
            #"(?:at\s+the\s+)?(?:roundabout|rotary|traffic\s+circle)"#,
            #"take\s+the\s+\d+(?:st|nd|rd|th)\s+exit"#
        ]
        for sp in stripPatterns {
            if let regex = try? NSRegularExpression(pattern: sp, options: [.caseInsensitive]) {
                let r = NSRange(cleaned.startIndex..., in: cleaned)
                cleaned = regex.stringByReplacingMatches(in: cleaned, options: [], range: r, withTemplate: " ")
            }
        }

        let patterns = [
            #"(?:vào|ra|lên|trên|theo|sang|qua)\s+([^\n,;(]+)"#,
            #"(?:onto|on|along|toward|towards|into)\s+([^\n,;(]+)"#
        ]

        let nsRange = NSRange(cleaned.startIndex..., in: cleaned)
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let matches = regex.matches(in: cleaned, options: [], range: nsRange)
            for match in matches.reversed() {
                guard match.numberOfRanges >= 2,
                      let r = Range(match.range(at: 1), in: cleaned) else { continue }
                if let candidate = sanitize(String(cleaned[r])) {
                    return candidate
                }
            }
        }
        return nil
    }

    public static func sanitize(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip trailing clauses like "về hướng ...", "trong 200 m", "điểm đến ..."
        let cutMarkers = [
            ". Điểm đến", ". Destination", " về hướng ", " hướng ", " trong ", " khoảng ", " để ", " rồi ",
            " điểm đến", " towards ", " toward ", " for ", " and "
        ]
        for marker in cutMarkers {
            if let range = s.range(of: marker, options: [.caseInsensitive]) {
                s = String(s[..<range.lowerBound])
            }
        }

        // Strip leading redundant words while keeping "Đường số 7" intact
        let prefixes = [
            "đường ", "Đường ", "Đ. ", "đ. ", "phố ", "Phố ", "the "
        ]
        for prefix in prefixes where s.hasPrefix(prefix) {
            let trimmed = String(s.dropFirst(prefix.count))
            if !trimmed.lowercased().hasPrefix("số ") {
                s = trimmed
            }
        }

        s = s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        guard s.count >= 2 else { return nil }

        let ignored = [
            "vòng xuyến", "vòng xoay", "bùng binh", "roundabout", "rotary",
            "lối ra", "lối thứ", "phải", "trái", "thẳng", "bên phải", "bên trái",
            "hướng bắc", "hướng nam", "hướng đông", "hướng tây",
            "north", "south", "east", "west", "unnamed road", "đường không tên", "đích"
        ]
        let lower = s.lowercased()
        if ignored.contains(where: { lower == $0 || lower.hasPrefix("lối ra") || lower.hasPrefix("lối thứ") || lower.hasPrefix("vòng xuyến") }) {
            return nil
        }

        if s.count > 34 {
            let idx = s.index(s.startIndex, offsetBy: 33)
            s = String(s[..<idx]).trimmingCharacters(in: .whitespaces) + "…"
        }
        return s
    }
}

// MARK: - Route Models

public struct RouteStep: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let index: Int
    public let instruction: String
    public var roadName: String?
    public let maneuver: ManeuverType
    public let distanceMeters: Double
    public let durationSeconds: Double
    public let startCoordinate: Coordinate
    public let endCoordinate: Coordinate
    public let polyline: [Coordinate]

    public init(
        id: UUID = UUID(),
        index: Int,
        instruction: String,
        roadName: String? = nil,
        maneuver: ManeuverType,
        distanceMeters: Double,
        durationSeconds: Double,
        startCoordinate: Coordinate,
        endCoordinate: Coordinate,
        polyline: [Coordinate]
    ) {
        self.id = id
        self.index = index
        self.instruction = instruction
        self.roadName = roadName ?? RoadNameExtractor.extract(from: instruction)
        self.maneuver = maneuver
        self.distanceMeters = max(0, distanceMeters)
        self.durationSeconds = max(0, durationSeconds)
        self.startCoordinate = startCoordinate
        self.endCoordinate = endCoordinate
        self.polyline = polyline.count >= 2 ? polyline : [startCoordinate, endCoordinate]
    }
}

public struct NavigationRoute: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let summary: String
    public let engineUsed: RoutingEngineChoice
    public let destinationName: String
    public let destinationAddress: String?
    public let destinationCoordinate: Coordinate
    public let distanceMeters: Double
    public let durationSeconds: Double
    public let steps: [RouteStep]
    public let polyline: [Coordinate]
    public let avoidedHighways: Bool
    public let avoidedTolls: Bool
    public let avoidedFerries: Bool

    public init(
        id: UUID = UUID(),
        name: String,
        summary: String,
        engineUsed: RoutingEngineChoice,
        destinationName: String,
        destinationAddress: String? = nil,
        destinationCoordinate: Coordinate,
        distanceMeters: Double,
        durationSeconds: Double,
        steps: [RouteStep],
        polyline: [Coordinate],
        avoidedHighways: Bool = true,
        avoidedTolls: Bool = true,
        avoidedFerries: Bool = false
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.engineUsed = engineUsed
        self.destinationName = destinationName
        self.destinationAddress = destinationAddress
        self.destinationCoordinate = destinationCoordinate
        self.distanceMeters = distanceMeters
        self.durationSeconds = durationSeconds
        self.steps = NavigationRoute.propagateRoadNames(steps)
        self.polyline = polyline
        self.avoidedHighways = avoidedHighways
        self.avoidedTolls = avoidedTolls
        self.avoidedFerries = avoidedFerries
    }

    /// Inherits road name on intermediate `straight` / `merge` steps when unnamed.
    private static func propagateRoadNames(_ steps: [RouteStep]) -> [RouteStep] {
        var result: [RouteStep] = []
        result.reserveCapacity(steps.count)
        var lastKnownRoad: String?
        for var step in steps {
            if let existing = step.roadName, !existing.isEmpty {
                lastKnownRoad = existing
            } else if step.maneuver == .straight || step.maneuver == .depart {
                step.roadName = lastKnownRoad
            } else {
                // Turning onto an unnamed alley/street: do not falsely claim previous road
                lastKnownRoad = nil
            }
            result.append(step)
        }
        return result
    }
}

/// Google Maps-style micro-step cleaner: collapses meaningless <18m straight/slight/merge connector kinks
/// WITHOUT ever swallowing a real turn (Left/Right/Sharp/U-Turn/Roundabout), and re-verifies subsequent turn
/// geometry after merging so Left and Right can NEVER invert!
public enum RouteStepMerger {
    public static func mergeInsignificantSteps(_ steps: [RouteStep]) -> [RouteStep] {
        guard steps.count >= 2 else { return steps }

        var merged: [RouteStep] = []
        merged.reserveCapacity(steps.count)
        var didMergeIntoLast = false

        for (i, step) in steps.enumerated() {
            guard let prev = merged.last else {
                merged.append(step)
                continue
            }

            let isLast = (i == steps.count - 1)

            // Geometric bend between previous step and this candidate connector
            let bendAngle: Double = {
                if let inB = PolylineBearingHelper.finalBearing(of: prev.polyline, windowMeters: 18.0),
                   let outB = PolylineBearingHelper.initialBearing(of: step.polyline, windowMeters: 12.0) {
                    return abs(Coordinate.turnDelta(from: inB, to: outB))
                }
                return 0.0
            }()

            // NEVER swallow real turns (.left, .right, .sharp*, .uTurn*, .roundabout) or bends >= 32 deg!
            let isMinorConnector: Bool = !step.maneuver.isRealTurn &&
                bendAngle < 32.0 &&
                step.distanceMeters < 18.0 &&
                (step.maneuver == .straight || step.maneuver == .slightLeft || step.maneuver == .slightRight || step.maneuver == .merge)

            let isUnnamedFlatKink: Bool = !isLast &&
                !step.maneuver.isRealTurn &&
                bendAngle < 28.0 &&
                step.distanceMeters < 12.0 &&
                (step.roadName == nil || step.roadName?.isEmpty == true)

            if isMinorConnector || isUnnamedFlatKink {
                let removedPrev = merged.removeLast()
                var combinedPolyline = removedPrev.polyline
                for pt in step.polyline {
                    if let lastPt = combinedPolyline.last, lastPt.distance(to: pt) < 0.5 {
                        continue
                    }
                    combinedPolyline.append(pt)
                }
                let updated = RouteStep(
                    id: removedPrev.id,
                    index: removedPrev.index,
                    instruction: removedPrev.instruction,
                    roadName: removedPrev.roadName ?? step.roadName,
                    maneuver: removedPrev.maneuver,
                    distanceMeters: removedPrev.distanceMeters + step.distanceMeters,
                    durationSeconds: removedPrev.durationSeconds + step.durationSeconds,
                    startCoordinate: removedPrev.startCoordinate,
                    endCoordinate: step.endCoordinate,
                    polyline: combinedPolyline
                )
                merged.append(updated)
                didMergeIntoLast = true
            } else {
                var verifiedManeuver = step.maneuver
                if didMergeIntoLast,
                   let inB = PolylineBearingHelper.finalBearing(of: prev.polyline, windowMeters: 22.0),
                   let outB = PolylineBearingHelper.initialBearing(of: step.polyline, windowMeters: 18.0) {
                    let delta = Coordinate.turnDelta(from: inB, to: outB)
                    verifiedManeuver = ManeuverType.resolveWithGeometry(
                        instruction: step.instruction,
                        turnDeltaDegrees: delta
                    ).maneuver
                }
                didMergeIntoLast = false

                let reindexed = RouteStep(
                    id: step.id,
                    index: merged.count,
                    instruction: step.instruction,
                    roadName: step.roadName,
                    maneuver: verifiedManeuver,
                    distanceMeters: step.distanceMeters,
                    durationSeconds: step.durationSeconds,
                    startCoordinate: step.startCoordinate,
                    endCoordinate: step.endCoordinate,
                    polyline: step.polyline
                )
                merged.append(reindexed)
            }
        }

        return merged
    }
}

// MARK: - Settings, Saved Places, Quota

public enum SymbolStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case unicode
    case emoji
    case textOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .unicode: return "→ Chuẩn + Chữ hoa"
        case .emoji: return "➡️ Emoji màu"
        case .textOnly: return "Thuần chữ VN"
        }
    }
}

public enum RoutingEngineChoice: String, Codable, CaseIterable, Sendable, Identifiable {
    case appleMapKit
    case googleRoutes

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .appleMapKit: return "Apple MapKit (Miễn phí)"
        case .googleRoutes: return "Google Xe máy VN"
        }
    }
}

public enum VoiceMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case headphonesOnly
    case always
    case off

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .headphonesOnly: return "Chỉ khi có tai nghe"
        case .always: return "Luôn đọc (cả loa ngoài)"
        case .off: return "Tắt giọng nói"
        }
    }
}

public enum AppAppearance: String, Codable, CaseIterable, Sendable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return "Tự động theo iOS"
        case .light: return "Luôn Sáng (Đi nắng)"
        case .dark: return "Luôn Tối (OLED)"
        }
    }
}

public enum MapDisplayStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case standard
    case hybrid

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .standard: return "Chuẩn 3D"
        case .hybrid: return "Vệ tinh 3D"
        }
    }
}

public struct NavSettings: Codable, Equatable, Sendable {
    public var routingEngine: RoutingEngineChoice = .appleMapKit
    public var avoidHighways: Bool = true
    public var avoidTolls: Bool = true
    public var avoidFerries: Bool = false
    public var symbolStyle: SymbolStyle = .unicode
    public var speedAdaptiveMilestones: Bool = true
    public var fixedPrepareMeters: Double = 250
    public var fixedImminentMeters: Double = 50
    public var doublePulseLeftUTurn: Bool = true
    public var straightHeartbeatEnabled: Bool = true
    public var straightHeartbeatMeters: Double = 1000
    public var singleCardOnBand: Bool = true
    public var postTurnConfirmEnabled: Bool = true
    public var activeTrackingCountdown: Bool = true
    public var keepPhoneScreenAwake: Bool = true
    public var voiceMode: VoiceMode = .headphonesOnly
    public var bandRemoteControlEnabled: Bool = false
    public var instantStartForSavedPlaces: Bool = false
    public var appearance: AppAppearance = .light
    public var mapStyle: MapDisplayStyle = .standard
    public var showLiveTraffic: Bool = true
    public var googleMonthlySoftCap: Int = 850

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case routingEngine
        case avoidHighways
        case avoidTolls
        case avoidFerries
        case symbolStyle
        case speedAdaptiveMilestones
        case fixedPrepareMeters
        case fixedImminentMeters
        case doublePulseLeftUTurn
        case straightHeartbeatEnabled
        case straightHeartbeatMeters
        case singleCardOnBand
        case postTurnConfirmEnabled
        case activeTrackingCountdown
        case keepPhoneScreenAwake
        case voiceMode
        case bandRemoteControlEnabled
        case instantStartForSavedPlaces
        case appearance
        case mapStyle
        case showLiveTraffic
        case googleMonthlySoftCap
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        routingEngine = try c.decodeIfPresent(RoutingEngineChoice.self, forKey: .routingEngine) ?? .appleMapKit
        avoidHighways = try c.decodeIfPresent(Bool.self, forKey: .avoidHighways) ?? true
        avoidTolls = try c.decodeIfPresent(Bool.self, forKey: .avoidTolls) ?? true
        avoidFerries = try c.decodeIfPresent(Bool.self, forKey: .avoidFerries) ?? false
        symbolStyle = try c.decodeIfPresent(SymbolStyle.self, forKey: .symbolStyle) ?? .unicode
        speedAdaptiveMilestones = try c.decodeIfPresent(Bool.self, forKey: .speedAdaptiveMilestones) ?? true
        fixedPrepareMeters = try c.decodeIfPresent(Double.self, forKey: .fixedPrepareMeters) ?? 250
        fixedImminentMeters = try c.decodeIfPresent(Double.self, forKey: .fixedImminentMeters) ?? 50
        doublePulseLeftUTurn = try c.decodeIfPresent(Bool.self, forKey: .doublePulseLeftUTurn) ?? true
        straightHeartbeatEnabled = try c.decodeIfPresent(Bool.self, forKey: .straightHeartbeatEnabled) ?? true
        straightHeartbeatMeters = try c.decodeIfPresent(Double.self, forKey: .straightHeartbeatMeters) ?? 1000
        singleCardOnBand = try c.decodeIfPresent(Bool.self, forKey: .singleCardOnBand) ?? true
        postTurnConfirmEnabled = try c.decodeIfPresent(Bool.self, forKey: .postTurnConfirmEnabled) ?? true
        activeTrackingCountdown = try c.decodeIfPresent(Bool.self, forKey: .activeTrackingCountdown) ?? true
        keepPhoneScreenAwake = try c.decodeIfPresent(Bool.self, forKey: .keepPhoneScreenAwake) ?? true
        voiceMode = try c.decodeIfPresent(VoiceMode.self, forKey: .voiceMode) ?? .headphonesOnly
        bandRemoteControlEnabled = try c.decodeIfPresent(Bool.self, forKey: .bandRemoteControlEnabled) ?? false
        instantStartForSavedPlaces = try c.decodeIfPresent(Bool.self, forKey: .instantStartForSavedPlaces) ?? false
        appearance = try c.decodeIfPresent(AppAppearance.self, forKey: .appearance) ?? .light
        mapStyle = try c.decodeIfPresent(MapDisplayStyle.self, forKey: .mapStyle) ?? .standard
        showLiveTraffic = try c.decodeIfPresent(Bool.self, forKey: .showLiveTraffic) ?? true
        googleMonthlySoftCap = try c.decodeIfPresent(Int.self, forKey: .googleMonthlySoftCap) ?? 850
    }
}

public struct SavedPlace: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var address: String
    public var iconName: String
    public var coordinate: Coordinate

    public init(
        id: UUID = UUID(),
        name: String,
        address: String,
        iconName: String = "mappin.circle.fill",
        coordinate: Coordinate
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.iconName = iconName
        self.coordinate = coordinate
    }
}

public struct RecentDestination: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var address: String
    public var coordinate: Coordinate
    public var visitedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        address: String,
        coordinate: Coordinate,
        visitedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.coordinate = coordinate
        self.visitedAt = visitedAt
    }
}

public struct GoogleQuotaTracker: Codable, Equatable, Sendable {
    public var yearMonth: String
    public var usedCount: Int

    public init(yearMonth: String = GoogleQuotaTracker.monthKey(for: Date()), usedCount: Int = 0) {
        self.yearMonth = yearMonth
        self.usedCount = usedCount
    }

    public static func monthKey(for date: Date) -> String {
        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.year, .month], from: date)
        let y = comps.year ?? 2026
        let m = comps.month ?? 1
        return String(format: "%04d-%02d", y, m)
    }

    public mutating func resetIfNeeded(now: Date = Date()) {
        let key = Self.monthKey(for: now)
        if yearMonth != key {
            yearMonth = key
            usedCount = 0
        }
    }

    public func currentUsedCount(now: Date = Date()) -> Int {
        Self.monthKey(for: now) == yearMonth ? usedCount : 0
    }

    public func canUseGoogle(softCap: Int = 850, now: Date = Date()) -> Bool {
        currentUsedCount(now: now) < softCap
    }

    public mutating func recordCall(now: Date = Date()) {
        resetIfNeeded(now: now)
        usedCount += 1
    }
}
