import SwiftUI

@main
struct OneEchoApp: App {
    @StateObject private var store = LibraryStore()
    @AppStorage(Prefs.appearance) private var appearanceRaw = AppearanceMode.system.rawValue
    @Environment(\.scenePhase) private var scenePhase

    private var appearance: AppearanceMode {
        AppearanceMode(rawValue: appearanceRaw) ?? .system
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .tint(Echo.accent)
                .preferredColorScheme(appearance.scheme)
                .onChange(of: scenePhase) { phase in
                    if phase != .active {
                        store.saveNow()
                    }
                }
        }
    }
}
