import AppKit
import Combine
import WebKit

/// YouTube source (owner request, 2026-11-12: "instead of showing the Google Chrome window it
/// just shows the video"). YouTube's own site in a window of ParticleVJ (Apple's WebKit, no new
/// dependency; the owner signs in once with their Premium account and stays signed in). A
/// script in the page reports where the playing video sits; ParticleVJ captures just that
/// rectangle of its own window with ScreenCaptureKit, so no page, bars or comments show, and
/// the crop follows theater mode, resizes and the next video in a playlist.
@MainActor
final class YouTubeController: NSObject, ObservableObject, WKScriptMessageHandler, WKNavigationDelegate {
    static let windowID = "youtube"
    static let home = URL(string: "https://www.youtube.com")!

    /// Feeding ParticleVJ (the user chose YouTube as the source and capture is running).
    @Published private(set) var active = false
    /// Where the video is in the window (points from the window's top-left), nil when no
    /// video is on the page.
    @Published private(set) var videoRect: CGRect?
    /// Muted unless the owner turns it on (owner request, 2026-11-12: "default YouTube should be
    /// muted"); the choice is remembered.
    @Published var muted = UserDefaults.standard.object(forKey: YouTubeController.mutedKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(muted, forKey: Self.mutedKey)
            applyMute()
        }
    }
    static let mutedKey = "youtube.muted"
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    @Published private(set) var status: String?

    let webView: WKWebView
    /// The window the web view sits in (set when it appears).
    weak var window: NSWindow? { didSet { window?.isRestorable = false } }

    private let capture: WindowCapture
    private let player: VideoPlayer
    private var wantsSource = false
    private var starting = false
    private var observers: [NSKeyValueObservation] = []

    /// Reports the largest video's rectangle (CSS px = points at page zoom 1, from the web
    /// view's top-left) whenever it changes, and keeps Mute applied to every video.
    private static let script = """
    (function () {
      if (window.__pvj) return; window.__pvj = true;
      if (window.pvjMuted === undefined) window.pvjMuted = __PVJ_MUTED__;
      let last = '';
      function tick() {
        let best = null, area = 0;
        for (const v of document.querySelectorAll('video')) {
          v.muted = window.pvjMuted;
          const r = v.getBoundingClientRect();
          const x0 = Math.max(0, r.left), y0 = Math.max(0, r.top);
          const x1 = Math.min(window.innerWidth, r.right), y1 = Math.min(window.innerHeight, r.bottom);
          const a = Math.max(0, x1 - x0) * Math.max(0, y1 - y0);
          if (a > area && v.readyState > 0) { area = a; best = [x0, y0, x1 - x0, y1 - y0]; }
        }
        const s = best && area > 2500 ? best.map(Math.round).join(',') : 'none';
        if (s !== last) { last = s; window.webkit.messageHandlers.pvjVideo.postMessage(s); }
      }
      setInterval(tick, 150);
    })();
    """

    init(capture: WindowCapture, player: VideoPlayer) {
        self.capture = capture
        self.player = player
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()   // stays signed in between launches
        config.mediaTypesRequiringUserActionForPlayback = []
        config.preferences.isElementFullscreenEnabled = false   // theater mode instead
        let content = WKUserContentController()
        // Muted from the first frame of every page, before anything can play out loud.
        let startMuted = UserDefaults.standard.object(forKey: Self.mutedKey) as? Bool ?? true
        content.addUserScript(WKUserScript(source: Self.script.replacingOccurrences(of: "__PVJ_MUTED__", with: "\(startMuted)"),
                                           injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        config.userContentController = content
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 800), configuration: config)
        // Safari's own identity: YouTube and Google sign-in treat the page like Safari.
        webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
            + "(KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        webView.allowsBackForwardNavigationGestures = true
        // WebKit stops drawing a page whose window is covered (playback continues, the picture
        // freezes), so the capture went grey whenever the YouTube window sat behind another.
        // Keep it drawing; it's the source. WebKit's own switch, not public API, so only if present.
        let occlusion = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
        if webView.responds(to: occlusion) { webView.perform(occlusion, with: false) }
        super.init()
        content.add(self, name: "pvjVideo")
        webView.navigationDelegate = self
        observers = [
            webView.observe(\.canGoBack) { [weak self] view, _ in
                Task { @MainActor in self?.canGoBack = view.canGoBack }
            },
            webView.observe(\.canGoForward) { [weak self] view, _ in
                Task { @MainActor in self?.canGoForward = view.canGoForward }
            },
        ]
        webView.load(URLRequest(url: Self.home))
        if ProcessInfo.processInfo.environment["PVJ_YT_DEBUG"] != nil { startDebugLog() }
    }

    /// `PVJ_YT_DEBUG=1`: every 2 s, the page title, the video's state and the crop on stderr.
    private func startDebugLog() {
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let js = "JSON.stringify({title: document.title, videos: [...document.querySelectorAll('video')].map(v => " +
                    "({paused: v.paused, muted: v.muted, ready: v.readyState, t: Math.round(v.currentTime*10)/10, w: v.videoWidth, h: v.videoHeight}))})"
                self.webView.evaluateJavaScript(js) { result, error in
                    let line = "youtube: \(result ?? error?.localizedDescription ?? "?") rect=\(String(describing: self.videoRect)) active=\(self.active) status=\(self.status ?? "-")\n"
                    FileHandle.standardError.write(Data(line.utf8))
                }
            }
        }
    }

    // MARK: Source

    /// Makes YouTube the source: capture starts as soon as a video is on the page.
    func useAsSource() {
        wantsSource = true
        status = videoRect == nil ? "Play a video in the YouTube window." : nil
        Task { await startIfReady() }
    }

    /// Called when another source takes over (a file opened, Close, or another window).
    func sourceLeft() {
        wantsSource = false
        active = false
    }

    private func startIfReady() async {
        guard wantsSource, !active, !starting, let window, var rect = videoRect else { return }
        // `PVJ_YT_DEBUG=window`: the whole window, uncropped (to check where the crop lands).
        if ProcessInfo.processInfo.environment["PVJ_YT_DEBUG"] == "window" {
            rect = CGRect(origin: .zero, size: window.frame.size)
        }
        starting = true
        defer { starting = false }
        if let source = await capture.startOwn(windowNumber: CGWindowID(window.windowNumber), crop: rect, label: "YouTube") {
            active = true
            status = nil
            player.showLive(source, name: "YouTube", width: Int(rect.width), height: Int(rect.height))
        } else {
            status = capture.error
        }
    }

    // MARK: Page

    nonisolated func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let text = message.body as? String else { return }
        Task { @MainActor in self.videoMoved(text) }
    }

    private func videoMoved(_ text: String) {
        let parts = text.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 4, let window else {
            videoRect = nil
            if wantsSource { status = "Play a video in the YouTube window." }
            return
        }
        // Page points (top-left of the web view) → window points from the window's top-left.
        let inView = NSRect(x: parts[0], y: parts[1], width: parts[2], height: parts[3])
        let inWindow = webView.convert(inView, to: nil)   // window base: origin bottom-left
        let rect = CGRect(x: inWindow.minX, y: window.frame.height - inWindow.maxY,
                          width: inWindow.width, height: inWindow.height).integral
        if ProcessInfo.processInfo.environment["PVJ_CAPTURE_DEBUG"] != nil, rect != videoRect {
            FileHandle.standardError.write(Data(String(format: "capture %.3f: crop → %@\n",
                FrameClock.seconds(ticks: FrameClock.now()), NSStringFromRect(rect)).utf8))
        }
        videoRect = rect
        // Another window was picked from Source → Window since: that capture isn't ours.
        if active, capture.capturing?.id != CGWindowID(window.windowNumber) { active = false; wantsSource = false }
        if active, ProcessInfo.processInfo.environment["PVJ_YT_DEBUG"] != "window" {
            Task { await capture.updateCrop(rect) }
        } else {
            Task { await startIfReady() }
        }
    }

    private func applyMute() {
        webView.evaluateJavaScript("window.pvjMuted = \(muted); document.querySelectorAll('video').forEach(v => v.muted = \(muted));") { _, _ in }
    }

    func goHome() { webView.load(URLRequest(url: Self.home)) }

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in self.applyMute() }
    }
}
