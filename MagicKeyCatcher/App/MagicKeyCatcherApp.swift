import SwiftUI

@main
struct MagicKeyCatcherApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.session)
                .environment(\.parkTheme, model.parkTheme)
                .tint(model.parkTheme.accent)
                .preferredColorScheme(model.settings.appearance.colorScheme)
                .task { await model.start() }
                .onChange(of: scenePhase) { _, phase in
                    model.handleScenePhase(phase)
                }
        }
    }
}
