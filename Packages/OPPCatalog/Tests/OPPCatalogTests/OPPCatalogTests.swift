import Foundation
import OPPCore
import XCTest
@testable import OPPCatalog

final class OPPCatalogTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 1_700_000_000)

    // Synthetic fixtures are test-only and are never bundled in the app.
    private var source: CatalogSource {
        CatalogSource(name: "Test Provider", url: URL(string: "https://provider.test/catalog")!,
                      licenseName: "Test License", licenseURL: URL(string: "https://provider.test/license")!,
                      attribution: "Synthetic validation fixture")
    }

    private func section(id: String = "test-north", name: String = "Test Road", speed: Double = 90,
                         path: [Coordinate]? = nil) -> OPPSection {
        OPPSection(id: id, name: name, speedLimitKmh: speed,
                   path: path ?? [Coordinate(latitude: 52, longitude: 16),
                                  Coordinate(latitude: 52.01, longitude: 16)])
    }

    private func record(section: OPPSection? = nil, country: String = "PL",
                        status: CatalogSection.Status = .active, checkedAt: Date? = nil,
                        vehicle: String = "passengerCar", geometry: String = "roadPolyline") -> CatalogSection {
        CatalogSection(section: section ?? self.section(), countryCode: country, status: status,
                       checkedAt: checkedAt ?? epoch, vehicleClass: vehicle, geometryKind: geometry)
    }

    private func envelope(schema: Int = 1, id: String = "test-eu-catalog", revision: Int = 1,
                          published: Date? = nil, expires: Date? = nil, source: CatalogSource? = nil,
                          countries: [String] = ["PL"], records: [CatalogSection]? = nil) -> CatalogEnvelope {
        CatalogEnvelope(schemaVersion: schema, datasetID: id, revision: revision,
                        publishedAt: published ?? epoch, expiresAt: expires ?? epoch.addingTimeInterval(86_400),
                        source: source ?? self.source, countries: countries, sections: records ?? [record()])
    }

    private func encoded(_ catalog: CatalogEnvelope? = nil) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(catalog ?? envelope())
    }

    private func json(_ changes: (inout [String: Any]) -> Void) throws -> Data {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded()) as? [String: Any])
        changes(&object)
        return try JSONSerialization.data(withJSONObject: object)
    }

    private func assertError(_ expected: CatalogError, _ operation: () throws -> Void,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try operation(), file: file, line: line) { error in
            XCTAssertEqual(error as? CatalogError, expected, file: file, line: line)
        }
    }

    func testValidCatalogRoundTripAndActiveCountryCounts() throws {
        let catalog = envelope(countries: ["PL", "CZ"], records: [
            record(),
            record(section: section(id: "inactive"), country: "CZ", status: .inactive),
            record(section: section(id: "planned"), status: .planned)
        ])
        let decoded = try CatalogEnvelope.decode(data: encoded(catalog), now: epoch)
        XCTAssertEqual(decoded, catalog)
        XCTAssertEqual(decoded.activeSections.map(\.id), ["test-north"])
        XCTAssertEqual(decoded.activeSectionCountsByCountry, ["PL": 1, "CZ": 0])
        XCTAssertNil(decoded.countryCoverage, "The original catalog format remains supported.")
    }

    private func coverage(code: String = "PL", status: String = "available", source: Int = 1,
                          accepted: Int = 1, rejected: Int = 0) -> [String: Any] {
        ["countryCode": code, "name": code, "status": status,
         "sourceRelations": source, "acceptedSections": accepted, "rejectedRelations": rejected,
         "snapshotAt": "2023-11-14T22:13:20Z", "lastAttemptAt": NSNull(),
         "detail": "", "updateStatus": "cachedFresh"]
    }

    func testCoverageDistinguishesActiveCountriesFromUnavailableAndEmptySources() throws {
        let data = try json {
            $0["countryCoverage"] = [coverage(),
                coverage(code: "AT", status: "noMappedSections", source: 0, accepted: 0),
                coverage(code: "BE", status: "rejected", source: 2, accepted: 0, rejected: 2),
                coverage(code: "DE", status: "excludedByPolicy", source: 0, accepted: 0),
                coverage(code: "CH", status: "unavailable", source: 0, accepted: 0),
                coverage(code: "NL", status: "stale", source: 0, accepted: 0)]
        }
        let decoded = try CatalogEnvelope.decode(data: data, now: epoch)
        XCTAssertEqual(decoded.countryCoverage?.count, 6)
        XCTAssertEqual(decoded.activeSectionCountsByCountry, ["PL": 1])
        XCTAssertEqual(decoded.countryCoverage?.filter { $0.status == .available }.count, 1)
    }

    func testCoverageCannotInflateActualSectionCount() throws {
        let data = try json { $0["countryCoverage"] = [coverage(source: 2, accepted: 2)] }
        assertError(.invalidMetadata("countryCoverage.acceptedSections")) {
            _ = try CatalogEnvelope.decode(data: data, now: epoch)
        }
    }

    func testCoverageMustListEveryCountryThatHasActiveSections() throws {
        let data = try json { $0["countryCoverage"] = [coverage(code: "NL", status: "unavailable", source: 0, accepted: 0)] }
        assertError(.invalidMetadata("countryCoverage.missingCountry")) {
            _ = try CatalogEnvelope.decode(data: data, now: epoch)
        }
    }

    func testDuplicateCoverageCountriesAndContradictoryStatusesAreRejected() throws {
        let duplicate = try json { $0["countryCoverage"] = [coverage(), coverage()] }
        assertError(.invalidMetadata("countryCoverage")) { _ = try CatalogEnvelope.decode(data: duplicate, now: epoch) }
        let excludedActive = try json { $0["countryCoverage"] = [coverage(status: "excludedByPolicy")] }
        assertError(.invalidMetadata("countryCoverage.unavailable")) { _ = try CatalogEnvelope.decode(data: excludedActive, now: epoch) }
        let falseEmpty = try json { $0["countryCoverage"] = [coverage(), coverage(code: "NL", status: "noMappedSections", source: 2, accepted: 0)] }
        assertError(.invalidMetadata("countryCoverage.noMappedSections")) { _ = try CatalogEnvelope.decode(data: falseEmpty, now: epoch) }
    }

    func testCoverageFutureDatesAreRejected() throws {
        let data = try json {
            var value = coverage()
            value["lastAttemptAt"] = "2023-11-15T22:13:20Z"
            $0["countryCoverage"] = [value]
        }
        assertError(.invalidDate("countryCoverage (PL)")) { _ = try CatalogEnvelope.decode(data: data, now: epoch) }
    }

    func testUnknownFutureCoverageStatusIsUnavailable() throws {
        let data = try json { $0["countryCoverage"] = [coverage(), coverage(code: "NL", status: "futureStatus", source: 0, accepted: 0)] }
        let decoded = try CatalogEnvelope.decode(data: data, now: epoch)
        XCTAssertEqual(decoded.countryCoverage?.last?.status, .unavailable)
    }

    func testFractionalISODateAndNumericTimeZoneOffset() throws {
        let fractional = try json { $0["publishedAt"] = "2023-11-14T22:13:20.125Z" }
        let first = try CatalogEnvelope.decode(data: fractional, now: epoch.addingTimeInterval(1))
        XCTAssertEqual(first.publishedAt.timeIntervalSince(epoch), 0.125, accuracy: 0.0001)

        let offset = try json { $0["publishedAt"] = "2023-11-15T00:13:20+02:00" }
        XCTAssertEqual(try CatalogEnvelope.decode(data: offset, now: epoch).publishedAt, epoch)
    }

    func testMalformedNumericOrUnzonedDatesAreRejected() throws {
        for value: Any in ["2023-11-14T22:13:20", "2023-11-14", "not-a-date", 1_700_000_000,
                           "2023-11-14T22:13:20Z\n", "2023-02-30T00:00:00Z", "2023-11-14T25:13:20Z"] {
            let data = try json { $0["publishedAt"] = value }
            assertError(.malformedJSON("publishedAt")) { _ = try CatalogEnvelope.decode(data: data, now: epoch) }
        }
    }

    func testRequiredLicenseMetadataCannotBeOmittedOrBlank() throws {
        let missing = try json {
            var source = $0["source"] as! [String: Any]
            source.removeValue(forKey: "licenseName")
            $0["source"] = source
        }
        assertError(.malformedJSON("source.licenseName")) { _ = try CatalogEnvelope.decode(data: missing, now: epoch) }
        let blank = CatalogSource(name: source.name, url: source.url, licenseName: " ",
                                  licenseURL: source.licenseURL, attribution: source.attribution)
        assertError(.invalidSource("licenseName")) { try envelope(source: blank).validate(now: epoch) }
        let unattributed = CatalogSource(name: source.name, url: source.url, licenseName: source.licenseName,
                                         licenseURL: source.licenseURL, attribution: "")
        assertError(.invalidSource("attribution")) { try envelope(source: unattributed).validate(now: epoch) }
    }

    func testOnlyCredentialFreeHTTPSLinksAreAccepted() throws {
        for address in ["http://provider.test", "file:///tmp/catalog", "https://user:secret@provider.test", "https://user@provider.test"] {
            let bad = CatalogSource(name: source.name, url: URL(string: address)!, licenseName: source.licenseName,
                                    licenseURL: source.licenseURL, attribution: source.attribution)
            assertError(.invalidSource("url")) { try envelope(source: bad).validate(now: epoch) }
        }
        let badLicense = CatalogSource(name: source.name, url: source.url, licenseName: source.licenseName,
                                       licenseURL: URL(string: "http://provider.test/license")!, attribution: source.attribution)
        assertError(.invalidSource("licenseURL")) { try envelope(source: badLicense).validate(now: epoch) }
    }

    func testSchemaRevisionAndStableIdentifierShape() throws {
        assertError(.unsupportedSchema(2)) { try envelope(schema: 2).validate(now: epoch) }
        assertError(.invalidMetadata("revision")) { try envelope(revision: 0).validate(now: epoch) }
        for id in ["", " ", " leading", "trailing ", "id\nnext", String(repeating: "a", count: 129)] {
            assertError(.invalidMetadata("datasetID")) { try envelope(id: id).validate(now: epoch) }
        }
        XCTAssertThrowsError(try envelope(records: [record(section: section(name: String(repeating: "x", count: 201)))]).validate(now: epoch))
    }

    func testExpirationAndValidityWindow() throws {
        assertError(.expired) { try envelope(expires: epoch).validate(now: epoch) }
        assertError(.invalidValidityPeriod) {
            try envelope(published: epoch.addingTimeInterval(100), expires: epoch.addingTimeInterval(50)).validate(now: epoch)
        }
        XCTAssertNoThrow(try envelope(expires: epoch.addingTimeInterval(30 * 86_400)).validate(now: epoch))
        assertError(.invalidValidityPeriod) {
            try envelope(expires: epoch.addingTimeInterval(30 * 86_400 + 1)).validate(now: epoch)
        }
    }

    func testFuturePublicationAllowsOnlyFiveMinutesOfClockSkew() throws {
        XCTAssertNoThrow(try envelope(published: epoch.addingTimeInterval(300)).validate(now: epoch))
        assertError(.invalidDate("publishedAt")) {
            try envelope(published: epoch.addingTimeInterval(301)).validate(now: epoch)
        }
    }

    func testNonfiniteDatesAreRejected() throws {
        assertError(.invalidDate("now")) { try envelope().validate(now: Date(timeIntervalSince1970: .nan)) }
        assertError(.invalidDate("publishedAt")) {
            try envelope(published: Date(timeIntervalSince1970: .infinity)).validate(now: epoch)
        }
        assertError(.invalidDate("expiresAt")) {
            try envelope(expires: Date(timeIntervalSince1970: .nan)).validate(now: epoch)
        }
        assertError(.invalidDate("checkedAt (test-north)")) {
            try envelope(records: [record(checkedAt: Date(timeIntervalSince1970: .infinity))]).validate(now: epoch)
        }
    }

    func testCheckTimestampCannotPostdatePublicationOrNowBeyondSkew() throws {
        assertError(.invalidDate("checkedAt (test-north)")) {
            try envelope(records: [record(checkedAt: epoch.addingTimeInterval(301))]).validate(now: epoch)
        }
        assertError(.invalidDate("checkedAt (test-north)")) {
            try envelope(published: epoch.addingTimeInterval(250),
                         records: [record(checkedAt: epoch.addingTimeInterval(500))]).validate(now: epoch)
        }
    }

    func testCountriesMustBeUniqueUppercaseTwoLetterCodes() throws {
        assertError(.invalidMetadata("countries")) { try envelope(countries: []).validate(now: epoch) }
        assertError(.duplicateCountry("PL")) { try envelope(countries: ["PL", "PL"]).validate(now: epoch) }
        for code in ["pl", "POL", "P1", "PŁ", " P", ""] {
            assertError(.invalidCountry(code)) { try envelope(countries: [code]).validate(now: epoch) }
        }
        assertError(.invalidCountry("CZ")) { try envelope(records: [record(country: "CZ")]).validate(now: epoch) }
    }

    func testDuplicateSectionIDsAreRejectedAcrossStatusesAndCountries() throws {
        let duplicate = envelope(countries: ["PL", "CZ"], records: [record(), record(country: "CZ", status: .inactive)])
        assertError(.duplicateSectionID("test-north")) { try duplicate.validate(now: epoch) }
    }

    func testUnsupportedActiveVehicleAndGeometryAreRejected() throws {
        assertError(.unsupportedActiveSection("test-north")) {
            try envelope(records: [record(vehicle: "truck")]).validate(now: epoch)
        }
        assertError(.unsupportedActiveSection("test-north")) {
            try envelope(records: [record(geometry: "cameraPoints")]).validate(now: epoch)
        }
        let planned = envelope(records: [record(status: .planned, vehicle: "truck", geometry: "cameraPoints")])
        XCTAssertNoThrow(try planned.validate(now: epoch))
        XCTAssertTrue(planned.activeSections.isEmpty)
    }

    func testInvalidCorePathAndLimitAreRejectedEvenForInactiveRecords() throws {
        let invalidPath = [Coordinate(latitude: 52, longitude: 16), Coordinate(latitude: 52, longitude: 16)]
        XCTAssertThrowsError(try envelope(records: [record(section: section(path: invalidPath), status: .inactive)]).validate(now: epoch))
        XCTAssertThrowsError(try envelope(records: [record(section: section(speed: .nan))]).validate(now: epoch))
        XCTAssertThrowsError(try envelope(records: [record(section: section(path: [Coordinate(latitude: 91, longitude: 0)]))]).validate(now: epoch))
    }

    func testEmptyAndExcessiveSectionCountsAreRejected() throws {
        assertError(.invalidSectionCount) { try envelope(records: []).validate(now: epoch) }
        let tooMany = Array(repeating: record(), count: CatalogEnvelope.maximumSections + 1)
        assertError(.invalidSectionCount) { try envelope(records: tooMany).validate(now: epoch) }
    }

    func testTotalVertexBudgetIsEnforcedAcrossOtherwiseValidSections() throws {
        let path = (0..<10_000).map {
            Coordinate(latitude: 52 + Double($0) * 0.00001, longitude: 16)
        }
        let records = (0..<101).map { record(section: section(id: "section-\($0)", path: path)) }
        assertError(.tooManyVertices) { try envelope(records: records).validate(now: epoch) }
    }

    func testOversizedResponseIsRejectedBeforeAttemptingJSONDecoding() throws {
        let data = Data(repeating: 0x20, count: CatalogEnvelope.maximumDataBytes + 1)
        assertError(.dataTooLarge) { _ = try CatalogEnvelope.decode(data: data, now: epoch) }
    }

    func testMalformedJSONAndUnknownStatusFailClosed() throws {
        assertError(.malformedJSON("dokument")) {
            _ = try CatalogEnvelope.decode(data: Data("{broken".utf8), now: epoch)
        }
        let data = try json {
            var records = $0["sections"] as! [[String: Any]]
            records[0]["status"] = "maybeActive"
            $0["sections"] = records
        }
        XCTAssertThrowsError(try CatalogEnvelope.decode(data: data, now: epoch)) { error in
            guard case CatalogError.malformedJSON = error else { return XCTFail("Expected a decoding failure, got \(error)") }
        }
    }
}
