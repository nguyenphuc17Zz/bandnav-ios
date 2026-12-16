import Foundation
import MapKit
import CoreLocation

struct ResolvedDestination: Equatable, Identifiable, Sendable {
    let id = UUID()
    let name: String
    let address: String
    let coordinate: Coordinate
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

/// Resolves shortened Google Maps share links, full URLs, raw coordinates, and free-text searches.
final class LinkResolverService {
    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 12
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        ]
        self.session = URLSession(configuration: config)
    }

    /// Resolves any user input (Shortcut URL text, pasted Google Maps link, coordinates, or place query).
    func resolve(input: String, near userCoordinate: Coordinate?) async throws -> ResolvedDestination {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw LinkResolverError.emptyInput }

        let initial = GoogleMapsLinkParser.parse(input: trimmed, afterRedirect: false)
        switch initial {
        case .coordinate(let coord, let label):
            return await enrichCoordinate(coord, preferredLabel: label)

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
            return ResolvedDestination(name: name, address: address, coordinate: coord)
        }
    }

    // MARK: - Short Link Resolution

    private func resolveShortURL(
        _ url: URL,
        fallbackLabel: String?,
        near userCoordinate: Coordinate?
    ) async throws -> ResolvedDestination {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"

        do {
            let (data, response) = try await session.data(for: request)
            let finalURL = response.url ?? url

            // 1. Try parsing the redirected final URL directly
            if let parsed = GoogleMapsLinkParser.parseURL(finalURL, fallbackLabel: fallbackLabel) {
                switch parsed {
                case .coordinate(let coord, let label):
                    return await enrichCoordinate(coord, preferredLabel: label ?? fallbackLabel)
                case .searchQuery(let q):
                    let results = try? await searchPlaces(query: q, near: userCoordinate, limit: 1)
                    if let first = results?.first { return first }
                case .needsRedirect:
                    break
                }
            }

            // 2. Fallback: scan first 64KB of HTML for embedded Google Maps URL / !3d!4d pin
            let prefixData = data.prefix(65_536)
            if let html = String(data: prefixData, encoding: .utf8) ?? String(data: prefixData, encoding: .isoLatin1) {
                if let embedded = extractPinFromHTML(html) {
                    let ogTitle = extractOGTitle(from: html)
                    return await enrichCoordinate(embedded, preferredLabel: fallbackLabel ?? ogTitle)
                }
                if let ogTitle = extractOGTitle(from: html) {
                    let results = try? await searchPlaces(query: ogTitle, near: userCoordinate, limit: 1)
                    if let first = results?.first { return first }
                }
            }

            // 3. Last resort: search fallbackLabel from original shared text
            if let fallbackLabel, !fallbackLabel.isEmpty {
                let results = try await searchPlaces(query: fallbackLabel, near: userCoordinate, limit: 1)
                if let first = results.first { return first }
            }

            throw LinkResolverError.notFound(fallbackLabel ?? url.absoluteString)
        } catch let error as LinkResolverError {
            throw error
        } catch {
            // Network failed; if shared text included a readable place name, try Apple search as graceful fallback
            if let fallbackLabel, !fallbackLabel.isEmpty,
               let first = try? await searchPlaces(query: fallbackLabel, near: userCoordinate, limit: 1).first {
                return first
            }
            throw LinkResolverError.redirectFailed(error.localizedDescription)
        }
    }

    private func extractPinFromHTML(_ html: String) -> Coordinate? {
        let pattern = #"!3d(-?\d{1,2}\.\d+)!4d(-?\d{1,3}\.\d+)"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.matches(in: html, range: NSRange(html.startIndex..., in: html)).last,
           match.numberOfRanges == 3,
           let r1 = Range(match.range(at: 1), in: html),
           let r2 = Range(match.range(at: 2), in: html),
           let lat = Double(html[r1]),
           let lon = Double(html[r2]) {
            let c = Coordinate(latitude: lat, longitude: lon)
            if c.isValid { return c }
        }
        let llPattern = #"center=(-?\d{1,2}\.\d+)%2C(-?\d{1,3}\.\d+)"#
        if let regex = try? NSRegularExpression(pattern: llPattern),
           let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
           match.numberOfRanges == 3,
           let r1 = Range(match.range(at: 1), in: html),
           let r2 = Range(match.range(at: 2), in: html),
           let lat = Double(html[r1]),
           let lon = Double(html[r2]) {
            let c = Coordinate(latitude: lat, longitude: lon)
            if c.isValid { return c }
        }
        return nil
    }

    private func extractOGTitle(from html: String) -> String? {
        let pattern = #"<meta[^>]+property=["']og:title["'][^>]+content=["']([^"']+)["']"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              match.numberOfRanges >= 2,
              let r = Range(match.range(at: 1), in: html) else {
            return nil
        }
        let raw = String(html[r])
            .replacingOccurrences(of: " · Google Maps", with: "")
            .replacingOccurrences(of: " - Google Maps", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty || raw.lowercased() == "google maps" ? nil : raw
    }

    private func enrichCoordinate(_ coord: Coordinate, preferredLabel: String?) async -> ResolvedDestination {
        let clLocation = CLLocation(latitude: coord.latitude, longitude: coord.longitude)
        let geocoder = CLGeocoder()
        if let placemark = try? await geocoder.reverseGeocodeLocation(clLocation).first {
            let address = formatCLPlacemarkAddress(placemark)
            let name = preferredLabel ?? placemark.name ?? address
            return ResolvedDestination(name: name, address: address, coordinate: coord)
        }
        let fallbackCoords = String(format: "%.5f, %.5f", coord.latitude, coord.longitude)
        return ResolvedDestination(
            name: preferredLabel ?? "Điểm đến đã chọn",
            address: fallbackCoords,
            coordinate: coord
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
