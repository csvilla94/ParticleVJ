import AppKit
import SwiftUI
import WebKit

/// The YouTube window: YouTube's site, with a small bar to steer it and send its video to
/// ParticleVJ. Only the video's rectangle is captured, so the bar and page never show.
struct YouTubeView: View {
    @EnvironmentObject private var youtube: YouTubeController

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { youtube.webView.goBack() } label: { Image(systemName: "chevron.left") }
                    .disabled(!youtube.canGoBack).help("Back")
                Button { youtube.webView.goForward() } label: { Image(systemName: "chevron.right") }
                    .disabled(!youtube.canGoForward).help("Forward")
                Button { youtube.webView.reload() } label: { Image(systemName: "arrow.clockwise") }.help("Reload")
                Button { youtube.goHome() } label: { Image(systemName: "house") }.help("YouTube home")
                Toggle(isOn: $youtube.muted) { Image(systemName: youtube.muted ? "speaker.slash" : "speaker.wave.2") }
                    .toggleStyle(.button)
                    .help("Mute the video here (ParticleVJ only uses the picture)")
                Spacer()
                if youtube.active {
                    Label("Showing in ParticleVJ", systemImage: "dot.radiowaves.left.and.right")
                        .foregroundStyle(.green).font(.callout)
                } else {
                    Button("Send to ParticleVJ") { youtube.useAsSource() }
                        .help("Use this window's video as the source")
                }
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 10).padding(.vertical, 6)
            if let status = youtube.status {
                Text(status).font(.caption).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10).padding(.bottom, 4)
            }
            Divider()
            WebViewHost(webView: youtube.webView) { youtube.window = $0 }
        }
        .frame(minWidth: 640, minHeight: 420)
    }
}

/// Hosts the controller's web view (one for the app's lifetime, so playback and sign-in
/// survive closing the window) and reports the window it lands in.
private struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> HostView {
        let host = HostView()
        host.onWindow = onWindow
        return host
    }

    func updateNSView(_ host: HostView, context: Context) {
        if webView.superview !== host {
            webView.removeFromSuperview()
            webView.frame = host.bounds
            webView.autoresizingMask = [.width, .height]
            host.addSubview(webView)
        }
    }

    final class HostView: NSView {
        var onWindow: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindow?(window)
        }
    }
}
