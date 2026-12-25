import Foundation
import XCTest
@testable import OPPCore

final class OPPCoreTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 1_700_000_000)
    private let metersPerDegree = 6_371_000.0 * Double.pi / 180

    private func coordinate(_ meters: Double, east: Double = 0) -> Coordinate {
        Coordinate(latitude: 52 + meters / metersPerDegree,
                   longitude: 16 + east / (metersPerDegree * cos(52 * Double.pi / 180)))
    }

    private func section(length: Double = 1_000) -> OPPSection {
        OPPSection(id: "test-north", name: "Odcinek testowy", speedLimitKmh: 90,
                   path: [coordinate(0), coordinate(length)])
    }

    private func fix(_ meters: Double, at time: Double, east: Double = 0, accuracy: Double = 5, speed: Double? = nil) -> LocationFix {
        LocationFix(coordinate: coordinate(meters, east: east), timestamp: epoch.addingTimeInterval(time),
                    horizontalAccuracy: accuracy, speedMetersPerSecond: speed)
    }

    func testInterpolatesBothGatesInsteadOfUsingFirstAndLastSamples() throws {
        var tracker = OPPTracker(sections: [section(length: 100)])
        tracker.start()
        tracker.process(fix(-20, at: 0))
        let started = tracker.process(fix(20, at: 2))
        XCTAssertEqual(started.phase, .measuring)
        XCTAssertEqual(try XCTUnwrap(started.averageSpeedKmh), 72, accuracy: 0.001)
        tracker.process(fix(80, at: 5))
        let completed = tracker.process(fix(120, at: 7))
        XCTAssertEqual(completed.phase, .completed)
        XCTAssertEqual(completed.elapsedSeconds, 5, accuracy: 0.001)
        XCTAssertEqual(completed.distanceMeters, 100, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(completed.averageSpeedKmh), 72, accuracy: 0.001)
        XCTAssertEqual(completed.remainingMeters, 0)
        XCTAssertEqual(tracker.process(fix(150, at: 9)).phase, .monitoring)
    }

    func testStoppingCountsInElapsedTime() throws {
        var tracker = OPPTracker(sections: [section()])
        tracker.start()
        tracker.process(fix(-20, at: 0))
        tracker.process(fix(20, at: 2))
        let moving = tracker.process(fix(200, at: 11))
        let stopped = tracker.process(fix(200, at: 21))
        XCTAssertEqual(try XCTUnwrap(moving.averageSpeedKmh), 72, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(stopped.averageSpeedKmh), 36, accuracy: 0.001)
        XCTAssertEqual(stopped.elapsedSeconds, 20, accuracy: 0.001)
        XCTAssertEqual(stopped.distanceMeters, 200, accuracy: 0.001)
    }

    func testFirstFixInsideAndReverseCrossingDoNotStart() {
        var tracker = OPPTracker(sections: [section()])
        tracker.start()
        XCTAssertEqual(tracker.process(fix(100, at: 0)).phase, .monitoring)
        XCTAssertEqual(tracker.process(fix(150, at: 5)).phase, .monitoring)
        tracker.stop()
        tracker.start()
        tracker.process(fix(30, at: 10))
        XCTAssertEqual(tracker.process(fix(-30, at: 15)).phase, .monitoring)
    }

    func testNearbyParallelPositionOutsideCorridorDoesNotStart() {
        var tracker = OPPTracker(sections: [section()])
        tracker.start()
        tracker.process(fix(-20, at: 0, east: 50))
        XCTAssertEqual(tracker.process(fix(20, at: 2, east: 50)).phase, .monitoring)
    }

    func testPoorAccuracyClearsAverageAndDoesNotResumeMidway() {
        var tracker = OPPTracker(sections: [section()])
        tracker.start()
        tracker.process(fix(-20, at: 0))
        tracker.process(fix(20, at: 2))
        let lost = tracker.process(fix(40, at: 3, accuracy: 100))
        XCTAssertEqual(lost.phase, .unreliable)
        XCTAssertNil(lost.averageSpeedKmh)
        tracker.process(fix(60, at: 4))
        let stillLost = tracker.process(fix(80, at: 5))
        XCTAssertEqual(stillLost.phase, .unreliable)
        XCTAssertNil(stillLost.averageSpeedKmh)
        tracker.process(fix(-20, at: 10))
        XCTAssertEqual(tracker.process(fix(20, at: 12)).phase, .measuring)
    }

    func testGPSGapInvalidatesExistingMeasurement() {
        var tracker = OPPTracker(sections: [section()])
        tracker.start()
        tracker.process(fix(-20, at: 0))
        tracker.process(fix(20, at: 2))
        let afterGap = tracker.process(fix(400, at: 30))
        XCTAssertEqual(afterGap.phase, .unreliable)
        XCTAssertNil(afterGap.averageSpeedKmh)
        XCTAssertEqual(tracker.process(fix(450, at: 33)).phase, .unreliable)
    }

    func testLocationWatchdogDiscardsMeasurementUntilFreshEntry() {
        var tracker = OPPTracker(sections: [section()])
        tracker.start()
        tracker.process(fix(-20, at: 0))
        tracker.process(fix(20, at: 2))
        let unavailable = tracker.reportLocationUnavailable()
        XCTAssertEqual(unavailable.phase, .unreliable)
        XCTAssertNil(unavailable.averageSpeedKmh)
        tracker.process(fix(40, at: 3))
        XCTAssertEqual(tracker.process(fix(60, at: 4)).phase, .unreliable)
        tracker.process(fix(-20, at: 10))
        XCTAssertEqual(tracker.process(fix(20, at: 12)).phase, .measuring)
    }

    func testOffRouteInvalidatesMeasurement() {
        var tracker = OPPTracker(sections: [section()])
        tracker.start()
        tracker.process(fix(-20, at: 0))
        tracker.process(fix(20, at: 2))
        let offRoute = tracker.process(fix(80, at: 5, east: 60))
        XCTAssertEqual(offRoute.phase, .unreliable)
        XCTAssertNil(offRoute.averageSpeedKmh)
    }

    func testImpossibleJumpCannotCrossTheStartGate() {
        var tracker = OPPTracker(sections: [section()])
        tracker.start()
        tracker.process(fix(-100, at: 0))
        let jump = tracker.process(fix(900, at: 1))
        XCTAssertEqual(jump.phase, .unreliable)
        XCTAssertNil(jump.averageSpeedKmh)
        XCTAssertEqual(tracker.process(fix(920, at: 2)).phase, .unreliable)
    }

    func testStaleFixDoesNotChangeMeasurementOrBecomeTheNewBaseline() {
        var tracker = OPPTracker(sections: [section()])
        tracker.start()
        tracker.process(fix(-20, at: 0))
        let valid = tracker.process(fix(20, at: 2))
        XCTAssertEqual(tracker.process(fix(-50, at: 1)), valid)
        XCTAssertEqual(tracker.process(fix(20, at: 2)), valid)
        XCTAssertEqual(tracker.process(fix(40, at: 3)).phase, .measuring)
    }

    func testPolylineProgressUsesRoadLengthNotDistanceFromStart() throws {
        let cornerRoute = OPPSection(id: "bend", name: "Zakręt", speedLimitKmh: 50,
                                    path: [coordinate(0), coordinate(100), coordinate(100, east: 100)])
        var tracker = OPPTracker(sections: [cornerRoute])
        tracker.start()
        tracker.process(fix(-20, at: 0))
        tracker.process(fix(20, at: 2))
        tracker.process(fix(80, at: 5))
        tracker.process(fix(100, at: 6))
        let secondLeg = tracker.process(fix(100, at: 9, east: 60))
        XCTAssertEqual(secondLeg.distanceMeters, 160, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(secondLeg.averageSpeedKmh), 72, accuracy: 0.001)
    }

    func testStoppedTrackerIgnoresUpdatesAndRestartDoesNotContinueOldMeasurement() {
        var tracker = OPPTracker(sections: [section()])
        tracker.start()
        tracker.process(fix(-20, at: 0))
        tracker.process(fix(20, at: 2))
        tracker.stop()
        XCTAssertEqual(tracker.process(fix(40, at: 3)).phase, .idle)
        tracker.start()
        XCTAssertEqual(tracker.process(fix(60, at: 4)).phase, .monitoring)
        XCTAssertNil(tracker.snapshot.averageSpeedKmh)
    }

    func testEntryNeedsPositionEvidenceBeyondTheAccuracyMargin() throws {
        var tracker = OPPTracker(sections: [section()])
        tracker.start()
        tracker.process(fix(-2, at: 0))
        XCTAssertEqual(tracker.process(fix(2, at: 1)).phase, .monitoring)
        tracker.stop()
        tracker.start()
        tracker.process(fix(-20, at: 0))
        tracker.process(fix(-2, at: 0.9))
        XCTAssertEqual(tracker.process(fix(2, at: 1.1)).phase, .monitoring)
        let confirmed = tracker.process(fix(20, at: 2))
        XCTAssertEqual(confirmed.phase, .measuring)
        XCTAssertEqual(confirmed.elapsedSeconds, 1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(confirmed.averageSpeedKmh), 72, accuracy: 0.001)
    }

    func testStationaryGPSJitterCannotStartMeasurement() {
        var tracker = OPPTracker(sections: [section()])
        tracker.start()
        tracker.process(fix(-20, at: 0, speed: 0))
        XCTAssertEqual(tracker.process(fix(20, at: 5, speed: 0)).phase, .monitoring)
        XCTAssertNil(tracker.snapshot.averageSpeedKmh)
    }

    func testSidewaysCrossingAndImpreciseEntryAreNotAccepted() {
        var tracker = OPPTracker(sections: [section()])
        tracker.start()
        tracker.process(fix(-20, at: 0, east: 20))
        XCTAssertEqual(tracker.process(fix(20, at: 2, east: -20)).phase, .monitoring)
        tracker.stop()
        tracker.start()
        tracker.process(fix(-40, at: 0, accuracy: 20))
        XCTAssertEqual(tracker.process(fix(40, at: 4, accuracy: 20)).phase, .monitoring)
    }

    func testCompetingSectionsDoNotPickTheFirstDatabaseEntry() {
        let first = section()
        let second = OPPSection(id: "different-section", name: "Drugi odcinek", speedLimitKmh: 70, path: first.path)
        for sections in [[first, second], [second, first]] {
            var tracker = OPPTracker(sections: sections)
            tracker.start()
            tracker.process(fix(-20, at: 0))
            let result = tracker.process(fix(20, at: 2))
            XCTAssertEqual(result.phase, .unreliable)
            XCTAssertNil(result.averageSpeedKmh)
            XCTAssertNil(result.sectionID)
        }
    }

    func testNearbyCompetingGateDoesNotWinOnlyBecauseItConfirmsFirst() {
        let nearby = OPPSection(id: "nearby-gate", name: "Konkurująca bramka", speedLimitKmh: 90,
                                path: [coordinate(15), coordinate(1015)])
        var tracker = OPPTracker(sections: [section(), nearby])
        tracker.start()
        tracker.process(fix(-20, at: 0))
        let result = tracker.process(fix(20, at: 2))
        XCTAssertEqual(result.phase, .unreliable)
        XCTAssertNil(result.averageSpeedKmh)
    }

    func testAmbiguousSelfIntersectionInvalidatesWithoutJumpingAlongRoute() throws {
        let crossing = OPPSection(id: "crossing", name: "Przecinająca się geometria", speedLimitKmh: 90,
                                  path: [coordinate(0), coordinate(300), coordinate(100, east: 200),
                                         coordinate(100, east: -200), coordinate(400, east: -200)])
        XCTAssertNoThrow(try crossing.validate())
        var tracker = OPPTracker(sections: [crossing])
        tracker.start()
        tracker.process(fix(-20, at: 0))
        XCTAssertEqual(tracker.process(fix(20, at: 2)).phase, .measuring)
        tracker.process(fix(80, at: 5))
        let ambiguous = tracker.process(fix(100, at: 6))
        XCTAssertEqual(ambiguous.phase, .unreliable)
        XCTAssertNil(ambiguous.averageSpeedKmh)
    }

    func testDistantGateExtensionsCannotCreateAnEntry() {
        var tracker = OPPTracker(sections: [section()])
        tracker.start()
        tracker.process(fix(-300, at: 0))
        let result = tracker.process(fix(20, at: 8))
        XCTAssertEqual(result.phase, .monitoring)
        XCTAssertNil(result.averageSpeedKmh)
    }

    func testKnownStationaryNoiseDoesNotAddOrSubtractDistance() throws {
        var tracker = OPPTracker(sections: [section()])
        tracker.start()
        tracker.process(fix(-20, at: 0, speed: 20))
        tracker.process(fix(20, at: 2, speed: 20))
        tracker.process(fix(100, at: 6, speed: 0))
        let positiveNoise = tracker.process(fix(105, at: 10, speed: 0))
        XCTAssertEqual(positiveNoise.distanceMeters, 100, accuracy: 0.001)
        let negativeNoise = tracker.process(fix(95, at: 15, speed: 0))
        XCTAssertEqual(negativeNoise.distanceMeters, 100, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(negativeNoise.averageSpeedKmh), 100.0 / 14 * 3.6, accuracy: 0.001)
    }

    func testExitConfirmationPreservesOriginalInterpolatedCrossingTime() throws {
        var tracker = OPPTracker(sections: [section(length: 100)])
        tracker.start()
        tracker.process(fix(-20, at: 0))
        tracker.process(fix(20, at: 2))
        tracker.process(fix(95, at: 5.75))
        let notConfirmed = tracker.process(fix(102, at: 6.1))
        XCTAssertEqual(notConfirmed.phase, .measuring)
        XCTAssertNil(notConfirmed.averageSpeedKmh)
        let confirmed = tracker.process(fix(120, at: 7))
        XCTAssertEqual(confirmed.phase, .completed)
        XCTAssertEqual(confirmed.elapsedSeconds, 5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(confirmed.averageSpeedKmh), 72, accuracy: 0.001)
    }

    func testVerifiedMeasurementLengthCalibratesDistanceAndAverage() throws {
        let measured = OPPSection(id: "measured", name: "Długość pomiarowa", speedLimitKmh: 90,
                                  path: section(length: 100).path, measurementLengthMeters: 110)
        XCTAssertNoThrow(try measured.validate())
        XCTAssertEqual(measured.lengthMeters, 110)
        XCTAssertEqual(measured.geometryLengthMeters, 100, accuracy: 0.001)
        var tracker = OPPTracker(sections: [measured])
        tracker.start()
        tracker.process(fix(-20, at: 0))
        let first = tracker.process(fix(20, at: 2))
        XCTAssertEqual(first.distanceMeters, 22, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(first.remainingMeters), 88, accuracy: 0.001)
        tracker.process(fix(80, at: 5))
        let end = tracker.process(fix(120, at: 7))
        XCTAssertEqual(end.distanceMeters, 110, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(end.averageSpeedKmh), 79.2, accuracy: 0.001)
        let invalid = OPPSection(id: "bad", name: "Zła długość", speedLimitKmh: 90,
                                 path: measured.path, measurementLengthMeters: 150)
        XCTAssertThrowsError(try invalid.validate())
    }

    func testDistantDatasetSectionsDoNotInterfereWithNearbyEntry() {
        let distant = (0..<500).map { index in
            OPPSection(id: "distant-\(index)", name: "Odległy odcinek \(index)", speedLimitKmh: 90,
                       path: [Coordinate(latitude: 50 + Double(index) * 0.0001, longitude: 18),
                              Coordinate(latitude: 50.01 + Double(index) * 0.0001, longitude: 18)])
        }
        var tracker = OPPTracker(sections: distant + [section()])
        tracker.start()
        tracker.process(fix(-20, at: 0))
        let result = tracker.process(fix(20, at: 2))
        XCTAssertEqual(result.phase, .measuring)
        XCTAssertEqual(result.sectionID, "test-north")
    }

    func testValidationAndJSONRoundTrip() throws {
        let valid = section()
        XCTAssertNoThrow(try valid.validate())
        let decoded = try JSONDecoder().decode([OPPSection].self, from: JSONEncoder().encode([valid]))
        XCTAssertEqual(decoded, [valid])
        XCTAssertThrowsError(try OPPSection(id: "", name: "Test", speedLimitKmh: 90, path: valid.path).validate())
        XCTAssertThrowsError(try OPPSection(id: "x", name: "Test", speedLimitKmh: 0, path: valid.path).validate())
        XCTAssertThrowsError(try OPPSection(id: "x", name: "Test", speedLimitKmh: 90, path: [coordinate(0), coordinate(0)]).validate())
        XCTAssertThrowsError(try OPPSection(id: "x", name: "Test", speedLimitKmh: 90,
                                          path: [Coordinate(latitude: .nan, longitude: 0), coordinate(100)]).validate())
        XCTAssertThrowsError(try section(length: 10).validate())
    }
}
