import Foundation
import OPPCatalog

// No provider credentials belong in the app. A licensed backend publishes the
// normalized catalog described by OPPCatalog; requests never include location.
enum OPPError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let text): return text }
    }
}

enum CatalogConfiguration {
    static var endpoint: URL? {
        guard let value = Bundle.main.object(forInfoDictionaryKey: "OPPCatalogURL") as? String,
              !value.isEmpty, !value.contains("$("), let url = URL(string: value),
              url.scheme == "https", url.host != nil, url.user == nil, url.password == nil else { return nil }
        return url
    }
    static var datasetID: String { "opp-europe-passenger" }
}

actor CatalogRepository {
    static let shared = CatalogRepository(
        cacheURL: URL.applicationSupportDirectory.appending(path: "catalog-v1.cache"),
        bundleURL: Bundle.main.url(forResource: "catalog", withExtension: "json"),
        endpoint: CatalogConfiguration.endpoint,
        datasetID: CatalogConfiguration.datasetID
    )

    private let maxBytes = CatalogEnvelope.maximumDataBytes
    private let maximumCacheBytes = 30_000_000 // Base64 payload plus wrapper metadata.
    private let cacheURL: URL
    private let bundleURL: URL?
    private let endpoint: URL?
    private let expectedDatasetID: String
    private let session: URLSession
    private let ownsSession: Bool

    // This is a version checkpoint, never a source of active/expired tracking
    // data or conditional request headers. It also covers bundled revisions.
    private var checkpoint: CatalogEnvelope?
    private var highestSeenRevision = 0
    private var conflictedRevision: Int?

    private struct CacheRecord: Codable, Sendable {
        let data: Data
        let etag: String?
        let datasetID: String
        let revision: Int
    }

    private enum Origin: Equatable { case cache, bundle }

    private struct Candidate {
        let record: CacheRecord
        let catalog: CatalogEnvelope
        let origin: Origin
        let isFresh: Bool
    }

    /// Internal injection point for deterministic repository tests. The shipped
    /// singleton obtains its URLs and dataset identity from app configuration.
    init(cacheURL: URL, bundleURL: URL?, endpoint: URL?, datasetID: String, session: URLSession? = nil) {
        self.cacheURL = cacheURL
        self.bundleURL = bundleURL
        self.endpoint = endpoint
        expectedDatasetID = datasetID
        if let session {
            self.session = session
            ownsSession = false
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForResource = 30
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: configuration)
            ownsSession = true
        }
    }

    deinit {
        if ownsSession { session.invalidateAndCancel() }
    }

    func load(now: Date = Date()) throws -> CatalogEnvelope? {
        try selectCandidate(now: now)?.catalog
    }

    func refresh(now: Date = Date()) async throws -> CatalogEnvelope {
        let started = ContinuousClock.now
        func evaluationDate() -> Date {
            let elapsed = started.duration(to: .now).components
            return now.addingTimeInterval(Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
        }
        guard let endpoint, Self.isValidEndpoint(endpoint) else {
            throw OPPError.message("Aktualizacje online nie są jeszcze dostępne. Dołączona baza działa do podanej daty ważności.")
        }
        // A broken/expired local file must not prevent an unconditional repair
        // download. selectCandidate still retains only validated checkpoints.
        let current = try? selectCandidate(now: now)
        let conditional = current.flatMap { candidate in
            candidate.origin == .cache && candidate.record.etag != nil ? candidate : nil
        }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let etag = conditional?.record.etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse,
              let responseURL = http.url, Self.isValidEndpoint(responseURL),
              responseURL.host?.lowercased() == endpoint.host?.lowercased(),
              (responseURL.port ?? 443) == (endpoint.port ?? 443) else {
            throw OPPError.message("Nieprawidłowa odpowiedź źródła danych.")
        }
        if http.statusCode == 304 {
            let responseDate = evaluationDate()
            guard let conditional else {
                throw OPPError.message("Źródło danych potwierdziło bazę, której nie ma w ważnej pamięci podręcznej.")
            }
            // Revalidate the exact record used for the request, including its
            // wrapper and app identity. Re-read disk/bundle to catch changes
            // during the network await and return a newer candidate if present.
            let revalidated = try validateRecord(conditional.record, origin: .cache, now: responseDate)
            guard revalidated.isFresh, let latest = try selectCandidate(now: responseDate) else { throw CatalogError.expired }
            return latest.catalog
        }
        guard http.statusCode == 200 else {
            throw OPPError.message("Nie udało się pobrać bazy OPP (kod \(http.statusCode)). Ostatnia ważna baza pozostaje na telefonie.")
        }
        guard response.expectedContentLength <= maxBytes else {
            throw OPPError.message("Otrzymana baza przekracza dozwolony rozmiar.")
        }
        // Static catalog hosts (including GitHub's raw-content service) may
        // label .json files as text/plain. Every byte still passes the exact
        // same bounded JSON decoder, schema, identity and revision validation.
        guard ["application/json", "text/plain"].contains(http.mimeType?.lowercased() ?? "") else {
            throw OPPError.message("Źródło danych zwróciło nieobsługiwany format.")
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < maxBytes else { throw OPPError.message("Otrzymana baza przekracza dozwolony rozmiar.") }
            data.append(byte)
        }
        let responseDate = evaluationDate()
        let catalog = try CatalogEnvelope.decode(data: data, now: responseDate)
        try verifyIdentity(catalog)
        // Another actor call could have installed a newer file during download.
        // Include both local sources again before checking monotonic revisions.
        _ = try? selectCandidate(now: responseDate)
        try checkRevision(catalog)
        let receivedETag = http.value(forHTTPHeaderField: "ETag")
        let safeETag = receivedETag.flatMap { Self.isValidETag($0) ? $0 : nil }
        let updated = CacheRecord(data: data, etag: safeETag,
                                  datasetID: catalog.datasetID, revision: catalog.revision)
        let validated = try validateRecord(updated, origin: .cache, now: responseDate)
        guard validated.isFresh else { throw CatalogError.expired }
        let encoded = try JSONEncoder().encode(updated)
        try FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoded.write(to: cacheURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        checkpoint = catalog
        highestSeenRevision = catalog.revision
        conflictedRevision = nil
        return catalog
    }

    /// Prefer the newest validated revision, regardless of which local source
    /// contains it. An expired newer revision blocks rollback to an older bundle.
    private func selectCandidate(now: Date) throws -> Candidate? {
        var candidates: [Candidate] = []
        var errors: [any Error] = []
        if FileManager.default.fileExists(atPath: cacheURL.path) {
            do {
                let raw = try readFile(cacheURL, maximumBytes: maximumCacheBytes)
                let wrapped = try JSONDecoder().decode(CacheRecord.self, from: raw)
                candidates.append(try validateRecord(wrapped, origin: .cache, now: now))
            } catch { errors.append(error) }
        }
        if let bundleURL, FileManager.default.fileExists(atPath: bundleURL.path) {
            do {
                let data = try readFile(bundleURL, maximumBytes: maxBytes)
                let catalog = try decodePossiblyExpired(data, now: now)
                try verifyIdentity(catalog)
                let wrapped = CacheRecord(data: data, etag: nil, datasetID: catalog.datasetID, revision: catalog.revision)
                candidates.append(Candidate(record: wrapped, catalog: catalog, origin: .bundle, isFresh: catalog.expiresAt > now))
            } catch { errors.append(error) }
        }

        let highestRevision = max(highestSeenRevision, candidates.map(\.catalog.revision).max() ?? 0)
        highestSeenRevision = highestRevision
        let newest = candidates.filter { $0.catalog.revision == highestRevision }
        let knownCatalog = checkpoint?.revision == highestRevision ? checkpoint : newest.first?.catalog
        if let knownCatalog {
            guard conflictedRevision != highestRevision,
                  newest.allSatisfy({ $0.catalog == knownCatalog }) else {
                conflictedRevision = highestRevision
                throw immutableRevisionError()
            }
            // Only fully validated metadata/payload can become a checkpoint.
            checkpoint = knownCatalog
            conflictedRevision = nil
        }
        if let selected = newest.first(where: { $0.isFresh && $0.origin == .cache })
            ?? newest.first(where: \.isFresh) {
            return selected
        }
        if let knownCatalog {
            if knownCatalog.expiresAt <= now { throw CatalogError.expired }
            throw OPPError.message("Brak ważnej kopii najnowszej bazy. Starsza wersja nie zostanie przywrócona.")
        }
        if highestSeenRevision > 0 {
            throw OPPError.message("Brak ważnej kopii najnowszej bazy. Starsza wersja nie zostanie przywrócona.")
        }
        if !errors.isEmpty {
            throw OPPError.message("Zapisana baza OPP jest uszkodzona lub nie pasuje do aplikacji. Pobierz aktualne dane.")
        }
        return nil
    }

    private func validateRecord(_ record: CacheRecord, origin: Origin, now: Date) throws -> Candidate {
        guard record.data.count <= maxBytes else { throw CatalogError.dataTooLarge }
        let catalog = try decodePossiblyExpired(record.data, now: now)
        try verifyIdentity(catalog)
        guard record.datasetID == catalog.datasetID, record.revision == catalog.revision,
              record.etag.map(Self.isValidETag) ?? true else {
            throw OPPError.message("Zapisana baza nie przeszła weryfikacji. Pobierz ją ponownie.")
        }
        return Candidate(record: record, catalog: catalog, origin: origin, isFresh: catalog.expiresAt > now)
    }

    private func decodePossiblyExpired(_ data: Data, now: Date) throws -> CatalogEnvelope {
        do { return try CatalogEnvelope.decode(data: data, now: now) }
        catch CatalogError.expired {
            // An expiration error alone is not validation: re-run the entire
            // shared validator at publication time before trusting a revision.
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let publishedString = object["publishedAt"] as? String else { throw CatalogError.expired }
            let published = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(publishedString))
                ?? (try? Date.ISO8601FormatStyle(includingFractionalSeconds: false).parse(publishedString))
            guard let published else { throw CatalogError.expired }
            return try CatalogEnvelope.decode(data: data, now: published)
        }
    }

    private func checkRevision(_ catalog: CatalogEnvelope) throws {
        guard catalog.revision >= highestSeenRevision else {
            throw OPPError.message("Źródło zwróciło starszą wersję bazy. Zachowano dotychczasowe dane.")
        }
        if catalog.revision == conflictedRevision { throw immutableRevisionError() }
        guard let checkpoint else { return }
        if catalog.revision == checkpoint.revision, catalog != checkpoint { throw immutableRevisionError() }
    }

    private func immutableRevisionError() -> OPPError {
        .message("Źródło zmieniło treść istniejącej rewizji bazy. Wymagana jest nowsza rewizja; dotychczasowe dane pozostają bez zmian.")
    }

    private func verifyIdentity(_ catalog: CatalogEnvelope) throws {
        guard catalog.datasetID == expectedDatasetID else {
            throw OPPError.message("Baza danych nie jest przeznaczona dla tej aplikacji.")
        }
    }

    private func readFile(_ url: URL, maximumBytes: Int) throws -> Data {
        guard url.isFileURL else { throw OPPError.message("Nieprawidłowa lokalizacja zapisanej bazy.") }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let chunk = try handle.read(upToCount: min(1_048_576, maximumBytes - data.count + 1)), !chunk.isEmpty {
            data.append(chunk)
            guard data.count <= maximumBytes else { throw CatalogError.dataTooLarge }
        }
        return data
    }

    private static func isValidEndpoint(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https" && url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    private static func isValidETag(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= 1_024 else { return false }
        return value.range(of: #"\A(?:W/)?"[\x21\x23-\x7E]*"\z"#, options: .regularExpression) != nil
    }
}
