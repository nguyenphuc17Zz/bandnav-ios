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
}
