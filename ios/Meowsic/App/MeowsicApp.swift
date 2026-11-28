import SwiftUI

@main
struct MeowsicApp: App {
    @StateObject private var container = AppContainer()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootTabView(container: container)
                .environmentObject(container)
                .environmentObject(container.storage)
                .environmentObject(container.player)
                .environmentObject(container.offlineManager)
                .environmentObject(container.mediaCache)
                .environmentObject(container.syncService)
                .environmentObject(container.obsServer)
                .preferredColorScheme(container.storage.settings.uiThemeStyle == .warmGlass ? .light : .dark)
                .tint(container.player.dynamicAccentColor)
                .onOpenURL { url in
                    Task {
                        await container.handleIncomingInput(url.absoluteString)
                    }
                }
                .onChange(of: scenePhase) { newPhase in
                    if newPhase == .active {
                        Task {
                            await container.refreshLocalTracks()
                            container.syncObsServer()
                            if container.syncService.isSignedIn {
                                await container.syncService.syncAll(reason: "Mở lại ứng dụng")
                            }
                        }
                    } else if newPhase == .background {
                        container.storage.flushImmediately()
                    }
                }
        }
    }
}
