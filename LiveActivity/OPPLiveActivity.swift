import ActivityKit
import SwiftUI
import WidgetKit

@main
struct OPPWidgets: WidgetBundle {
    var body: some Widget {
        OPPLiveActivity()
    }
}

struct OPPLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: OPPActivityAttributes.self) { context in
            OPPActivityCard(context: context)
                .activityBackgroundTint(OPPWidgetPalette.background)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let presentation = OPPActivityPresentation(context: context)

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("OPP", systemImage: presentation.symbol)
                        .font(.headline)
                        .foregroundStyle(presentation.accent)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    if let limit = presentation.limit {
                        Text("Limit \(limit)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                    }
                }

                DynamicIslandExpandedRegion(.bottom) {
                    HStack(alignment: .center, spacing: 16) {
                        if let average = presentation.average {
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text(average)
                                    .font(.system(size: 38, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                Text("km/h")
                                    .font(.caption)
                            }
                            .foregroundStyle(presentation.accent)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            Text(presentation.title)
                                .font(.subheadline.weight(.semibold))
                            Text(presentation.detail)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .combine)
                }
            } compactLeading: {
                Text("OPP")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(presentation.accent)
                    .accessibilityLabel("Odcinkowy pomiar prędkości")
            } compactTrailing: {
                if let average = presentation.average {
                    Text(average)
                        .monospacedDigit()
                        .font(.caption.weight(.bold))
                        .foregroundStyle(presentation.accent)
                        .accessibilityLabel("Średnia GPS \(average) kilometrów na godzinę")
                } else {
                    Image(systemName: presentation.symbol)
                        .foregroundStyle(presentation.accent)
                        .accessibilityLabel(presentation.title)
                }
            } minimal: {
                Image(systemName: presentation.symbol)
                    .foregroundStyle(presentation.accent)
                    .accessibilityLabel(presentation.title)
            }
            .keylineTint(presentation.accent)
        }
        // CarPlay (iOS 26+) uses this family. It also serves the Watch Smart Stack.
        .supplementalActivityFamilies([.small])
    }
}

private struct OPPActivityCard: View {
    @Environment(\.activityFamily) private var family
    let context: ActivityViewContext<OPPActivityAttributes>

    private var presentation: OPPActivityPresentation {
        OPPActivityPresentation(context: context)
    }

    var body: some View {
        Group {
            if family == .small {
                smallCard
            } else {
                lockScreenCard
            }
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine)
    }

    private var smallCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: presentation.symbol)
                    .foregroundStyle(presentation.accent)
                Text("OPP")
                    .fontWeight(.bold)
                Spacer(minLength: 0)
                if presentation.average != nil, let limit = presentation.limit {
                    HStack(spacing: 4) {
                        Text("Limit")
                            .font(.caption2)
                            .foregroundStyle(OPPWidgetPalette.secondary)
                        SpeedLimitBadge(value: limit, diameter: 30)
                    }
                }
            }
            .font(.caption)

            if let average = presentation.average {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(average)
                        .font(.system(size: 42, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.75)
                        .lineLimit(1)
                        .foregroundStyle(presentation.accent)
                        .layoutPriority(1)
                    Text("km/h")
                        .font(.caption2)
                        .foregroundStyle(OPPWidgetPalette.secondary)
                        .fixedSize()
                }
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("Średnia GPS")
                        .foregroundStyle(OPPWidgetPalette.secondary)
                    Spacer(minLength: 0)
                    Text(presentation.shortDistanceOrStatus)
                        .fontWeight(.semibold)
                        .accessibilityLabel(presentation.detail)
                }
                .font(.caption2)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            } else {
                Text(presentation.title)
                    .font(.headline)
                    .foregroundStyle(presentation.accent)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(presentation.shortDetail)
                    .font(.caption2)
                    .foregroundStyle(OPPWidgetPalette.secondary)
                    .lineLimit(2)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var lockScreenCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: presentation.symbol)
                    .foregroundStyle(presentation.accent)
                Text(presentation.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
            }

            if let average = presentation.average {
                HStack(alignment: .center, spacing: 16) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(average)
                            .font(.system(size: 52, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(presentation.accent)
                        Text("km/h")
                            .font(.subheadline)
                            .foregroundStyle(OPPWidgetPalette.secondary)
                    }
                    Spacer(minLength: 0)
                    if let limit = presentation.limit {
                        SpeedLimitBadge(value: limit, diameter: 44)
                    }
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(presentation.detail)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(OPPWidgetPalette.secondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
                if !context.state.sectionName.isEmpty, presentation.average != nil {
                    Text(context.state.sectionName)
                        .font(.caption)
                        .foregroundStyle(OPPWidgetPalette.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
        .padding(16)
    }

}

private struct SpeedLimitBadge: View {
    let value: String
    let diameter: CGFloat

    var body: some View {
        Text(value)
            .font(.system(size: diameter * 0.37, weight: .bold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.black)
            .frame(width: diameter, height: diameter)
            .background(.white, in: Circle())
            .overlay(Circle().strokeBorder(OPPWidgetPalette.limitRing, lineWidth: 3))
            .accessibilityLabel("Limit \(value) kilometrów na godzinę")
    }
}

/// Treat a stale ActivityKit payload as unknown even when its last state had
/// a valid average. This avoids displaying an old number after app suspension.
private struct OPPActivityPresentation {
    let context: ActivityViewContext<OPPActivityAttributes>

    private var state: OPPActivityAttributes.ContentState { context.state }

    var average: String? {
        guard !context.isStale,
              state.phase == .measuring || state.phase == .completed else { return nil }
        return OPPSpeedDisplay.text(state.averageKmh)
    }

    var limit: String? {
        guard !context.isStale,
              state.phase == .measuring || state.phase == .completed,
              let value = state.limitKmh,
              value.isFinite, (1...300).contains(value) else { return nil }
        return String(Int(value.rounded()))
    }

    var accent: Color {
        if context.isStale || state.phase == .unreliable { return OPPWidgetPalette.warning }
        if average != nil,
           let average = state.averageKmh,
           let limit = state.limitKmh,
           average > limit { return OPPWidgetPalette.warning }
        return OPPWidgetPalette.mint
    }

    var symbol: String {
        if context.isStale || state.phase == .unreliable { return "exclamationmark.triangle.fill" }
        switch state.phase {
        case .measuring: return "speedometer"
        case .completed, .ended: return "checkmark.circle.fill"
        case .idle, .monitoring: return "location.fill"
        case .unreliable: return "exclamationmark.triangle.fill"
        }
    }

    var title: String {
        if context.isStale { return "Dane nieaktualne" }
        switch state.phase {
        case .idle, .monitoring: return "Monitorowanie OPP"
        case .measuring: return average == nil ? "Ustalanie pomiaru" : "Średnia GPS na odcinku"
        case .completed: return "Odcinek zakończony"
        case .unreliable: return "Brak pewnego pomiaru"
        case .ended: return "Jazda zakończona"
        }
    }

    var detail: String {
        if context.isStale { return "Dane pomiaru są nieaktualne" }
        if let distance = remainingDistance { return "Do końca \(distance)" }
        if state.phase == .completed { return "Średnia z całego odcinka" }
        return shortDetail
    }

    var shortDistanceOrStatus: String {
        if state.phase == .completed { return "Koniec OPP" }
        if let distance = remainingDistance { return "↦ \(distance)" }
        return "Pomiar trwa"
    }

    private var remainingDistance: String? {
        if state.phase == .measuring,
           let meters = state.remainingMeters,
           meters.isFinite, meters >= 0 {
            if meters >= 1_000 {
                return (meters / 1_000).formatted(
                    .number.locale(Locale(identifier: "pl_PL")).precision(.fractionLength(1))
                ) + " km"
            } else {
                return "\(Int(meters.rounded())) m"
            }
        }
        return nil
    }

    var shortDetail: String {
        if context.isStale { return "Oczekiwanie na nowe dane" }
        if !state.message.isEmpty { return state.message }
        switch state.phase {
        case .idle, .monitoring: return "Wykrywanie początku odcinka"
        case .measuring: return "Oczekiwanie na pomiar"
        case .completed: return "Pomiar zakończony"
        case .unreliable: return "Sprawdź sygnał lokalizacji"
        case .ended: return "Monitorowanie wyłączone"
        }
    }
}

private enum OPPWidgetPalette {
    static let background = Color(red: 0.035, green: 0.065, blue: 0.105)
    static let mint = Color(red: 0.49, green: 0.94, blue: 0.77)
    static let warning = Color(red: 1.0, green: 0.66, blue: 0.32)
    static let limitRing = Color(red: 0.94, green: 0.24, blue: 0.30)
    static let secondary = Color.white.opacity(0.72)
}
