import AppIntents

struct StartDriveIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Rozpocznij jazdę OPP"
    static let description = IntentDescription("Rozpoczyna monitorowanie OPP i Live Activity. Wymaga wcześniejszej konfiguracji lokalizacji w aplikacji.")
    static var supportedModes: IntentModes { .background }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await DriveSession.shared.start()
        return .result()
    }
}

struct StopDriveIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Zakończ jazdę OPP"
    static let description = IntentDescription("Zatrzymuje lokalizację i usuwa Live Activity. Użyj po rozłączeniu CarPlay.")
    static var supportedModes: IntentModes { .background }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    @MainActor
    func perform() async throws -> some IntentResult {
        await DriveSession.shared.stop()
        return .result()
    }
}

struct OPPShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartDriveIntent(), phrases: ["Rozpocznij jazdę z \(.applicationName)"],
                    shortTitle: "Rozpocznij jazdę", systemImageName: "car.fill")
        AppShortcut(intent: StopDriveIntent(), phrases: ["Zakończ jazdę z \(.applicationName)"],
                    shortTitle: "Zakończ jazdę", systemImageName: "stop.circle.fill")
    }
}
