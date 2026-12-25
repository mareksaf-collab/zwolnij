import ActivityKit
import Foundation

/// A session is created once at the beginning of a drive. Entering an OPP
/// section updates its content instead of attempting a background start.
struct OPPActivityAttributes: ActivityAttributes, Sendable {
    enum Phase: String, Codable, Hashable, Sendable {
        case idle
        case monitoring
        case measuring
        case completed
        case unreliable
        case ended
    }

    struct ContentState: Codable, Hashable, Sendable {
        var phase: Phase
        var sectionName: String
        var averageKmh: Double?
        var limitKmh: Double?
        var remainingMeters: Double?
        var updatedAt: Date
        var message: String
    }

    var sessionID: UUID
    var sessionStartedAt: Date
}
