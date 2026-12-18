import Foundation

public struct HCMCComplexLandmark: Equatable, Sendable {
    public let name: String
    public let address: String
    public let coordinate: Coordinate

    public init(name: String, address: String, coordinate: Coordinate) {
        self.name = name
        self.address = address
        self.coordinate = coordinate
    }
}

/// Builds offline stress-test routes, randomized offline fallback routes, and real HCMC complex intersection
/// origin/destination pairs (roundabouts, one-way grids, alleys) for 1-tap sofa testing with zero Google API cost.
public enum SampleTestRouteBuilder {

    /// Curated real HCMC roundabouts & complex intersections (for live Apple MapKit random testing).
    public static let hcmcComplexLandmarks: [HCMCComplexLandmark] = [
        HCMCComplexLandmark(name: "Vòng xoay Dân Chủ", address: "Cách Mạng Tháng 8, Quận 3", coordinate: Coordinate(latitude: 10.77702, longitude: 106.68153)),
        HCMCComplexLandmark(name: "Ngã 6 Phù Đổng", address: "Phạm Hồng Thái, Quận 1", coordinate: Coordinate(latitude: 10.77179, longitude: 106.69335)),
        HCMCComplexLandmark(name: "Chợ Bến Thành", address: "Lê Lợi, P. Bến Thành, Quận 1", coordinate: Coordinate(latitude: 10.77250, longitude: 106.69802)),
        HCMCComplexLandmark(name: "Vòng xoay Hàng Xanh", address: "Điện Biên Phủ, Bình Thạnh", coordinate: Coordinate(latitude: 10.80120, longitude: 106.71148)),
        HCMCComplexLandmark(name: "Công viên Lê Văn Tám", address: "Hai Bà Trưng, Quận 1", coordinate: Coordinate(latitude: 10.78856, longitude: 106.69297)),
        HCMCComplexLandmark(name: "Nhà thờ Đức Bà", address: "Công xã Paris, Quận 1", coordinate: Coordinate(latitude: 10.77978, longitude: 106.69902)),
        HCMCComplexLandmark(name: "Vòng xoay Công trường Quốc tế (Hồ Con Rùa)", address: "Phạm Ngọc Thạch, Quận 3", coordinate: Coordinate(latitude: 10.78273, longitude: 106.69593)),
        HCMCComplexLandmark(name: "Ngã tư Phú Nhuận", address: "Phan Đăng Lưu, Phú Nhuận", coordinate: Coordinate(latitude: 10.79938, longitude: 106.68088)),
        HCMCComplexLandmark(name: "Công viên Gia Định", address: "Hoàng Minh Giám, Gò Vấp", coordinate: Coordinate(latitude: 10.81305, longitude: 106.67695)),
        HCMCComplexLandmark(name: "Landmark 81", address: "720A Điện Biên Phủ, Bình Thạnh", coordinate: Coordinate(latitude: 10.79504, longitude: 106.72185)),
        HCMCComplexLandmark(name: "Vòng xoay Điện Biên Phủ", address: "Đinh Tiên Hoàng, Quận 1", coordinate: Coordinate(latitude: 10.79161, longitude: 106.69918)),
        HCMCComplexLandmark(name: "Ngã tư Bảy Hiền", address: "Cách Mạng Tháng 8, Tân Bình", coordinate: Coordinate(latitude: 10.79276, longitude: 106.65310))
    ]

    /// Picks a random origin/destination pair across complex HCMC intersections ~1.4–4.2 km apart.
    public static func randomHCMCComplexPair() -> (origin: HCMCComplexLandmark, destination: HCMCComplexLandmark) {
        let pool = hcmcComplexLandmarks.shuffled()
        for origin in pool {
            if let dest = pool.first(where: { candidate in
                guard candidate.name != origin.name else { return false }
                let d = origin.coordinate.distance(to: candidate.coordinate)
                return d >= 1400.0 && d <= 4200.0
            }) {
                return (origin, dest)
            }
        }
        return (hcmcComplexLandmarks[0], hcmcComplexLandmarks[2])
    }

    /// Generates a random coordinate `minMeters...maxMeters` away from `origin` in a random compass direction.
    public static func randomCoordinate(
        near origin: Coordinate,
        minMeters: Double = 1300.0,
        maxMeters: Double = 2900.0
    ) -> Coordinate {
        let distance = Double.random(in: minMeters...maxMeters)
        let bearing = Double.random(in: 0.0..<360.0)
        return offset(origin, meters: distance, bearingDegrees: bearing)
    }

    /// Builds a deterministic offline 5-scenario Saigon stress-test route (~2.4 km) covering:
    /// 1) 1.22 km long straightaway (Auto-Tua 8x -> auto-brake 1x at 260m -> Right turn)
    /// 2) 340m road with Post-Turn confirmation + Double-Turn Look-Ahead banner -> Left turn (double-pulse)
    /// 3) 90m ultra-short tight double-turn segment -> Right turn (tests zero Band alert overlap)
    /// 4) 420m avenue -> U-Turn (double-pulse)
    /// 5) 320m alley -> Destination Arrival ("ĐÃ TỚI NƠI!")
    public static func buildSaigonStressRoute() -> NavigationRoute {
        let start = Coordinate(latitude: 10.78400, longitude: 106.68800)
        let legs: [(meters: Double, bearing: Double, maneuver: ManeuverType, road: String, instruction: String)] = [
            (1220.0, 52.0, .depart, "Điện Biên Phủ", "Đi thẳng trên Điện Biên Phủ"),
            (340.0, 142.0, .right, "Nguyễn Bỉnh Khiêm", "Rẽ phải vào Nguyễn Bỉnh Khiêm"),
            (90.0, 52.0, .left, "Nguyễn Đình Chiểu", "Rẽ trái vào Nguyễn Đình Chiểu"),
            (420.0, 142.0, .right, "Mạc Đĩnh Chi", "Rẽ phải vào Mạc Đĩnh Chi"),
            (320.0, 322.0, .uTurnLeft, "Hẻm 45 Mạc Đĩnh Chi", "Quay đầu vào Hẻm 45 Mạc Đĩnh Chi")
        ]

        return buildRouteFromLegs(
            start: start,
            legs: legs,
            routeName: "Stress-Test 5 thế khó",
            destinationName: "Cà Phê Stress-Test Q.1",
            destinationAddress: "45 Mạc Đĩnh Chi, P. Đa Kao, Quận 1"
        )
    }

    /// Generates a fresh randomized offline Saigon route (fallback when GPS/network unavailable).
    public static func buildRandomOfflineRoute(anchor: Coordinate? = nil) -> NavigationRoute {
        let start = anchor ?? Coordinate(
            latitude: 10.7750 + Double.random(in: -0.015...0.015),
            longitude: 106.6880 + Double.random(in: -0.015...0.015)
        )

        let streetPool = [
            "Điện Biên Phủ", "Nguyễn Thị Minh Khai", "Võ Văn Tần", "Lê Lợi",
            "Hai Bà Trưng", "Pasteur", "Trương Định", "Nam Kỳ Khởi Nghĩa",
            "Phan Xích Long", "Lê Đức Thọ", "Nguyễn Văn Cừ", "Cách Mạng Tháng 8"
        ].shuffled()

        let destPool = [
            ("Quán Phở Test Band", "Quận 1, TP.HCM"),
            ("Cà Phê Góc Phố", "Quận 3, TP.HCM"),
            ("Hồ Câu Thư Giãn", "Bình Thạnh, TP.HCM"),
            ("Bãi Giữ Xe Trung Tâm", "Phú Nhuận, TP.HCM")
        ]
        let chosenDest = destPool.randomElement() ?? ("Điểm Test Ngẫu Nhiên", "TP.HCM")

        var heading = Double.random(in: 0.0..<360.0)
        var legs: [(meters: Double, bearing: Double, maneuver: ManeuverType, road: String, instruction: String)] = []

        // Leg 0: long straightaway (750m - 1250m) to showcase Auto-Tua 8x -> 1x corner brake
        let firstLen = Double.random(in: 750.0...1250.0)
        legs.append((firstLen, heading, .depart, streetPool[0], "Đi thẳng trên \(streetPool[0])"))

        // 4 varied turns (mix of left, right, tight double-turn, and occasional U-turn)
        let turnPatterns: [(delta: Double, maneuver: ManeuverType, verb: String, lenRange: ClosedRange<Double>)] = [
            (90.0, .right, "Rẽ phải vào", 280.0...480.0),
            (-90.0, .left, "Rẽ trái vào", 85.0...130.0),   // tight double-turn!
            (85.0, .right, "Rẽ phải vào", 340.0...560.0),
            (-175.0, .uTurnLeft, "Quay đầu vào", 220.0...340.0)
        ]

        // Randomly flip chirality (mirror left/right) half the time so every run feels genuinely new
        let mirror = Bool.random()
        for (idx, pat) in turnPatterns.enumerated() {
            let delta = mirror ? -pat.delta : pat.delta
            let maneuver: ManeuverType = {
                if !mirror { return pat.maneuver }
                switch pat.maneuver {
                case .right: return .left
                case .left: return .right
                case .uTurnLeft: return .uTurnRight
                case .uTurnRight: return .uTurnLeft
                default: return pat.maneuver
                }
            }()
            let verb: String = {
                switch maneuver {
                case .right: return "Rẽ phải vào"
                case .left: return "Rẽ trái vào"
                case .uTurnLeft, .uTurnRight: return "Quay đầu vào"
                default: return pat.verb
                }
            }()
            heading = (heading + delta + 360.0).truncatingRemainder(dividingBy: 360.0)
            let road = streetPool[(idx + 1) % streetPool.count]
            let len = Double.random(in: pat.lenRange)
            legs.append((len, heading, maneuver, road, "\(verb) \(road)"))
        }

        return buildRouteFromLegs(
            start: start,
            legs: legs,
            routeName: "Tuyến Random Offline",
            destinationName: chosenDest.0,
            destinationAddress: chosenDest.1
        )
    }

    // MARK: - Geometry Builder (Smooth 20m Vertices for Silky 3D Camera)

    private static func buildRouteFromLegs(
        start: Coordinate,
        legs: [(meters: Double, bearing: Double, maneuver: ManeuverType, road: String, instruction: String)],
        routeName: String,
        destinationName: String,
        destinationAddress: String
    ) -> NavigationRoute {
        var cursor = start
        var steps: [RouteStep] = []
        var fullPoly: [Coordinate] = []
        var totalDist = 0.0
        var totalDur = 0.0

        for (i, leg) in legs.enumerated() {
            let endCoord = offset(cursor, meters: leg.meters, bearingDegrees: leg.bearing)
            let densePts = interpolate(from: cursor, to: endCoord, spacingMeters: 22.0)
            let dur = max(12.0, leg.meters / 8.5)

            steps.append(RouteStep(
                index: i,
                instruction: leg.instruction,
                roadName: leg.road,
                maneuver: leg.maneuver,
                distanceMeters: leg.meters,
                durationSeconds: dur,
                startCoordinate: cursor,
                endCoordinate: endCoord,
                polyline: densePts
            ))

            for pt in densePts {
                if let last = fullPoly.last, last.distance(to: pt) < 0.5 { continue }
                fullPoly.append(pt)
            }
            totalDist += leg.meters
            totalDur += dur
            cursor = endCoord
        }

        let summary = Array(steps.compactMap(\.roadName).prefix(3)).joined(separator: " → ")
        return NavigationRoute(
            name: routeName,
            summary: summary,
            engineUsed: .appleMapKit,
            destinationName: destinationName,
            destinationAddress: destinationAddress,
            destinationCoordinate: cursor,
            distanceMeters: totalDist,
            durationSeconds: totalDur,
            steps: steps,
            polyline: fullPoly
        )
    }

    private static func interpolate(from a: Coordinate, to b: Coordinate, spacingMeters: Double) -> [Coordinate] {
        let total = a.distance(to: b)
        let count = max(1, Int((total / spacingMeters).rounded(.up)))
        var pts: [Coordinate] = []
        pts.reserveCapacity(count + 1)
        for i in 0...count {
            let t = Double(i) / Double(count)
            pts.append(Coordinate(
                latitude: a.latitude + (b.latitude - a.latitude) * t,
                longitude: a.longitude + (b.longitude - a.longitude) * t
            ))
        }
        return pts
    }

    private static func offset(_ coord: Coordinate, meters: Double, bearingDegrees: Double) -> Coordinate {
        let rad = bearingDegrees * .pi / 180.0
        let dLat = (meters * cos(rad)) / 111_132.92
        let dLon = (meters * sin(rad)) / max(1.0, 111_319.49 * cos(coord.latitude * .pi / 180.0))
        return Coordinate(latitude: coord.latitude + dLat, longitude: coord.longitude + dLon)
    }
}
