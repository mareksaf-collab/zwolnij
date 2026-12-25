import Foundation

public struct Coordinate: Codable, Equatable, Sendable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    var isValid: Bool {
        latitude.isFinite && longitude.isFinite &&
        (-85...85).contains(latitude) && (-180...180).contains(longitude)
    }
}

/// A directional road polyline. Its first and last points are the entry and exit
/// gates. Add a separate reversed polyline to support the opposite direction.
public struct OPPSection: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let speedLimitKmh: Double
    public let path: [Coordinate]
    /// Surveyed enforcement distance, if supplied by a verified data source.
    /// It calibrates distance along the route, not the shape of the route.
    public let measurementLengthMeters: Double?

    public init(id: String, name: String, speedLimitKmh: Double, path: [Coordinate], measurementLengthMeters: Double? = nil) {
        self.id = id
        self.name = name
        self.speedLimitKmh = speedLimitKmh
        self.path = path
        self.measurementLengthMeters = measurementLengthMeters
    }

    public var geometryLengthMeters: Double { RouteGeometry(path: path)?.length ?? 0 }
    public var lengthMeters: Double { measurementLengthMeters ?? geometryLengthMeters }

    public func validate() throws {
        guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              id.count <= 128 else { throw OPPValidationError.invalidID }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              name.count <= 200 else { throw OPPValidationError.invalidName }
        guard speedLimitKmh.isFinite, (5...200).contains(speedLimitKmh) else {
            throw OPPValidationError.invalidSpeedLimit
        }
        guard (2...10_000).contains(path.count), path.allSatisfy(\.isValid) else {
            throw OPPValidationError.invalidPath
        }
        guard let geometry = RouteGeometry(path: path),
              geometry.segments.allSatisfy({ $0.length >= 0.1 }),
              (50...100_000).contains(geometry.length) else {
            throw OPPValidationError.invalidLength
        }
        if let measurementLengthMeters {
            guard measurementLengthMeters.isFinite,
                  (50...100_000).contains(measurementLengthMeters),
                  (0.799999...1.200001).contains(measurementLengthMeters / geometry.length) else {
                throw OPPValidationError.invalidMeasurementLength
            }
        }
    }
}

public enum OPPValidationError: Error, LocalizedError, Sendable {
    case invalidID, invalidName, invalidSpeedLimit, invalidPath, invalidLength, invalidMeasurementLength

    public var errorDescription: String? {
        switch self {
        case .invalidID: "Odcinek musi mieć niepusty identyfikator (maks. 128 znaków)."
        case .invalidName: "Odcinek musi mieć nazwę (maks. 200 znaków)."
        case .invalidSpeedLimit: "Limit prędkości musi mieścić się w zakresie 5–200 km/h."
        case .invalidPath: "Trasa wymaga 2–10 000 prawidłowych współrzędnych (szerokość od −85° do 85°)."
        case .invalidLength: "Odcinek musi mieć 50 m–100 km; kolejne punkty nie mogą się powtarzać."
        case .invalidMeasurementLength: "Długość pomiarowa musi mieć 50 m–100 km i zgadzać się z geometrią drogi w granicach 20%."
        }
    }
}

public struct LocationFix: Codable, Equatable, Sendable {
    public let coordinate: Coordinate
    public let timestamp: Date
    public let horizontalAccuracy: Double
    public let speedMetersPerSecond: Double?

    public init(
        coordinate: Coordinate,
        timestamp: Date,
        horizontalAccuracy: Double,
        speedMetersPerSecond: Double? = nil
    ) {
        self.coordinate = coordinate
        self.timestamp = timestamp
        self.horizontalAccuracy = horizontalAccuracy
        self.speedMetersPerSecond = speedMetersPerSecond
    }
}

public enum TrackerPhase: String, Codable, Sendable {
    case idle, monitoring, measuring, completed, unreliable
}

public struct TrackerSnapshot: Codable, Equatable, Sendable {
    public let phase: TrackerPhase
    public let sectionID: String?
    public let sectionName: String?
    public let speedLimitKmh: Double?
    public let averageSpeedKmh: Double?
    public let remainingMeters: Double?
    public let elapsedSeconds: Double
    public let distanceMeters: Double
    public let message: String

    public init(
        phase: TrackerPhase,
        sectionID: String? = nil,
        sectionName: String? = nil,
        speedLimitKmh: Double? = nil,
        averageSpeedKmh: Double? = nil,
        remainingMeters: Double? = nil,
        elapsedSeconds: Double = 0,
        distanceMeters: Double = 0,
        message: String
    ) {
        self.phase = phase
        self.sectionID = sectionID
        self.sectionName = sectionName
        self.speedLimitKmh = speedLimitKmh
        self.averageSpeedKmh = averageSpeedKmh
        self.remainingMeters = remainingMeters
        self.elapsedSeconds = elapsedSeconds
        self.distanceMeters = distanceMeters
        self.message = message
    }
}
