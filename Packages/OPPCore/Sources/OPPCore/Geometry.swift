import Foundation

/// Local geometric matching. This does not infer a road network: a nearby road
/// absent from the source data cannot be distinguished reliably by geometry.
struct RouteGeometry: Sendable {
    struct Point: Sendable {
        let x: Double
        let y: Double
        static func -(lhs: Self, rhs: Self) -> Self { .init(x: lhs.x - rhs.x, y: lhs.y - rhs.y) }
        var magnitude: Double { hypot(x, y) }
        func dot(_ other: Self) -> Double { x * other.x + y * other.y }
    }

    struct Segment: Sendable {
        let start: Point
        let vector: Point
        let length: Double
        let offset: Double
    }

    struct Projection: Sendable {
        let progress: Double
        let lateralDistance: Double
    }

    struct Match: Sendable {
        let projection: Projection
        let isAmbiguous: Bool
    }

    let origin: Coordinate
    let longitudeScale: Double
    let segments: [Segment]
    let length: Double
    private static let metersPerRadian = 6_371_000.0
    private static let radiansPerDegree = Double.pi / 180

    init?(path: [Coordinate]) {
        guard path.count >= 2, path.allSatisfy(\.isValid) else { return nil }
        let origin = path[0]
        let longitudeScale = Self.metersPerRadian * Self.radiansPerDegree * cos(origin.latitude * Self.radiansPerDegree)
        let points = path.map {
            Point(x: ($0.longitude - origin.longitude) * longitudeScale,
                  y: ($0.latitude - origin.latitude) * Self.metersPerRadian * Self.radiansPerDegree)
        }
        var offset = 0.0
        var segments: [Segment] = []
        for index in 1..<points.count {
            let vector = points[index] - points[index - 1]
            let length = vector.magnitude
            guard length.isFinite, length > 0 else { return nil }
            segments.append(Segment(start: points[index - 1], vector: vector, length: length, offset: offset))
            offset += length
        }
        self.origin = origin
        self.longitudeScale = longitudeScale
        self.segments = segments
        self.length = offset
    }

    func point(_ coordinate: Coordinate) -> Point {
        Point(x: (coordinate.longitude - origin.longitude) * longitudeScale,
              y: (coordinate.latitude - origin.latitude) * Self.metersPerRadian * Self.radiansPerDegree)
    }

    func match(_ coordinate: Coordinate, accuracy: Double) -> Match {
        let point = point(coordinate)
        var best = Projection(progress: 0, lateralDistance: .infinity)
        var candidates: [Projection] = []
        for (index, segment) in segments.enumerated() {
            let delta = point - segment.start
            var fraction = delta.dot(segment.vector) / (segment.length * segment.length)
            // Bounded gate extensions avoid matching a driver kilometers away
            // to the infinite line through a gate.
            if fraction < 0 {
                if index != 0 || fraction < -100 / segment.length { fraction = 0 }
            } else if fraction > 1 {
                if index != segments.count - 1 || fraction > 1 + 100 / segment.length { fraction = 1 }
            }
            let nearest = Point(x: segment.start.x + fraction * segment.vector.x,
                                y: segment.start.y + fraction * segment.vector.y)
            let lateral = (point - nearest).magnitude
            let candidate = Projection(progress: segment.offset + fraction * segment.length,
                                       lateralDistance: lateral)
            candidates.append(candidate)
            if lateral < best.lateralDistance {
                best = candidate
            }
        }
        // Adjacent segments near a bend usually differ by only a few meters of
        // progress. Remote branches with similarly plausible distances must not
        // be resolved by arbitrary array order.
        let ambiguityRadius = max(3, accuracy)
        let progressTolerance = max(15, accuracy * 2)
        let ambiguous = candidates.contains {
            $0.lateralDistance <= best.lateralDistance + ambiguityRadius &&
            abs($0.progress - best.progress) > progressTolerance
        }
        return Match(projection: best, isAmbiguous: ambiguous)
    }

    func entryDirectionIsConsistent(from first: Coordinate, to second: Coordinate) -> Bool {
        let movement = point(second) - point(first)
        guard movement.magnitude > 0 else { return false }
        let entrySegment = segments[0]
        let cosine = movement.dot(entrySegment.vector) / (movement.magnitude * entrySegment.length)
        // A sideways crossing of the start line is not a forward road entry.
        return cosine >= cos(Double.pi / 6)
    }

    static func distanceBetween(_ first: Coordinate, _ second: Coordinate) -> Double {
        let latitude1 = first.latitude * radiansPerDegree
        let latitude2 = second.latitude * radiansPerDegree
        let halfLatitude = (latitude2 - latitude1) / 2
        let halfLongitude = (second.longitude - first.longitude) * radiansPerDegree / 2
        let haversine = pow(sin(halfLatitude), 2)
            + cos(latitude1) * cos(latitude2) * pow(sin(halfLongitude), 2)
        return 2 * metersPerRadian * asin(sqrt(min(1, max(0, haversine))))
    }
}
