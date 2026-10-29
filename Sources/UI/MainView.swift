import SwiftUI

struct MainView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var player: VideoPlayer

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
    }
}

/// The status bar is the only part of the main window that follows the stats every refresh.
private struct LiveStatusBar: View {
    @EnvironmentObject private var live: LiveStats
    var body: some View { StatusBar(stats: live.stats) }
}
