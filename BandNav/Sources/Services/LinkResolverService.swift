import Foundation
import MapKit
import CoreLocation

enum DestinationSource: String, Equatable, Sendable {
    case googleMapsPin = "Pin Google Maps"
    case rawCoordinate = "Tọa độ trực tiếp"
    case appleSearch = "Tìm kiếm Apple Maps"
    case savedPlace = "Địa điểm đã lưu"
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

    // MARK: - Short Link Resolution (Fast Hop-by-Hop 302 Inspection -> Full Desktop HTML -> Search)

    private func resolveShortURL(
        _ url: URL,
        fallbackLabel: String?,
        near userCoordinate: Coordinate?
    ) async throws -> ResolvedDestination {
        var currentURL = url
        var bestQueryLabel = fallbackLabel

        // Phase 1: Walk HTTP 301/302/307/308 redirects hop-by-hop with HEAD/no-body (~150ms, 0 KB HTML!)
        // Immediately stop as soon as ANY hop's Location URL contains exact coordinates (`!3d!4d`, `@lat,lng`, `q=lat,lng`).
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
                    continue
                }
                break
            }
        } catch {
            // Fall through to full GET attempt below if HEAD was rejected by a proxy/network
        }

        // Phase 2: If redirect hops didn't expose coordinates in the URL (e.g. `?q=...&ftid=0x...`),
        // fetch full Desktop HTML and extract exact pin coordinates BEFORE ever touching Apple MKLocalSearch!
        do {
            var getReq = URLRequest(url: currentURL)
            getReq.httpMethod = "GET"
            let (data, response) = try await desktopSession.data(for: getReq)
            let finalURL = response.url ?? currentURL

            // 2a. Check if GET itself redirected to a URL with coordinates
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

            // 2b. Scan FULL Desktop HTML for exact coordinates (`!3d!4d`, `APP_INITIALIZATION_STATE`, `staticmap?center=`)
            if let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
                let ogTitle = extractOGTitle(from: html)
                if let embedded = GoogleMapsLinkParser.extractCoordinateFromHTML(html) {
                    return await enrichCoordinate(
                        embedded,
                        preferredLabel: bestQueryLabel ?? ogTitle,
                        source: .googleMapsPin
                    )
                }
                if bestQueryLabel == nil, let ogTitle {
                    bestQueryLabel = ogTitle
                }
            }

            // 3. Last resort only when Google gave no coordinates anywhere: search by place name near user
            if let query = bestQueryLabel, !query.isEmpty {
                let results = try await searchPlaces(query: query, near: userCoordinate, limit: 1)
                if let first = results.first { return first }
            }

            throw LinkResolverError.notFound(bestQueryLabel ?? url.absoluteString)
        } catch let error as LinkResolverError {
            throw error
        } catch {
            if let query = bestQueryLabel, !query.isEmpty,
               let first = try? await searchPlaces(query: query, near: userCoordinate, limit: 1).first {
                return first
            }
            throw LinkResolverError.redirectFailed(error.localizedDescription)
        }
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
            let address = formatCLPlacemarkAddress(placemark)
            let name = preferredLabel ?? placemark.name ?? address
            return ResolvedDestination(name: name, address: address, coordinate: coord, source: source)
        }
        let fallbackCoords = String(format: "%.5f, %.5f", coord.latitude, coord.longitude)
        return ResolvedDestination(
            name: preferredLabel ?? "Điểm đến đã chọn",
            address: fallbackCoords,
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
