import Foundation
import MapKit
import CoreLocation

enum DestinationSource: String, Equatable, Sendable {
    case googleMapsPin = "Chuẩn ghim Google"
    case rawCoordinate = "Tọa độ trực tiếp"
    case appleSearch = "Khớp theo tên (Apple)"
    case savedPlace = "Địa điểm quen"
    case manualMapPin = "Ghim chỉnh trên bản đồ"

    var isExactPin: Bool {
        switch self {
        case .googleMapsPin, .rawCoordinate, .savedPlace, .manualMapPin:
            return true
        case .appleSearch:
            return false
        }
    }
}

struct ResolvedDestination: Equatable, Identifiable, Sendable {
    let id = UUID()
    let name: String
    let address: String
    let coordinate: Coordinate
    let source: DestinationSource

    init(
        name: String,
        address: String,
        coordinate: Coordinate,
        source: DestinationSource = .appleSearch
    ) {
        self.name = name
        self.address = address
        self.coordinate = coordinate
        self.source = source
    }
}

enum LinkResolverError: LocalizedError {
    case emptyInput
    case notFound(String)
    case redirectFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "Chưa có địa điểm hoặc link Google Maps."
        case .notFound(let query):
            return "Không tìm thấy địa điểm \"\(query)\". Hãy thử tên cụ thể hơn hoặc chia sẻ lại từ Google Maps."
        case .redirectFailed(let reason):
            return "Không mở được link Google Maps rút gọn (\(reason)). Kiểm tra mạng 4G/5G và thử lại."
        }
    }
}

/// Captures HTTP 301/302/307/308 `Location` redirect headers without downloading 800KB of Google Maps HTML.
private final class ManualRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Stop auto-following so we can inspect `Location` on every single hop in ~150ms!
        completionHandler(nil)
    }
}

/// Resolves shortened Google Maps share links, full URLs, raw coordinates, and free-text searches.
final class LinkResolverService {
    private let redirectDelegate = ManualRedirectDelegate()
    private let manualSession: URLSession
    private let desktopSession: URLSession

    private static let desktopUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    init() {
        let manualConfig = URLSessionConfiguration.ephemeral
        manualConfig.timeoutIntervalForRequest = 10
        manualConfig.timeoutIntervalForResource = 12
        manualConfig.httpAdditionalHeaders = [
            "User-Agent": Self.desktopUA,
            "Accept-Language": "vi-VN,vi;q=0.9,en;q=0.8"
        ]
        self.manualSession = URLSession(configuration: manualConfig, delegate: redirectDelegate, delegateQueue: nil)

        let desktopConfig = URLSessionConfiguration.ephemeral
        desktopConfig.timeoutIntervalForRequest = 12
        desktopConfig.timeoutIntervalForResource = 15
        desktopConfig.httpAdditionalHeaders = [
            "User-Agent": Self.desktopUA,
            "Accept-Language": "vi-VN,vi;q=0.9,en;q=0.8"
        ]
        self.desktopSession = URLSession(configuration: desktopConfig)
    }

    /// Resolves any user input (Shortcut URL text, pasted Google Maps link, coordinates, or place query).
    func resolve(input: String, near userCoordinate: Coordinate?) async throws -> ResolvedDestination {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LinkResolverError.emptyInput }

        let initial = GoogleMapsLinkParser.parse(input: trimmed, afterRedirect: false)
        switch initial {
        case .coordinate(let coord, let label):
            let source: DestinationSource = GoogleMapsLinkParser.extractFirstURL(from: trimmed) != nil
                ? .googleMapsPin
                : .rawCoordinate
            return await enrichCoordinate(coord, preferredLabel: label, source: source)

        case .needsRedirect(let shortURL, let fallbackLabel):
            return try await resolveShortURL(shortURL, fallbackLabel: fallbackLabel, near: userCoordinate)

        case .searchQuery(let query):
            let results = try await searchPlaces(query: query, near: userCoordinate, limit: 1)
            guard let first = results.first else {
                throw LinkResolverError.notFound(query)
            }
            return first
        }
    }

    /// Live place search via Apple MKLocalSearch (free, no API key required).
    func searchPlaces(query: String, near userCoordinate: Coordinate?, limit: Int = 6) async throws -> [ResolvedDestination] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = trimmed
        if let center = userCoordinate {
            request.region = MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: center.latitude, longitude: center.longitude),
                latitudinalMeters: 30_000,
                longitudinalMeters: 30_000
            )
        }

        let search = MKLocalSearch(request: request)
        let response = try await search.start()
        return response.mapItems.prefix(limit).map { item in
            let coord = Coordinate(
                latitude: item.placemark.coordinate.latitude,
                longitude: item.placemark.coordinate.longitude
            )
            let name = item.name ?? item.placemark.name ?? trimmed
            let address = formatPlacemarkAddress(item.placemark)
            return ResolvedDestination(name: name, address: address, coordinate: coord, source: .appleSearch)
        }
    }

    /// Reverse-geocodes a user-chosen map pin into a clean `ResolvedDestination`.
    func resolveCoordinate(
        _ coord: Coordinate,
        preferredLabel: String? = nil,
        source: DestinationSource = .manualMapPin
    ) async -> ResolvedDestination {
        await enrichCoordinate(coord, preferredLabel: preferredLabel, source: source)
    }

    // MARK: - Short Link & FTID Resolution (302 Hop -> Fast /maps/preview/place -> Desktop HTML -> Search)

    private func resolveShortURL(
        _ url: URL,
        fallbackLabel: String?,
        near userCoordinate: Coordinate?
    ) async throws -> ResolvedDestination {
        var currentURL = url
        var bestQueryLabel = fallbackLabel
        var discoveredFTID = GoogleMapsLinkParser.extractFTID(from: url)

        // Phase 0: If the input URL itself already carries an `ftid` or `cid`, query lightweight preview directly (~150ms)
        if let ftid = discoveredFTID,
           let preview = await fetchPreviewPlace(ftid: ftid, near: userCoordinate) {
            return await enrichCoordinate(
                preview.coordinate,
                preferredLabel: preview.cleanName ?? bestQueryLabel,
                source: .googleMapsPin
            )
        }

        // Phase 1: Walk HTTP 301/302/307/308 redirects hop-by-hop with HEAD/no-body (~150ms, 0 KB HTML!)
        // Immediately stop as soon as ANY hop contains exact coordinates (`!3d!4d`, `@lat,lng`, `q=lat,lng`) OR `ftid`/`cid`.
        do {
            for _ in 0..<6 {
                var headReq = URLRequest(url: currentURL)
                headReq.httpMethod = "HEAD"

                let (_, resp) = try await manualSession.data(for: headReq)
                guard let http = resp as? HTTPURLResponse else { break }

                if (300...399).contains(http.statusCode),
                   let locHeader = http.value(forHTTPHeaderField: "Location"),
                   let nextURL = URL(string: locHeader, relativeTo: currentURL)?.absoluteURL {
                    currentURL = nextURL

                    if let parsed = GoogleMapsLinkParser.parseURL(currentURL, fallbackLabel: bestQueryLabel) {
                        switch parsed {
                        case .coordinate(let coord, let label):
                            return await enrichCoordinate(
                                coord,
                                preferredLabel: label ?? bestQueryLabel,
                                source: .googleMapsPin
                            )
                        case .searchQuery(let q):
                            if !q.isEmpty { bestQueryLabel = q }
                        case .needsRedirect:
                            break
                        }
                    }

                    if let hopFTID = GoogleMapsLinkParser.extractFTID(from: currentURL) {
                        discoveredFTID = hopFTID
                        if let preview = await fetchPreviewPlace(ftid: hopFTID, near: userCoordinate) {
                            return await enrichCoordinate(
                                preview.coordinate,
                                preferredLabel: preview.cleanName ?? bestQueryLabel,
                                source: .googleMapsPin
                            )
                        }
                    }
                    continue
                }
                break
            }
        } catch {
            // Fall through to GET attempt below if HEAD was rejected by a proxy/network
        }

        // Phase 2: Fetch Desktop HTML and extract exact pin coordinates or embedded `/maps/preview/place` link
        do {
            var getReq = URLRequest(url: currentURL)
            getReq.httpMethod = "GET"
            let (data, response) = try await desktopSession.data(for: getReq)
            let finalURL = response.url ?? currentURL

            // 2a. Check if GET itself redirected to a URL with coordinates or `ftid`/`cid`
            if let parsed = GoogleMapsLinkParser.parseURL(finalURL, fallbackLabel: bestQueryLabel) {
                switch parsed {
                case .coordinate(let coord, let label):
                    return await enrichCoordinate(
                        coord,
                        preferredLabel: label ?? bestQueryLabel,
                        source: .googleMapsPin
                    )
                case .searchQuery(let q):
                    if !q.isEmpty { bestQueryLabel = q }
                case .needsRedirect:
                    break
                }
            }

            if let finalFTID = GoogleMapsLinkParser.extractFTID(from: finalURL),
               finalFTID != discoveredFTID {
                discoveredFTID = finalFTID
                if let preview = await fetchPreviewPlace(ftid: finalFTID, near: userCoordinate) {
                    return await enrichCoordinate(
                        preview.coordinate,
                        preferredLabel: preview.cleanName ?? bestQueryLabel,
                        source: .googleMapsPin
                    )
                }
            }

            // 2b. Scan Desktop HTML strictly for real pins (NEVER bare IP-geolocated `staticmap?center=`)
            if let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
                let ogTitle = extractOGTitle(from: html)

                if let embeddedCoord = GoogleMapsLinkParser.extractCoordinateFromHTML(html) {
                    return await enrichCoordinate(
                        embeddedCoord,
                        preferredLabel: bestQueryLabel ?? ogTitle,
                        source: .googleMapsPin
                    )
                }

                // 2c. If HTML embeds a `/maps/preview/place?...` preload link, fetch that ~15-25 KB JSON!
                if let previewURL = GoogleMapsLinkParser.extractEmbeddedPreviewPlaceURL(from: html),
                   let preview = await fetchPreviewPlace(url: previewURL, expectedFTID: discoveredFTID) {
                    return await enrichCoordinate(
                        preview.coordinate,
                        preferredLabel: preview.cleanName ?? bestQueryLabel ?? ogTitle,
                        source: .googleMapsPin
                    )
                }

                if bestQueryLabel == nil, let ogTitle {
                    bestQueryLabel = ogTitle
                }
            }

            // Phase 3: Last resort only when Google gave no coordinates anywhere -> honest Apple Search fallback
            if let query = bestQueryLabel, !query.isEmpty {
                if let fallback = try await searchPlaceWithAddressFallback(query: query, near: userCoordinate) {
                    return fallback
                }
            }

            throw LinkResolverError.notFound(bestQueryLabel ?? url.absoluteString)
        } catch let error as LinkResolverError {
            throw error
        } catch {
            if let query = bestQueryLabel, !query.isEmpty,
               let fallback = try? await searchPlaceWithAddressFallback(query: query, near: userCoordinate) {
                return fallback
            }
            throw LinkResolverError.redirectFailed(error.localizedDescription)
        }
    }

    private func fetchPreviewPlace(ftid: String, near userCoordinate: Coordinate?) async -> (coordinate: Coordinate, cleanName: String?)? {
        guard let previewURL = GoogleMapsLinkParser.buildPreviewPlaceURL(ftid: ftid, near: userCoordinate) else {
            return nil
        }
        return await fetchPreviewPlace(url: previewURL, expectedFTID: ftid)
    }

    private func fetchPreviewPlace(url: URL, expectedFTID: String?) async -> (coordinate: Coordinate, cleanName: String?)? {
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        guard let (data, resp) = try? await desktopSession.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let payload = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return nil
        }
        return GoogleMapsLinkParser.extractPlaceFromPreviewPayload(payload, expectedFTID: expectedFTID)
    }

    private func searchPlaceWithAddressFallback(query: String, near userCoordinate: Coordinate?) async throws -> ResolvedDestination? {
        if let first = try? await searchPlaces(query: query, near: userCoordinate, limit: 1).first {
            return first
        }
        // If full "Shop Name, Street Address..." missed, retry with the street address part after the first comma
        let split = GoogleMapsLinkParser.splitCleanNameAndAddress(rawName: query, fallbackAddress: "")
        if !split.address.isEmpty, split.address != query,
           let byAddress = try? await searchPlaces(query: split.address, near: userCoordinate, limit: 1).first {
            return ResolvedDestination(
                name: split.name,
                address: byAddress.address.isEmpty ? split.address : byAddress.address,
                coordinate: byAddress.coordinate,
                source: .appleSearch
            )
        }
        return nil
    }

    private func extractOGTitle(from html: String) -> String? {
        let patterns = [
            #"<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']"#,
            #"<meta[^>]+content=["']([^"']+)["'][^>]+property=["']og:title["']"#
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                  match.numberOfRanges >= 2,
                  let r = Range(match.range(at: 1), in: html) else {
                continue
            }
            let raw = String(html[r])
                .replacingOccurrences(of: " · Google Maps", with: "")
                .replacingOccurrences(of: " - Google Maps", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty && raw.lowercased() != "google maps" {
                return raw
            }
        }
        return nil
    }

    private func enrichCoordinate(
        _ coord: Coordinate,
        preferredLabel: String?,
        source: DestinationSource
    ) async -> ResolvedDestination {
        let clLocation = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
        let geocoder = CLGeocoder()
        if let placemark = try? await geocoder.reverseGeocodeLocation(clLocation).first {
            let reverseAddress = formatCLPlacemarkAddress(placemark)
            let rawName = preferredLabel ?? placemark.name ?? reverseAddress
            let split = GoogleMapsLinkParser.splitCleanNameAndAddress(
                rawName: rawName,
                fallbackAddress: reverseAddress
            )
            return ResolvedDestination(
                name: split.name.isEmpty ? "Điểm đến đã chọn" : split.name,
                address: split.address,
                coordinate: coord,
                source: source
            )
        }
        let fallbackCoords = String(format: "%.5f, %.5f", coord.latitude, coord.longitude)
        let split = GoogleMapsLinkParser.splitCleanNameAndAddress(
            rawName: preferredLabel ?? "Điểm đến đã chọn",
            fallbackAddress: fallbackCoords
        )
        return ResolvedDestination(
            name: split.name.isEmpty ? "Điểm đến đã chọn" : split.name,
            address: split.address,
            coordinate: coord,
            source: source
        )
    }

    private func formatPlacemarkAddress(_ placemark: MKPlacemark) -> String {
        let parts = [
            placemark.subThoroughfare,
            placemark.thoroughfare,
            placemark.subLocality,
            placemark.locality
        ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return parts.isEmpty ? (placemark.title ?? "") : parts.joined(separator: ", ")
    }

    private func formatCLPlacemarkAddress(_ placemark: CLPlacemark) -> String {
        let parts = [
            placemark.subThoroughfare,
            placemark.thoroughfare,
            placemark.subLocality,
            placemark.locality
        ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return parts.isEmpty ? (placemark.name ?? "") : parts.joined(separator: ", ")
    }
}
