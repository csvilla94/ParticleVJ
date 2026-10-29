import SwiftUI

/// Left panel, below the source: which audio to listen to, its level, and input gain.
struct AudioPanel: View {
    @EnvironmentObject private var audio: AudioCapture
    @EnvironmentObject private var registry: ParameterRegistry

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Audio").font(.headline)

            Picker("Input", selection: Binding(get: { audio.choice }, set: { audio.select($0) })) {
                Text("None").tag(AudioSourceChoice.none)
                if AudioCapture.systemAudioSupported {
                    Text("System audio (everything the Mac plays)").tag(AudioSourceChoice.systemAudio)
                }
                Divider()
                ForEach(audio.devices) { device in
                    Text(device.name).tag(AudioSourceChoice.device(uid: device.uid))
                }
                // A remembered device that's unplugged stays selectable, marked as missing.
                if case .device(let uid) = audio.choice, !audio.devices.contains(where: { $0.uid == uid }) {
                    Text("Disconnected device").tag(audio.choice)
                }
            }
            .labelsHidden()

            status
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)

            if audio.choice != .none {
                LiveLevelMeter()
                control(.audioGain)

                Text("Bands").font(.subheadline.weight(.semibold)).padding(.top, 4)
                ForEach(AudioBand.allCases, id: \.rawValue) { band in
                    LiveBandMeter(band: band, range: bandRange(band))
                }
                DisclosureGroup("Band settings") {
                    VStack(alignment: .leading, spacing: 10) {
                        control(.audioEdgeLowMid)
                        control(.audioEdgeMidHigh)
                        ForEach(AudioBand.allCases, id: \.rawValue) { band in
                            DisclosureGroup(band.name) {
                                VStack(alignment: .leading, spacing: 10) {
                                    ForEach(AudioBand.Setting.allCases, id: \.self) { setting in
                                        control(band.id(setting))
                                    }
                                }
                                .padding(.top, 6)
                            }
                        }
                    }
                    .padding(.top, 6)
                }
            }
        }
    }

    private func control(_ id: ParamID) -> some View {
        ParamControl(param: ParameterRegistry.definition(id), value: registry.binding(for: id))
    }

    /// "20–150 Hz", from the edge settings.
    private func bandRange(_ band: AudioBand) -> String {
        let edges = [BandAnalyzer.lowestHz, registry.value(.audioEdgeLowMid), registry.value(.audioEdgeMidHigh),
                     BandAnalyzer.highestHz]
        func hz(_ f: Float) -> String { f >= 1000 ? String(format: "%gk", (f / 100).rounded() / 10) : String(Int(f)) }
        return "\(hz(edges[band.rawValue]))–\(hz(edges[band.rawValue + 1])) Hz"
    }

    @ViewBuilder private var status: some View {
        switch audio.state {
        case .off:
            Text("Not listening. Pick your interface, a loopback device, or system audio.")
                .foregroundStyle(.secondary)
        case .starting:
            Text("Starting…").foregroundStyle(.secondary)
        case .running(_, let rate, let channels):
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "%.1f kHz · %d ch → mono", rate / 1000, channels)).foregroundStyle(.secondary)
                if audio.choice == .systemAudio {
                    Text("If the meter stays still with music playing, allow ParticleVJ under System Settings → Privacy & Security → Screen & System Audio Recording.")
                        .foregroundStyle(.secondary)
                }
            }
        case .waiting(let message):
            Text(message).foregroundStyle(.orange)
        case .failed(let message):
            Text(message).foregroundStyle(.orange)
        }
    }
}

/// Horizontal dBFS meter, −60…0: the bar is RMS, the tick is the held peak.
private struct LevelMeter: View {
    let levels: AudioLevels
    static let floorDB: Float = -60

    private func fraction(_ linear: Float) -> CGFloat {
        CGFloat(min(max((AudioLevels.decibels(linear) - Self.floorDB) / -Self.floorDB, 0), 1))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.2))
                    RoundedRectangle(cornerRadius: 2)
                        .fill(LinearGradient(stops: [.init(color: .green, location: 0),
                                                     .init(color: .green, location: 0.7),
                                                     .init(color: .yellow, location: 0.9),
                                                     .init(color: .red, location: 1)],
                                             startPoint: .leading, endPoint: .trailing))
                        .mask(alignment: .leading) { Rectangle().frame(width: w * fraction(levels.rms)) }
                    if levels.peak > 0 {
                        Rectangle()
                            .fill(levels.peak >= 1 ? Color.red : Color.primary)
                            .frame(width: 2)
                            .offset(x: max(0, w * fraction(levels.peak) - 2))
                    }
                }
            }
            .frame(height: 10)
            HStack {
                Text(levels.rms > 0 ? String(format: "%.1f dB", AudioLevels.decibels(levels.rms)) : "silent")
                Spacer()
                Text(levels.peak > 0 ? String(format: "peak %.1f dB", AudioLevels.decibels(levels.peak)) : "")
                    .foregroundStyle(levels.peak >= 1 ? .red : .secondary)
            }
            .font(.caption.monospacedDigit())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Audio level")
        .accessibilityValue(levels.rms > 0 ? String(format: "%.0f decibels", AudioLevels.decibels(levels.rms)) : "silent")
    }
}

/// One band: level bar (0…1, what modulation will see), a dot that flashes on hits, and the
/// band's loudness in dBFS (compare it with the band's Threshold).
private struct BandMeter: View {
    let band: AudioBand
    let bands: AudioBands
    let range: String

    var body: some View {
        let i = band.rawValue
        let level = CGFloat(min(max(bands.level[i], 0), 1))
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                Text(band.name).font(.caption)
                Text(range).font(.caption2).foregroundStyle(.secondary)
            }
            .frame(width: 70, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.2))
                    RoundedRectangle(cornerRadius: 2).fill(Color.accentColor)
                        .frame(width: geo.size.width * level)
                }
            }
            .frame(height: 8)
            Circle()
                .fill(Color.orange.opacity(Double(min(max(bands.transient[i], 0), 1))))
                .overlay(Circle().strokeBorder(Color.secondary.opacity(0.4)))
                .frame(width: 9, height: 9)
            Text(bands.decibels[i] > -100 ? String(format: "%.0f", bands.decibels[i]) : "–")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width: 26, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(band.name) band")
        .accessibilityValue(String(format: "level %.0f percent", bands.level[i] * 100))
    }
}

private struct LiveLevelMeter: View {
    @EnvironmentObject private var live: LiveStats
    var body: some View { LevelMeter(levels: live.stats.audio) }
}

private struct LiveBandMeter: View {
    let band: AudioBand
    let range: String
    @EnvironmentObject private var live: LiveStats
    var body: some View { BandMeter(band: band, bands: live.stats.bands, range: range) }
}
