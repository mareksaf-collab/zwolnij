import Foundation
import OPPCatalog
import OPPCore
import XCTest
@testable import OPPPrototype

final class CatalogRepositoryTests: XCTestCase {
    @MainActor
    func test304CannotReviveCatalogThatExpiresWhileRequestIsInFlight() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        let base = files.catalog(revision: 1)
        let catalog = CatalogEnvelope(schemaVersion: base.schemaVersion, datasetID: base.datasetID, revision: base.revision,
                                      publishedAt: base.publishedAt, expiresAt: files.now.addingTimeInterval(0.1),
                                      source: base.source, countries: base.countries, sections: base.sections)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(date))
        }
        let stored = StoredCatalog(data: try encoder.encode(catalog), etag: "\"expiring\"", datasetID: files.datasetID, revision: 1)
        try JSONEncoder().encode(stored).write(to: files.cacheURL)
        let response = MockResponse(status: 304, body: Data()) { Thread.sleep(forTimeInterval: 0.2) }
        let transport = MockTransport(response: response)
        defer { transport.close() }
        await expectFailure { _ = try await files.repository(transport: transport).refresh(now: files.now) }
        XCTAssertEqual(transport.stub.lastRequest?.value(forHTTPHeaderField: "If-None-Match"), "\"expiring\"")
    }

    @MainActor
    func testStaticHostPlainTextJSONPassesTheFullCatalogValidator() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        let catalog = files.catalog(revision: 2)
        let response = MockResponse(status: 200, headers: ["Content-Type": "text/plain; charset=utf-8"], body: try files.encode(catalog))
        let transport = MockTransport(response: response)
        defer { transport.close() }
        let result = try await files.repository(transport: transport).refresh(now: files.now)
        XCTAssertEqual(result, catalog)
    }

    @MainActor
    func testShippedCatalogDecodesWithPolishAndCzechCoverageAndAttribution() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "catalog", withExtension: "json"),
                                "The application must bundle its current canonical road catalog.")
        let catalog = try CatalogEnvelope.decode(data: Data(contentsOf: url), now: Date())
        XCTAssertEqual(catalog.datasetID, CatalogConfiguration.datasetID)
        XCTAssertGreaterThan(catalog.activeSectionCountsByCountry["PL", default: 0], 0)
        XCTAssertGreaterThan(catalog.activeSectionCountsByCountry["CZ", default: 0], 0)
        XCTAssertFalse(catalog.activeSections.isEmpty)
        XCTAssertEqual(catalog.source.name, "OpenStreetMap contributors")
        XCTAssertTrue(catalog.source.licenseName.contains("ODbL"))
        XCTAssertTrue(catalog.source.attribution.contains("OpenStreetMap contributors"))
        XCTAssertEqual(catalog.source.licenseURL.host, "opendatacommons.org")
    }

    @MainActor
    func testCorruptedCacheFallsBackToValidBundleWithoutOverwritingIt() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        let broken = Data("not a cache".utf8)
        try broken.write(to: files.cacheURL)
        try files.writeBundle(files.catalog(revision: 2))
        let repository = files.repository()

        let result = try await repository.load(now: files.now)

        XCTAssertEqual(result?.revision, 2)
        XCTAssertEqual(try Data(contentsOf: files.cacheURL), broken)
    }

    @MainActor
    func testNewerBundleReplacesExpiredCacheAsTheActiveCandidate() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        try files.writeCache(files.catalog(revision: 2, expired: true))
        try files.writeBundle(files.catalog(revision: 3))

        let result = try await files.repository().load(now: files.now)

        XCTAssertEqual(result?.revision, 3)
    }

    @MainActor
    func testExpiredNewerCachePreventsRollbackToOlderFreshBundle() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        try files.writeCache(files.catalog(revision: 5, expired: true))
        try files.writeBundle(files.catalog(revision: 4))
        let repository = files.repository()

        await expectFailure { _ = try await repository.load(now: files.now) }
    }

    @MainActor
    func testNewestFreshCacheWinsOverOlderBundle() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        try files.writeCache(files.catalog(revision: 5))
        try files.writeBundle(files.catalog(revision: 4))

        let result = try await files.repository().load(now: files.now)

        XCTAssertEqual(result?.revision, 5)
    }

    @MainActor
    func testBundledRevisionPreventsNetworkRollback() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        try files.writeBundle(files.catalog(revision: 5))
        let transport = MockTransport(response: .json(try files.encode(files.catalog(revision: 4))))
        defer { transport.close() }
        let repository = files.repository(transport: transport)

        await expectFailure { _ = try await repository.refresh(now: files.now) }

        XCTAssertNil(transport.stub.lastRequest?.value(forHTTPHeaderField: "If-None-Match"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.cacheURL.path))
        let loaded = try await repository.load(now: files.now)
        XCTAssertEqual(loaded?.revision, 5)
    }

    @MainActor
    func testInvalidWrapperCannotSupplyETagOrAuthorize304() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        try files.writeCache(files.catalog(revision: 2), wrapperRevision: 999)
        let saved = try Data(contentsOf: files.cacheURL)
        try files.writeBundle(files.catalog(revision: 3))
        let transport = MockTransport(response: .notModified)
        defer { transport.close() }
        let repository = files.repository(transport: transport)

        await expectFailure { _ = try await repository.refresh(now: files.now) }

        XCTAssertNil(transport.stub.lastRequest?.value(forHTTPHeaderField: "If-None-Match"))
        XCTAssertEqual(try Data(contentsOf: files.cacheURL), saved)
        let loaded = try await repository.load(now: files.now)
        XCTAssertEqual(loaded?.revision, 3)
    }

    @MainActor
    func testWrongDatasetCacheCannotPoisonVersionCheckpoint() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        try files.writeCache(files.catalog(revision: 999, datasetID: "another-product"))
        let transport = MockTransport(response: .json(try files.encode(files.catalog(revision: 2))))
        defer { transport.close() }
        let repository = files.repository(transport: transport)

        let refreshed = try await repository.refresh(now: files.now)

        XCTAssertEqual(refreshed.datasetID, files.datasetID)
        XCTAssertEqual(refreshed.revision, 2)
        XCTAssertNil(transport.stub.lastRequest?.value(forHTTPHeaderField: "If-None-Match"))
        let loaded = try await repository.load(now: files.now)
        XCTAssertEqual(loaded?.revision, 2)
    }

    @MainActor
    func testEqualRevisionWithChangedContentIsRejectedAndPreservesCache() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        try files.writeCache(files.catalog(revision: 4, limit: 90))
        let saved = try Data(contentsOf: files.cacheURL)
        let transport = MockTransport(response: .json(try files.encode(files.catalog(revision: 4, limit: 80))))
        defer { transport.close() }
        let repository = files.repository(transport: transport)

        await expectFailure { _ = try await repository.refresh(now: files.now) }

        XCTAssertEqual(try Data(contentsOf: files.cacheURL), saved)
        let loaded = try await repository.load(now: files.now)
        XCTAssertEqual(loaded?.activeSections.first?.speedLimitKmh, 90)
    }

    @MainActor
    func testEqualRevisionWithOnlyJSONFormattingChangedIsAccepted() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        let catalog = files.catalog(revision: 4)
        try files.writeCache(catalog)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let transport = MockTransport(response: .json(try encoder.encode(catalog)))
        defer { transport.close() }

        let refreshed = try await files.repository(transport: transport).refresh(now: files.now)

        XCTAssertEqual(refreshed, catalog)
    }

    @MainActor
    func testExpiredCacheHasNoConditionalETagAnd304CannotReviveIt() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        try files.writeCache(files.catalog(revision: 5, expired: true))
        let saved = try Data(contentsOf: files.cacheURL)
        let transport = MockTransport(response: .notModified)
        defer { transport.close() }
        let repository = files.repository(transport: transport)

        await expectFailure { _ = try await repository.refresh(now: files.now) }

        XCTAssertNil(transport.stub.lastRequest?.value(forHTTPHeaderField: "If-None-Match"))
        XCTAssertEqual(try Data(contentsOf: files.cacheURL), saved)
        await expectFailure { _ = try await repository.load(now: files.now) }
    }

    @MainActor
    func testValid304ReusesFullyValidatedCache() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        let catalog = files.catalog(revision: 5)
        try files.writeCache(catalog)
        let transport = MockTransport(response: .notModified)
        defer { transport.close() }

        let refreshed = try await files.repository(transport: transport).refresh(now: files.now)

        XCTAssertEqual(refreshed, catalog)
        XCTAssertEqual(transport.stub.lastRequest?.value(forHTTPHeaderField: "If-None-Match"), "\"revision-5\"")
    }

    @MainActor
    func test304RereadsAndRejectsWrapperTamperedDuringRequest() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        let catalog = files.catalog(revision: 5)
        try files.writeCache(catalog)
        let tampered = try files.cacheData(catalog, wrapperRevision: 999)
        let cacheURL = files.cacheURL
        let transport = MockTransport(response: MockResponse(status: 304, body: Data()) {
            try tampered.write(to: cacheURL, options: .atomic)
        })
        defer { transport.close() }
        let repository = files.repository(transport: transport)

        await expectFailure { _ = try await repository.refresh(now: files.now) }

        XCTAssertEqual(transport.stub.lastRequest?.value(forHTTPHeaderField: "If-None-Match"), "\"revision-5\"")
    }

    @MainActor
    func testInvalidJSONResponseNeverReplacesValidCache() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        try files.writeCache(files.catalog(revision: 3))
        let saved = try Data(contentsOf: files.cacheURL)
        let transport = MockTransport(response: .json(Data("{broken".utf8)))
        defer { transport.close() }
        let repository = files.repository(transport: transport)

        await expectFailure { _ = try await repository.refresh(now: files.now) }

        XCTAssertEqual(try Data(contentsOf: files.cacheURL), saved)
        let loaded = try await repository.load(now: files.now)
        XCTAssertEqual(loaded?.revision, 3)
    }

    @MainActor
    func testExpiredButStructurallyInvalidPayloadCannotBecomeCheckpoint() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: files.encode(files.catalog(revision: 999, expired: true))) as? [String: Any])
        var source = try XCTUnwrap(object["source"] as? [String: Any])
        source["licenseName"] = ""
        object["source"] = source
        let data = try JSONSerialization.data(withJSONObject: object)
        try JSONEncoder().encode(StoredCatalog(data: data, etag: "\"bad\"", datasetID: files.datasetID, revision: 999))
            .write(to: files.cacheURL)
        try files.writeBundle(files.catalog(revision: 2))

        let loaded = try await files.repository().load(now: files.now)

        XCTAssertEqual(loaded?.revision, 2)
    }

    @MainActor
    func testConflictingLocalRevisionStillBlocksOlderNetworkPayload() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        try files.writeCache(files.catalog(revision: 5, limit: 90))
        try files.writeBundle(files.catalog(revision: 5, limit: 80))
        let saved = try Data(contentsOf: files.cacheURL)
        let transport = MockTransport(response: .json(try files.encode(files.catalog(revision: 4))))
        defer { transport.close() }
        let repository = files.repository(transport: transport)

        await expectFailure { _ = try await repository.refresh(now: files.now) }

        XCTAssertEqual(try Data(contentsOf: files.cacheURL), saved)
    }

    @MainActor
    func testOversizedDeclaredResponseIsRejectedWithoutReplacingCache() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        try files.writeCache(files.catalog(revision: 3))
        let saved = try Data(contentsOf: files.cacheURL)
        let response = MockResponse(status: 200, headers: ["Content-Type": "application/json", "Content-Length": "20000001"], body: Data())
        let transport = MockTransport(response: response)
        defer { transport.close() }

        await expectFailure { _ = try await files.repository(transport: transport).refresh(now: files.now) }

        XCTAssertEqual(try Data(contentsOf: files.cacheURL), saved)
    }

    @MainActor
    private func expectFailure(_ operation: @MainActor () async throws -> Void,
                               file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await operation()
            XCTFail("Expected rejection without replacing valid data.", file: file, line: line)
        } catch { /* Rejection is the expected result. */ }
    }
}

private struct StoredCatalog: Codable {
    let data: Data
    let etag: String?
    let datasetID: String
    let revision: Int
}

private struct CatalogFiles {
    let directory: URL
    let cacheURL: URL
    let bundleURL: URL
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let datasetID = "repository-test-catalog"

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "CatalogRepositoryTests-\(UUID().uuidString)")
        cacheURL = directory.appending(path: "catalog.cache")
        bundleURL = directory.appending(path: "catalog.json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }

    func catalog(revision: Int, limit: Double = 90, expired: Bool = false, datasetID: String? = nil) -> CatalogEnvelope {
        let published = expired ? now.addingTimeInterval(-172_800) : now
        let source = CatalogSource(name: "Unit Test Source", url: URL(string: "https://source.test/")!,
                                   licenseName: "Test License", licenseURL: URL(string: "https://source.test/license")!,
                                   attribution: "Synthetic test data; never shipped as a road catalog")
        let section = OPPSection(id: "test-road-north", name: "Test Road", speedLimitKmh: limit,
                                 path: [Coordinate(latitude: 52, longitude: 16), Coordinate(latitude: 52.01, longitude: 16)])
        let record = CatalogSection(section: section, countryCode: "PL", status: .active, checkedAt: published,
                                    vehicleClass: "passengerCar", geometryKind: "roadPolyline")
        return CatalogEnvelope(schemaVersion: 1, datasetID: datasetID ?? self.datasetID, revision: revision,
                               publishedAt: published, expiresAt: published.addingTimeInterval(86_400),
                               source: source, countries: ["PL"], sections: [record])
    }

    func encode(_ catalog: CatalogEnvelope) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(catalog)
    }

    func cacheData(_ catalog: CatalogEnvelope, wrapperRevision: Int? = nil) throws -> Data {
        try JSONEncoder().encode(StoredCatalog(data: encode(catalog), etag: "\"revision-\(catalog.revision)\"",
                                               datasetID: catalog.datasetID, revision: wrapperRevision ?? catalog.revision))
    }

    func writeCache(_ catalog: CatalogEnvelope, wrapperRevision: Int? = nil) throws {
        try cacheData(catalog, wrapperRevision: wrapperRevision).write(to: cacheURL, options: .atomic)
    }

    func writeBundle(_ catalog: CatalogEnvelope) throws { try encode(catalog).write(to: bundleURL) }

    func repository(transport: MockTransport? = nil) -> CatalogRepository {
        CatalogRepository(cacheURL: cacheURL, bundleURL: bundleURL, endpoint: transport?.endpoint,
                          datasetID: datasetID, session: transport?.session)
    }
}

private struct MockResponse: Sendable {
    let status: Int
    let headers: [String: String]
    let body: Data
    let beforeResponse: (@Sendable () throws -> Void)?

    init(status: Int, headers: [String: String] = [:], body: Data,
         beforeResponse: (@Sendable () throws -> Void)? = nil) {
        self.status = status
        self.headers = headers
        self.body = body
        self.beforeResponse = beforeResponse
    }

    static var notModified: MockResponse { MockResponse(status: 304, body: Data()) }
    static func json(_ data: Data) -> MockResponse {
        MockResponse(status: 200, headers: ["Content-Type": "application/json", "ETag": "\"updated\""], body: data)
    }
}

private struct MockTransport {
    let endpoint: URL
    let session: URLSession
    let stub: HTTPStub

    init(response: MockResponse) {
        endpoint = URL(string: "https://catalog-\(UUID().uuidString.lowercased()).test/catalog.json")!
        stub = HTTPStub(response: response)
        CatalogURLProtocol.registry.set(stub, for: endpoint.host!)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CatalogURLProtocol.self]
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }

    func close() {
        session.invalidateAndCancel()
        CatalogURLProtocol.registry.remove(for: endpoint.host!)
    }
}

/// URLProtocol callbacks run off the test actor. All mutable test state is
/// guarded by locks; each test receives its own hostname and isolated session.
private final class HTTPStub: @unchecked Sendable {
    let response: MockResponse
    private let lock = NSLock()
    private var requests: [URLRequest] = []

    init(response: MockResponse) { self.response = response }
    func record(_ request: URLRequest) { lock.withLock { requests.append(request) } }
    var lastRequest: URLRequest? { lock.withLock { requests.last } }
}

private final class StubRegistry: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: HTTPStub] = [:]

    func set(_ stub: HTTPStub, for host: String) { lock.withLock { values[host] = stub } }
    func get(for host: String) -> HTTPStub? { lock.withLock { values[host] } }
    func remove(for host: String) { lock.withLock { _ = values.removeValue(forKey: host) } }
}

private final class CatalogURLProtocol: URLProtocol, @unchecked Sendable {
    static let registry = StubRegistry()

    override class func canInit(with request: URLRequest) -> Bool {
        guard let host = request.url?.host else { return false }
        return registry.get(for: host) != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let host = url.host, let stub = Self.registry.get(for: host) else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }
        stub.record(request)
        do {
            try stub.response.beforeResponse?()
            let response = HTTPURLResponse(url: url, statusCode: stub.response.status, httpVersion: "HTTP/1.1",
                                           headerFields: stub.response.headers)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if !stub.response.body.isEmpty { client?.urlProtocol(self, didLoad: stub.response.body) }
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

final class CatalogRefreshCoordinatorTests: XCTestCase {
    @MainActor
    func testDownloadDeadlineCancelsSlowRequestAndKeepsCachedVersion() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        let provider = RefreshProvider(local: files.catalog(revision: 1), remote: files.catalog(revision: 2), delay: .seconds(10))
        let coordinator = CatalogRefreshCoordinator(provider: provider, requestTimeout: .milliseconds(20))
        do { _ = try await coordinator.update(reason: .manual, now: files.now); XCTFail("Expected deadline") }
        catch { XCTAssertEqual((error as? URLError)?.code, .timedOut) }
        let cached = try await provider.load(now: files.now)
        XCTAssertEqual(cached?.revision, 1)
    }

    @MainActor
    func testExpiredBackgroundExecutionCancelsItsUnsharedDownload() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        let provider = RefreshProvider(local: files.catalog(revision: 1), remote: files.catalog(revision: 2), delay: .seconds(10))
        let coordinator = CatalogRefreshCoordinator(provider: provider)
        let request = Task { try await coordinator.update(reason: .background, now: files.now) }
        while await provider.refreshCount == 0 { await Task.yield() }
        await coordinator.cancelUnsharedBackgroundRefresh()
        do { _ = try await request.value; XCTFail("Expected cancellation") }
        catch { XCTAssertTrue(error is CancellationError) }
        let cached = try await provider.load(now: files.now)
        XCTAssertEqual(cached?.revision, 1)
    }

    func testPolicyRefreshesAfterSixHoursAndBacksOffAfterFailure() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var policy = CatalogRefreshPolicy(lastSuccess: now, lastFailure: nil)
        XCTAssertFalse(policy.isDue(now: now.addingTimeInterval(6 * 3600 - 1), hasUsableCatalog: true))
        XCTAssertTrue(policy.isDue(now: now.addingTimeInterval(6 * 3600), hasUsableCatalog: true))
        XCTAssertTrue(policy.isDue(now: now, hasUsableCatalog: false))
        policy.lastFailure = now
        XCTAssertFalse(policy.isDue(now: now.addingTimeInterval(1799), hasUsableCatalog: false))
        XCTAssertTrue(policy.isDue(now: now.addingTimeInterval(1800), hasUsableCatalog: false))
        XCTAssertTrue(policy.isDue(now: now.addingTimeInterval(-3600), hasUsableCatalog: true))
    }

    @MainActor
    func testAutomaticSuccessIsPersistedAcrossCoordinatorRestart() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        let provider = RefreshProvider(local: files.catalog(revision: 1), remote: files.catalog(revision: 2))
        let state = files.directory.appending(path: "refresh-state.json")
        let first = CatalogRefreshCoordinator(provider: provider, stateURL: state)
        let result = try await first.update(reason: .automatic, now: files.now)
        XCTAssertEqual(result?.revision, 2)
        let restarted = CatalogRefreshCoordinator(provider: provider, stateURL: state)
        _ = try await restarted.update(reason: .automatic, now: files.now.addingTimeInterval(60))
        let count = await provider.refreshCount
        XCTAssertEqual(count, 1)
    }

    @MainActor
    func testFailedAutomaticCheckKeepsCacheAndBacksOffButManualCanRetry() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        let catalog = files.catalog(revision: 1)
        let provider = RefreshProvider(local: catalog, remote: catalog, fails: true)
        let coordinator = CatalogRefreshCoordinator(provider: provider)
        do { _ = try await coordinator.update(reason: .automatic, now: files.now); XCTFail("Expected offline failure") }
        catch {}
        let cached = try await coordinator.update(reason: .automatic, now: files.now.addingTimeInterval(60))
        XCTAssertEqual(cached?.revision, 1)
        do { _ = try await coordinator.update(reason: .manual, now: files.now.addingTimeInterval(61)); XCTFail("Expected offline failure") }
        catch {}
        let count = await provider.refreshCount
        XCTAssertEqual(count, 2)
    }

    @MainActor
    func testPreDriveUsesValidOfflineCatalogWithoutNetworkRequest() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        let provider = RefreshProvider(local: files.catalog(revision: 1), remote: files.catalog(revision: 2), fails: true)
        let coordinator = CatalogRefreshCoordinator(provider: provider)
        let result = try await coordinator.update(reason: .beforeDrive, now: files.now)
        XCTAssertEqual(result?.revision, 1)
        let count = await provider.refreshCount
        XCTAssertEqual(count, 0)
    }

    @MainActor
    func testExpiredPreDriveCatalogRequiresFreshDownload() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        let provider = RefreshProvider(local: files.catalog(revision: 1, expired: true), remote: files.catalog(revision: 2))
        let coordinator = CatalogRefreshCoordinator(provider: provider)
        let result = try await coordinator.update(reason: .beforeDrive, now: files.now)
        XCTAssertEqual(result?.revision, 2)
        let count = await provider.refreshCount
        XCTAssertEqual(count, 1)
    }

    @MainActor
    func testMissingPreDriveCatalogFailsClosedOffline() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        let provider = RefreshProvider(local: nil, remote: files.catalog(revision: 2), fails: true)
        let coordinator = CatalogRefreshCoordinator(provider: provider)
        do { _ = try await coordinator.update(reason: .beforeDrive, now: files.now); XCTFail("No start without fresh data") }
        catch {}
        let count = await provider.refreshCount
        XCTAssertEqual(count, 1)
    }

    @MainActor
    func testConcurrentAutomaticChecksShareOneDownload() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        let provider = RefreshProvider(local: files.catalog(revision: 1), remote: files.catalog(revision: 2), delay: .milliseconds(100))
        let coordinator = CatalogRefreshCoordinator(provider: provider)
        async let first = coordinator.update(reason: .automatic, now: files.now)
        async let second = coordinator.update(reason: .automatic, now: files.now)
        let results = try await [first, second]
        XCTAssertEqual(results.map { $0?.revision }, [2, 2])
        let count = await provider.refreshCount
        XCTAssertEqual(count, 1)
    }

    @MainActor
    func testPreDriveDoesNotWaitForAutomaticDownloadWithGoodOfflineData() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        let provider = RefreshProvider(local: files.catalog(revision: 1), remote: files.catalog(revision: 2), delay: .milliseconds(200))
        let coordinator = CatalogRefreshCoordinator(provider: provider)
        let update = Task { try await coordinator.update(reason: .automatic, now: files.now) }
        while await provider.refreshCount == 0 { await Task.yield() }
        let beforeDrive = try await coordinator.update(reason: .beforeDrive, now: files.now)
        XCTAssertEqual(beforeDrive?.revision, 1, "A drive should freeze valid cached data even while the next version downloads.")
        let refreshed = try await update.value
        XCTAssertEqual(refreshed?.revision, 2)
    }

    @MainActor
    func testUnconfiguredEndpointKeepsOfflineCatalogAndMakesNoRequests() async throws {
        let files = try CatalogFiles()
        defer { files.remove() }
        let provider = RefreshProvider(local: files.catalog(revision: 1), remote: files.catalog(revision: 2))
        let coordinator = CatalogRefreshCoordinator(provider: provider, endpointEnabled: false)
        let result = try await coordinator.update(reason: .automatic, now: files.now)
        XCTAssertEqual(result?.revision, 1)
        let count = await provider.refreshCount
        XCTAssertEqual(count, 0)
    }
}

private actor RefreshProvider: CatalogProviding {
    var local: CatalogEnvelope?
    let remote: CatalogEnvelope
    let fails: Bool
    let delay: Duration
    private(set) var refreshCount = 0

    init(local: CatalogEnvelope?, remote: CatalogEnvelope, fails: Bool = false, delay: Duration = .zero) {
        self.local = local
        self.remote = remote
        self.fails = fails
        self.delay = delay
    }

    func load(now: Date) throws -> CatalogEnvelope? {
        if let local { try local.validate(now: now) }
        return local
    }

    func refresh(now: Date) async throws -> CatalogEnvelope {
        refreshCount += 1
        try await Task.sleep(for: delay)
        if fails { throw URLError(.notConnectedToInternet) }
        try remote.validate(now: now)
        local = remote
        return remote
    }
}
