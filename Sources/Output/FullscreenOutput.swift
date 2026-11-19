import AppKit
import Combine

/// Fullscreen output (owner request, 2026-11-19: "output on the 2nd screen fullscreen and
/// specify what screen… still view the parameters on the first screen"). A borderless window
/// covering the chosen screen shows the finished output texture, the same frame Syphon gets,
/// through its own presenter (nothing is rendered twice). The chosen screen is remembered by
/// name; the window closes when that screen is unplugged and comes back when it returns.
@MainActor
final class FullscreenOutput: ObservableObject {
    struct Screen: Identifiable, Hashable {
        let id: CGDirectDisplayID
        let name: String
        let pixels: CGSize
        let isMain: Bool
        var label: String {
            "\(name) (\(Int(pixels.width))×\(Int(pixels.height)))" + (isMain ? ", main screen" : "")
        }
    }

    static let screenKey = "output.fullscreenScreen"

    @Published private(set) var screens: [Screen] = []
    /// The screen showing the output, nil when off.
    @Published private(set) var showing: Screen?
    /// The screen picked last (by name), also used by ⇧⌘F.
    @Published private(set) var chosenName: String?

    private var presenter: PreviewPresenter?
    private var window: NSWindow?
    /// The screen ParticleVJ has exclusive use of while showing on it (owner request,
    /// 2026-11-19: Mission Control mustn't touch the output). Never the main screen.
    private var captured: CGDirectDisplayID?
    /// On until turned off: an unplugged screen brings the window back when it returns.
    private var wantsOn = false
    private var observer: NSObjectProtocol?

    init() {
        chosenName = UserDefaults.standard.string(forKey: Self.screenKey)
        refreshScreens()
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.screensChanged() }
            }
    }

    /// The render loop's output presenter (set once the engine is running).
    func attach(_ presenter: PreviewPresenter) { self.presenter = presenter }

    func refreshScreens() {
        let main = NSScreen.screens.first
        screens = NSScreen.screens.compactMap { screen in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            else { return nil }
            let scale = screen.backingScaleFactor
            return Screen(id: id, name: screen.localizedName,
                          pixels: CGSize(width: screen.frame.width * scale, height: screen.frame.height * scale),
                          isMain: screen == main)
        }
    }

    /// The screen ⇧⌘F uses: the one picked last if it's connected, else the first one that
    /// isn't the main screen.
    var defaultScreen: Screen? {
        screens.first { $0.name == chosenName } ?? screens.first { !$0.isMain }
    }

    func toggle() {
        if showing != nil { turnOff() } else if let screen = defaultScreen { show(on: screen) }
    }

    func show(on screen: Screen) {
        guard let presenter, let nsScreen = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == screen.id
        }) else { return }
        closeWindow()
        chosenName = screen.name
        UserDefaults.standard.set(screen.name, forKey: Self.screenKey)
        wantsOn = true

        let window = NSWindow(contentRect: nsScreen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.setFrame(nsScreen.frame, display: false)
        // Above that screen's menu bar and Dock; clicks pass through to whatever is behind.
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.backgroundColor = .black
        window.isOpaque = true
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.title = "ParticleVJ output"
        // A second screen is taken over for the output: Mission Control, Spaces and other
        // windows leave it alone until it's released (turning it off, or quitting). The main
        // screen never is, since the controls live there.
        if !screen.isMain, CGDisplayCaptureWithOptions(screen.id, .noFill) == .success {
            captured = screen.id
            window.level = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        }
        window.contentView = PreviewNSView(target: presenter.target, vsync: true)
        window.orderFrontRegardless()
        self.window = window
        showing = screen
    }

    func turnOff() {
        wantsOn = false
        closeWindow()
    }

    private func closeWindow() {
        window?.orderOut(nil)
        window?.contentView = nil   // the view publishes "no layer", so the presenter idles
        window = nil
        showing = nil
        if let captured { CGDisplayRelease(captured) }
        captured = nil
    }

    /// For tests and diagnostics: the output screen is held exclusively.
    var isScreenCaptured: Bool { captured != nil }

    private func screensChanged() {
        refreshScreens()
        guard wantsOn else { return }
        if let screen = screens.first(where: { $0.name == chosenName }) {
            // Back (or resized / moved): reopen to fit it exactly.
            show(on: screen)
        } else {
            closeWindow()   // unplugged; stays wanted, so it returns with the screen
        }
    }
}
