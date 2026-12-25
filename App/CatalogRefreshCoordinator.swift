import BackgroundTasks
import Foundation
import OPPCatalog

protocol CatalogProviding: Sendable {
    func load(now: Date) async throws -> CatalogEnvelope?
    func refresh(now: Date) async throws -> CatalogEnvelope
}

extension CatalogRepository: CatalogProviding {}

/// The policy is stored independently from the catalog: checking a server never
/// changes a source snapshot, expiry date, or the database used by a live drive.
struct CatalogRefreshPolicy: Codable, Equatable, Sendable {
    var lastSuccess: Date?
    var lastFailure: Date?
    static let successInterval: TimeInterval = 6 * 60 * 60
    static let failureInterval: TimeInterval = 30 * 60

    func isDue(now: Date, hasUsableCatalog: Bool) -> Bool {
        if let lastFailure, (0..<Self.failureInterval).contains(now.timeIntervalSince(lastFailure)) { return false }
        if !hasUsableCatalog { return true }
        if let lastSuccess, (0..<Self.successInterval).contains(now.timeIntervalSince(lastSuccess)) { return false }
        // Future markers (for example after a wall-clock change) cannot defer
        // checks forever. Validation still decides which data can be used.
        return true
    }
}

actor CatalogRefreshCoordinator {
    enum Reason: Sendable, Equatable { case automatic, background, manual, beforeDrive }
    static let shared = CatalogRefreshCoordinator(
        provider: CatalogRepository.shared,
        stateURL: URL.applicationSupportDirectory.appending(path: "catalog-refresh-v1.json"),
        endpointEnabled: CatalogConfiguration.endpoint != nil
    )

    private let provider: any CatalogProviding
    private let stateURL: URL?
    private let endpointEnabled: Bool
    private let requestTimeout: Duration
    private var policy: CatalogRefreshPolicy
    private var inFlight: Task<CatalogEnvelope, any Error>?
    private var inFlightID: UUID?
    private var backgroundOnly = false

    init(provider: any CatalogProviding, stateURL: URL? = nil, endpointEnabled: Bool = true, requestTimeout: Duration = .seconds(15)) {
        self.provider = provider
        self.stateURL = stateURL
        self.endpointEnabled = endpointEnabled
        self.requestTimeout = requestTimeout
        if let stateURL, let data = try? Data(contentsOf: stateURL), data.count <= 4_096,
           let saved = try? JSONDecoder().decode(CatalogRefreshPolicy.self, from: data),
           [saved.lastSuccess, saved.lastFailure].allSatisfy({ $0?.timeIntervalSince1970.isFinite ?? true }) {
            policy = saved
        } else { policy = CatalogRefreshPolicy() }
    }

    func update(reason: Reason, now: Date = Date()) async throws -> CatalogEnvelope? {
        try Task.checkCancellation()
        // A background download must never delay a drive that already has valid
        // offline data. The tracker will freeze this exact version for the drive.
        var local: CatalogEnvelope?
        if reason == .beforeDrive {
            local = try? await provider.load(now: now)
            if let local, local.expiresAt > now, !local.activeSections.isEmpty { return local }
        }
        if let inFlight {
            if reason != .background { backgroundOnly = false }
            let value = try await inFlight.value
            try Task.checkCancellation()
            return value
        }
        if reason != .beforeDrive { local = try? await provider.load(now: now) }
        // Actor reentrancy: another caller may have started a download while the
        // repository was being read. Every entry point shares that download.
        if let inFlight {
            if reason != .background { backgroundOnly = false }
            let value = try await inFlight.value
            try Task.checkCancellation()
            return value
        }
        let usable = local.map { $0.expiresAt > now && !$0.activeSections.isEmpty } == true
        if reason == .beforeDrive, usable { return local }
        if !endpointEnabled {
            if reason == .manual || !usable {
                throw OPPError.message("Aktualizacje online nie są jeszcze dostępne. Dołączona baza działa do podanej daty ważności.")
            }
            return local
        }
        if reason == .automatic || reason == .background {
            guard policy.isDue(now: now, hasUsableCatalog: usable) else { return local }
        }
        let provider = provider
        let timeout = requestTimeout
        let token = UUID()
        let task = Task<CatalogEnvelope, any Error> {
            try await withThrowingTaskGroup(of: CatalogEnvelope.self) { group in
                group.addTask { try await provider.refresh(now: now) }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    throw URLError(.timedOut)
                }
                defer { group.cancelAll() }
                guard let catalog = try await group.next() else { throw CancellationError() }
                return catalog
            }
        }
        inFlight = task
        inFlightID = token
        backgroundOnly = reason == .background
        do {
            let catalog = try await task.value
            if inFlightID == token {
                inFlight = nil
                inFlightID = nil
                backgroundOnly = false
                policy.lastSuccess = now
                policy.lastFailure = nil
                savePolicy()
            }
            try Task.checkCancellation()
            return catalog
        } catch {
            if inFlightID == token {
                inFlight = nil
                inFlightID = nil
                backgroundOnly = false
                if !(error is CancellationError) && (error as? URLError)?.code != .cancelled {
                    policy.lastFailure = now
                    savePolicy()
                }
            }
            // Pre-drive repair fails closed. Automatic failures are reported to
            // the caller while the previously validated catalog stays on disk.
            throw error
        }
    }

    func cancelUnsharedBackgroundRefresh() {
        if backgroundOnly { inFlight?.cancel() }
    }

    func lastSuccessfulCheck() -> Date? { policy.lastSuccess }

    private func savePolicy() {
        guard let stateURL else { return }
        do {
            let data = try JSONEncoder().encode(policy)
            try FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: stateURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            // Losing scheduling metadata may trigger an extra check after restart;
            // it must not invalidate an otherwise usable catalog.
        }
    }
}

enum CatalogBackgroundRefresh {
    static let identifier = "pl.9bits.opppilot.prototype.catalog-refresh"

    @MainActor
    static func scheduleNext() {
        guard CatalogConfiguration.endpoint != nil else { return }
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date().addingTimeInterval(CatalogRefreshPolicy.successInterval)
        // iOS controls delivery and can disable background refresh. Foreground
        // and pre-drive checks remain independent of this best-effort request.
        try? BGTaskScheduler.shared.submit(request)
    }

    static func perform() async {
        await scheduleNext()
        await withTaskCancellationHandler {
            _ = try? await CatalogRefreshCoordinator.shared.update(reason: .background)
        } onCancel: {
            Task { await CatalogRefreshCoordinator.shared.cancelUnsharedBackgroundRefresh() }
        }
    }
}
