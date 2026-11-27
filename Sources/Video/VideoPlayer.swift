import AVFoundation
import Combine
import Foundation

/// Main-thread side of file playback: open, play/pause, seek, loop. It never touches
/// the renderer; it hands the render thread a `VideoSource` through a non-blocking box.
@MainActor
final class VideoPlayer: ObservableObject {
    struct Info: Equatable {
        var name: String
        /// A still image: no playback controls.
        var isStill = false
        /// A live window capture: no playback controls either.
        var isLive = false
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
    nonisolated let sourceBox = TryLockBox<(any VideoSource)?>(nil)
    /// While a rebuilt queue seeks to the old position, the render thread keeps showing
    /// the last frame instead of switching to the new queue's first frame.
    nonisolated private let holdOutputSwitch = TryLockBox(false)

    private let player = AVQueuePlayer()
    private let registry: ParameterRegistry
    private var asset: AVURLAsset?
    private var videoTrack: AVAssetTrack?
    private var trackTransform: CGAffineTransform = .identity
    private var clipDuration: CMTime = .zero
    private var looping = false
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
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
                self.currentTime = self.positionInClip(time.seconds)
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
            (sourceBox.get() as? FileVideoSource)?.activeOutput.set(Self.videoOutput(of: player.currentItem))
        }
        loopSubscription = registry.$values
            .map { $0[ParameterRegistry.index(of: .videoLoop)] >= 0.5 }
            .removeDuplicates()
            .sink { [weak self] loop in
                MainActor.assumeIsolated { self?.setLooping(loop) }
            }
    }

    /// Called when this player switches to a file or closes, to stop a live window capture.
    var onLeaveLive: (() -> Void)?

    /// Shows a live source (window capture) instead of a file.
    func showLive(_ source: any VideoSource, name: String, width: Int, height: Int) {
        pause()
        teardownQueue()
        asset = nil
        videoTrack = nil
        sourceBox.set(source)
        errorMessage = nil
        info = Info(name: name, isLive: true, width: width, height: height, frameRate: 60, codec: "Window capture",
                    duration: 0)
        currentTime = 0
    }

    /// A live capture's picture changed size (a new crop region).
    func liveResized(width: Int, height: Int) {
        guard info?.isLive == true else { return }
        info?.width = width
        info?.height = height
    }

    private func leaveLive() {
        if info?.isLive == true { onLeaveLive?() }
    }

    func open(_ url: URL) async {
        errorMessage = nil
        leaveLive()
        let type = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType
        if type?.conforms(to: .image) == true {
            await openImage(url)
            return
        }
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
            videoTrack = track
            trackTransform = transform
            clipDuration = duration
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

    /// A still image becomes a source that never advances; the player is stopped.
    private func openImage(_ url: URL) async {
        do {
            let source = try await Task.detached(priority: .userInitiated) { try StillImageSource(url: url) }.value
            pause()
            teardownQueue()
            asset = nil
            videoTrack = nil
            sourceBox.set(source)
            info = Info(name: url.lastPathComponent, isStill: true, width: source.width, height: source.height,
                        frameRate: 0, codec: "Image", duration: 0)
            currentTime = 0
        } catch {
            errorMessage = "Couldn't open \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    func close() {
        leaveLive()
        pause()
        teardownQueue()
        asset = nil
        videoTrack = nil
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

    /// Coarse seeks while dragging, an exact seek on release. `seconds` is a position within
    /// the clip; when looping, it's applied within the repetition currently playing.
    func scrub(to seconds: Double, finished: Bool) {
        isScrubbing = !finished
        currentTime = seconds
        let base = looping ? currentRepetitionStart() : 0
        let time = CMTime(seconds: base + seconds, preferredTimescale: 600)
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

    /// Builds the player queue for the current loop mode.
    ///
    /// Looping plays one item: a composition of the clip repeated back to back (about two
    /// hours, at most 2,000 repeats). The decoder runs straight through each join and there's
    /// a single video output, so every frame of every pass is shown. AVPlayerLooper (two
    /// alternating items) skipped frames 0–1 at every wrap: the render thread learned of the
    /// item switch after the new item had already advanced (74 of 74 wraps in the M1.6 soak).
    private func rebuildQueue(at seconds: Double, keepShowingLastFrame: Bool) {
        guard let asset else { return }
        teardownQueue(clearSource: !keepShowingLastFrame)
        let resuming = seconds > 0
        holdOutputSwitch.set(resuming)
        let item = AVPlayerItem(asset: looping ? (makeLoopComposition() ?? asset) : asset)
        player.actionAtItemEnd = .pause
        player.insert(item, after: nil)
        attachOutputs(to: [item])
        guard resuming else { return }
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in self?.releaseOutputSwitch() }
        }
    }

    private func releaseOutputSwitch() {
        holdOutputSwitch.set(false)
        (sourceBox.get() as? FileVideoSource)?.activeOutput.set(Self.videoOutput(of: player.currentItem))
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
        if !(sourceBox.get() is FileVideoSource), !items.isEmpty { sourceBox.set(FileVideoSource()) }
        if !holdOutputSwitch.get() {
            (sourceBox.get() as? FileVideoSource)?.activeOutput.set(Self.videoOutput(of: player.currentItem))
        }
    }

    nonisolated private static func videoOutput(of item: AVPlayerItem?) -> AVPlayerItemVideoOutput? {
        item?.outputs.lazy.compactMap { $0 as? AVPlayerItemVideoOutput }.first
    }

    private func teardownQueue(clearSource: Bool = true) {
        statusObservers.removeAll()
        player.removeAllItems()
        holdOutputSwitch.set(false)
        if clearSource { sourceBox.set(nil) }
    }

    private func handleEnd(of item: AVPlayerItem?) {
        guard let item, item == player.currentItem else { return }
        if looping {
            // Reached the end of all repetitions (hours in): start over.
            player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero)
            player.play()
        } else {
            isPlaying = false
        }
    }

    private func makeLoopComposition() -> AVComposition? {
        guard let videoTrack, clipDuration.seconds > 0 else { return nil }
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .video,
                                                      preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
        track.preferredTransform = trackTransform
        let repeats = min(2000, max(1, Int((7200 / clipDuration.seconds).rounded(.up))))
        let range = CMTimeRange(start: .zero, duration: clipDuration)
        do {
            for i in 0..<repeats {
                try track.insertTimeRange(range, of: videoTrack, at: CMTimeMultiply(clipDuration, multiplier: Int32(i)))
            }
        } catch {
            errorMessage = "Couldn't build the loop: \(error.localizedDescription)"
            return nil
        }
        return composition
    }

    /// Position within the clip for a time on the (possibly repeated) item's timeline.
    private func positionInClip(_ seconds: Double) -> Double {
        guard seconds.isFinite else { return 0 }
        let d = clipDuration.seconds
        guard looping, d > 0 else { return seconds }
        return seconds.truncatingRemainder(dividingBy: d)
    }

    /// Start time of the repetition currently playing.
    private func currentRepetitionStart() -> Double {
        let d = clipDuration.seconds
        let now = player.currentTime().seconds
        guard d > 0, now.isFinite else { return 0 }
        return (now / d).rounded(.down) * d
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
