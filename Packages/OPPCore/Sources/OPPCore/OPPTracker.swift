import Foundation

/// Conservatively estimates an OPP average from a verified directional route.
/// Ambiguous or interrupted measurements are discarded rather than invented.
public struct OPPTracker: Sendable {
    private struct Route: Sendable {
        let section: OPPSection
        let geometry: RouteGeometry
        var length: Double { section.measurementLengthMeters ?? geometry.length }
        var distanceScale: Double { length / geometry.length }
    }

    private struct GateCrossing: Sendable {
        let timestamp: Date
    }

    private struct EntryEvidence: Sendable {
        let anchor: LocationFix
        var crossing: GateCrossing?
    }

    private struct Measurement: Sendable {
        let routeIndex: Int
        let enteredAt: Date
        var previousProgress: Double
        var filteredProgress: Double
        var furthestProgress: Double
        var exitCrossing: GateCrossing?
    }

    private let routes: [Route]
    private var running = false
    private var previousFix: LocationFix?
    private var latestTimestamp: Date?
    private var measurement: Measurement?
    private var entryEvidence: [Int: EntryEvidence] = [:]
    private let corridorMeters = 35.0
    private let entryCorridorMeters = 20.0
    private let maximumAccuracyMeters = 25.0
    private let maximumEntryAccuracyMeters = 15.0
    private let maximumGapSeconds = 12.0
    private let maximumSpeedMetersPerSecond = 80.0

    public private(set) var snapshot: TrackerSnapshot

    public init(sections: [OPPSection]) {
        self.routes = sections.compactMap { section in
            guard (try? section.validate()) != nil,
                  let geometry = RouteGeometry(path: section.path) else { return nil }
            return Route(section: section, geometry: geometry)
        }
        self.snapshot = TrackerSnapshot(phase: .idle, message: "Sesja jazdy jest wyłączona.")
    }

    public mutating func start() {
        guard !running else { return }
        running = true
        previousFix = nil
        latestTimestamp = nil
        measurement = nil
        entryEvidence.removeAll()
        snapshot = monitoringSnapshot()
    }

    public mutating func stop() {
        running = false
        previousFix = nil
        latestTimestamp = nil
        measurement = nil
        entryEvidence.removeAll()
        snapshot = TrackerSnapshot(phase: .idle, message: "Sesja jazdy zakończona.")
    }

    /// Call from a location watchdog or delegate error. A later fix cannot
    /// resume the interrupted average; it must show a fresh, reliable entry.
    @discardableResult
    public mutating func reportLocationUnavailable(
        message: String = "Brak aktualnej lokalizacji. Pomiar przerwany; wymagany ponowny wjazd na odcinek."
    ) -> TrackerSnapshot {
        guard running else { return snapshot }
        invalidate(message)
        return snapshot
    }

    @discardableResult
    public mutating func process(_ fix: LocationFix) -> TrackerSnapshot {
        guard running else { return snapshot }

        // The adapter must independently check receipt age and wall-clock jumps
        // against a monotonic clock. Older CLLocation batches are ignored here.
        if let latestTimestamp, fix.timestamp <= latestTimestamp { return snapshot }
        if fix.timestamp.timeIntervalSince1970.isFinite { latestTimestamp = fix.timestamp }

        guard fix.coordinate.isValid,
              fix.timestamp.timeIntervalSince1970.isFinite,
              fix.horizontalAccuracy.isFinite,
              fix.horizontalAccuracy > 0,
              fix.horizontalAccuracy <= maximumAccuracyMeters else {
            invalidate("Słaby sygnał GPS. Pomiar przerwany; wymagany ponowny wjazd na odcinek.")
            return snapshot
        }

        let prior = previousFix
        previousFix = fix
        if snapshot.phase == .completed { snapshot = monitoringSnapshot() }
        guard let prior else { return snapshot }
        let interval = fix.timestamp.timeIntervalSince(prior.timestamp)
        guard interval <= maximumGapSeconds else {
            invalidate("Przerwa w lokalizacji. Pomiar przerwany; wymagany ponowny wjazd na odcinek.")
            return snapshot
        }

        let displacement = RouteGeometry.distanceBetween(prior.coordinate, fix.coordinate)
        let noiseAllowance = min(prior.horizontalAccuracy + fix.horizontalAccuracy, 20)
        guard displacement <= maximumSpeedMetersPerSecond * interval + noiseAllowance else {
            invalidate("Skok pozycji GPS. Pomiar przerwany; wymagany ponowny wjazd na odcinek.")
            return snapshot
        }

        if let measurement {
            updateMeasurement(measurement, prior: prior, fix: fix)
        } else {
            findEntry(prior: prior, fix: fix)
        }
        return snapshot
    }

    private mutating func findEntry(prior: LocationFix, fix: LocationFix) {
        var candidates: [(index: Int, crossing: GateCrossing)] = []
        var plausibleCrossings = 0
        var ambiguousEntry = false
        for (index, route) in routes.enumerated() {
            // Cached projection factors make this O(1), with no trigonometry
            // and no route-vertex traversal for the rest of the country.
            let beforeGate = route.geometry.point(prior.coordinate)
            let afterGate = route.geometry.point(fix.coordinate)
            let beforeNearby = abs(beforeGate.x) <= 150 && abs(beforeGate.y) <= 150
            let afterNearby = abs(afterGate.x) <= 150 && abs(afterGate.y) <= 150
            guard beforeNearby || afterNearby else {
                entryEvidence[index] = nil
                continue
            }
            let beforeMatch = route.geometry.match(prior.coordinate, accuracy: prior.horizontalAccuracy)
            let afterMatch = route.geometry.match(fix.coordinate, accuracy: fix.horizontalAccuracy)
            let before = beforeMatch.projection
            let after = afterMatch.projection
            let nearEntry = before.progress < 100 && after.progress < 100 &&
                before.progress >= -100 && after.progress >= -100
            let hasPotentialCrossing = before.progress < 0 && after.progress >= 0
            guard prior.horizontalAccuracy <= maximumEntryAccuracyMeters,
                  fix.horizontalAccuracy <= maximumEntryAccuracyMeters,
                  nearEntry,
                  before.lateralDistance + prior.horizontalAccuracy <= entryCorridorMeters,
                  after.lateralDistance + fix.horizontalAccuracy <= entryCorridorMeters else {
                entryEvidence[index] = nil
                continue
            }
            guard !beforeMatch.isAmbiguous, !afterMatch.isAmbiguous else {
                if hasPotentialCrossing || entryEvidence[index] != nil { ambiguousEntry = true }
                entryEvidence[index] = nil
                continue
            }

            let beforeMargin = max(8, prior.horizontalAccuracy * 2)
            let afterMargin = max(8, fix.horizontalAccuracy * 2)
            if before.progress <= -beforeMargin {
                entryEvidence[index] = EntryEvidence(anchor: prior, crossing: nil)
            }
            guard var evidence = entryEvidence[index] else { continue }
            guard fix.timestamp.timeIntervalSince(evidence.anchor.timestamp) <= 60 else {
                entryEvidence[index] = nil
                continue
            }
            if after.progress <= -afterMargin {
                entryEvidence[index] = EntryEvidence(anchor: fix, crossing: nil)
                continue
            }
            if hasPotentialCrossing {
                let fraction = -before.progress / (after.progress - before.progress)
                evidence.crossing = GateCrossing(timestamp: prior.timestamp.addingTimeInterval(
                    fix.timestamp.timeIntervalSince(prior.timestamp) * fraction
                ))
            }
            if after.progress < 0 { evidence.crossing = nil }
            entryEvidence[index] = evidence
            guard let crossing = evidence.crossing else { continue }
            guard route.geometry.entryDirectionIsConsistent(from: evidence.anchor.coordinate, to: fix.coordinate),
                  hasCredibleEntryMovement(anchor: evidence.anchor, current: fix) else {
                if after.progress >= afterMargin { entryEvidence[index] = nil }
                continue
            }
            plausibleCrossings += 1
            guard after.progress >= afterMargin else { continue }
            candidates.append((index, crossing))
        }

        // Never pick the first database record when several sections plausibly
        // start at the same place. Source disambiguation is required instead.
        if ambiguousEntry || (!candidates.isEmpty && plausibleCrossings > 1) {
            invalidate("Niejednoznaczny wjazd na OPP. Pomiar nie został rozpoczęty.")
            return
        }
        guard let candidate = candidates.first else { return }
        let route = routes[candidate.index]
        let before = route.geometry.match(prior.coordinate, accuracy: prior.horizontalAccuracy).projection
        let state = Measurement(routeIndex: candidate.index, enteredAt: candidate.crossing.timestamp,
                                previousProgress: before.progress, filteredProgress: 0,
                                furthestProgress: 0, exitCrossing: nil)
        entryEvidence.removeAll()
        measurement = state
        updateMeasurement(state, prior: prior, fix: fix)
    }

    private func hasCredibleEntryMovement(anchor: LocationFix, current: LocationFix) -> Bool {
        let distance = RouteGeometry.distanceBetween(anchor.coordinate, current.coordinate)
        guard distance >= max(16, 2 * max(anchor.horizontalAccuracy, current.horizontalAccuracy)) else { return false }
        if let beforeSpeed = validSpeed(anchor), let afterSpeed = validSpeed(current),
           beforeSpeed < 0.25 && afterSpeed < 0.25 { return false }
        return true
    }

    private func validSpeed(_ fix: LocationFix) -> Double? {
        guard let speed = fix.speedMetersPerSecond, speed.isFinite, speed >= 0 else { return nil }
        return speed
    }

    private mutating func updateMeasurement(_ original: Measurement, prior: LocationFix, fix: LocationFix) {
        var state = original
        let route = routes[state.routeIndex]
        let match = route.geometry.match(fix.coordinate, accuracy: fix.horizontalAccuracy)
        let projection = match.projection
        guard !match.isAmbiguous else {
            invalidate("Niejednoznaczne dopasowanie do drogi. Pomiar przerwany.")
            return
        }
        guard projection.lateralDistance + fix.horizontalAccuracy <= corridorMeters else {
            invalidate("Poza trasą odcinka. Pomiar przerwany; wymagany ponowny wjazd.")
            return
        }
        guard projection.progress >= -10,
              projection.progress >= state.furthestProgress - max(15, fix.horizontalAccuracy * 2) else {
            invalidate("Zmiana kierunku lub błędna pozycja. Pomiar przerwany.")
            return
        }

        let interval = fix.timestamp.timeIntervalSince(prior.timestamp)
        guard projection.progress - state.previousProgress <= maximumSpeedMetersPerSecond * interval + 20 else {
            invalidate("Niejednoznaczne dopasowanie do trasy. Pomiar przerwany.")
            return
        }

        let stationary = (validSpeed(prior).map { $0 < 0.25 } ?? false) &&
            (validSpeed(fix).map { $0 < 0.25 } ?? false)
        var progress = projection.progress
        if stationary {
            let noise = max(8, prior.horizontalAccuracy + fix.horizontalAccuracy)
            guard abs(progress - state.filteredProgress) <= noise else {
                invalidate("Pozycja GPS nie zgadza się z postojem. Pomiar przerwany.")
                return
            }
            progress = state.filteredProgress
        }

        if !stationary, state.previousProgress < route.geometry.length,
           projection.progress >= route.geometry.length {
            let fraction = (route.geometry.length - state.previousProgress) /
                (projection.progress - state.previousProgress)
            state.exitCrossing = GateCrossing(timestamp: prior.timestamp.addingTimeInterval(interval * fraction))
        }
        if projection.progress < route.geometry.length { state.exitCrossing = nil }
        let exitMargin = max(8, fix.horizontalAccuracy * 2)
        let complete = !stationary && projection.progress >= route.geometry.length + exitMargin &&
            state.exitCrossing != nil
        let sampledAt = complete ? state.exitCrossing!.timestamp : fix.timestamp
        let distance = min(max(progress, 0), route.geometry.length) * route.distanceScale
        let elapsed = max(0, sampledAt.timeIntervalSince(state.enteredAt))
        let awaitingExit = state.exitCrossing != nil && !complete
        let average = elapsed > 0.5 && !awaitingExit ? distance / elapsed * 3.6 : nil
        state.previousProgress = projection.progress
        state.filteredProgress = progress
        state.furthestProgress = max(state.furthestProgress, progress)
        measurement = complete ? nil : state
        snapshot = TrackerSnapshot(
            phase: complete ? .completed : .measuring,
            sectionID: route.section.id,
            sectionName: route.section.name,
            speedLimitKmh: route.section.speedLimitKmh,
            averageSpeedKmh: average,
            remainingMeters: max(0, route.length - distance),
            elapsedSeconds: elapsed,
            distanceMeters: distance,
            message: complete ? "Odcinek zakończony. Wynik szacunkowy GPS."
                : awaitingExit ? "Potwierdzanie przekroczenia końca odcinka."
                : "Pomiar od początku odcinka · szacunek GPS."
        )
    }

    private mutating func invalidate(_ message: String) {
        let previous = snapshot
        measurement = nil
        previousFix = nil
        entryEvidence.removeAll()
        snapshot = TrackerSnapshot(
            phase: .unreliable,
            sectionID: previous.sectionID,
            sectionName: previous.sectionName,
            speedLimitKmh: previous.speedLimitKmh,
            averageSpeedKmh: nil,
            remainingMeters: nil,
            elapsedSeconds: previous.elapsedSeconds,
            distanceMeters: previous.distanceMeters,
            message: message
        )
    }

    private func monitoringSnapshot() -> TrackerSnapshot {
        TrackerSnapshot(
            phase: .monitoring,
            message: routes.isEmpty
                ? "Brak odcinków OPP. Zaimportuj bazę w aplikacji."
                : "Monitorowanie OPP. Oczekiwanie na potwierdzony wjazd na odcinek."
        )
    }
}
