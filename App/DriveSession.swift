import ActivityKit
import Combine
import CoreLocation
import Foundation
import OPPCore
import OPPCatalog
import UIKit

@MainActor
final class DriveSession: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    static let shared = DriveSession()

    @Published private(set) var snapshot = OPPTracker(sections: []).snapshot
    @Published private(set) var isRunning = false
    @Published private(set) var sections: [OPPSection] = []
    @Published private(set) var authorization: CLAuthorizationStatus = .notDetermined
    @Published private(set) var preciseLocation = false
    @Published private(set) var lastFixAt: Date?
    @Published private(set) var gpsMessage: String?
    @Published private(set) var activityID: String?
    @Published var errorMessage: String?
    @Published private(set) var catalog: CatalogEnvelope?
    @Published private(set) var catalogStatus = "Sprawdzanie bazy odcinków…"
    @Published private(set) var catalogDetail = "Dane są przechowywane na telefonie do użycia bez internetu."
    @Published private(set) var isUpdatingCatalog = false
    @Published private(set) var lastCatalogCheckAt: Date?
    @Published private(set) var catalogUpdateMessage: String?

    private let locationManager = CLLocationManager()
    private var tracker = OPPTracker(sections: [])
    private var activity: Activity<OPPActivityAttributes>?
    private var startedAt: Date?
    private var startedMonotonic: ContinuousClock.Instant?
    private var lastFixMonotonic: ContinuousClock.Instant?
    private var watchdogTask: Task<Void, Never>?
    private var lastPublishedAt = Date.distantPast
    private var lastPublishedPhase: OPPActivityAttributes.Phase?
    private var lifecycleBusy = false
    private var lifecycleWaiters: [CheckedContinuation<Void, Never>] = []
    private var publicationTask: Task<Void, Never>?
    private var reconciled = false
    private var clockAnchor: (wall: Date, monotonic: ContinuousClock.Instant)?

    override private init() {
        super.init()
        locationManager.delegate = self
        locationManager.activityType = .automotiveNavigation
        locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        locationManager.distanceFilter = kCLDistanceFilterNone
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.allowsBackgroundLocationUpdates = true
        locationManager.showsBackgroundLocationIndicator = true
        refreshAuthorization()
    }

    var permissionsReady: Bool { authorization == .authorizedAlways && preciseLocation }
    var activityAllowed: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }
    var isGPSFresh: Bool {
        guard let lastFixMonotonic else { return false }
        return lastFixMonotonic.duration(to: .now) <= .seconds(15)
    }
    var catalogReady: Bool { catalog.map { $0.expiresAt > Date() } == true && !sections.isEmpty }
    var catalogSourceName: String? { catalog?.source.name }
    var catalogUpdateStatus: String {
        if isUpdatingCatalog { return "Sprawdzanie aktualizacji…" }
        if let message = catalogUpdateMessage { return message }
        guard CatalogConfiguration.endpoint != nil else { return "Aktualizacje online nie są jeszcze dostępne." }
        if let lastCatalogCheckAt {
            return "Ostatnie sprawdzenie: \(lastCatalogCheckAt.formatted(date: .abbreviated, time: .shortened))."
        }
        return "Aktualizacje są sprawdzane automatycznie."
    }

    func refreshAuthorization() {
        authorization = locationManager.authorizationStatus
        preciseLocation = locationManager.accuracyAuthorization == .fullAccuracy
    }

    func requestLocation() {
        switch authorization {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            locationManager.requestAlwaysAuthorization()
        case .authorizedAlways:
            if !preciseLocation {
                locationManager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "OPPMeasurement")
            }
        default:
            openSettings()
        }
    }

    func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }

    private func acceptCatalog(_ value: CatalogEnvelope?) {
        catalog = value
        sections = value?.activeSections ?? []
        if let value {
            let countryCount = value.activeSectionCountsByCountry.values.filter { $0 > 0 }.count
            catalogStatus = "\(sections.count) odcinków · kraje z danymi: \(countryCount)"
            catalogDetail = "Aktualizacja: \(value.publishedAt.formatted(date: .abbreviated, time: .omitted)). Ważna do \(value.expiresAt.formatted(date: .abbreviated, time: .omitted))."
        } else {
            catalogStatus = "Baza odcinków niedostępna"
            catalogDetail = "Do rozpoczęcia pomiaru potrzebna jest aktualna baza z przebiegiem drogi i kierunkiem jazdy."
        }
    }

    func refreshCatalog() async {
        guard !isRunning, !lifecycleBusy, !isUpdatingCatalog else { return }
        await updateCatalog(reason: .manual)
    }

    func automaticCatalogUpdatesWhileActive() async {
        refreshAuthorization()
        await reconcileOnLaunch()
        while !Task.isCancelled {
            if !isUpdatingCatalog { await updateCatalog(reason: .automatic) }
            do { try await Task.sleep(for: .seconds(CatalogRefreshPolicy.failureInterval)) }
            catch { return }
        }
    }

    private func updateCatalog(reason: CatalogRefreshCoordinator.Reason) async {
        guard !isUpdatingCatalog else { return }
        isUpdatingCatalog = true
        defer { isUpdatingCatalog = false }
        do {
            let updated = try await CatalogRefreshCoordinator.shared.update(reason: reason)
            lastCatalogCheckAt = await CatalogRefreshCoordinator.shared.lastSuccessfulCheck()
            catalogUpdateMessage = nil
            // Freeze the catalog used by a running measurement. New data is
            // persisted now and adopted by the next session.
            if !isRunning && !lifecycleBusy { acceptCatalog(updated) }
        }
        catch {
            // A running measurement keeps both its geometry and its status.
            // Persisted updates are picked up only when a new drive begins.
            if !isRunning && !lifecycleBusy && !Task.isCancelled {
                catalogUpdateMessage = error.localizedDescription
                if !catalogReady { catalogStatus = "Baza odcinków niedostępna"; sections = []; catalog = nil }
            }
        }
    }

    func reconcileOnLaunch() async {
        guard !reconciled else { return }
        reconciled = true
        await acquireLifecycle()
        guard !isRunning else { releaseLifecycle(); return }
        // Never resume an average after process death. Its entry time cannot be trusted.
        for orphan in Activity<OPPActivityAttributes>.activities {
            var state = orphan.content.state
            state.phase = .ended
            state.averageKmh = nil
            state.message = "Poprzednia sesja została przerwana. Rozpocznij nową jazdę."
            await orphan.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .immediate)
        }
        do { acceptCatalog(try await CatalogRepository.shared.load()) }
        catch { acceptCatalog(nil); catalogDetail = error.localizedDescription }
        releaseLifecycle()
    }

    func start() async throws {
        await acquireLifecycle()
        defer { releaseLifecycle() }
        if isRunning, let activity,
           activity.activityState == .active || activity.activityState == .stale,
           let startedMonotonic, startedMonotonic.duration(to: .now) < .seconds(7 * 3600 + 55 * 60) { return }

        refreshAuthorization()
        if !permissionsReady {
            throw OPPError.message("Przed automatyzacją otwórz Zwolnij i ustaw lokalizację Zawsze oraz Dokładna lokalizacja.")
        }
        guard activityAllowed else {
            throw OPPError.message("Włącz Aktywności na żywo dla Zwolnij w Ustawieniach iPhone’a.")
        }

        await finishSession()
        // A valid offline catalog starts immediately. Missing/expired data gets
        // one bounded online repair attempt before GPS or Live Activity starts.
        acceptCatalog(try await CatalogRefreshCoordinator.shared.update(reason: .beforeDrive))
        guard catalogReady else {
            throw OPPError.message("Brak danych odcinków. Zaktualizuj bazę OPP przed rozpoczęciem jazdy.")
        }
        let sessionSections = sections
        tracker = await Task.detached(priority: .userInitiated) { OPPTracker(sections: sessionSections) }.value
        tracker.start()
        snapshot = tracker.snapshot
        gpsMessage = "Oczekiwanie na dokładną lokalizację…"
        lastFixAt = nil
        lastFixMonotonic = nil
        let now = Date()
        startedAt = now
        startedMonotonic = .now
        clockAnchor = (now, ContinuousClock.now)
        let attributes = OPPActivityAttributes(sessionID: UUID(), sessionStartedAt: now)
        let initialState = contentState()
        // Must be called from foreground or a system-executed LiveActivityIntent.
        let newActivity: Activity<OPPActivityAttributes>
        do {
            newActivity = try Activity.request(attributes: attributes,
                                               content: ActivityContent(state: initialState, staleDate: now.addingTimeInterval(45)),
                                               pushType: nil)
        } catch {
            tracker.stop()
            snapshot = tracker.snapshot
            startedAt = nil
            startedMonotonic = nil
            clockAnchor = nil
            gpsMessage = nil
            throw error
        }
        activity = newActivity
        activityID = newActivity.id
        isRunning = true
        lastPublishedAt = now
        lastPublishedPhase = initialState.phase
        UserDefaults.standard.set(now, forKey: "lastSessionStart")
        locationManager.startUpdatingLocation()
        runWatchdog()
        // Download newer data opportunistically without swapping this tracker.
        Task { await updateCatalog(reason: .automatic) }
    }

    func stop() async {
        await acquireLifecycle()
        defer { releaseLifecycle() }
        await finishSession()
        // A catalog downloaded during the drive becomes visible only after
        // that drive has stopped. No live average crosses catalog revisions.
        acceptCatalog(try? await CatalogRepository.shared.load())
    }

    // FIFO serialization survives actor reentrancy at ActivityKit await points.
    // A disconnect arriving during startup must never be silently discarded.
    private func acquireLifecycle() async {
        if lifecycleBusy {
            await withCheckedContinuation { lifecycleWaiters.append($0) }
        } else { lifecycleBusy = true }
    }

    private func releaseLifecycle() {
        if lifecycleWaiters.isEmpty { lifecycleBusy = false }
        else { lifecycleWaiters.removeFirst().resume() }
    }

    private func finishSession() async {
        watchdogTask?.cancel()
        watchdogTask = nil
        locationManager.stopUpdatingLocation()
        isRunning = false
        publicationTask?.cancel()
        await publicationTask?.value
        publicationTask = nil
        lastFixAt = nil
        lastFixMonotonic = nil
        gpsMessage = nil
        startedAt = nil
        startedMonotonic = nil
        clockAnchor = nil
        tracker.stop()
        snapshot = tracker.snapshot
        for current in Activity<OPPActivityAttributes>.activities {
            var finalState = current.content.state
            finalState.phase = .ended
            finalState.averageKmh = nil
            finalState.message = "Sesja jazdy zakończona"
            await current.end(ActivityContent(state: finalState, staleDate: nil), dismissalPolicy: .immediate)
        }
        activity = nil
        activityID = nil
        UserDefaults.standard.removeObject(forKey: "lastSessionStart")
    }

    private func runWatchdog() {
        watchdogTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled, let self, self.isRunning else { return }
                if self.resetAfterClockChange(now: Date()) { continue }
                if !self.catalogReady {
                    await self.stop()
                    self.errorMessage = "Baza odcinków utraciła ważność. Zaktualizuj dane przed kolejną sesją."
                    return
                }
                // Leave headroom before ActivityKit's 8-hour maximum.
                if let start = self.startedMonotonic, start.duration(to: .now) >= .seconds(7 * 3600 + 55 * 60) {
                    await self.stop()
                    self.errorMessage = "Sesja zakończona po 7 godz. 55 min. Rozpocznij nową sesję."
                    return
                }
                if let current = self.activity,
                   current.activityState == .dismissed || current.activityState == .ended {
                    await self.stop()
                    return
                }
                if !self.isGPSFresh {
                    if self.lastFixAt == nil, let start = self.startedMonotonic,
                       start.duration(to: .now) < .seconds(30) { continue }
                    if self.gpsMessage != "Brak świeżej pozycji GPS. Pomiar chwilowo niedostępny." {
                        self.invalidateLocation("Brak świeżej pozycji GPS. Pomiar chwilowo niedostępny.")
                    }
                }
                // No heartbeat that would make old measurements look fresh.
            }
        }
    }

    private func consume(_ fix: LocationFix) {
        guard isRunning else { return }
        let receivedAt = Date()
        if resetAfterClockChange(now: receivedAt) { return }
        if let lastFixAt, fix.timestamp <= lastFixAt { return }
        let age = Date().timeIntervalSince(fix.timestamp)
        guard age >= -2, age <= 10, fix.horizontalAccuracy > 0, fix.horizontalAccuracy <= 35 else {
            invalidateLocation("Pozycja GPS jest niedokładna lub nieaktualna.")
            return
        }
        lastFixAt = fix.timestamp
        lastFixMonotonic = ContinuousClock.now - .seconds(max(0, age))
        gpsMessage = nil
        snapshot = tracker.process(fix)
        publish(staleDate: fix.timestamp.addingTimeInterval(20))
    }

    private func resetAfterClockChange(now: Date) -> Bool {
        guard let anchor = clockAnchor else { return false }
        let duration = anchor.monotonic.duration(to: .now).components
        let monotonicElapsed = Double(duration.seconds) + Double(duration.attoseconds) / 1e18
        guard abs(now.timeIntervalSince(anchor.wall) - monotonicElapsed) > 2 else { return false }
        invalidateLocation("Zmieniono czas systemowy. Bieżący pomiar został przerwany.")
        lastFixAt = nil
        lastFixMonotonic = nil
        // Never combine fixes from two time bases, even when GPS is silent.
        tracker.stop()
        tracker.start()
        clockAnchor = (now, .now)
        return true
    }

    private func invalidateLocation(_ message: String) {
        guard isRunning else { return }
        gpsMessage = message
        snapshot = tracker.reportLocationUnavailable(message: message)
        publish(staleDate: Date().addingTimeInterval(20), force: true)
    }

    private func publish(staleDate: Date, force: Bool = false) {
        let state = contentState()
        let changedPhase = lastPublishedPhase != state.phase
        guard force || changedPhase || Date().timeIntervalSince(lastPublishedAt) >= 5 else { return }
        lastPublishedAt = Date()
        lastPublishedPhase = state.phase
        guard let targetID = activity?.id else { return }
        let content = ActivityContent(state: state, staleDate: staleDate)
        let shouldAlert = changedPhase && (state.phase == .measuring || state.phase == .completed)
        let previous = publicationTask
        publicationTask = Task { [weak self] in
            await previous?.value
            guard !Task.isCancelled, let self, self.isRunning, self.activity?.id == targetID else { return }
            // Only entry/exit alerts; never alert for each speed update.
            let alert: AlertConfiguration? = shouldAlert
                ? AlertConfiguration(title: state.phase == .measuring ? "Początek OPP" : "Koniec OPP",
                                     body: "Sprawdź aktualny pomiar w CarPlay Dashboard.", sound: .default)
                : nil
            await Self.updateActivity(id: targetID, content: content, alert: alert)
        }
    }

    // Activity is not Sendable in the SDK. Resolve its handle inside a
    // nonisolated worker instead of passing a main-actor-owned handle across.
    nonisolated private static func updateActivity(
        id: String, content: ActivityContent<OPPActivityAttributes.ContentState>, alert: AlertConfiguration?
    ) async {
        guard let target = Activity<OPPActivityAttributes>.activities.first(where: { $0.id == id }) else { return }
        await target.update(content, alertConfiguration: alert)
    }

    private func contentState() -> OPPActivityAttributes.ContentState {
        let phase = OPPActivityAttributes.Phase(rawValue: snapshot.phase.rawValue) ?? .monitoring
        let message = sections.isEmpty
            ? "Brak aktualnych danych odcinków."
            : snapshot.message
        return OPPActivityAttributes.ContentState(
            phase: phase, sectionName: snapshot.sectionName ?? "Monitorowanie OPP",
            averageKmh: snapshot.averageSpeedKmh, limitKmh: snapshot.speedLimitKmh,
            remainingMeters: snapshot.remainingMeters, updatedAt: lastFixAt ?? Date(), message: message)
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        refreshAuthorization()
        if isRunning && !permissionsReady {
            Task {
                await stop()
                errorMessage = "Sesja zatrzymana: zmieniono uprawnienia lokalizacji."
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for location in locations.sorted(by: { $0.timestamp < $1.timestamp }) {
            consume(LocationFix(coordinate: Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude),
                                timestamp: location.timestamp, horizontalAccuracy: location.horizontalAccuracy,
                                speedMetersPerSecond: location.speed >= 0 ? location.speed : nil))
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        invalidateLocation("Lokalizacja niedostępna: \(error.localizedDescription)")
        if let clError = error as? CLError, clError.code == .denied {
            Task { await stop() }
        }
    }
}
