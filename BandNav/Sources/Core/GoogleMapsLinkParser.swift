import Foundation

/// Result of parsing a Google Maps URL, shared multi-line text, or raw coordinates.
public enum ParsedMapTarget: Equatable, Sendable {
    case coordinate(Coordinate, label: String?)
    case needsRedirect(URL, fallbackLabel: String?)
    case searchQuery(String)
}

public enum GoogleMapsLinkParser {

    /// Removes invisible zero-width characters & smart quotes often injected by Zalo/Messenger/Facebook.
    public static func sanitizePastedText(_ raw: String) -> String {
        let invisibleScalars: Set<UnicodeScalar> = [
            "\u{200B}", "\u{200C}", "\u{200D}", "\u{FEFF}", "\u{200E}", "\u{200F}", "\u{2060}"
        ]
        let filtered = String(raw.unicodeScalars.filter { !invisibleScalars.contains($0) })
        return filtered.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True if URL belongs to a known map provider (Google Maps / Apple Maps).
    public static func isMapProviderURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host.contains("maps.app.goo.gl") ||
            host.contains("maps.google.") ||
            host.contains("maps.apple.com") ||
            host == "g.co" ||
            (host.contains("goo.gl") && url.path.lowercased().hasPrefix("/maps")) ||
            ((host.contains("google.com") || host.contains("google.com.vn")) && url.path.lowercased().contains("/maps"))
    }

    /// Extract the best HTTP/HTTPS URL embedded inside arbitrary shared/pasted text (prioritizing map URLs in noisy Zalo/Messenger chats).
    public static func extractFirstURL(from input: String) -> URL? {
        let cleaned = sanitizePastedText(input)
        let pattern = #"https?://[^\s<>"]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(cleaned.startIndex..., in: cleaned)
        let matches = regex.matches(in: cleaned, options: [], range: range)
        var firstAnyURL: URL?
        for match in matches {
            guard let matchRange = Range(match.range, in: cleaned) else { continue }
            let raw = String(cleaned[matchRange]).trimmingCharacters(in: CharacterSet(charactersIn: ".,);]\"'"))
            guard let url = URL(string: raw) else { continue }
            if isMapProviderURL(url) {
                return url
            }
            if firstAnyURL == nil {
                firstAnyURL = url
            }
        }
        return firstAnyURL
    }

    /// True if text looks like a Google/Apple Maps link or raw/inline `lat, lng` coordinates.
    public static func looksLikeMapLinkOrCoords(_ input: String) -> Bool {
        let trimmed = sanitizePastedText(input)
        guard !trimmed.isEmpty, trimmed.count < 1600 else { return false }
        if parseRawCoordinates(trimmed) != nil { return true }
        if extractHighPrecisionInlineCoordinate(from: trimmed) != nil { return true }
        if let url = extractFirstURL(from: trimmed) {
            return isMapProviderURL(url)
        }
        return false
    }

    /// Parse raw shared text or a resolved URL into coordinates, redirect request, or search query.
    public static func parse(input: String, afterRedirect: Bool = false) -> ParsedMapTarget {
        let trimmed = sanitizePastedText(input)
        guard !trimmed.isEmpty else { return .searchQuery("") }

        // 1. Direct "lat, lng" input
        if let direct = parseRawCoordinates(trimmed) {
            return .coordinate(direct, label: nil)
        }

        let fallbackLabel = extractFallbackLabel(from: trimmed)

        // 2. Embedded URL (prioritizes Google/Apple Maps links even inside noisy Zalo chat copies)
        if let url = extractFirstURL(from: trimmed) {
            if !afterRedirect && isShortRedirectURL(url) {
                return .needsRedirect(url, fallbackLabel: fallbackLabel)
            }
            if let parsedFromURL = parseURL(url, fallbackLabel: fallbackLabel) {
                if case .coordinate = parsedFromURL {
                    return parsedFromURL
                }
                if !afterRedirect && extractFTID(from: url) != nil {
                    return .needsRedirect(url, fallbackLabel: fallbackLabel)
                }
                return parsedFromURL
            }
            if !afterRedirect && extractFTID(from: url) != nil {
                return .needsRedirect(url, fallbackLabel: fallbackLabel)
            }
            if let label = fallbackLabel, !label.isEmpty {
                return .searchQuery(label)
            }
            return .searchQuery(trimmed)
        }

        // 3. Inline high-precision coordinates inside copied chat text (e.g. "Quán ở 10.8558, 106.6582")
        if let inlineCoord = extractHighPrecisionInlineCoordinate(from: trimmed) {
            return .coordinate(inlineCoord, label: fallbackLabel)
        }

        // 4. Plain search query (place name or address)
        return .searchQuery(trimmed)
    }

    /// Parse a full (post-redirect) Google Maps or Apple Maps URL.
    public static func parseURL(_ url: URL, fallbackLabel: String? = nil) -> ParsedMapTarget? {
        let full = url.absoluteString
        let placeLabel = extractPlaceName(from: url) ?? fallbackLabel

        // Priority 1: !3d<lat>!4d<lng> (true pin coordinate — takes precedence over @viewport)
        if let pinCoord = extractDataPinCoordinate(from: full) {
            return .coordinate(pinCoord, label: placeLabel)
        }

        // Priority 2: Explicit query parameters (q, query, destination, daddr, ll, center)
        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let items = components.queryItems {
            let coordKeys = ["q", "query", "destination", "daddr", "ll", "center"]
            for key in coordKeys {
                if let val = items.first(where: { $0.name.lowercased() == key })?.value {
                    if let coord = parseRawCoordinates(val) {
                        let explicitName = items.first(where: { $0.name.lowercased() == "name" })?.value ?? placeLabel
                        return .coordinate(coord, label: explicitName)
                    }
                    // Handles "loc:10.7725,106.6980" or "10.7725,106.6980 (Ben Thanh)"
                    if let coord = extractInlineCoordinate(from: val) {
                        return .coordinate(coord, label: placeLabel ?? extractLabelFromCoordQuery(val))
                    }
                }
            }
        }

        // Priority 3: /@<lat>,<lng> (viewport center fallback)
        if let atCoord = extractAtCoordinate(from: full) {
            return .coordinate(atCoord, label: placeLabel)
        }

        // Priority 4: Search query inside URL (`q=` or `/maps/place/<name>`)
        if let label = placeLabel, !label.isEmpty {
            return .searchQuery(label)
        }
        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let q = components.queryItems?.first(where: { ["q", "query", "destination"].contains($0.name.lowercased()) })?.value,
           !q.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .searchQuery(q.replacingOccurrences(of: "+", with: " "))
        }

        return nil
    }

    // MARK: - Helpers

    public static func isShortRedirectURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        if host == "maps.app.goo.gl" || host == "g.co" { return true }
        if host == "goo.gl" && url.path.lowercased().hasPrefix("/maps") { return true }
        return false
    }

    public static func parseRawCoordinates(_ text: String) -> Coordinate? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^\s*(-?\d{1,2}(?:\.\d+)?)\s*,\s*(-?\d{1,3}(?:\.\d+)?)\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)),
              match.numberOfRanges == 3,
              let r1 = Range(match.range(at: 1), in: cleaned),
              let r2 = Range(match.range(at: 2), in: cleaned),
              let lat = Double(cleaned[r1]),
              let lon = Double(cleaned[r2]) else {
            return nil
        }
        let coord = Coordinate(latitude: lat, longitude: lon)
        return coord.isValid ? coord : nil
    }

    private static func extractDataPinCoordinate(from urlString: String) -> Coordinate? {
        // Matches !3d10.7725!4d106.6980 (may appear multiple times; last one is destination pin)
        let decoded = urlString.removingPercentEncoding ?? urlString
        let pattern = #"!3d(-?\d{1,2}\.\d+)!4d(-?\d{1,3}\.\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let matches = regex.matches(in: decoded, range: NSRange(decoded.startIndex..., in: decoded))
        for match in matches.reversed() {
            guard match.numberOfRanges == 3,
                  let r1 = Range(match.range(at: 1), in: decoded),
                  let r2 = Range(match.range(at: 2), in: decoded),
                  let lat = Double(decoded[r1]),
                  let lon = Double(decoded[r2]) else { continue }
            let c = Coordinate(latitude: lat, longitude: lon)
            if c.isValid { return c }
        }
        return nil
    }

    private static func extractAtCoordinate(from urlString: String) -> Coordinate? {
        let pattern = #"@(-?\d{1,2}\.\d+),(-?\d{1,3}\.\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: urlString, range: NSRange(urlString.startIndex..., in: urlString)),
              match.numberOfRanges == 3,
              let r1 = Range(match.range(at: 1), in: urlString),
              let r2 = Range(match.range(at: 2), in: urlString),
              let lat = Double(urlString[r1]),
              let lon = Double(urlString[r2]) else {
            return nil
        }
        let c = Coordinate(latitude: lat, longitude: lon)
        return c.isValid ? c : nil
    }

    private static func extractInlineCoordinate(from text: String) -> Coordinate? {
        let pattern = #"(-?\d{1,2}\.\d+)\s*,\s*(-?\d{1,3}\.\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges == 3,
              let r1 = Range(match.range(at: 1), in: text),
              let r2 = Range(match.range(at: 2), in: text),
              let lat = Double(text[r1]),
              let lon = Double(text[r2]) else {
            return nil
        }
        let c = Coordinate(latitude: lat, longitude: lon)
        return c.isValid ? c : nil
    }

    private static func extractLabelFromCoordQuery(_ val: String) -> String? {
        if let start = val.firstIndex(of: "("), let end = val.lastIndex(of: ")"), start < end {
            let inner = String(val[val.index(after: start)..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            return inner.isEmpty ? nil : inner
        }
        return nil
    }

    /// Extract Google Maps feature ID (`ftid=0x...:0x...`), `cid=<decimal>` (converted to `0x0:0x<hex>`), or `!1s0x...:0x...`.
    public static func extractFTID(from url: URL) -> String? {
        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let items = components.queryItems {
            if let ftid = items.first(where: { $0.name.lowercased() == "ftid" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               isValidFTID(ftid) {
                return ftid
            }
            if let cidStr = items.first(where: { $0.name.lowercased() == "cid" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               let cidVal = UInt64(cidStr), cidVal > 0 {
                return String(format: "0x0:0x%llx", cidVal)
            }
        }

        let decoded = url.absoluteString.removingPercentEncoding ?? url.absoluteString
        let pattern = #"!1s(0x[0-9a-fA-F]+:0x[0-9a-fA-F]+)"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: decoded, range: NSRange(decoded.startIndex..., in: decoded)),
           match.numberOfRanges == 2,
           let r = Range(match.range(at: 1), in: decoded) {
            return String(decoded[r])
        }
        return nil
    }

    private static func isValidFTID(_ value: String) -> Bool {
        let pattern = #"^0x[0-9a-fA-F]+:0x[0-9a-fA-F]+$"#
        return (try? NSRegularExpression(pattern: pattern))?
            .firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
    }

    /// Build Google Maps lightweight preview endpoint (~15 KB JSON) for an exact `ftid` lookup.
    public static func buildPreviewPlaceURL(ftid: String, near: Coordinate? = nil) -> URL? {
        guard isValidFTID(ftid) else { return nil }
        let lat = near?.latitude ?? 10.85
        let lon = near?.longitude ?? 106.66
        let posix = Locale(identifier: "en_US_POSIX")
        let lonStr = String(format: "%.5f", locale: posix, lon)
        let latStr = String(format: "%.5f", locale: posix, lat)
        let urlString = "https://www.google.com/maps/preview/place?authuser=0&hl=vi&gl=vn&pb=!1m17!1s\(ftid)!3m12!1m3!1d3000!2d\(lonStr)!3d\(latStr)!2m3!1f0!2f0!3f0!3m2!1i1024!2i768!4f13.1!4m2!3d0!4d0"
        return URL(string: urlString)
    }

    /// Extract exact pin coordinate and clean canonical place title from Google's `/maps/preview/place` JSON payload.
    public static func extractPlaceFromPreviewPayload(
        _ payload: String,
        expectedFTID: String? = nil
    ) -> (coordinate: Coordinate, cleanName: String?)? {
        // 1. Exact paired tuple: [null,null,10.8558125,106.6581875],"0x...:0x...","Hồ Câu Tôm 3 Anh"
        let pairedPattern = #"\[null,null,(-?\d{1,2}\.\d{4,}),(-?\d{1,3}\.\d{4,})\],"(0x[0-9a-fA-F]+:0x[0-9a-fA-F]+)","([^"\\]{1,120})""#
        if let regex = try? NSRegularExpression(pattern: pairedPattern) {
            let matches = regex.matches(in: payload, range: NSRange(payload.startIndex..., in: payload))
            let expectedSuffix = expectedFTID?.split(separator: ":").last.map { String($0).lowercased() }

            var firstValid: (Coordinate, String?)?
            for match in matches {
                guard match.numberOfRanges == 5,
                      let rLat = Range(match.range(at: 1), in: payload),
                      let rLon = Range(match.range(at: 2), in: payload),
                      let rID = Range(match.range(at: 3), in: payload),
                      let rName = Range(match.range(at: 4), in: payload),
                      let lat = Double(payload[rLat]),
                      let lon = Double(payload[rLon]) else { continue }
                let coord = Coordinate(latitude: lat, longitude: lon)
                guard coord.isValid else { continue }

                let foundID = String(payload[rID]).lowercased()
                let rawTitle = String(payload[rName]).trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanTitle = (!rawTitle.isEmpty && !rawTitle.lowercased().hasPrefix("0x")) ? rawTitle : nil

                if let suffix = expectedSuffix, foundID.hasSuffix(":\(suffix)") {
                    return (coord, cleanTitle)
                }
                if firstValid == nil {
                    firstValid = (coord, cleanTitle)
                }
            }
            if let firstValid {
                return firstValid
            }
        }

        // 2. Fallback: first [null,null,lat,lng] tuple in the preview payload
        if let coord = extractNullNullCoordinate(from: payload) {
            return (coord, nil)
        }
        return nil
    }

    /// Extract embedded `/maps/preview/place?...` URL from Google Maps HTML (present when URL uses `?q=...&ftid=...`).
    public static func extractEmbeddedPreviewPlaceURL(from html: String) -> URL? {
        let pattern = #"(/maps/preview/place\?[^"'\s<>]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              match.numberOfRanges == 2,
              let r = Range(match.range(at: 1), in: html) else {
            return nil
        }
        let unescaped = String(html[r])
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "\\u0026", with: "&")
        return URL(string: "https://www.google.com" + unescaped)
    }

    /// Extract exact pin coordinates from full Google Maps HTML (STRICT: never trusts bare IP-geolocated `staticmap?center=`).
    public static func extractCoordinateFromHTML(_ html: String) -> Coordinate? {
        // 1. Exact data pin !3d<lat>!4d<lng>
        if let pin = extractDataPinCoordinate(from: html) {
            return pin
        }

        // 2. Google APP_INITIALIZATION_STATE tuple: [null,null,10.8558125,106.6581875]
        if let coord = extractNullNullCoordinate(from: html) {
            return coord
        }

        // 3. ONLY accept staticmap if explicit `markers=` pin coordinates exist (NEVER bare `center=`, which is IP district center!)
        let markerPattern = #"staticmap\?[^"'\s<>]*markers=[^"'\s<>]*(?:%7C|\|)(-?\d{1,2}\.\d{4,})(?:%2C|,)(-?\d{1,3}\.\d{4,})"#
        if let regex = try? NSRegularExpression(pattern: markerPattern, options: [.caseInsensitive]),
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

    private static func extractNullNullCoordinate(from text: String) -> Coordinate? {
        let pattern = #"\[null,null,(-?\d{1,2}\.\d{4,}),(-?\d{1,3}\.\d{4,})\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges == 3,
              let r1 = Range(match.range(at: 1), in: text),
              let r2 = Range(match.range(at: 2), in: text),
              let lat = Double(text[r1]),
              let lon = Double(text[r2]) else {
            return nil
        }
        let c = Coordinate(latitude: lat, longitude: lon)
        return c.isValid ? c : nil
    }

    /// Cleanly separates a long Google Maps `?q=` string ("Hồ Câu Tôm 3 Anh, 1264/47 Đ. Lê Đức Thọ, P, An Hội Đông")
    /// into a crisp 1-line title ("Hồ Câu Tôm 3 Anh") and clean Vietnamese address subtitle.
    public static func splitCleanNameAndAddress(rawName: String, fallbackAddress: String) -> (name: String, address: String) {
        let trimmedName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAddr = fallbackAddress.trimmingCharacters(in: .whitespacesAndNewlines)

        guard trimmedName.contains(","), trimmedName.count > 26 else {
            return (trimmedName, trimmedAddr)
        }

        let parts = trimmedName
            .split(separator: ",", maxSplits: 1, omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        guard parts.count == 2 else {
            return (trimmedName, trimmedAddr)
        }

        let head = parts[0]
        let tail = parts[1]
            .replacingOccurrences(of: ", P, ", with: ", P. ")
            .replacingOccurrences(of: ", Q, ", with: ", Q. ")

        // Don't split if head is just a bare house number (e.g., "50, Hẻm 502...")
        let isBareNumber = head.allSatisfy { $0.isNumber || $0 == "/" || $0 == "-" } && head.count <= 6
        if head.count < 2 || isBareNumber {
            return (trimmedName, trimmedAddr)
        }

        let chosenAddress = trimmedAddr.isEmpty ? tail : trimmedAddr
        return (head, chosenAddress)
    }

    private static func extractPlaceName(from url: URL) -> String? {
        // Parse from raw absoluteString BEFORE percent-decoding so `%2F` (e.g. "1264%2F47%2F5C") isn't split as a path slash!
        let raw = url.absoluteString
        guard let placeRange = raw.range(of: "/place/") else { return nil }
        let after = raw[placeRange.upperBound...]
        let rawSegment = after.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
        let cleanedSegment = rawSegment.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawSegment
        let decoded = cleanedSegment
            .replacingOccurrences(of: "+", with: " ")
            .removingPercentEncoding ?? cleanedSegment
        let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || parseRawCoordinates(trimmed) != nil { return nil }
        return trimmed
    }

    private static func extractHighPrecisionInlineCoordinate(from text: String) -> Coordinate? {
        // Requires at least 3 decimal digits on both lat & lon so normal street numbers/prices aren't misread as GPS!
        let pattern = #"(?<![\d.])(-?\d{1,2}\.\d{3,})\s*,\s*(-?\d{1,3}\.\d{3,})(?![\d.])"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges == 3,
              let r1 = Range(match.range(at: 1), in: text),
              let r2 = Range(match.range(at: 2), in: text),
              let lat = Double(text[r1]),
              let lon = Double(text[r2]) else {
            return nil
        }
        let c = Coordinate(latitude: lat, longitude: lon)
        return c.isValid ? c : nil
    }

    private static func extractFallbackLabel(from text: String) -> String? {
        let strippedURLs: String
        if let regex = try? NSRegularExpression(pattern: #"https?://[^\s<>"]+"#, options: [.caseInsensitive]) {
            strippedURLs = regex.stringByReplacingMatches(
                in: text,
                range: NSRange(text.startIndex..., in: text),
                withTemplate: ""
            )
        } else {
            strippedURLs = text
        }

        let lines = strippedURLs
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ":-•–—"))) }
            .filter { !$0.isEmpty && parseRawCoordinates($0) == nil }
        return lines.first
    }
}
