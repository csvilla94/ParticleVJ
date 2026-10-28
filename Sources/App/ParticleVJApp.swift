import SwiftUI

@main
struct ParticleVJApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        Window("ParticleVJ", id: "main") {
            MainView()
                .environmentObject(state)
                .environmentObject(state.registry)
                .frame(minWidth: 960, minHeight: 600)
        }
        .defaultSize(width: 1440, height: 900)
    }
}
