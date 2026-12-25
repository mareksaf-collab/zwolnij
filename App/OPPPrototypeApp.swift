import SwiftUI

@main
struct OPPPrototypeApp: App {
    @StateObject private var session = DriveSession.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            ContentView(session: session)
                .preferredColorScheme(.dark)
                .task(id: scenePhase) {
                    if scenePhase == .active { await session.automaticCatalogUpdatesWhileActive() }
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { CatalogBackgroundRefresh.scheduleNext() }
                }
        }
        .backgroundTask(.appRefresh(CatalogBackgroundRefresh.identifier)) {
            await CatalogBackgroundRefresh.perform()
        }
    }
}
