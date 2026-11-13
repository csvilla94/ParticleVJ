import SwiftUI

struct MainView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var player: VideoPlayer
    @Environment(\.undoManager) private var undoManager

    /// Stateless: it reads and writes the registry, and reads the output size from stats.
    private var navigator: CameraNavigator {
        let state = self.state
        return CameraNavigator(registry: state.registry) {
            CGSize(width: max(state.live.stats.outputWidth, 1), height: max(state.live.stats.outputHeight, 1))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                SourcePanel()
                    .frame(width: 290)
                Divider()
                Group {
                    if let loop = state.renderLoop {
                        PreviewView(target: loop.preview.target, navigator: navigator)
                            .help("Left-drag: rotate · Right-drag: pan · Middle-drag or scroll: zoom · H: home")
                    } else {
                        Text(state.startupError ?? "Starting…")
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .background(Color.black)
                .overlay(alignment: .top) { ShowStateBanner() }
                .dropDestination(for: URL.self) { urls, _ in
                    guard let url = urls.first(where: \.isFileURL) else { return false }
                    Task { await player.open(url) }
                    return true
                }

                Divider()
                ParamPanel()
                    .frame(width: 300)
            }
            Divider()
            LiveStatusBar()
        }
        // Edit → Undo / Redo (⌘Z, ⇧⌘Z, ⌘Y) step back and forth through control changes.
        .onAppear { state.registry.undoManager = undoManager }
        .onChange(of: undoManager) { _, manager in state.registry.undoManager = manager }
    }
}

/// The status bar is the only part of the main window that follows the stats every refresh.
private struct LiveStatusBar: View {
    @EnvironmentObject private var live: LiveStats
    var body: some View { StatusBar(stats: live.stats) }
}

/// Panic states shown over the preview, so a frozen or blacked-out output is never a surprise.
private struct ShowStateBanner: View {
    @EnvironmentObject private var registry: ParameterRegistry
    @EnvironmentObject private var presets: PresetStore

    var body: some View {
        let frozen = registry.value(.showFreeze) >= 0.5
        let black = registry.value(.flickerBlackout) >= 0.5
        if frozen || black {
            HStack(spacing: 8) {
                if black { tag("BLACKOUT", "⌘B", .red) }
                if frozen { tag("FROZEN", "⌘F", .blue) }
                if presets.safe != nil {
                    Text("⌘0 safe preset").font(.caption).foregroundStyle(.white.opacity(0.8))
                }
            }
            .padding(.top, 8)
        }
    }

    private func tag(_ label: String, _ key: String, _ color: Color) -> some View {
        Text("\(label)  \(key)")
            .font(.caption.weight(.bold)).foregroundStyle(.white)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.85)))
    }
}
