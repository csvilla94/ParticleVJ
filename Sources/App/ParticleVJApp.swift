import AppKit
import SwiftUI
import WebKit

@main
struct ParticleVJApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Window("ParticleVJ", id: "main") {
            MainView()
                .environmentObject(delegate.state)
                .environmentObject(delegate.state.registry)
                .environmentObject(delegate.state.videoPlayer)
                .environmentObject(delegate.state.audio)
                .environmentObject(delegate.state.modMatrix)
                .environmentObject(delegate.state.presets)
                .environmentObject(delegate.state.randomizer)
                .environmentObject(delegate.state.midi)
                .environmentObject(delegate.state.clips)
                .environmentObject(delegate.state.windowCapture)
                .environmentObject(delegate.state.fullscreen)
                .environmentObject(delegate.state.live)
                .frame(minWidth: 1100, minHeight: 600)
        }
        .defaultSize(width: 1600, height: 900)
        .commands {
            CommandGroup(after: .windowArrangement) {
                OpenModGraphButton()
                OpenYouTubeButton()
            }
            CommandMenu("Show") {
                // Panic key: cut to black and back. Also a modulation target (Flicker → Blackout).
                Button("Blackout") {
                    let registry = delegate.state.registry
                    registry.set(.flickerBlackout, registry.value(.flickerBlackout) >= 0.5 ? 0 : 1)
                }
                .keyboardShortcut("b")
                // Panic key: hold the current frame (Resolume keeps getting it) and release.
                Button("Freeze Frame") {
                    let registry = delegate.state.registry
                    registry.set(.showFreeze, registry.value(.showFreeze) >= 0.5 ? 0 : 1)
                }
                .keyboardShortcut("f")
                // The finished output fullscreen on the chosen (or first other) screen.
                Button("Fullscreen Output") { delegate.state.fullscreen.toggle() }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                Divider()
                // Panic key: Blackout and Freeze off, and the safe preset at once.
                Button("Go to Safe Preset") { delegate.state.presets.goSafe() }
                    .keyboardShortcut("0")
            }
            CommandMenu("Presets") {
                Button("Update Current Preset") {
                    if let name = delegate.state.presets.current { delegate.state.presets.save(as: name) }
                }
                .keyboardShortcut("s")
                Divider()
                Button("Previous Preset") { delegate.state.presets.step(-1) }
                    .keyboardShortcut("[")
                Button("Next Preset") { delegate.state.presets.step(1) }
                    .keyboardShortcut("]")
                Divider()
                Button("Randomize Look") { delegate.state.randomizer.randomize() }
                    .keyboardShortcut("r")
                Button("Undo Randomize") { delegate.state.randomizer.undo() }
                    .keyboardShortcut("r", modifiers: [.command, .option])
                Divider()
                Button("Show Presets Folder") { delegate.state.presets.revealInFinder() }
            }
        }

        // YouTube in its own window (owner request, 2026-11-12): only its video is captured.
        Window("YouTube", id: YouTubeController.windowID) {
            YouTubeView()
                .environmentObject(delegate.state.youtube)
        }
        .defaultSize(width: 1280, height: 800)

        // Node view of the modulation routes, e.g. on a second screen during a set.
        Window("Modulation Graph", id: ModGraphView.windowID) {
            ModGraphView()
                .environmentObject(delegate.state.live)
                .environmentObject(delegate.state.registry)
                .environmentObject(delegate.state.modMatrix)
        }
        .defaultSize(width: 1000, height: 640)
    }
}

struct OpenYouTubeButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("YouTube") { openWindow(id: YouTubeController.windowID) }
            .keyboardShortcut("y", modifiers: [.command, .shift])
    }
}

struct OpenModGraphButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Modulation Graph") { openWindow(id: ModGraphView.windowID) }
            .keyboardShortcut("g", modifiers: [.command, .shift])
    }
}

/// Owns the engine, so it exists before any window and survives the window closing.
/// Also receives files opened from Finder or the Dock (`open -a ParticleVJ clip.mov`).
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let state = AppState()
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Space = play/pause, except while typing in a text field (e.g. the Syphon name) and in
        // web pages (the YouTube window: Space is YouTube's own play/pause there).
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // ⌘Y = Redo too (owner request, 2026-11-12), alongside the standard ⇧⌘Z.
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
               event.charactersIgnoringModifiers?.lowercased() == "y" {
                NSApp.sendAction(Selector(("redo:")), to: nil, from: nil)
                return nil
            }
            guard let self,
                  event.keyCode == 49,   // space
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
                  !(event.window?.firstResponder is NSText),
                  !Self.isInWebView(event.window?.firstResponder) else { return event }
            self.state.videoPlayer.togglePlay()
            return nil
        }
    }

    /// The key focus is inside a web view (WebKit's own view or one of its subviews).
    private static func isInWebView(_ responder: NSResponder?) -> Bool {
        var view = responder as? NSView
        while let v = view {
            if v is WKWebView { return true }
            view = v.superview
        }
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: \.isFileURL) else { return }
        Task { await state.videoPlayer.open(url) }
    }
}
