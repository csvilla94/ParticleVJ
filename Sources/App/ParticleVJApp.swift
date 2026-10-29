import AppKit
import SwiftUI

@main
struct ParticleVJApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("ParticleVJ", id: "main") {
            MainView()
                .environmentObject(delegate.state)
                .environmentObject(delegate.state.registry)
                .environmentObject(delegate.state.videoPlayer)
                .frame(minWidth: 1100, minHeight: 600)
        }
        .defaultSize(width: 1600, height: 900)
    }
}

/// Owns the engine, so it exists before any window and survives the window closing.
/// Also receives files opened from Finder or the Dock (`open -a ParticleVJ clip.mov`).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: \.isFileURL) else { return }
        Task { await state.videoPlayer.open(url) }
    }
}
