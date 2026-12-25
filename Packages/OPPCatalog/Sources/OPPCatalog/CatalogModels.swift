import Foundation
import OPPCore

/// A versioned, directional road catalog. Use `decode(data:now:)` for untrusted
/// input. A successful validation checks structure and freshness, not the
/// provider's accuracy, contractual license rights, or legal availability.
public struct CatalogEnvelope: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let datasetID: String
    public let revision: Int
    public let publishedAt: Date
    public let expiresAt: Date
    public let source: CatalogSource
    public let countries: [String]
    public let sections: [CatalogSection]
    /// Acquisition/availability information. Absence preserves compatibility
    /// with the initial catalog; it must never imply complete Europe coverage.
    public let countryCoverage: [CatalogCountryCoverage]?

    public init(
        schemaVersion: Int,
        datasetID: String,
        revision: Int,
        publishedAt: Date,
        expiresAt: Date,
        source: CatalogSource,
        countries: [String],
        sections: [CatalogSection],
        countryCoverage: [CatalogCountryCoverage]? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.datasetID = datasetID
        self.revision = revision
        self.publishedAt = publishedAt
        self.expiresAt = expiresAt
        self.source = source
        self.countries = countries
        self.sections = sections
        self.countryCoverage = countryCoverage
    }

    /// Only call after successful validation. Planned and inactive records must
    /// never be installed in the active tracking engine.
    public var activeSections: [OPPSection] {
        sections.filter { $0.status == .active }.map(\.section)
    }

    /// Includes zero counts for declared countries with no active sections.
    public var activeSectionCountsByCountry: [String: Int] {
        var counts: [String: Int] = [:]
        for country in countries { counts[country] = 0 }
        for record in sections where record.status == .active {
            counts[record.countryCode, default: 0] += 1
        }
        return counts
    }
}

public struct CatalogCountryCoverage: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Equatable, Sendable, CaseIterable {
        case available, noMappedSections, rejected, unavailable, excludedByPolicy, stale

        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            guard value.utf8.count <= 64 else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid coverage status")
            }
            self = Self(rawValue: value) ?? .unavailable
        }
    }

    public let countryCode: String
    public let name: String
    public let status: Status
    public let sourceRelations: Int
    public let acceptedSections: Int
    public let rejectedRelations: Int
    public let snapshotAt: Date?
    public let lastAttemptAt: Date?
    public let detail: String
    public let updateStatus: String

    public init(countryCode: String, name: String, status: Status, sourceRelations: Int,
                acceptedSections: Int, rejectedRelations: Int, snapshotAt: Date? = nil,
                lastAttemptAt: Date? = nil, detail: String = "", updateStatus: String = "notRequested") {
        self.countryCode = countryCode
        self.name = name
        self.status = status
        self.sourceRelations = sourceRelations
        self.acceptedSections = acceptedSections
        self.rejectedRelations = rejectedRelations
        self.snapshotAt = snapshotAt
        self.lastAttemptAt = lastAttemptAt
        self.detail = detail
        self.updateStatus = updateStatus
    }
}

public struct CatalogSource: Codable, Equatable, Sendable {
    public let name: String
    public let url: URL
    public let licenseName: String
    public let licenseURL: URL
    public let attribution: String

    public init(name: String, url: URL, licenseName: String, licenseURL: URL, attribution: String) {
        self.name = name
        self.url = url
        self.licenseName = licenseName
        self.licenseURL = licenseURL
        self.attribution = attribution
    }
}

public struct CatalogSection: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Equatable, Sendable, CaseIterable {
        /// The source describes current enforcement. This is not a statement
        /// that a government authority has confirmed operational status.
        case active
        case inactive
        case planned
    }

    public let section: OPPSection
    public let countryCode: String
    public let status: Status
    /// Time of the publisher's structural data check, not an on-site audit.
    public let checkedAt: Date
    public let vehicleClass: String
    public let geometryKind: String

    public init(
        section: OPPSection,
        countryCode: String,
        status: Status,
        checkedAt: Date,
        vehicleClass: String,
        geometryKind: String
    ) {
        self.section = section
        self.countryCode = countryCode
        self.status = status
        self.checkedAt = checkedAt
        self.vehicleClass = vehicleClass
        self.geometryKind = geometryKind
    }
}
