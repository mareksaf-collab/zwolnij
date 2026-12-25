import Foundation
import OPPCore

extension CatalogEnvelope {
    public static let maximumDataBytes = 20_000_000
    public static let maximumSections = 10_000
    public static let maximumVertices = 1_000_000
    public static let maximumValidityInterval: TimeInterval = 30 * 24 * 60 * 60

    /// Identifiers must be stable across revisions in the publishing pipeline.
    /// This method checks their shape; revision rollback protection belongs to
    /// the cache/store that can compare this catalog with a previous version.
    public func validate(now: Date) throws {
        guard schemaVersion == 1 else { throw CatalogError.unsupportedSchema(schemaVersion) }
        guard Self.validText(datasetID, maximum: 128) else { throw CatalogError.invalidMetadata("datasetID") }
        guard revision >= 1 else { throw CatalogError.invalidMetadata("revision") }
        guard Self.finiteDate(now) else { throw CatalogError.invalidDate("now") }
        guard Self.finiteDate(publishedAt), publishedAt <= now.addingTimeInterval(300) else {
            throw CatalogError.invalidDate("publishedAt")
        }
        guard Self.finiteDate(expiresAt) else { throw CatalogError.invalidDate("expiresAt") }
        guard expiresAt > now else { throw CatalogError.expired }
        let validity = expiresAt.timeIntervalSince(publishedAt)
        guard validity > 0, validity <= Self.maximumValidityInterval else {
            throw CatalogError.invalidValidityPeriod
        }

        try validateSource()

        guard !countries.isEmpty else { throw CatalogError.invalidMetadata("countries") }
        var declaredCountries = Set<String>()
        for country in countries {
            guard Self.validCountry(country) else { throw CatalogError.invalidCountry(String(country.prefix(20))) }
            guard declaredCountries.insert(country).inserted else { throw CatalogError.duplicateCountry(country) }
        }

        guard (1...Self.maximumSections).contains(sections.count) else { throw CatalogError.invalidSectionCount }
        var identifiers = Set<String>()
        var totalVertices = 0
        for record in sections {
            let section = record.section
            guard Self.validText(section.id, maximum: 128), Self.validText(section.name, maximum: 200) else {
                throw CatalogError.invalidSection(id: String(section.id.prefix(128)), reason: "Nieprawidłowy identyfikator lub nazwa.")
            }
            guard identifiers.insert(section.id).inserted else { throw CatalogError.duplicateSectionID(section.id) }
            guard Self.validCountry(record.countryCode), declaredCountries.contains(record.countryCode) else {
                throw CatalogError.invalidCountry(String(record.countryCode.prefix(20)))
            }
            guard Self.finiteDate(record.checkedAt),
                  record.checkedAt <= publishedAt.addingTimeInterval(300),
                  record.checkedAt <= now.addingTimeInterval(300) else {
                throw CatalogError.invalidDate("checkedAt (\(section.id))")
            }
            guard Self.validText(record.vehicleClass, maximum: 64), Self.validText(record.geometryKind, maximum: 64) else {
                throw CatalogError.invalidSection(id: section.id, reason: "Brak klasy pojazdu lub rodzaju geometrii.")
            }
            if record.status == .active {
                guard record.vehicleClass == "passengerCar", record.geometryKind == "roadPolyline" else {
                    throw CatalogError.unsupportedActiveSection(section.id)
                }
            }
            guard section.path.count <= Self.maximumVertices - totalVertices else { throw CatalogError.tooManyVertices }
            totalVertices += section.path.count
            do {
                try section.validate()
            } catch {
                throw CatalogError.invalidSection(id: section.id, reason: error.localizedDescription)
            }
        }
        try validateCountryCoverage(now: now)
    }

    private func validateCountryCoverage(now: Date) throws {
        guard let countryCoverage else { return }
        guard !countryCoverage.isEmpty, countryCoverage.count <= 300 else {
            throw CatalogError.invalidMetadata("countryCoverage")
        }
        let actual = activeSectionCountsByCountry
        var seen = Set<String>()
        for country in countryCoverage {
            guard Self.validCountry(country.countryCode), seen.insert(country.countryCode).inserted,
                  Self.validText(country.name, maximum: 100),
                  country.detail.utf8.count <= 4_096,
                  Self.validText(country.updateStatus, maximum: 64),
                  (0...1_000_000).contains(country.sourceRelations),
                  (0...Self.maximumSections).contains(country.acceptedSections),
                  (0...1_000_000).contains(country.rejectedRelations) else {
                throw CatalogError.invalidMetadata("countryCoverage")
            }
            for date in [country.snapshotAt, country.lastAttemptAt].compactMap({ $0 }) {
                guard Self.finiteDate(date), date <= now.addingTimeInterval(300), date <= publishedAt.addingTimeInterval(300) else {
                    throw CatalogError.invalidDate("countryCoverage (\(country.countryCode))")
                }
            }
            guard country.acceptedSections == actual[country.countryCode, default: 0] else {
                throw CatalogError.invalidMetadata("countryCoverage.acceptedSections")
            }
            switch country.status {
            case .available:
                guard country.acceptedSections > 0, country.snapshotAt != nil,
                      country.acceptedSections + country.rejectedRelations == country.sourceRelations else {
                    throw CatalogError.invalidMetadata("countryCoverage.available")
                }
            case .noMappedSections:
                guard country.sourceRelations == 0, country.acceptedSections == 0,
                      country.rejectedRelations == 0, country.snapshotAt != nil else {
                    throw CatalogError.invalidMetadata("countryCoverage.noMappedSections")
                }
            case .rejected:
                guard country.acceptedSections == 0, country.sourceRelations > 0,
                      country.rejectedRelations == country.sourceRelations, country.snapshotAt != nil else {
                    throw CatalogError.invalidMetadata("countryCoverage.rejected")
                }
            case .unavailable, .excludedByPolicy, .stale:
                guard country.acceptedSections == 0 else {
                    throw CatalogError.invalidMetadata("countryCoverage.unavailable")
                }
            }
        }
        guard actual.allSatisfy({ $0.value == 0 || seen.contains($0.key) }) else {
            throw CatalogError.invalidMetadata("countryCoverage.missingCountry")
        }
    }

    /// Accepts ISO 8601 timestamps with or without fractional seconds and with
    /// an explicit Z or numeric time-zone offset. Numeric JSON dates are rejected.
    public static func decode(data: Data, now: Date) throws -> CatalogEnvelope {
        guard data.count <= maximumDataBytes else { throw CatalogError.dataTooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            let pattern = #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?(Z|[+-][0-9]{2}:[0-9]{2})\z"#
            guard string.utf8.count <= 40,
                  string.range(of: pattern, options: .regularExpression) != nil,
                  Self.validCalendarComponents(in: string) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected ISO 8601 date with a time zone.")
            }
            let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
            let wholeSeconds = Date.ISO8601FormatStyle(includingFractionalSeconds: false)
            if let date = try? fractional.parse(string) { return date }
            if let date = try? wholeSeconds.parse(string) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO 8601 date.")
        }
        let envelope: CatalogEnvelope
        do {
            envelope = try decoder.decode(CatalogEnvelope.self, from: data)
        } catch let error as DecodingError {
            throw CatalogError.malformedJSON(Self.decodingLocation(error))
        } catch {
            throw CatalogError.malformedJSON("nie można odczytać danych")
        }
        try envelope.validate(now: now)
        return envelope
    }

    private func validateSource() throws {
        guard Self.validText(source.name, maximum: 200) else { throw CatalogError.invalidSource("name") }
        guard Self.validText(source.licenseName, maximum: 200) else { throw CatalogError.invalidSource("licenseName") }
        guard Self.validText(source.attribution, maximum: 2_000) else { throw CatalogError.invalidSource("attribution") }
        guard Self.validHTTPSURL(source.url) else { throw CatalogError.invalidSource("url") }
        guard Self.validHTTPSURL(source.licenseURL) else { throw CatalogError.invalidSource("licenseURL") }
    }

    private static func validText(_ string: String, maximum: Int) -> Bool {
        !string.isEmpty && string.count <= maximum &&
        string == string.trimmingCharacters(in: .whitespacesAndNewlines) &&
        !string.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    private static func validCountry(_ string: String) -> Bool {
        string.utf8.count == 2 && string.utf8.allSatisfy { (65...90).contains($0) }
    }

    private static func finiteDate(_ date: Date) -> Bool {
        date.timeIntervalSinceReferenceDate.isFinite
    }

    /// Foundation's ISO parser normalizes values such as February 30 and hour
    /// 25 instead of rejecting them. Check the calendar components first.
    /// Timestamps use POSIX seconds (00...59), not leap-second notation.
    private static func validCalendarComponents(in string: String) -> Bool {
        let bytes = Array(string.utf8)
        func number(at start: Int, count: Int = 2) -> Int {
            bytes[start..<(start + count)].reduce(0) { $0 * 10 + Int($1 - 48) }
        }
        let year = number(at: 0, count: 4)
        let month = number(at: 5)
        let day = number(at: 8)
        guard (1...9999).contains(year), (1...12).contains(month),
              (0...23).contains(number(at: 11)), (0...59).contains(number(at: 14)),
              (0...59).contains(number(at: 17)) else { return false }
        let leapYear = year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400))
        let monthLengths = [31, leapYear ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard (1...monthLengths[month - 1]).contains(day) else { return false }
        if bytes.last != 90 { // Z; otherwise the checked suffix is ±HH:MM.
            guard (0...23).contains(number(at: bytes.count - 5)),
                  (0...59).contains(number(at: bytes.count - 2)) else { return false }
        }
        return true
    }

    private static func validHTTPSURL(_ url: URL) -> Bool {
        guard url.absoluteString.utf8.count <= 2_048,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil else { return false }
        return true
    }

    private static func decodingLocation(_ error: DecodingError) -> String {
        let path: [any CodingKey]
        switch error {
        case .keyNotFound(let key, let context): path = context.codingPath + [key]
        case .valueNotFound(_, let context), .typeMismatch(_, let context), .dataCorrupted(let context):
            path = context.codingPath
        @unknown default: path = []
        }
        return path.isEmpty ? "dokument" : path.map(\.stringValue).joined(separator: ".")
    }
}
