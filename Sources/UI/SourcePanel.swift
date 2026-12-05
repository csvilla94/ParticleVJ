import SwiftUI
import UniformTypeIdentifiers

/// Left panel: open a clip, see what it is, and control playback.
struct SourcePanel: View {
    @EnvironmentObject private var player: VideoPlayer
    @EnvironmentObject private var registry: ParameterRegistry
    @EnvironmentObject private var audio: AudioCapture
    @EnvironmentObject private var capture: WindowCapture
    @State private var importing = false
    @State private var scrubValue: Double = 0
    @State private var scrubbing = false

    /// Every box in this panel, for ⌘-click collapse / expand all.
    static let boxTitles = ["Source", "Clips", "Audio", "Tempo", "Bands", "Modulation", "MIDI"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                PanelBox(title: "Source", group: Self.boxTitles) { source }
                PanelBox(title: "Clips", group: Self.boxTitles) { ClipsPanel() }
                PanelBox(title: "Audio", group: Self.boxTitles) { AudioPanel() }
                // Tempo works without audio too (Manual / tap, MIDI clock).
                PanelBox(title: "Tempo", group: Self.boxTitles) { TempoControls() }
                if audio.choice != .none {
                    PanelBox(title: "Bands", group: Self.boxTitles) { BandsPanel() }
                }
                PanelBox(title: "Modulation", group: Self.boxTitles) { ModulationPanel() }
                PanelBox(title: "MIDI", group: Self.boxTitles) { MIDIPanel() }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.movie, .image]) { result in
            guard case .success(let url) = result else { return }
            Task { await player.open(url) }
        }
    }

    /// Open / close, what's loaded, and playback.
    @ViewBuilder private var source: some View {
                // Two rows: Open / Close, then the live sources. On one row the three didn't fit
                // the column and Open… was squeezed to a sliver (owner, 2026-12-05).
                HStack {
                    Button("Open…") { importing = true }
                        .keyboardShortcut("o")
                    if player.info != nil {
                        Button("Close") { player.close() }
                    }
                    Spacer()
                }
                HStack {
                    YouTubeSourceButton()
                    Menu {
                        if capture.windows.isEmpty {
                            Text("No windows found")
                        }
                        ForEach(capture.windows) { window in
                            Button(window.label) { startCapture(window) }
                        }
                        Divider()
                        Button("Refresh list") { Task { await capture.refresh() } }
                    } label: {
                        Label("Window", systemImage: "macwindow")
                    }
                    .fixedSize()
                    .help("Use a live window as the source, e.g. Ableton or a browser. Region… then picks just part of it.")
                    .simultaneousGesture(TapGesture().onEnded { Task { await capture.refresh() } })
                }
                if let error = capture.error {
                    Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
                if capture.needsPermission {
                    Button("Open Screen Recording settings…") { WindowCapture.openPrivacySettings() }
                        .font(.caption)
                }

                CaptureRegionControls()

                if let error = player.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.red)
                }

                if let info = player.info {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(info.name).lineLimit(2).truncationMode(.middle)
                        Text(info.isLive ? "\(info.width)×\(info.height) pt · live window capture"
                             : info.isStill ? "\(info.width)×\(info.height) · still image"
                             : "\(info.width)×\(info.height) · \(info.codec) · \(String(format: "%.2f", info.frameRate)) fps")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                if let info = player.info, !info.isStill, !info.isLive {
                    Text("Playback").font(.subheadline.weight(.semibold)).padding(.top, 4)

                    HStack {
                        // Space toggles this too, via AppDelegate's key monitor (not a button
                        // shortcut, which would steal spaces typed into text fields).
                        Button(player.isPlaying ? "Pause" : "Play") { player.togglePlay() }
                            .frame(minWidth: 60)
                        Spacer()
                        Text("\(Self.timecode(scrubbing ? scrubValue : player.currentTime)) / \(Self.timecode(info.duration))")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }

                    Slider(value: Binding(
                        get: { scrubbing ? scrubValue : player.currentTime },
                        set: { scrubValue = $0; player.scrub(to: $0, finished: false) }),
                           in: 0...max(info.duration, 0.01)) { editing in
                        scrubbing = editing
                        if !editing { player.scrub(to: scrubValue, finished: true) }
                    }

                    ParamControl(param: ParameterRegistry.definition(.videoLoop),
                                 value: registry.binding(for: .videoLoop))
                }
                if player.info == nil {
                    Text("No video or image loaded. The output shows the test signal.")
                        .font(.caption).foregroundStyle(.secondary)
                }
    }

    private func startCapture(_ window: WindowCapture.Window) {
        Task {
            if let source = await capture.start(window) {
                let size = capture.capturing?.size ?? window.size
                player.showLive(source, name: window.label, width: Int(size.width), height: Int(size.height))
            }
        }
    }

    private static func timecode(_ seconds: Double) -> String {
        let s = max(0, seconds)
        return String(format: "%d:%05.2f", Int(s) / 60, s.truncatingRemainder(dividingBy: 60))
    }
}

/// Opens the YouTube window and makes its video the source (it starts once a video plays).
private struct YouTubeSourceButton: View {
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var state: AppState

    var body: some View {
        Button {
            openWindow(id: YouTubeController.windowID)
            state.youtube.useAsSource()
        } label: {
            Label("YouTube", systemImage: "play.rectangle")
        }
        .fixedSize()
        .help("Open YouTube in its own window and use just its video as the source (⇧⌘Y opens the window)")
    }
}
