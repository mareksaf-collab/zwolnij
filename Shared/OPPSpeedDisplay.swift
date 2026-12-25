import Foundation

/// A shared presentation rule keeps the app and Live Activity consistent.
/// Rounding upward avoids displaying the limit when the estimate exceeds it.
enum OPPSpeedDisplay {
    static func roundedKmh(_ value: Double?) -> Double? {
        guard let value, value.isFinite, (0...500).contains(value) else { return nil }
        return (value * 10).rounded(.up) / 10
    }

    static func text(_ value: Double?) -> String? {
        guard let rounded = roundedKmh(value) else { return nil }
        return rounded.formatted(
            .number.locale(Locale(identifier: "pl_PL")).precision(.fractionLength(1))
        )
    }
}
