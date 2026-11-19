import Metal

/// The last few seconds of the source picture, so the particles can take their picture from
/// the past (Delay; owner request, 2026-11-19: "particles based on the image a couple seconds
/// back"). 30 times a second the source's own reduced mip level (≤ 1280 px wide) is copied
/// into a ring of small mipmapped textures, a GPU blit, nothing re-rendered. Allocated on
/// first use and freed after Delay has been 0 for a few seconds. Render thread only.
final class SourceHistory {
    static let maxSeconds: Double = 4
    static let rate: Double = 30
    static let maxWidth = 1280
    /// How long Delay must stay at 0 before the memory is given back.
    static let idleRelease: Double = 5

    private let device: MTLDevice
    private var frames: [MTLTexture] = []
    private var views: [MTLTexture] = []
    private var times: [Double] = []
    private var next = 0
    private var stored = 0
    private var lastCapture = -Double.infinity
    private var idleSince: Double?
    /// The source mip level copied (its size is what's stored).
    private(set) var level = 0

    init(device: MTLDevice) { self.device = device }

    /// Number of seconds the history holds right now.
    var span: Double {
        guard stored > 1 else { return 0 }
        let newest = times[(next - 1 + frames.count) % frames.count]
        let oldest = times[(next - stored + frames.count) % frames.count]
        return newest - oldest
    }

    /// Records this frame's source if a capture is due, and returns the picture `delay`
    /// seconds back (sRGB view, linear on sampling) with the mip level it was taken from,
    /// or nil when there's nothing to use (delay 0, or no history yet).
    func update(into commandBuffer: MTLCommandBuffer, source: MTLTexture, delay: Float,
                time: Double) -> (texture: MTLTexture, level: Int)? {
        guard delay > 0.001 else {
            if let idle = idleSince {
                if time - idle > Self.idleRelease, !frames.isEmpty { release() }
            } else {
                idleSince = time
            }
            return nil
        }
        idleSince = nil
        guard allocate(for: source) else { return nil }

        if time - lastCapture >= 1 / Self.rate || time < lastCapture {
            lastCapture = time
            let slot = next
            if let blit = commandBuffer.makeBlitCommandEncoder() {
                blit.label = "Source history"
                blit.copy(from: source, sourceSlice: 0, sourceLevel: level, to: frames[slot],
                          destinationSlice: 0, destinationLevel: 0, sliceCount: 1, levelCount: 1)
                blit.generateMipmaps(for: frames[slot])
                blit.endEncoding()
            }
            times[slot] = time
            next = (next + 1) % frames.count
            stored = min(stored + 1, frames.count)
        }
        return pick(delay: Double(delay), now: time).map { (views[$0], level) }
    }

    /// When the frame `delay` seconds back was captured (tests).
    func pickedTime(delay: Double, now: Double) -> Double? { pick(delay: delay, now: now).map { times[$0] } }

    /// The stored frame closest to `delay` seconds ago (the oldest while history is short).
    private func pick(delay: Double, now: Double) -> Int? {
        guard stored > 0 else { return nil }
        let want = now - delay
        var best = (next - 1 + frames.count) % frames.count
        for back in 0..<stored {
            let i = (next - 1 - back + frames.count * 2) % frames.count
            best = i
            if times[i] <= want { break }
        }
        return best
    }

    private func allocate(for source: MTLTexture) -> Bool {
        var lvl = 0
        while (source.width >> lvl) > Self.maxWidth, lvl + 1 < source.mipmapLevelCount { lvl += 1 }
        let w = max(1, source.width >> lvl), h = max(1, source.height >> lvl)
        if let first = frames.first, first.width == w, first.height == h, first.pixelFormat == source.pixelFormat {
            return true
        }
        release()
        level = lvl
        let count = Int(Self.maxSeconds * Self.rate) + 2
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: source.pixelFormat, width: w, height: h,
                                                            mipmapped: true)
        desc.usage = [.shaderRead, .pixelFormatView]
        desc.storageMode = .private
        for i in 0..<count {
            guard let t = device.makeTexture(descriptor: desc),
                  let v = t.makeTextureView(pixelFormat: .bgra8Unorm_srgb) else { release(); return false }
            t.label = "Source history \(i) \(w)x\(h)"
            frames.append(t)
            views.append(v)
        }
        times = [Double](repeating: -Double.infinity, count: count)
        return true
    }

    /// A new clip: forget the old one's frames (keeps the memory).
    func reset() {
        next = 0
        stored = 0
        lastCapture = -Double.infinity
    }

    /// Frees the history (and starts over the next time Delay is used).
    func release() {
        frames = []
        views = []
        times = []
        next = 0
        stored = 0
        lastCapture = -Double.infinity
    }
}
