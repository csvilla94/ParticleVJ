import SwiftUI

struct MainView: View {
    @EnvironmentObject private var state: AppState
    @EnvironmentObject private var player: VideoPlayer

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                SourcePanel()
                    .frame(width: 260)
                Divider()
                Group {
                    if let loop = state.renderLoop {
                        PreviewView(target: loop.preview.target)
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
            StatusBar(stats: state.stats)
        }
    }
}
