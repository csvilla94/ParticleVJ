import SwiftUI

/// Left panel, below the source: which audio to listen to, its level, and input gain.
struct AudioPanel: View {
    @EnvironmentObject private var audio: AudioCapture
    @EnvironmentObject private var registry: ParameterRegistry
    @EnvironmentObject private var state: AppState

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
                LevelMeter(levels: state.stats.audio)
                ParamControl(param: ParameterRegistry.definition(.audioGain),
                             value: registry.binding(for: .audioGain))
            }
        }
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
