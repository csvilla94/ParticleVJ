import AVFoundation
import Combine
import Foundation

/// Main-thread side of file playback: open, play/pause, seek, loop. It never touches
/// the renderer; it hands the render thread a `VideoSource` through a non-blocking box.
@MainActor
final class VideoPlayer: ObservableObject {
    struct Info: Equatable {
        var name: String
        var width: Int
        var height: Int
        var frameRate: Double
        var codec: String
        var duration: Double
    }

    @Published private(set) var info: Info?
    @Published private(set) var isPlaying = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var errorMessage: String?

    /// Read by the render thread with `tryGet()`.
    nonisolated let sourceBox = TryLockBox<FileVideoSource?>(nil)
    /// While a rebuilt queue seeks to the old position, the render thread keeps showing
    /// the last frame instead of switching to the new queue's first frame.
    nonisolated private let holdOutputSwitch = TryLockBox(false)

    private let player = AVQueuePlayer()
    private let registry: ParameterRegistry
    private var asset: AVURLAsset?
    private var looper: AVPlayerLooper?
    private var looping = false
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var itemsObserver: NSKeyValueObservation?
    private var currentItemObserver: NSKeyValueObservation?
    private var statusObservers: [NSKeyValueObservation] = []
    private var loopSubscription: AnyCancellable?
    private var isScrubbing = false

    init(registry: ParameterRegistry) {
        self.registry = registry
        // VJ output: the clip's own audio stays silent.
        player.isMuted = true
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 20), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, !self.isScrubbing else { return }
                self.currentTime = time.seconds.isFinite ? time.seconds : 0
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: nil, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated { self?.handleEnd(of: note.object as? AVPlayerItem) }
        }
        // Point the render thread at the playing item's output the moment it changes,
        // from AVFoundation's own thread, so the loop wrap doesn't wait on the main thread.
        let sourceBox = self.sourceBox
        let hold = holdOutputSwitch
        currentItemObserver = player.observe(\.currentItem, options: [.initial, .new]) { player, _ in
            guard !hold.get() else { return }
            sourceBox.get()?.activeOutput.set(Self.videoOutput(of: player.currentItem))
        }
        loopSubscription = registry.$values
            .map { $0[ParameterRegistry.index(of: .videoLoop)] >= 0.5 }
            .removeDuplicates()
            .sink { [weak self] loop in
                MainActor.assumeIsolated { self?.setLooping(loop) }
            }
    }

    func open(_ url: URL) async {
        errorMessage = nil
        let asset = AVURLAsset(url: url)
        do {
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                errorMessage = "\(url.lastPathComponent) has no video track"
                return
            }
            let (size, transform, fps, formats) = try await track.load(
                .naturalSize, .preferredTransform, .nominalFrameRate, .formatDescriptions)
            let duration = try await asset.load(.duration)
            let oriented = size.applying(transform)
            let codec = formats.first.map { Self.codecName(CMFormatDescriptionGetMediaSubType($0)) } ?? "?"

            self.asset = asset
            info = Info(name: url.lastPathComponent,
                        width: Int(abs(oriented.width).rounded()),
                        height: Int(abs(oriented.height).rounded()),
                        frameRate: Double(fps), codec: codec,
                        duration: duration.seconds.isFinite ? duration.seconds : 0)
            currentTime = 0
            rebuildQueue(at: 0, keepShowingLastFrame: false)
            play()
        } catch {
            errorMessage = "Couldn't open \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    func close() {
        pause()
        teardownQueue()
        asset = nil
        info = nil
        currentTime = 0
    }

    func play() {
        guard player.currentItem != nil else { return }
        if !looping, let info, currentTime >= info.duration - 0.05 { seek(to: 0) }
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func togglePlay() { isPlaying ? pause() : play() }

    /// Coarse seeks while dragging, an exact seek on release.
    func scrub(to seconds: Double, finished: Bool) {
        isScrubbing = !finished
        currentTime = seconds
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        if finished {
            player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        } else {
            player.seek(to: time, toleranceBefore: .positiveInfinity, toleranceAfter: .positiveInfinity)
        }
    }

    func seek(to seconds: Double) { scrub(to: seconds, finished: true) }

    // MARK: - Queue

    private func setLooping(_ loop: Bool) {
        guard loop != looping else { return }
        looping = loop
        guard asset != nil else { return }
        let wasPlaying = isPlaying
        rebuildQueue(at: currentTime, keepShowingLastFrame: true)
        if wasPlaying { play() }
    }

    /// Builds the player queue for the current loop mode. Looping uses AVPlayerLooper, which
    /// keeps the next copy of the clip queued and pre-decoded, so the wrap is gapless.
    private func rebuildQueue(at seconds: Double, keepShowingLastFrame: Bool) {
        guard let asset else { return }
        teardownQueue(clearSource: !keepShowingLastFrame)
        let resuming = seconds > 0
        holdOutputSwitch.set(resuming)
        let template = AVPlayerItem(asset: asset)
        if looping {
            player.actionAtItemEnd = .advance
            looper = AVPlayerLooper(player: player, templateItem: template)
            // The looper may create or replace its copies later; re-attach outputs when it does.
            itemsObserver = looper?.observe(\.loopingPlayerItems, options: [.initial]) { [weak self] looper, _ in
                let items = looper.loopingPlayerItems
                Task { @MainActor in self?.attachOutputs(to: items) }
            }
        } else {
            player.actionAtItemEnd = .pause
            player.insert(template, after: nil)
            attachOutputs(to: [template])
        }
        guard resuming else { return }
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.releaseOutputSwitch() }
        }
    }

    private func releaseOutputSwitch() {
        holdOutputSwitch.set(false)
        sourceBox.get()?.activeOutput.set(Self.videoOutput(of: player.currentItem))
    }

    private func attachOutputs(to items: [AVPlayerItem]) {
        statusObservers.removeAll()
        for item in items {
            if Self.videoOutput(of: item) == nil { item.add(FileVideoSource.makeOutput()) }
            statusObservers.append(item.observe(\.status) { [weak self] item, _ in
                guard item.status == .failed else { return }
                let message = item.error?.localizedDescription ?? "Playback failed"
                Task { @MainActor in self?.errorMessage = message }
            })
        }
        if sourceBox.get() == nil, !items.isEmpty { sourceBox.set(FileVideoSource()) }
        if !holdOutputSwitch.get() {
            sourceBox.get()?.activeOutput.set(Self.videoOutput(of: player.currentItem))
        }
    }

    nonisolated private static func videoOutput(of item: AVPlayerItem?) -> AVPlayerItemVideoOutput? {
        item?.outputs.lazy.compactMap { $0 as? AVPlayerItemVideoOutput }.first
    }

    private func teardownQueue(clearSource: Bool = true) {
        itemsObserver = nil
        statusObservers.removeAll()
        looper?.disableLooping()
        looper = nil
        player.removeAllItems()
        holdOutputSwitch.set(false)
        if clearSource { sourceBox.set(nil) }
    }

    private func handleEnd(of item: AVPlayerItem?) {
        guard !looping, let item, item == player.currentItem else { return }
        isPlaying = false
    }

    private static func codecName(_ code: FourCharCode) -> String {
        switch code {
        case kCMVideoCodecType_HEVC: return "HEVC"
        case kCMVideoCodecType_H264: return "H.264"
        case kCMVideoCodecType_AppleProRes422: return "ProRes 422"
        case kCMVideoCodecType_AppleProRes422HQ: return "ProRes 422 HQ"
        case kCMVideoCodecType_AppleProRes422LT: return "ProRes 422 LT"
        case kCMVideoCodecType_AppleProRes422Proxy: return "ProRes Proxy"
        case kCMVideoCodecType_AppleProRes4444: return "ProRes 4444"
        case kCMVideoCodecType_AppleProRes4444XQ: return "ProRes 4444 XQ"
        default:
            let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xFF) }
            return String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? "?"
        }
    }
}
