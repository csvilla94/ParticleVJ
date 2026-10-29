import AVFoundation
import CoreAudio
import Foundation

/// Audio input (M2.1): the chosen device, or everything the Mac plays, downmixed to mono into
/// a lock-free ring the render thread reads. Choosing, starting and recovering happen here
/// (main thread + a serial queue for the HAL calls); the audio itself never touches either.
@MainActor
final class AudioCapture: ObservableObject {
    enum State: Equatable {
        case off
        case starting
        case running(name: String, sampleRate: Double, channels: Int)
        /// The chosen device isn't connected; capture resumes when it is.
        case waiting(String)
        case failed(String)
    }

    static let defaultsKey = "audio.source"
    /// System audio needs Core Audio process taps (macOS 14.2+).
    static var systemAudioSupported: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    @Published private(set) var devices: [AudioInputDevice] = []
    @Published private(set) var choice: AudioSourceChoice = .none
    @Published private(set) var state: State = .off

    /// Never freed: the render thread and the IO thread hold it for the life of the process.
    nonisolated(unsafe) let ring: OpaquePointer

    private let queue = DispatchQueue(label: "ParticleVJ.audio", qos: .userInitiated)
    private let session: CaptureSession
    /// Bumped by every select(); a start that finishes after a newer select() is ignored.
    private var request = 0

    init() {
        // About 1.4 s at 48 kHz; the render thread reads it every frame.
        guard let ring = PVAudioRingCreate(65_536) else { fatalError("Couldn't allocate the audio ring") }
        self.ring = ring
        session = CaptureSession(ring: ring)
        devices = HAL.inputDevices()
        installListeners()
        if let choice = Self.launchChoice() {
            select(choice, remember: false)
        } else {
            select(AudioSourceChoice(storageValue: UserDefaults.standard.string(forKey: Self.defaultsKey) ?? "none"))
        }
    }

    /// `--audio system`, `--audio none`, `--audio <device UID>` (scripted tests). Not persisted.
    private static func launchChoice() -> AudioSourceChoice? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--audio"), i + 1 < args.count else { return nil }
        let value = args[i + 1]
        return value == "none" || value == "system" || value.hasPrefix("device:")
            ? AudioSourceChoice(storageValue: value) : .device(uid: value)
    }

    func select(_ newChoice: AudioSourceChoice, remember: Bool = true) {
        choice = newChoice
        if remember { UserDefaults.standard.set(newChoice.storageValue, forKey: Self.defaultsKey) }
        request += 1
        let r = request
        switch newChoice {
        case .none:
            state = .off
            queue.async { [session] in session.stop() }
        case .systemAudio:
            guard Self.systemAudioSupported else {
                state = .failed("System audio needs macOS 14.2 or later")
                queue.async { [session] in session.stop() }
                return
            }
            start(newChoice, request: r)
        case .device(let uid):
            guard devices.contains(where: { $0.uid == uid }) else {
                state = .waiting("Not connected. Capture starts when it's plugged in.")
                queue.async { [session] in session.stop() }
                return
            }
            // Every input device is behind the microphone permission.
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized:
                start(newChoice, request: r)
            case .notDetermined:
                state = .starting
                AVCaptureDevice.requestAccess(for: .audio) { [weak self] granted in
                    Task { @MainActor in
                        guard let self, r == self.request else { return }
                        if granted { self.start(newChoice, request: r) } else { self.state = .failed(Self.micDenied) }
                    }
                }
            default:
                state = .failed(Self.micDenied)
                queue.async { [session] in session.stop() }
            }
        }
    }

    private static let micDenied =
        "Microphone access is off. Allow ParticleVJ in System Settings → Privacy & Security → Microphone."

    private func start(_ choice: AudioSourceChoice, request r: Int) {
        state = .starting
        queue.async { [weak self, session] in
            session.stop()
            let result = Result { try session.start(choice) }
            Task { @MainActor in
                guard let self, r == self.request else { return }
                switch result {
                case .success(let info):
                    self.state = .running(name: info.name, sampleRate: info.sampleRate, channels: info.channels)
                case .failure(let error):
                    self.state = .failed(String(describing: error))
                }
            }
        }
    }

    /// Devices plugged in or removed, and (for system audio) the output device changing.
    private func installListeners() {
        var devicesAddr = HAL.address(kAudioHardwarePropertyDevices)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &devicesAddr, .main) { _, _ in
            MainActor.assumeIsolated { [weak self] in self?.devicesChanged() }
        }
        var outputAddr = HAL.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &outputAddr, .main) { _, _ in
            MainActor.assumeIsolated { [weak self] in
                // The tap follows the output device it was made for; make a new one.
                guard let self, self.choice == .systemAudio else { return }
                self.select(.systemAudio, remember: false)
            }
        }
    }

    private func devicesChanged() {
        devices = HAL.inputDevices()
        guard case .device(let uid) = choice else { return }
        let present = devices.contains { $0.uid == uid }
        switch state {
        case .waiting where present:
            select(choice, remember: false)
        case .running, .starting:
            if !present { select(choice, remember: false) }   // → waiting, silence
        default:
            break
        }
    }
}

/// The running capture. Only used on AudioCapture's serial queue.
private final class CaptureSession: @unchecked Sendable {
    struct Info {
        let name: String
        let sampleRate: Double
        let channels: Int
    }

    private let ring: OpaquePointer
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var tap: SystemAudioTap?
    private var rateListener: AudioObjectPropertyListenerBlock?

    init(ring: OpaquePointer) { self.ring = ring }

    func start(_ choice: AudioSourceChoice) throws -> Info {
        let name: String
        switch choice {
        case .none:
            return Info(name: "", sampleRate: 0, channels: 0)
        case .systemAudio:
            guard #available(macOS 14.2, *) else { throw CoreAudioError(what: "System audio", status: -1) }
            let tap = try SystemAudioTap()
            self.tap = tap
            deviceID = tap.aggregateID
            name = "System audio"
        case .device(let uid):
            guard let id = HAL.device(uid: uid) else { throw CoreAudioError(what: "Finding the device", status: -1) }
            deviceID = id
            name = HAL.string(id, kAudioObjectPropertyName) ?? uid
        }
        do {
            return try startIO(name: name)
        } catch {
            stop()
            throw error
        }
    }

    private func startIO(name: String) throws -> Info {
        let format = try HAL.get(deviceID, kAudioDevicePropertyStreamFormat, scope: kAudioObjectPropertyScopeInput,
                                 initial: AudioStreamBasicDescription())
        guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0,
              format.mBitsPerChannel == 32 else {
            throw CoreAudioError(what: "Unsupported input format; opening the device", status: -1)
        }
        let rate = HAL.nominalSampleRate(deviceID)
        PVAudioRingSetSampleRate(ring, Float(rate > 0 ? rate : format.mSampleRate))

        let ring = self.ring
        var proc: AudioDeviceIOProcID?
        // nil queue: the block runs on the device's real-time IO thread. It only copies samples.
        var status = AudioDeviceCreateIOProcIDWithBlock(&proc, deviceID, nil) { _, input, _, _, _ in
            PVAudioRingWriteDownmix(ring, input)
        }
        guard status == noErr, let proc else { throw CoreAudioError(what: "Creating the audio callback", status: status) }
        procID = proc
        status = AudioDeviceStart(deviceID, proc)
        guard status == noErr else { throw CoreAudioError(what: "Starting the device", status: status) }

        // Follow sample-rate changes made in Audio MIDI Setup or by another app.
        let device = deviceID
        let listener: AudioObjectPropertyListenerBlock = { _, _ in
            PVAudioRingSetSampleRate(ring, Float(HAL.nominalSampleRate(device)))
        }
        var addr = HAL.address(kAudioDevicePropertyNominalSampleRate)
        if AudioObjectAddPropertyListenerBlock(deviceID, &addr, nil, listener) == noErr { rateListener = listener }

        return Info(name: name, sampleRate: Double(PVAudioRingSampleRate(ring)),
                    channels: HAL.inputChannelCount(deviceID))
    }

    func stop() {
        if let rateListener {
            var addr = HAL.address(kAudioDevicePropertyNominalSampleRate)
            AudioObjectRemovePropertyListenerBlock(deviceID, &addr, nil, rateListener)
        }
        rateListener = nil
        if let procID {
            AudioDeviceStop(deviceID, procID)
            AudioDeviceDestroyIOProcID(deviceID, procID)
        }
        procID = nil
        tap?.destroy()
        tap = nil
        deviceID = AudioObjectID(kAudioObjectUnknown)
        PVAudioRingSetSampleRate(ring, 0)
    }
}

/// Everything the Mac plays, as a private aggregate device holding one global stereo process
/// tap. The first start asks for System Audio Recording permission; until it's granted the
/// tap delivers silence.
final class SystemAudioTap {
    static let aggregateUIDPrefix = "com.particlevj.systemaudio"

    private(set) var tapID = AudioObjectID(kAudioObjectUnknown)
    private(set) var aggregateID = AudioObjectID(kAudioObjectUnknown)

    @available(macOS 14.2, *)
    init() throws {
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.uuid = UUID()
        description.name = "ParticleVJ system audio"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        var status = AudioHardwareCreateProcessTap(description, &tapID)
        guard status == noErr else { throw CoreAudioError(what: "Creating the system audio tap", status: status) }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "ParticleVJ System Audio",
            kAudioAggregateDeviceUIDKey: Self.aggregateUIDPrefix + "." + UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: description.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        status = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID)
        guard status == noErr else {
            destroy()
            throw CoreAudioError(what: "Creating the system audio device", status: status)
        }
    }

    func destroy() {
        if aggregateID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggregateID) }
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown, #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tapID) }
        tapID = AudioObjectID(kAudioObjectUnknown)
    }
}
