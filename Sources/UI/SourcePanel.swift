import SwiftUI
import UniformTypeIdentifiers

/// Left panel: open a clip, see what it is, and control playback.
struct SourcePanel: View {
    @EnvironmentObject private var player: VideoPlayer
    @EnvironmentObject private var registry: ParameterRegistry
    @EnvironmentObject private var audio: AudioCapture
    @State private var importing = false
    @State private var scrubValue: Double = 0
    @State private var scrubbing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                PanelBox(title: "Source") { source }
                PanelBox(title: "Audio") { AudioPanel() }
                if audio.choice != .none {
                    PanelBox(title: "Tempo") { TempoControls() }
                    PanelBox(title: "Bands") { BandsPanel() }
                }
                PanelBox(title: "Modulation") { ModulationPanel() }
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
                HStack {
                    Button("Open…") { importing = true }
                        .keyboardShortcut("o")
                    if player.info != nil {
                        Button("Close") { player.close() }
                    }
                }

                if let error = player.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.red)
                }

                if let info = player.info {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(info.name).lineLimit(2).truncationMode(.middle)
                        Text(info.isStill ? "\(info.width)×\(info.height) · still image"
                             : "\(info.width)×\(info.height) · \(info.codec) · \(String(format: "%.2f", info.frameRate)) fps")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                if let info = player.info, !info.isStill {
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

    private static func timecode(_ seconds: Double) -> String {
        let s = max(0, seconds)
        return String(format: "%d:%05.2f", Int(s) / 60, s.truncatingRemainder(dividingBy: 60))
    }
}
