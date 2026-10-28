import SwiftUI

struct MainView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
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

                Divider()
                ParamPanel()
                    .frame(width: 300)
            }
            Divider()
            StatusBar(stats: state.stats)
        }
    }
}
