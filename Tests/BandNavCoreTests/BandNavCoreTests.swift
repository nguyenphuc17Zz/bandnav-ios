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
            XCTAssertTrue(payload.title.hasPrefix("← TRÁI NGAY!"))
            XCTAssertTrue(payload.body.contains("Vào: Trương Định"))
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
        XCTAssertEqual(prep.title, "← TRÁI • 250m")
        XCTAssertFalse(prep.doublePulse, "Prepare milestone must NOT double pulse")
        XCTAssertTrue(prep.body.contains("Vào: Nguyễn Thị Minh Khai"))
        XCTAssertTrue(prep.body.contains("Sau 40m → Lê Lợi"))

        let imm = BandNotificationFormatter.format(event: .imminent(snap), settings: settings)
        XCTAssertTrue(imm.doublePulse, "Imminent left turn MUST double pulse")
        XCTAssertEqual(imm.title, "← TRÁI NGAY! 250m")

        settings.symbolStyle = .emoji
        let emojiPayload = BandNotificationFormatter.format(event: .prepare(snap), settings: settings)
        XCTAssertTrue(emojiPayload.title.hasPrefix("⬅️ TRÁI"))

        settings.symbolStyle = .textOnly
        let textPayload = BandNotificationFormatter.format(event: .prepare(snap), settings: settings)
        XCTAssertEqual(textPayload.title, "TRÁI • 250m")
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
            XCTAssertTrue(card.title.hasPrefix("↑ THẲNG • "))
            XCTAssertTrue(card.body.contains("Phan Văn Trị"))
            XCTAssertTrue(card.body.contains("Rồi ← Quang Trung"))
        } else {
            XCTFail("Expected postTurnConfirmed right after turning onto a long new road")
        }
    }

    func testNeverSticksOnPassedShortLeftTurnAndHandlesVNArrivalPhrase() {
        // 1. Vietnamese Apple MapKit "Điểm đến ở bên trái" MUST be .arrive, NEVER .left!
        XCTAssertEqual(ManeuverType.inferFromInstruction("Điểm đến nằm ở bên trái", turnDeltaDegrees: -90), .arrive)

        // 2. Simulate starting/cutting past a tiny 0m stub + 15m left-turn alley straight onto the main road approaching a Right turn
        let p0 = Coordinate(latitude: 10.85500, longitude: 106.65800)
        let p1 = Coordinate(latitude: 10.85515, longitude: 106.65800) // ~16m North
        let p2 = Coordinate(latitude: 10.85515, longitude: 106.65780) // ~22m West (short left turn)
        let p3 = Coordinate(latitude: 10.85515, longitude: 106.65500) // ~306m West along Hẻm 1264
        let p4 = Coordinate(latitude: 10.85700, longitude: 106.65500) // ~205m North onto Lê Đức Thọ (Right turn!)

        let stub = RouteStep(index: 0, instruction: "", roadName: nil, maneuver: .depart, distanceMeters: 0, durationSeconds: 1, startCoordinate: p0, endCoordinate: p0, polyline: [p0, p0])
        let s1 = RouteStep(index: 1, instruction: "Đi trên Hẻm 41", roadName: "Hẻm 41", maneuver: .depart, distanceMeters: p0.distance(to: p1), durationSeconds: 5, startCoordinate: p0, endCoordinate: p1, polyline: [p0, p1])
        let s2 = RouteStep(index: 2, instruction: "Rẽ trái vào Hẻm 1264", roadName: "Hẻm 1264", maneuver: .left, distanceMeters: p1.distance(to: p2), durationSeconds: 5, startCoordinate: p1, endCoordinate: p2, polyline: [p1, p2])
        let s3 = RouteStep(index: 3, instruction: "Đi thẳng trên Hẻm 1264", roadName: "Hẻm 1264", maneuver: .straight, distanceMeters: p2.distance(to: p3), durationSeconds: 30, startCoordinate: p2, endCoordinate: p3, polyline: [p2, p3])
        let s4 = RouteStep(index: 4, instruction: "Rẽ phải vào Lê Đức Thọ", roadName: "Lê Đức Thọ", maneuver: .right, distanceMeters: p3.distance(to: p4), durationSeconds: 25, startCoordinate: p3, endCoordinate: p4, polyline: [p3, p4])

        let route = NavigationRoute(
            name: "Gò Vấp Alley Skip", summary: "", engineUsed: .appleMapKit,
            destinationName: "Đích", destinationCoordinate: p4,
            distanceMeters: 550, durationSeconds: 65,
            steps: [stub, s1, s2, s3, s4], polyline: [p0, p1, p2, p3, p4]
        )

        let engine = TurnByTurnEngine(route: route, settings: NavSettings())
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // Rider is already on s3 (50m before p3 approaching the Right turn onto Lê Đức Thọ!)
        let riderNearRightTurn = Coordinate(latitude: 10.85515, longitude: 106.65545)
        let tick = engine.processLocation(riderNearRightTurn, speedMetersPerSecond: 10, timestamp: t0)

        // Engine MUST snap forward straight to s3 (index 3) and announce RIGHT onto Lê Đức Thọ — NEVER stuck on 10m LEFT!
        XCTAssertEqual(tick.snapshot.currentStepIndex, 3)
        XCTAssertEqual(tick.snapshot.upcomingManeuver, .right)
        XCTAssertEqual(tick.snapshot.toRoadName, "Lê Đức Thọ")
    }

    func testViterbiHeadingCornerFlipRoadSnappingLoopProtectionAndWrongWayReroute() {
        let route = makeTestRoute() // p0->p1 North (0 deg), p1->p2 East (90 deg), p2->p3 North (0 deg)
        let engine = TurnByTurnEngine(route: route, settings: NavSettings())
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // 1. Road Snapping: GPS drifts 9m East off Northbound step 0 centerline (106.7000)
        let drifted = Coordinate(latitude: 10.7720, longitude: 106.70008)
        let snapTick = engine.processLocation(drifted, speedMetersPerSecond: 10, courseDegrees: 0, timestamp: t0)
        XCTAssertEqual(snapTick.snapshot.currentStepIndex, 0)
        XCTAssertNotNil(snapTick.snapshot.snappedCoordinate)
        XCTAssertEqual(snapTick.snapshot.snappedCoordinate?.longitude ?? 0, 106.7000, accuracy: 0.00001)
        XCTAssertEqual(snapTick.snapshot.matchedRoadBearing ?? -1, 0.0, accuracy: 2.0)

        // 2. Heading-Aware Corner Flip right at p1 (10.7750, 106.7000):
        //    - Still heading North (course = 0) 3m before corner -> stays on step 0 (upcoming RIGHT)
        let beforeCorner = engine.processLocation(
            Coordinate(latitude: 10.77497, longitude: 106.7000),
            speedMetersPerSecond: 8,
            courseDegrees: 0,
            timestamp: t0.addingTimeInterval(35)
        )
        XCTAssertEqual(beforeCorner.snapshot.currentStepIndex, 0)
        XCTAssertEqual(beforeCorner.snapshot.upcomingManeuver, .right)

        //    - Handlebars turn East (course = 90) right at corner -> flips INSTANTLY to step 1 (upcoming LEFT)!
        let turnedCorner = engine.processLocation(
            Coordinate(latitude: 10.77500, longitude: 106.70001),
            speedMetersPerSecond: 8,
            courseDegrees: 90,
            timestamp: t0.addingTimeInterval(37)
        )
        XCTAssertEqual(turnedCorner.snapshot.currentStepIndex, 1)
        XCTAssertEqual(turnedCorner.snapshot.upcomingManeuver, .left)

        // 3. Loop / Parallel Opposite-Direction Protection:
        //    Outbound North (lon 106.7000) and Return South (lon 106.70011, only ~12m parallel!)
        let a0 = Coordinate(latitude: 10.7700, longitude: 106.70000)
        let a1 = Coordinate(latitude: 10.7750, longitude: 106.70000)
        let a2 = Coordinate(latitude: 10.7750, longitude: 106.70011)
        let a3 = Coordinate(latitude: 10.7700, longitude: 106.70011)
        let loopRoute = NavigationRoute(
            name: "Loop", summary: "", engineUsed: .appleMapKit,
            destinationName: "Đích", destinationCoordinate: a3,
            distanceMeters: 1120, durationSeconds: 120,
            steps: [
                RouteStep(index: 0, instruction: "Đi Bắc", roadName: "Đường A", maneuver: .depart, distanceMeters: a0.distance(to: a1), durationSeconds: 55, startCoordinate: a0, endCoordinate: a1, polyline: [a0, a1]),
                RouteStep(index: 1, instruction: "Quay đầu", roadName: "Đường A", maneuver: .uTurnRight, distanceMeters: a1.distance(to: a2), durationSeconds: 5, startCoordinate: a1, endCoordinate: a2, polyline: [a1, a2]),
                RouteStep(index: 2, instruction: "Đi Nam", roadName: "Đường A", maneuver: .right, distanceMeters: a2.distance(to: a3), durationSeconds: 60, startCoordinate: a2, endCoordinate: a3, polyline: [a2, a3])
            ],
            polyline: [a0, a1, a2, a3]
        )
        let loopEngine = TurnByTurnEngine(route: loopRoute, settings: NavSettings())
        // Riding North even slightly closer to the parallel return lane -> heading penalty keeps us locked on outbound step 0!
        let loopTick = loopEngine.processLocation(
            Coordinate(latitude: 10.7720, longitude: 106.70006),
            speedMetersPerSecond: 10,
            courseDegrees: 0,
            timestamp: t0
        )
        XCTAssertEqual(loopTick.snapshot.currentStepIndex, 0)

        // 4. Wrong-Way Reroute Detection: riding South (course = 180) on Northbound step 0 for 3 fixes triggers reroute!
        let wrongEngine = TurnByTurnEngine(route: route, settings: NavSettings())
        _ = wrongEngine.processLocation(Coordinate(latitude: 10.7720, longitude: 106.7000), speedMetersPerSecond: 8, courseDegrees: 0, timestamp: t0)
        let w1 = wrongEngine.processLocation(Coordinate(latitude: 10.7719, longitude: 106.7000), speedMetersPerSecond: 8, courseDegrees: 180, timestamp: t0.addingTimeInterval(2))
        let w2 = wrongEngine.processLocation(Coordinate(latitude: 10.7717, longitude: 106.7000), speedMetersPerSecond: 8, courseDegrees: 180, timestamp: t0.addingTimeInterval(4))
        let w3 = wrongEngine.processLocation(Coordinate(latitude: 10.7715, longitude: 106.7000), speedMetersPerSecond: 8, courseDegrees: 180, timestamp: t0.addingTimeInterval(6))
        XCTAssertFalse(w1.events.contains { if case .rerouteRequested = $0 { return true }; return false })
        XCTAssertFalse(w2.events.contains { if case .rerouteRequested = $0 { return true }; return false })
        XCTAssertTrue(w3.events.contains { if case .rerouteRequested = $0 { return true }; return false })

        // 5. Micro-Step Merger collapses a 10m slight-left kink right before a real Right turn
        let k0 = Coordinate(latitude: 10.8550, longitude: 106.6580)
        let k1 = Coordinate(latitude: 10.8560, longitude: 106.6580)
        let k2 = Coordinate(latitude: 10.85608, longitude: 106.65797) // ~10m slight left kink
        let k3 = Coordinate(latitude: 10.85608, longitude: 106.6600)  // ~220m right turn onto Lê Đức Thọ
        let rawSteps = [
            RouteStep(index: 0, instruction: "Đi Hẻm 1264", roadName: "Hẻm 1264", maneuver: .depart, distanceMeters: 111, durationSeconds: 15, startCoordinate: k0, endCoordinate: k1, polyline: [k0, k1]),
            RouteStep(index: 1, instruction: "Chếch sang trái", roadName: nil, maneuver: .slightLeft, distanceMeters: 10, durationSeconds: 3, startCoordinate: k1, endCoordinate: k2, polyline: [k1, k2]),
            RouteStep(index: 2, instruction: "Rẽ phải vào Lê Đức Thọ", roadName: "Lê Đức Thọ", maneuver: .right, distanceMeters: 220, durationSeconds: 25, startCoordinate: k2, endCoordinate: k3, polyline: [k2, k3])
        ]
        let merged = RouteStepMerger.mergeInsignificantSteps(rawSteps)
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0].distanceMeters, 121, accuracy: 0.1)
        XCTAssertEqual(merged[1].maneuver, .right)
        XCTAssertEqual(merged[1].roadName, "Lê Đức Thọ")
    }

    func testSmartPasteExtractsMapLinkFromNoisyZaloChatAndInlineCoordinates() {
        // 1. Noisy Zalo message with a restaurant website FIRST and a Google Maps link SECOND + zero-width space
        let noisyZalo = "Quán ngon lắm https://example.com/menu\nTối ra đây nha\u{200B}: https://maps.app.goo.gl/jMr8mVmSKsQhRnQU9"
        XCTAssertTrue(GoogleMapsLinkParser.looksLikeMapLinkOrCoords(noisyZalo))
        if case let .needsRedirect(url, _) = GoogleMapsLinkParser.parse(input: noisyZalo) {
            XCTAssertEqual(url.absoluteString, "https://maps.app.goo.gl/jMr8mVmSKsQhRnQU9")
        } else {
            XCTFail("Expected parser to pick Google Maps URL over restaurant website URL")
        }

        // 2. Single-line paste: "Hồ Câu Tôm 3 Anh https://maps.app.goo.gl/jMr8mVmSKsQhRnQU9"
        let singleLine = "Hồ Câu Tôm 3 Anh https://maps.app.goo.gl/jMr8mVmSKsQhRnQU9"
        if case let .needsRedirect(url2, label2) = GoogleMapsLinkParser.parse(input: singleLine) {
            XCTAssertEqual(url2.absoluteString, "https://maps.app.goo.gl/jMr8mVmSKsQhRnQU9")
            XCTAssertEqual(label2, "Hồ Câu Tôm 3 Anh")
        } else {
            XCTFail("Expected single-line label + redirect URL extraction")
        }

        // 3. Inline coordinates inside chat message
        let chatCoords = "Nhà anh ở đây nè: 10.85581, 106.65818"
        XCTAssertTrue(GoogleMapsLinkParser.looksLikeMapLinkOrCoords(chatCoords))
        if case let .coordinate(c, _) = GoogleMapsLinkParser.parse(input: chatCoords) {
            XCTAssertEqual(c.latitude, 10.85581, accuracy: 0.00001)
            XCTAssertEqual(c.longitude, 106.65818, accuracy: 0.00001)
        } else {
            XCTFail("Expected inline coordinates extraction from chat message")
        }
    }

    func testLeftRightGeometryCrossCheckAndNoTurnSwallowing() {
        // 1. Compound clause must prioritize first maneuver ("Rẽ phải ... rồi rẽ trái" -> .right)
        XCTAssertEqual(
            ManeuverType.inferFromInstruction("Rẽ phải vào Lê Đức Thọ rồi rẽ trái vào hẻm", turnDeltaDegrees: 88),
            .right
        )

        // 2. Geometry Cross-Check corrects an inverted text turn when blue polyline bends +90 deg Right
        let fixedRight = ManeuverType.resolveWithGeometry(
            instruction: "Rẽ trái vào Đường A",
            turnDeltaDegrees: 88.0
        )
        XCTAssertEqual(fixedRight.maneuver, .right)
        XCTAssertTrue(fixedRight.wasGeometryCorrected)

        let fixedLeft = ManeuverType.resolveWithGeometry(
            instruction: "Rẽ phải vào Đường B",
            turnDeltaDegrees: -86.0
        )
        XCTAssertEqual(fixedLeft.maneuver, .left)
        XCTAssertTrue(fixedLeft.wasGeometryCorrected)

        // 3. RouteStepMerger MUST NOT swallow a short 10m 90-degree unnamed Left turn!
        let a = Coordinate(latitude: 10.77000, longitude: 106.70000)
        let b = Coordinate(latitude: 10.77200, longitude: 106.70000) // ~222m North
        let c = Coordinate(latitude: 10.77200, longitude: 106.69991) // ~10m West (90 deg LEFT!)
        let d = Coordinate(latitude: 10.77350, longitude: 106.69920) // ~180m NW
        let stepsWithShortRealTurn = [
            RouteStep(index: 0, instruction: "Đi Bắc", roadName: "Đường 1", maneuver: .depart, distanceMeters: 222, durationSeconds: 25, startCoordinate: a, endCoordinate: b, polyline: [a, b]),
            RouteStep(index: 1, instruction: "Rẽ trái", roadName: nil, maneuver: .left, distanceMeters: 10, durationSeconds: 3, startCoordinate: b, endCoordinate: c, polyline: [b, c]),
            RouteStep(index: 2, instruction: "Chếch phải vào Đường 2", roadName: "Đường 2", maneuver: .slightRight, distanceMeters: 180, durationSeconds: 20, startCoordinate: c, endCoordinate: d, polyline: [c, d])
        ]
        let preserved = RouteStepMerger.mergeInsignificantSteps(stepsWithShortRealTurn)
        XCTAssertEqual(preserved.count, 3, "A 10m 90-degree real Left turn must NEVER be swallowed!")
        XCTAssertEqual(preserved[1].maneuver, .left)
    }

    func testArrivalWordingsAndSynchronizedLoopArrivalProtection() {
        let settings = NavSettings()
        // 1. Pre-arrival card MUST say "SẮP TỚI", NOT "TỚI ĐÍCH"
        let preSnap = NavigationSnapshot(
            currentStepIndex: 1,
            totalSteps: 2,
            upcomingManeuver: .arrive,
            onRoadName: "Lê Đức Thọ",
            toRoadName: "Hồ Câu Tôm",
            destinationName: "Hồ Câu Tôm",
            distanceToTurnMeters: 220,
            nextSegmentLengthMeters: nil,
            remainingRouteMeters: 220,
            remainingDurationSeconds: 25,
            speedMetersPerSecond: 9,
            lookAheadTurn: nil,
            isOffRoute: false,
            prepareThresholdMeters: 250,
            imminentThresholdMeters: 50
        )
        let preCard = BandNotificationFormatter.format(event: .prepare(preSnap), settings: settings)
        XCTAssertTrue(preCard.title.contains("SẮP TỚI"), "Got: \(preCard.title)")
        XCTAssertFalse(preCard.title.contains("ĐÃ TỚI NƠI"))

        let arrivedCard = BandNotificationFormatter.format(
            event: .arrived(destinationName: "Hồ Câu Tôm", onRoad: "Lê Đức Thọ"),
            settings: settings
        )
        XCTAssertTrue(arrivedCard.title.contains("ĐÃ TỚI NƠI"))

        // 2. Passing 14m behind destination on step 0 while 280m of road remains MUST NOT trigger early arrival!
        let p0 = Coordinate(latitude: 10.77000, longitude: 106.70000)
        let p1 = Coordinate(latitude: 10.77150, longitude: 106.70000) // ~166m North (passes 14m West of dest!)
        let p2 = Coordinate(latitude: 10.77150, longitude: 106.70013) // ~14m East
        let p3 = Coordinate(latitude: 10.77060, longitude: 106.70013) // ~100m South -> dest right across from step 0!
        let loopRoute = NavigationRoute(
            name: "Block Loop", summary: "", engineUsed: .appleMapKit,
            destinationName: "Nhà Mặt Tiền", destinationCoordinate: p3,
            distanceMeters: 280, durationSeconds: 35,
            steps: [
                RouteStep(index: 0, instruction: "Đi Bắc", roadName: "Hẻm Sau", maneuver: .depart, distanceMeters: p0.distance(to: p1), durationSeconds: 18, startCoordinate: p0, endCoordinate: p1, polyline: [p0, p1]),
                RouteStep(index: 1, instruction: "Rẽ phải", roadName: "Đường Ngang", maneuver: .right, distanceMeters: p1.distance(to: p2), durationSeconds: 3, startCoordinate: p1, endCoordinate: p2, polyline: [p1, p2]),
                RouteStep(index: 2, instruction: "Rẽ phải vào Mặt Tiền", roadName: "Mặt Tiền", maneuver: .right, distanceMeters: p2.distance(to: p3), durationSeconds: 14, startCoordinate: p2, endCoordinate: p3, polyline: [p2, p3])
            ],
            polyline: [p0, p1, p2, p3]
        )
        let engine = TurnByTurnEngine(route: loopRoute, settings: settings)
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        _ = engine.processLocation(p0, speedMetersPerSecond: 8, courseDegrees: 0, horizontalAccuracy: 5, timestamp: t0)
        // Drive right behind the destination (only ~14m crow-flies from p3, but ~214m of route remains!)
        let behindDest = engine.processLocation(
            Coordinate(latitude: 10.77060, longitude: 106.70000),
            speedMetersPerSecond: 8,
            courseDegrees: 0,
            horizontalAccuracy: 5,
            timestamp: t0.addingTimeInterval(8)
        )
        XCTAssertFalse(behindDest.events.contains { if case .arrived = $0 { return true }; return false }, "Must NOT arrive early while 200m of road remains!")
    }

    func testSimulationRepositionTunnelLossStressRouteAndJitterResilience() {
        // 1. Offline Stress-Test route & Random generators
        let stress = SampleTestRouteBuilder.buildSaigonStressRoute()
        XCTAssertEqual(stress.steps.count, 5)
        XCTAssertGreaterThan(stress.distanceMeters, 2200.0)
        XCTAssertGreaterThan(stress.steps[0].distanceMeters, 1000.0)
        XCTAssertLessThan(stress.steps[2].distanceMeters, 120.0) // tight double-turn!

        let randomOff = SampleTestRouteBuilder.buildRandomOfflineRoute()
        XCTAssertGreaterThanOrEqual(randomOff.steps.count, 4)

        let pair = SampleTestRouteBuilder.randomHCMCComplexPair()
        XCTAssertNotEqual(pair.origin.name, pair.destination.name)
        let pairDist = pair.origin.coordinate.distance(to: pair.destination.coordinate)
        XCTAssertGreaterThanOrEqual(pairDist, 1400.0)

        // 2. Rewind & Re-arm via repositionForSimulation
        let engine = TurnByTurnEngine(route: stress, settings: NavSettings())
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let poly = stress.polyline
        guard let nearTurn = PolylineDecoder.coordinate(atDistance: 1185, along: poly),
              let onStep1 = PolylineDecoder.coordinate(atDistance: 1320, along: poly),
              let beforePrepare = PolylineDecoder.coordinate(atDistance: 1090, along: poly) else {
            return XCTFail("Failed sampling stress polyline")
        }

        _ = engine.processLocation(nearTurn.coordinate, speedMetersPerSecond: 8, courseDegrees: nearTurn.bearing, horizontalAccuracy: 5, timestamp: t0)
        let s1Tick = engine.processLocation(onStep1.coordinate, speedMetersPerSecond: 8, courseDegrees: onStep1.bearing, horizontalAccuracy: 5, timestamp: t0.addingTimeInterval(15))
        XCTAssertEqual(s1Tick.snapshot.currentStepIndex, 1)

        // Rewind back to step 0 inside prepare zone (130m <= 150m threshold) -> must re-arm and re-fire .prepare WITHOUT re-firing .started!
        engine.repositionForSimulation(toStepIndex: 0, progressMeters: 1080, now: t0.addingTimeInterval(20))
        let rewindTick = engine.processLocation(beforePrepare.coordinate, speedMetersPerSecond: 8, courseDegrees: beforePrepare.bearing, horizontalAccuracy: 5, timestamp: t0.addingTimeInterval(21))
        XCTAssertEqual(rewindTick.snapshot.currentStepIndex, 0)
        XCTAssertFalse(rewindTick.events.contains { if case .started = $0 { return true }; return false })
        XCTAssertTrue(rewindTick.events.contains { if case .prepare = $0 { return true }; return false })

        // 3. Tunnel GPS Loss simulation & automatic recovery
        let tunnelEvent = engine.simulateTunnelGPSLoss(now: t0.addingTimeInterval(25))
        XCTAssertEqual(tunnelEvent, .gpsLost)

        // 4. Viterbi resilience under ±18m Saigon alley GPS jitter (accuracy = 20m -> dynamic offRoute = 52m)
        let jittered = Coordinate(
            latitude: beforePrepare.coordinate.latitude + 0.00014,
            longitude: beforePrepare.coordinate.longitude - 0.00010
        ) // ~18m lateral jitter
        let jitterTick = engine.processLocation(
            jittered,
            speedMetersPerSecond: 8,
            courseDegrees: beforePrepare.bearing + 12.0,
            horizontalAccuracy: 20.0,
            timestamp: t0.addingTimeInterval(29)
        )
        XCTAssertFalse(jitterTick.snapshot.isOffRoute, "Viterbi must absorb ±18m alley GPS jitter cleanly")
        XCTAssertNotNil(jitterTick.snapshot.snappedCoordinate)
    }

    func testPolylineSplitArrivalClockFollowingPreviewAndMapSettingsDefaults() throws {
        // 1. PolylineDecoder.split divides a 200m straight line cleanly at 100m with shared junction vertex
        let a = Coordinate(latitude: 10.7700, longitude: 106.7000)
        let b = Coordinate(latitude: 10.7718, longitude: 106.7000) // ~200m North
        let total = a.distance(to: b)
        let split = PolylineDecoder.split(polyline: [a, b], atDistance: total * 0.5)
        XCTAssertEqual(split.traveled.count, 2)
        XCTAssertEqual(split.remaining.count, 2)
        XCTAssertEqual(split.traveled.last?.latitude ?? 0, split.remaining.first?.latitude ?? 1, accuracy: 0.000001)
        XCTAssertEqual(PolylineDecoder.totalLength(split.traveled), total * 0.5, accuracy: 1.0)
        XCTAssertEqual(PolylineDecoder.totalLength(split.remaining), total * 0.5, accuracy: 1.0)

        // 2. Arrival clock formatting (24h HH:mm)
        let baseDate = ISO8601DateFormatter().date(from: "2026-12-18T01:00:00Z")! // 08:00 UTC+7
        let utcPlus7 = TimeZone(secondsFromGMT: 7 * 3600)!
        let clockStr = BandNotificationFormatter.formatArrivalClock(
            remainingSeconds: 15 * 60,
            now: baseDate,
            timeZone: utcPlus7
        )
        XCTAssertEqual(clockStr, "08:15")

        // 3. followingStepPreview is populated even when next leg is > 150m (powers Google Maps-style "Sau đó" tab)
        let stress = SampleTestRouteBuilder.buildSaigonStressRoute()
        let engine = TurnByTurnEngine(route: stress, settings: NavSettings())
        let startSnap = engine.startSnapshot()
        XCTAssertNil(startSnap.lookAheadTurn, "Next step is 340m > 150m, so amber double-turn banner should not fire")
        XCTAssertNotNil(startSnap.followingStepPreview, "Following step preview must be populated for 'Sau đó' tab")
        XCTAssertEqual(startSnap.followingStepPreview?.maneuver, .left)
        XCTAssertEqual(startSnap.followingStepPreview?.roadName, "Nguyễn Đình Chiểu")

        // 4. Backward-compatible NavSettings decoding for new v1.4.0 mapStyle & showLiveTraffic keys
        let legacyJSON = #"{"appearance":"light"}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(NavSettings.self, from: legacyJSON)
        XCTAssertEqual(decoded.mapStyle, .standard)
        XCTAssertTrue(decoded.showLiveTraffic)
    }
}
