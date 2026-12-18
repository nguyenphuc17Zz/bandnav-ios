import Foundation
import MapKit
import CoreLocation

struct RoutingOutcome {
    let routes: [NavigationRoute]
    let fellBackFromQuotaCap: Bool
    let fellBackFromGoogleError: String?
}

enum RoutingError: LocalizedError {
    case noRouteFound
    case googleAPIError(String)

    var errorDescription: String? {
        switch self {
        case .noRouteFound:
            return "Không tìm được tuyến đường phù hợp."
        case .googleAPIError(let msg):
            return "Google Routes API lỗi: \(msg)"
        }
    }
}

/// Dual routing engine:
/// - Default: Apple MapKit (free, zero API key, honors avoidHighways & avoidTolls on iOS 16+)
/// - Optional: Google Routes API v2 `TWO_WHEELER` (Vietnam motorbike routing, guarded by 850/month soft cap)
final class RoutingService {

    private let store: SavedPlacesStore
    private let keychain: KeychainStore
    private let session: URLSession

    init(store: SavedPlacesStore = .shared, keychain: KeychainStore = .shared) {
        self.store = store
        self.keychain = keychain
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        self.session = URLSession(configuration: config)
    }

    func computeRoutes(
        from origin: Coordinate,
        to destination: ResolvedDestination,
        settings: NavSettings
    ) async throws -> RoutingOutcome {
        let apiKey = keychain.googleAPIKey

        if settings.routingEngine == .googleRoutes && !apiKey.isEmpty {
            var quota = store.loadGoogleQuota()
            if !quota.canUseGoogle(softCap: settings.googleMonthlySoftCap) {
                let appleRoutes = try await computeAppleRoutes(from: origin, to: destination, settings: settings)
                return RoutingOutcome(routes: appleRoutes, fellBackFromQuotaCap: true, fellBackFromGoogleError: nil)
            }

            do {
                let googleRoutes = try await computeGoogleTwoWheelerRoutes(
                    from: origin,
                    to: destination,
                    settings: settings,
                    apiKey: apiKey
                )
                quota.recordCall()
                store.saveGoogleQuota(quota)
                return RoutingOutcome(routes: googleRoutes, fellBackFromQuotaCap: false, fellBackFromGoogleError: nil)
            } catch {
                // Graceful fallback to Apple MapKit so the rider is never stranded on the road
                let appleRoutes = try await computeAppleRoutes(from: origin, to: destination, settings: settings)
                return RoutingOutcome(
                    routes: appleRoutes,
                    fellBackFromQuotaCap: false,
                    fellBackFromGoogleError: error.localizedDescription
                )
            }
        }

        let appleRoutes = try await computeAppleRoutes(from: origin, to: destination, settings: settings)
        return RoutingOutcome(routes: appleRoutes, fellBackFromQuotaCap: false, fellBackFromGoogleError: nil)
    }

    /// Computes a free Apple MapKit route directly without ever touching Google Routes API quota
    /// (used for Random Sofa Test routes around the user or across HCMC landmarks).
    func computeFreeAppleRoute(
        from origin: Coordinate,
        to destination: ResolvedDestination,
        settings: NavSettings
    ) async throws -> NavigationRoute {
        let routes = try await computeAppleRoutes(from: origin, to: destination, settings: settings)
        guard let first = routes.first else { throw RoutingError.noRouteFound }
        return first
    }

    // MARK: - Apple MapKit Engine

    private func computeAppleRoutes(
        from origin: Coordinate,
        to destination: ResolvedDestination,
        settings: NavSettings
    ) async throws -> [NavigationRoute] {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: origin.latitude, longitude: origin.longitude)))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: destination.coordinate.latitude, longitude: destination.coordinate.longitude)))
        request.transportType = .automobile
        request.requestsAlternateRoutes = true
        request.highwayPreference = settings.avoidHighways ? .avoid : .any
        request.tollPreference = settings.avoidTolls ? .avoid : .any

        let directions = MKDirections(request: request)
        let response = try await directions.calculate()
        let mkRoutes = Array(response.routes.prefix(3))
        guard !mkRoutes.isEmpty else { throw RoutingError.noRouteFound }

        return mkRoutes.enumerated().map { routeIndex, mkRoute in
            convertAppleRoute(
                mkRoute,
                routeIndex: routeIndex,
                destination: destination,
                settings: settings
            )
        }
    }

    private func convertAppleRoute(
        _ mkRoute: MKRoute,
        routeIndex: Int,
        destination: ResolvedDestination,
        settings: NavSettings
    ) -> NavigationRoute {
        let rawSteps = mkRoute.steps
        var steps: [RouteStep] = []
        var prevEndBearing: Double?

        // Drop ONLY the notorious 0m departure stub at index 0 and trailing 0m arrival stub at the very end.
        // NEVER drop short steps in the middle of the route, or turn instructions can go missing!
        let droppedFirstRoadName: String? = {
            if let first = rawSteps.first, first.distance < 5.0 {
                return RoadNameExtractor.extract(from: first.instructions)
            }
            return nil
        }()

        var filteredSteps: [MKRoute.Step] = []
        filteredSteps.reserveCapacity(rawSteps.count)
        for (rawIdx, step) in rawSteps.enumerated() {
            let isFirstStub = (rawIdx == 0 && step.distance < 5.0 && rawSteps.count > 1)
            let isLastStub = (rawIdx == rawSteps.count - 1 && step.distance < 5.0 && rawSteps.count > 1)
            if isFirstStub || isLastStub {
                continue
            }
            filteredSteps.append(step)
        }
        if filteredSteps.isEmpty {
            filteredSteps = rawSteps
        }

        for (i, mkStep) in filteredSteps.enumerated() {
            let pts = extractCoordinates(from: mkStep.polyline)
            guard let first = pts.first, let last = pts.last else { continue }

            let startBearing = PolylineBearingHelper.initialBearing(of: pts, windowMeters: 18.0)
            let turnDelta: Double?
            if let prevB = prevEndBearing, let curB = startBearing {
                turnDelta = Coordinate.turnDelta(from: prevB, to: curB)
            } else {
                turnDelta = nil
            }

            let maneuver: ManeuverType
            if i == 0 {
                maneuver = .depart
            } else {
                maneuver = ManeuverType.resolveWithGeometry(
                    instruction: mkStep.instructions,
                    turnDeltaDegrees: turnDelta
                ).maneuver
            }

            let durationRatio = mkRoute.distance > 0 ? (mkStep.distance / mkRoute.distance) : 0
            let stepDuration = max(5.0, mkRoute.expectedTravelTime * durationRatio)
            let stepInstruction = mkStep.instructions.isEmpty
                ? (i == 0 ? "Bắt đầu hành trình" : BandNotificationFormatter.actionTitleCase(for: maneuver))
                : mkStep.instructions
            let extractedRoad = RoadNameExtractor.extract(from: stepInstruction)
                ?? (i == 0 ? droppedFirstRoadName : nil)

            steps.append(RouteStep(
                index: steps.count,
                instruction: stepInstruction,
                roadName: extractedRoad,
                maneuver: maneuver,
                distanceMeters: mkStep.distance,
                durationSeconds: stepDuration,
                startCoordinate: first,
                endCoordinate: last,
                polyline: pts
            ))

            if let endB = PolylineBearingHelper.finalBearing(of: pts, windowMeters: 18.0) {
                prevEndBearing = endB
            }
        }

        let cleanedSteps = RouteStepMerger.mergeInsignificantSteps(steps)
        let fullPolyline = extractCoordinates(from: mkRoute.polyline)
        let summaryRoads = cleanedSteps.compactMap(\.roadName)
        let uniqueSummary = Array(NSOrderedSet(array: summaryRoads).compactMap { $0 as? String }.prefix(3)).joined(separator: " → ")
        let label = routeIndex == 0 ? "Nhanh nhất" : "Tuyến thay thế \(routeIndex + 1)"

        return NavigationRoute(
            name: label,
            summary: uniqueSummary.isEmpty ? (mkRoute.name.isEmpty ? "Apple MapKit" : mkRoute.name) : uniqueSummary,
            engineUsed: .appleMapKit,
            destinationName: destination.name,
            destinationAddress: destination.address,
            destinationCoordinate: destination.coordinate,
            distanceMeters: mkRoute.distance,
            durationSeconds: mkRoute.expectedTravelTime,
            steps: cleanedSteps,
            polyline: fullPolyline,
            avoidedHighways: settings.avoidHighways,
            avoidedTolls: settings.avoidTolls,
            avoidedFerries: settings.avoidFerries
        )
    }

    private func extractCoordinates(from polyline: MKPolyline) -> [Coordinate] {
        let count = polyline.pointCount
        guard count > 0 else { return [] }
        let points = polyline.points()
        var coords: [Coordinate] = []
        coords.reserveCapacity(count)
        for i in 0..<count {
            let c = points[i].coordinate
            coords.append(Coordinate(latitude: c.latitude, longitude: c.longitude))
        }
        return coords
    }

    // MARK: - Google Routes API v2 (TWO_WHEELER)

    private func computeGoogleTwoWheelerRoutes(
        from origin: Coordinate,
        to destination: ResolvedDestination,
        settings: NavSettings,
        apiKey: String
    ) async throws -> [NavigationRoute] {
        guard let url = URL(string: "https://routes.googleapis.com/directions/v2:computeRoutes") else {
            throw RoutingError.googleAPIError("URL không hợp lệ")
        }

        let payload: [String: Any] = [
            "origin": [
                "location": [
                    "latLng": [
                        "latitude": origin.latitude,
                        "longitude": origin.longitude
                    ]
                ]
            ],
            "destination": [
                "location": [
                    "latLng": [
                        "latitude": destination.coordinate.latitude,
                        "longitude": destination.coordinate.longitude
                    ]
                ]
            ],
            "travelMode": "TWO_WHEELER",
            "routingPreference": "TRAFFIC_AWARE",
            "computeAlternativeRoutes": true,
            "routeModifiers": [
                "avoidTolls": settings.avoidTolls,
                "avoidHighways": settings.avoidHighways,
                "avoidFerries": settings.avoidFerries
            ],
            "languageCode": "vi",
            "units": "METRIC"
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "X-Goog-Api-Key")
        request.setValue(
            "routes.duration,routes.distanceMeters,routes.description,routes.polyline.encodedPolyline,routes.legs.steps.distanceMeters,routes.legs.steps.staticDuration,routes.legs.steps.polyline.encodedPolyline,routes.legs.steps.startLocation,routes.legs.steps.endLocation,routes.legs.steps.navigationInstruction",
            forHTTPHeaderField: "X-Goog-FieldMask"
        )
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw RoutingError.googleAPIError("Không nhận được phản hồi HTTP")
        }
        guard (200...299).contains(http.statusCode) else {
            let errText = String(data: data.prefix(300), encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw RoutingError.googleAPIError("HTTP \(http.statusCode): \(errText)")
        }

        let decoded = try JSONDecoder().decode(GoogleRoutesResponse.self, from: data)
        guard let apiRoutes = decoded.routes, !apiRoutes.isEmpty else {
            throw RoutingError.noRouteFound
        }

        return apiRoutes.prefix(3).enumerated().map { idx, gRoute in
            let fullPoly = PolylineDecoder.decode(gRoute.polyline?.encodedPolyline ?? "")
            let totalDist = Double(gRoute.distanceMeters ?? 0)
            let totalDur = parseGoogleDuration(gRoute.duration)

            var steps: [RouteStep] = []
            if let gSteps = gRoute.legs?.first?.steps {
                for (sIdx, gStep) in gSteps.enumerated() {
                    let instruction = gStep.navigationInstruction?.instructions ?? ""
                    let maneuver = ManeuverType.fromGoogle(
                        maneuver: gStep.navigationInstruction?.maneuver,
                        instruction: instruction
                    )
                    let startCoord = gStep.startLocation?.latLng.map { Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
                    let endCoord = gStep.endLocation?.latLng.map { Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
                    let stepPoly = PolylineDecoder.decode(gStep.polyline?.encodedPolyline ?? "")
                    let sCoord = startCoord ?? stepPoly.first ?? origin
                    let eCoord = endCoord ?? stepPoly.last ?? destination.coordinate

                    steps.append(RouteStep(
                        index: sIdx,
                        instruction: instruction.isEmpty ? BandNotificationFormatter.actionTitleCase(for: maneuver) : instruction,
                        roadName: RoadNameExtractor.extract(from: instruction),
                        maneuver: maneuver,
                        distanceMeters: Double(gStep.distanceMeters ?? 0),
                        durationSeconds: parseGoogleDuration(gStep.staticDuration),
                        startCoordinate: sCoord,
                        endCoordinate: eCoord,
                        polyline: stepPoly.count >= 2 ? stepPoly : [sCoord, eCoord]
                    ))
                }
            }

            let summaryRoads = steps.compactMap(\.roadName)
            let uniqueSummary = Array(NSOrderedSet(array: summaryRoads).compactMap { $0 as? String }.prefix(3)).joined(separator: " → ")
            let desc = (gRoute.description?.isEmpty == false) ? gRoute.description! : uniqueSummary

            return NavigationRoute(
                name: idx == 0 ? "Nhanh nhất · Xe máy" : "Xe máy · Tuyến \(idx + 1)",
                summary: desc.isEmpty ? "Google Xe máy" : desc,
                engineUsed: .googleRoutes,
                destinationName: destination.name,
                destinationAddress: destination.address,
                destinationCoordinate: destination.coordinate,
                distanceMeters: totalDist,
                durationSeconds: totalDur,
                steps: steps,
                polyline: fullPoly.count >= 2 ? fullPoly : steps.flatMap(\.polyline),
                avoidedHighways: settings.avoidHighways,
                avoidedTolls: settings.avoidTolls,
                avoidedFerries: settings.avoidFerries
            )
        }
    }

    private func parseGoogleDuration(_ raw: String?) -> Double {
        guard let raw else { return 0 }
        let cleaned = raw.replacingOccurrences(of: "s", with: "")
        return Double(cleaned) ?? 0
    }
}

// MARK: - Google Routes v2 DTOs

private struct GoogleRoutesResponse: Decodable {
    let routes: [GoogleRouteDTO]?
}

private struct GoogleRouteDTO: Decodable {
    let distanceMeters: Int?
    let duration: String?
    let description: String?
    let polyline: GooglePolylineDTO?
    let legs: [GoogleLegDTO]?
}

private struct GoogleLegDTO: Decodable {
    let steps: [GoogleStepDTO]?
}

private struct GoogleStepDTO: Decodable {
    let distanceMeters: Int?
    let staticDuration: String?
    let polyline: GooglePolylineDTO?
    let startLocation: GoogleLocationDTO?
    let endLocation: GoogleLocationDTO?
    let navigationInstruction: GoogleNavInstructionDTO?
}

private struct GooglePolylineDTO: Decodable {
    let encodedPolyline: String?
}

private struct GoogleLocationDTO: Decodable {
    let latLng: GoogleLatLngDTO?
}

private struct GoogleLatLngDTO: Decodable {
    let latitude: Double
    let longitude: Double
}

private struct GoogleNavInstructionDTO: Decodable {
    let maneuver: String?
    let instructions: String?
}
