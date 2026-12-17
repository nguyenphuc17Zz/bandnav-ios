import XCTest
@testable import BandNavCore

final class BandNavCoreTests: XCTestCase {

    // MARK: - GoogleMapsLinkParser Tests

    func testParserPrioritizesDataPinOverViewportCenter() {
        let url = "https://www.google.com/maps/place/Ch%E1%BB%A3+B%E1%BA%BFn+Th%C3%A0nh/@10.779900,106.705500,16z/data=!4m6!3m5!1s0x31752f38!8m2!3d10.772500!4d106.698000!16s"
        let parsed = GoogleMapsLinkParser.parse(input: url, afterRedirect: true)

        guard case let .coordinate(coord, label) = parsed else {
            return XCTFail("Expected coordinate, got \(parsed)")
        }
        XCTAssertEqual(coord.latitude, 10.772500, accuracy: 0.0001)
        XCTAssertEqual(coord.longitude, 106.698000, accuracy: 0.0001)
        XCTAssertEqual(label, "Chợ Bến Thành")
    }

    func testParserDetectsShortShareLinkWithMultilineText() {
        let shareText = """
        Chợ Bến Thành
        Lê Lợi, P. Bến Thành, Quận 1
        https://maps.app.goo.gl/abcXYZ123
        """
        let parsed = GoogleMapsLinkParser.parse(input: shareText)

        guard case let .needsRedirect(url, label) = parsed else {
            return XCTFail("Expected needsRedirect, got \(parsed)")
        }
        XCTAssertEqual(url.absoluteString, "https://maps.app.goo.gl/abcXYZ123")
        XCTAssertEqual(label, "Chợ Bến Thành")
        XCTAssertTrue(GoogleMapsLinkParser.looksLikeMapLinkOrCoords(shareText))
    }

    func testParserSupportsQueryParamAndRawCoordinates() {
        let queryURL = "https://maps.google.com/?q=10.762622,106.660172"
        if case let .coordinate(c, _) = GoogleMapsLinkParser.parse(input: queryURL, afterRedirect: true) {
            XCTAssertEqual(c.latitude, 10.762622, accuracy: 0.0001)
            XCTAssertEqual(c.longitude, 106.660172, accuracy: 0.0001)
        } else {
            XCTFail("Expected coordinate from query param")
        }

        if case let .coordinate(c2, _) = GoogleMapsLinkParser.parse(input: "10.7725, 106.6980") {
            XCTAssertEqual(c2.latitude, 10.7725, accuracy: 0.0001)
            XCTAssertEqual(c2.longitude, 106.6980, accuracy: 0.0001)
        } else {
            XCTFail("Expected direct coordinate parsing")
        }
    }

    func testParserHandlesRealGoVapAddressesWithEncodedSlashesAndHTMLFallback() {
        // Real redirected URL with `%2F` inside address (1264/47/5C Lê Đức Thọ)
        let slashURL = "https://www.google.com/maps/place/1264%2F47%2F5C,+1264%2F47+%C4%90.+L%C3%AA+%C4%90%E1%BB%A9c+Th%E1%BB%8D,+Ph%C6%B0%E1%BB%9Dng+An+H%E1%BB%99i+%C4%90%C3%B4ng/@10.8553786,106.6558406,17z/data=!3m1!4b1!4m6!3m5!1s0x317529b8ca8a306d:0x2e89ed1969386bf6!8m2!3d10.8553733!4d106.6584155"
        if case let .coordinate(c, label) = GoogleMapsLinkParser.parse(input: slashURL, afterRedirect: true) {
            XCTAssertEqual(c.latitude, 10.8553733, accuracy: 0.00001)
            XCTAssertEqual(c.longitude, 106.6584155, accuracy: 0.00001)
            XCTAssertTrue(label?.hasPrefix("1264/47/5C") == true, "Got label: \(label ?? "nil")")
        } else {
            XCTFail("Expected coordinate from real slash URL")
        }

        // Real redirected URL for Hồ Câu Tôm 3 Anh
        let shrimpURL = "https://www.google.com/maps/place/H%E1%BB%93+C%C3%A2u+T%C3%B4m+3+Anh/@10.8558178,106.6556126,17z/data=!4m6!3m5!1s0x3175290006c3258f:0x430ea48fff2c04d1!8m2!3d10.8558125!4d106.6581875"
        if case let .coordinate(c2, label2) = GoogleMapsLinkParser.parse(input: shrimpURL, afterRedirect: true) {
            XCTAssertEqual(c2.latitude, 10.8558125, accuracy: 0.00001)
            XCTAssertEqual(c2.longitude, 106.6581875, accuracy: 0.00001)
            XCTAssertEqual(label2, "Hồ Câu Tôm 3 Anh")
        } else {
            XCTFail("Expected coordinate from Hồ Câu Tôm URL")
        }

        // HTML APP_INITIALIZATION_STATE fallback
        let fakeHTML = "window.APP_INITIALIZATION_STATE=[[[3000,106.6581875,10.8558125],[null,null,10.8558125,106.6581875]]];"
        let extracted = GoogleMapsLinkParser.extractCoordinateFromHTML(fakeHTML)
        XCTAssertNotNil(extracted)
        XCTAssertEqual(extracted?.latitude ?? 0, 10.8558125, accuracy: 0.00001)
        XCTAssertEqual(extracted?.longitude ?? 0, 106.6581875, accuracy: 0.00001)
    }

    // MARK: - PolylineDecoder Tests

    func testGoogleEncodedPolylineDecoding() {
        // Official Google Encoded Polyline example: (38.5, -120.2), (40.7, -120.95), (43.252, -126.453)
        let encoded = "_p~iF~ps|U_ulLnnqC_mqNvxq`@"
        let points = PolylineDecoder.decode(encoded)
        XCTAssertEqual(points.count, 3)
        XCTAssertEqual(points[0].latitude, 38.5, accuracy: 0.001)
        XCTAssertEqual(points[0].longitude, -120.2, accuracy: 0.001)
        XCTAssertEqual(points[1].latitude, 40.7, accuracy: 0.001)
        XCTAssertEqual(points[1].longitude, -120.95, accuracy: 0.001)
        XCTAssertEqual(points[2].latitude, 43.252, accuracy: 0.001)
        XCTAssertEqual(points[2].longitude, -126.453, accuracy: 0.001)
    }

    // MARK: - Roundabout & Road Name Extraction Tests

    func testRoundaboutExitAndRoadExtraction() {
        let vn = "Vào vòng xuyến, đi ra lối ra thứ 3 vào Đường Cách Mạng Tháng 8"
        XCTAssertEqual(RoundaboutExitParser.extractExitNumber(from: vn), 3)
        XCTAssertEqual(RoadNameExtractor.extract(from: vn), "Cách Mạng Tháng 8")

        XCTAssertEqual(RoadNameExtractor.extract(from: "Rẽ phải vào Đ. Nguyễn Thị Minh Khai"), "Nguyễn Thị Minh Khai")
        XCTAssertEqual(RoadNameExtractor.extract(from: "Quẹo trái ra Lê Lợi"), "Lê Lợi")
        XCTAssertEqual(RoadNameExtractor.extract(from: "Rẽ phải vào Đường số 7"), "Đường số 7")
        XCTAssertEqual(RoadNameExtractor.extract(from: "Đi về hướng bắc trên Điện Biên Phủ về hướng Hai Bà Trưng"), "Điện Biên Phủ")

        let en = "At the roundabout, take the 2nd exit onto Nguyen Thi Minh Khai"
        XCTAssertEqual(RoundaboutExitParser.extractExitNumber(from: en), 2)
        XCTAssertEqual(RoadNameExtractor.extract(from: en), "Nguyen Thi Minh Khai")
    }

    // MARK: - TurnByTurnEngine Tests

    private func makeTestRoute() -> NavigationRoute {
        // Build a simple North-then-East-then-North route in HCMC (~10.77, 106.70)
        // 1 deg lat ~= 111,132m -> 0.001 deg ~= 111m
        let p0 = Coordinate(latitude: 10.7700, longitude: 106.7000)
        let p1 = Coordinate(latitude: 10.7750, longitude: 106.7000) // ~555m North along Dien Bien Phu
        let p2 = Coordinate(latitude: 10.7750, longitude: 106.7008) // ~87m East along NTMK (short -> double turn!)
        let p3 = Coordinate(latitude: 10.7780, longitude: 106.7008) // ~333m North along Truong Dinh -> destination

        let step0 = RouteStep(
            index: 0,
            instruction: "Đi về hướng bắc trên Điện Biên Phủ",
            roadName: "Điện Biên Phủ",
            maneuver: .depart,
            distanceMeters: p0.distance(to: p1),
            durationSeconds: 60,
            startCoordinate: p0,
            endCoordinate: p1,
            polyline: [p0, p1]
        )
        let step1 = RouteStep(
            index: 1,
            instruction: "Rẽ phải vào Nguyễn Thị Minh Khai",
            roadName: "Nguyễn Thị Minh Khai",
            maneuver: .right,
            distanceMeters: p1.distance(to: p2),
            durationSeconds: 15,
            startCoordinate: p1,
            endCoordinate: p2,
            polyline: [p1, p2]
        )
        let step2 = RouteStep(
            index: 2,
            instruction: "Rẽ trái vào Trương Định",
            roadName: "Trương Định",
            maneuver: .left,
            distanceMeters: p2.distance(to: p3),
            durationSeconds: 40,
            startCoordinate: p2,
            endCoordinate: p3,
            polyline: [p2, p3]
        )

        return NavigationRoute(
            name: "Tuyến test",
            summary: "Điện Biên Phủ → NTMK → Trương Định",
            engineUsed: .appleMapKit,
            destinationName: "Chợ Bến Thành",
            destinationCoordinate: p3,
            distanceMeters: step0.distanceMeters + step1.distanceMeters + step2.distanceMeters,
            durationSeconds: 115,
            steps: [step0, step1, step2],
            polyline: [p0, p1, p2, p3]
        )
    }

    func testSpeedAdaptiveThresholds() {
        let engine = TurnByTurnEngine(route: makeTestRoute(), settings: NavSettings())
        // 20 km/h = 5.56 m/s -> 5.56*18 = 100 -> clamped to 150m; 5.56*5 = 27.8 -> clamped to 45m
        let slow = engine.thresholds(forSpeedMps: 20.0 / 3.6)
        XCTAssertEqual(slow.prepare, 150.0, accuracy: 0.1)
        XCTAssertEqual(slow.imminent, 45.0, accuracy: 0.1)

        // 60 km/h = 16.67 m/s -> 16.67*18 = 300m; 16.67*5 = 83.3m
        let fast = engine.thresholds(forSpeedMps: 60.0 / 3.6)
        XCTAssertEqual(fast.prepare, 300.0, accuracy: 1.0)
        XCTAssertEqual(fast.imminent, 83.3, accuracy: 1.0)
    }

    func testFullTurnFlowWithDoubleTurnAndArrival() {
        let route = makeTestRoute()
        let settings = NavSettings()
        let engine = TurnByTurnEngine(route: route, settings: settings)
        let baseTime = Date(timeIntervalSince1970: 1_700_000_000)

        // Start at p0 (~555m from turn 1)
        let t0 = engine.processLocation(
            Coordinate(latitude: 10.7700, longitude: 106.7000),
            speedMetersPerSecond: 10.0,
            timestamp: baseTime
        )
        XCTAssertTrue(t0.events.contains { if case .started = $0 { return true }; return false })
        XCTAssertEqual(t0.snapshot.onRoadName, "Điện Biên Phủ")
        XCTAssertEqual(t0.snapshot.toRoadName, "Nguyễn Thị Minh Khai")
        XCTAssertNotNil(t0.snapshot.lookAheadTurn)
        XCTAssertEqual(t0.snapshot.lookAheadTurn?.maneuver, .left)
        XCTAssertEqual(t0.snapshot.lookAheadTurn?.roadName, "Trương Định")

        // Move to ~170m before p1 (prepare threshold at 10 m/s = 180m)
        let t1 = engine.processLocation(
            Coordinate(latitude: 10.7735, longitude: 106.7000),
            speedMetersPerSecond: 10.0,
            timestamp: baseTime.addingTimeInterval(38)
        )
        XCTAssertTrue(t1.events.contains { if case .prepare = $0 { return true }; return false })

        // Move to ~40m before p1 (imminent threshold at 10 m/s = 50m)
        let t2 = engine.processLocation(
            Coordinate(latitude: 10.77465, longitude: 106.7000),
            speedMetersPerSecond: 10.0,
            timestamp: baseTime.addingTimeInterval(51)
        )
        XCTAssertTrue(t2.events.contains { if case .imminent = $0 { return true }; return false })

        // Turn onto NTMK (step 1, ~87m long) -> advances step and triggers imminent left turn onto Truong Dinh
        let t3 = engine.processLocation(
            Coordinate(latitude: 10.7750, longitude: 106.70045),
            speedMetersPerSecond: 8.0,
            timestamp: baseTime.addingTimeInterval(60)
        )
        XCTAssertEqual(t3.snapshot.currentStepIndex, 1)
        XCTAssertEqual(t3.snapshot.upcomingManeuver, .left)
        if let imminentEvent = t3.events.first(where: { if case .imminent = $0 { return true }; return false }) {
            let payload = BandNotificationFormatter.format(event: imminentEvent, settings: settings)
            XCTAssertTrue(payload.doublePulse, "Imminent left turn must trigger double pulse")
            XCTAssertTrue(payload.body.contains("Trên: Nguyễn Thị Minh Khai"))
            XCTAssertTrue(payload.body.contains("Ra: Trương Định"))
        } else {
            XCTFail("Expected imminent left turn event on short step 1")
        }

        // Reach destination p3 (< 25m)
        let t4 = engine.processLocation(
            Coordinate(latitude: 10.77795, longitude: 106.7008),
            speedMetersPerSecond: 5.0,
            timestamp: baseTime.addingTimeInterval(105)
        )
        XCTAssertTrue(t4.events.contains { if case .arrived = $0 { return true }; return false })
    }

    func testOffRouteRequiresThreeConsecutiveFixesAndCooldown() {
        let route = makeTestRoute()
        let engine = TurnByTurnEngine(route: route, settings: NavSettings())
        let baseTime = Date(timeIntervalSince1970: 1_700_000_000)

        // Start on route
        _ = engine.processLocation(Coordinate(latitude: 10.7705, longitude: 106.7000), speedMetersPerSecond: 8, timestamp: baseTime)

        // 75m East off-route (~0.0007 deg lon)
        let off = Coordinate(latitude: 10.7710, longitude: 106.70075)
        let r1 = engine.processLocation(off, speedMetersPerSecond: 8, timestamp: baseTime.addingTimeInterval(2))
        let r2 = engine.processLocation(off, speedMetersPerSecond: 8, timestamp: baseTime.addingTimeInterval(4))
        let r3 = engine.processLocation(off, speedMetersPerSecond: 8, timestamp: baseTime.addingTimeInterval(6))

        XCTAssertFalse(r1.events.contains { if case .rerouteRequested = $0 { return true }; return false })
        XCTAssertFalse(r2.events.contains { if case .rerouteRequested = $0 { return true }; return false })
        XCTAssertTrue(r3.events.contains { if case .rerouteRequested = $0 { return true }; return false })

        // Within 20s cooldown: 3 more off-route fixes should NOT fire another reroute yet
        _ = engine.processLocation(off, speedMetersPerSecond: 8, timestamp: baseTime.addingTimeInterval(10))
        _ = engine.processLocation(off, speedMetersPerSecond: 8, timestamp: baseTime.addingTimeInterval(12))
        let rCooldown = engine.processLocation(off, speedMetersPerSecond: 8, timestamp: baseTime.addingTimeInterval(14))
        XCTAssertFalse(rCooldown.events.contains { if case .rerouteRequested = $0 { return true }; return false })

        // After 20s cooldown (> baseTime + 26s): next off-route fires again
        let rAfter = engine.processLocation(off, speedMetersPerSecond: 8, timestamp: baseTime.addingTimeInterval(28))
        XCTAssertTrue(rAfter.events.contains { if case .rerouteRequested = $0 { return true }; return false })
    }

    func testStraightHeartbeatEveryKilometer() {
        let p0 = Coordinate(latitude: 10.7700, longitude: 106.7000)
        let p1 = Coordinate(latitude: 10.8020, longitude: 106.7000) // ~3.55 km straight North
        let p2 = Coordinate(latitude: 10.8020, longitude: 106.7020)

        let step0 = RouteStep(
            index: 0, instruction: "Đi thẳng trên Điện Biên Phủ", roadName: "Điện Biên Phủ",
            maneuver: .depart, distanceMeters: p0.distance(to: p1), durationSeconds: 300,
            startCoordinate: p0, endCoordinate: p1, polyline: [p0, p1]
        )
        let step1 = RouteStep(
            index: 1, instruction: "Rẽ phải vào Võ Văn Tần", roadName: "Võ Văn Tần",
            maneuver: .right, distanceMeters: p1.distance(to: p2), durationSeconds: 30,
            startCoordinate: p1, endCoordinate: p2, polyline: [p1, p2]
        )
        let route = NavigationRoute(
            name: "Thẳng dài", summary: "", engineUsed: .appleMapKit,
            destinationName: "Đích", destinationCoordinate: p2,
            distanceMeters: step0.distanceMeters + step1.distanceMeters, durationSeconds: 330,
            steps: [step0, step1], polyline: [p0, p1, p2]
        )
        let engine = TurnByTurnEngine(route: route, settings: NavSettings())
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        _ = engine.processLocation(p0, speedMetersPerSecond: 12, timestamp: t0)
        // Move ~1.1 km North
        let res = engine.processLocation(Coordinate(latitude: 10.7800, longitude: 106.7000), speedMetersPerSecond: 12, timestamp: t0.addingTimeInterval(90))
        XCTAssertTrue(res.events.contains { if case .straightHeartbeat = $0 { return true }; return false })
    }

    func testIdleAutoStopNearDestinationAndAnywhere() {
        let route = makeTestRoute()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // Near destination (< 120m): stops after 3 minutes (180s)
        let nearCoord = Coordinate(latitude: 10.7773, longitude: 106.7008) // ~78m from p3
        let engineNear = TurnByTurnEngine(route: route, settings: NavSettings())
        _ = engineNear.processLocation(nearCoord, speedMetersPerSecond: 0, timestamp: t0)
        let r170 = engineNear.processLocation(nearCoord, speedMetersPerSecond: 0, timestamp: t0.addingTimeInterval(170))
        XCTAssertFalse(r170.events.contains { if case .idleAutoStopped = $0 { return true }; return false })
        let r185 = engineNear.processLocation(nearCoord, speedMetersPerSecond: 0, timestamp: t0.addingTimeInterval(185))
        XCTAssertTrue(r185.events.contains(.idleAutoStopped(nearDestination: true)))

        // Far from destination: stops after 10 minutes (600s)
        let farCoord = Coordinate(latitude: 10.7702, longitude: 106.7000)
        let engineFar = TurnByTurnEngine(route: route, settings: NavSettings())
        _ = engineFar.processLocation(farCoord, speedMetersPerSecond: 0, timestamp: t0)
        let r300 = engineFar.processLocation(farCoord, speedMetersPerSecond: 0, timestamp: t0.addingTimeInterval(300))
        XCTAssertFalse(r300.events.contains { if case .idleAutoStopped = $0 { return true }; return false })
        let r605 = engineFar.processLocation(farCoord, speedMetersPerSecond: 0, timestamp: t0.addingTimeInterval(605))
        XCTAssertTrue(r605.events.contains(.idleAutoStopped(nearDestination: false)))
    }

    // MARK: - Formatter & Quota Tests

    func testFormatterThreeStylesAndDoublePulseOnlyAtImminent() {
        let snap = NavigationSnapshot(
            currentStepIndex: 0,
            totalSteps: 3,
            upcomingManeuver: .left,
            onRoadName: "Điện Biên Phủ",
            toRoadName: "Nguyễn Thị Minh Khai",
            destinationName: "Chợ Bến Thành",
            distanceToTurnMeters: 250,
            nextSegmentLengthMeters: 1200,
            remainingRouteMeters: 2100,
            remainingDurationSeconds: 420,
            speedMetersPerSecond: 10,
            lookAheadTurn: LookAheadTurn(distanceMeters: 40, maneuver: .right, roadName: "Lê Lợi"),
            isOffRoute: false,
            prepareThresholdMeters: 180,
            imminentThresholdMeters: 50
        )

        var settings = NavSettings()
        settings.symbolStyle = .unicode
        let prep = BandNotificationFormatter.format(event: .prepare(snap), settings: settings)
        XCTAssertEqual(prep.title, "250m ← QUẸO TRÁI")
        XCTAssertFalse(prep.doublePulse, "Prepare milestone must NOT double pulse")
        XCTAssertTrue(prep.body.contains("Trên: Điện Biên Phủ"))
        XCTAssertTrue(prep.body.contains("Ra: Nguyễn Thị Minh Khai"))
        XCTAssertTrue(prep.body.contains("Sau 40m → Quẹo phải Lê Lợi!"))

        let imm = BandNotificationFormatter.format(event: .imminent(snap), settings: settings)
        XCTAssertTrue(imm.doublePulse, "Imminent left turn MUST double pulse")
        XCTAssertTrue(imm.title.contains("NGAY"))

        settings.symbolStyle = .emoji
        let emojiPayload = BandNotificationFormatter.format(event: .prepare(snap), settings: settings)
        XCTAssertTrue(emojiPayload.title.contains("⬅️"))

        settings.symbolStyle = .textOnly
        let textPayload = BandNotificationFormatter.format(event: .prepare(snap), settings: settings)
        XCTAssertEqual(textPayload.title, "250m QUẸO TRÁI")
    }

    func testGoogleQuotaSoftCapAndMonthlyReset() {
        let dec = ISO8601DateFormatter().date(from: "2026-12-16T10:00:00Z")!
        let jan = ISO8601DateFormatter().date(from: "2027-01-01T01:00:00Z")!

        var tracker = GoogleQuotaTracker(yearMonth: "2026-12", usedCount: 849)
        XCTAssertTrue(tracker.canUseGoogle(softCap: 850, now: dec))
        tracker.recordCall(now: dec)
        XCTAssertFalse(tracker.canUseGoogle(softCap: 850, now: dec))
        // Next month automatically resets to 0
        XCTAssertTrue(tracker.canUseGoogle(softCap: 850, now: jan))
        XCTAssertEqual(tracker.currentUsedCount(now: jan), 0)
    }

    func testDefaultLightAppearanceAndPolylineBearingFor3DCamera() {
        let defaults = NavSettings()
        XCTAssertEqual(defaults.appearance, .light)

        // Pure North segment (bearing ~ 0) then East segment (bearing ~ 90)
        let p0 = Coordinate(latitude: 10.7700, longitude: 106.7000)
        let p1 = Coordinate(latitude: 10.7720, longitude: 106.7000) // ~222m North
        let p2 = Coordinate(latitude: 10.7720, longitude: 106.7020) // ~218m East

        let northSample = PolylineDecoder.coordinate(atDistance: 100, along: [p0, p1, p2])
        XCTAssertNotNil(northSample)
        XCTAssertEqual(northSample?.bearing ?? -1, 0.0, accuracy: 2.0)

        let eastSample = PolylineDecoder.coordinate(atDistance: 300, along: [p0, p1, p2])
        XCTAssertNotNil(eastSample)
        XCTAssertEqual(eastSample?.bearing ?? -1, 90.0, accuracy: 2.0)
    }

    func testFTIDAndCIDExtractionPreviewParsingAndRejectBareStaticmap() {
        // 1. iOS Google Maps Share `?q=...&ftid=0x...:0x...` triggers `.needsRedirect` and extracts exact ftid
        let iosShareURL = URL(string: "https://maps.google.com/?q=H%E1%BB%93+C%C3%A2u+T%C3%B4m+3+Anh,+1264/47+%C4%90.+L%C3%AA+%C4%90%E1%BB%A9c+Th%E1%BB%8D&ftid=0x3175290006c3258f:0x430ea48fff2c04d1&entry=gps")!
        XCTAssertEqual(GoogleMapsLinkParser.extractFTID(from: iosShareURL), "0x3175290006c3258f:0x430ea48fff2c04d1")
        if case .needsRedirect = GoogleMapsLinkParser.parse(input: iosShareURL.absoluteString, afterRedirect: false) {
            // expected
        } else {
            XCTFail("Expected ftid URL to require preview resolution")
        }

        // 2. `?cid=<decimal>` converts cleanly to `0x0:0x<hex>`
        let cidURL = URL(string: "https://maps.google.com/?cid=4831980388583474385")!
        XCTAssertEqual(GoogleMapsLinkParser.extractFTID(from: cidURL), "0x0:0x430ea48fff2c04d1")

        // 3. Preview JSON extracts BOTH exact pin coord AND clean canonical place name
        let previewSample = #")]}'\n[null,null,[null,null,10.855812499999999,106.6581875],"0x3175290006c3258f:0x430ea48fff2c04d1","Hồ Câu Tôm 3 Anh"]"#
        let parsedPreview = GoogleMapsLinkParser.extractPlaceFromPreviewPayload(
            previewSample,
            expectedFTID: "0x0:0x430ea48fff2c04d1"
        )
        XCTAssertNotNil(parsedPreview)
        XCTAssertEqual(parsedPreview?.coordinate.latitude ?? 0, 10.8558125, accuracy: 0.00001)
        XCTAssertEqual(parsedPreview?.coordinate.longitude ?? 0, 106.6581875, accuracy: 0.00001)
        XCTAssertEqual(parsedPreview?.cleanName, "Hồ Câu Tôm 3 Anh")

        // 4. Bare IP-geolocated `staticmap?center=` (NO markers=) MUST BE REJECTED!
        let poisonHTML = #"<meta content="https://maps.google.com/maps/api/staticmap?center=10.846208%2C106.66610535&amp;zoom=15&amp;size=900x900" itemprop="image">"#
        XCTAssertNil(GoogleMapsLinkParser.extractCoordinateFromHTML(poisonHTML), "Bare staticmap?center= without markers= must NOT be trusted!")

        // 5. Clean title & address splitting
        let split = GoogleMapsLinkParser.splitCleanNameAndAddress(
            rawName: "Hồ Câu Tôm 3 Anh, 1264/47 Đ. Lê Đức Thọ, P, An Hội Đông, Hồ Chí Minh",
            fallbackAddress: ""
        )
        XCTAssertEqual(split.name, "Hồ Câu Tôm 3 Anh")
        XCTAssertEqual(split.address, "1264/47 Đ. Lê Đức Thọ, P. An Hội Đông, Hồ Chí Minh")
    }

    func testBackwardCompatibleSettingsAndActiveTrackingPostTurn() throws {
        // 1. Old v1.1.1 JSON without v1.1.2 keys must decode cleanly without wiping existing user prefs
        let oldJSON = """
        {
          "routingEngine": "appleMapKit",
          "avoidHighways": true,
          "avoidTolls": true,
          "avoidFerries": false,
          "symbolStyle": "unicode",
          "speedAdaptiveMilestones": true,
          "fixedPrepareMeters": 250,
          "fixedImminentMeters": 50,
          "doublePulseLeftUTurn": true,
          "straightHeartbeatEnabled": true,
          "straightHeartbeatMeters": 1000,
          "voiceMode": "off",
          "bandRemoteControlEnabled": false,
          "instantStartForSavedPlaces": true,
          "appearance": "dark",
          "googleMonthlySoftCap": 850
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(NavSettings.self, from: oldJSON)
        XCTAssertEqual(decoded.appearance, .dark)
        XCTAssertEqual(decoded.voiceMode, .off)
        XCTAssertTrue(decoded.instantStartForSavedPlaces)
        XCTAssertTrue(decoded.singleCardOnBand)
        XCTAssertTrue(decoded.postTurnConfirmEnabled)
        XCTAssertTrue(decoded.activeTrackingCountdown)
        XCTAssertTrue(decoded.keepPhoneScreenAwake)

        // 2. Post-Turn Confirmation & Active Countdown (500m -> 250m -> 120m -> 50m), silent when stopped at red light!
        let p0 = Coordinate(latitude: 10.7700, longitude: 106.7000)
        let p1 = Coordinate(latitude: 10.7810, longitude: 106.7000) // ~1.22 km North along Lê Đức Thọ
        let p2 = Coordinate(latitude: 10.7810, longitude: 106.7085) // ~930m East along Phan Văn Trị
        let p3 = Coordinate(latitude: 10.7840, longitude: 106.7085) // ~333m North along Quang Trung

        let s0 = RouteStep(index: 0, instruction: "Đi trên Lê Đức Thọ", roadName: "Lê Đức Thọ", maneuver: .depart, distanceMeters: p0.distance(to: p1), durationSeconds: 120, startCoordinate: p0, endCoordinate: p1, polyline: [p0, p1])
        let s1 = RouteStep(index: 1, instruction: "Rẽ phải vào Phan Văn Trị", roadName: "Phan Văn Trị", maneuver: .right, distanceMeters: p1.distance(to: p2), durationSeconds: 90, startCoordinate: p1, endCoordinate: p2, polyline: [p1, p2])
        let s2 = RouteStep(index: 2, instruction: "Rẽ trái vào Quang Trung", roadName: "Quang Trung", maneuver: .left, distanceMeters: p2.distance(to: p3), durationSeconds: 40, startCoordinate: p2, endCoordinate: p3, polyline: [p2, p3])
        let route = NavigationRoute(
            name: "Active Tracking Test", summary: "", engineUsed: .appleMapKit,
            destinationName: "Đích", destinationCoordinate: p3,
            distanceMeters: s0.distanceMeters + s1.distanceMeters + s2.distanceMeters, durationSeconds: 250,
            steps: [s0, s1, s2], polyline: [p0, p1, p2, p3]
        )

        let engine = TurnByTurnEngine(route: route, settings: NavSettings())
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // Start at p0 (~1.22 km from p1)
        _ = engine.processLocation(p0, speedMetersPerSecond: 10, timestamp: t0)

        // Stopped at red light 550m down the road (speed == 0) -> MUST NOT fire straightHeartbeat!
        let redLight = engine.processLocation(Coordinate(latitude: 10.7750, longitude: 106.7000), speedMetersPerSecond: 0, timestamp: t0.addingTimeInterval(50))
        XCTAssertFalse(redLight.events.contains { if case .straightHeartbeat = $0 { return true }; return false })

        // Resume moving at 10 m/s -> straightHeartbeat fires at 500m+ progress!
        let moving500 = engine.processLocation(Coordinate(latitude: 10.7752, longitude: 106.7000), speedMetersPerSecond: 10, timestamp: t0.addingTimeInterval(60))
        XCTAssertTrue(moving500.events.contains { if case .straightHeartbeat = $0 { return true }; return false })

        // Prepare (~170m before p1) -> then mid-turn countdown (~110m before p1)
        let prep = engine.processLocation(Coordinate(latitude: 10.7795, longitude: 106.7000), speedMetersPerSecond: 10, timestamp: t0.addingTimeInterval(100))
        XCTAssertTrue(prep.events.contains { if case .prepare = $0 { return true }; return false })

        let mid = engine.processLocation(Coordinate(latitude: 10.7800, longitude: 106.7000), speedMetersPerSecond: 10, timestamp: t0.addingTimeInterval(106))
        XCTAssertTrue(mid.events.contains { if case .countdownUpdate = $0 { return true }; return false })

        // Turn onto Phan Văn Trị (930m long) -> fires instant postTurnConfirmed!
        let postTurn = engine.processLocation(Coordinate(latitude: 10.7810, longitude: 106.7004), speedMetersPerSecond: 9, timestamp: t0.addingTimeInterval(120))
        XCTAssertEqual(postTurn.snapshot.currentStepIndex, 1)
        if let confirmEvent = postTurn.events.first(where: { if case .postTurnConfirmed = $0 { return true }; return false }) {
            let card = BandNotificationFormatter.format(event: confirmEvent, settings: NavSettings())
            XCTAssertTrue(card.title.contains("ĐI THẲNG"))
            XCTAssertTrue(card.body.contains("Trên: Phan Văn Trị"))
            XCTAssertTrue(card.body.contains("Quang Trung"))
        } else {
            XCTFail("Expected postTurnConfirmed right after turning onto a long new road")
        }
    }
}
