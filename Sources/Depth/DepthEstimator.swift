import CoreML
import CoreVideo
import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

/// One finished model result: raw relative inverse depth (larger = nearer) at the model's
/// resolution, wrapped as a Metal texture without copying, plus the range that maps it to
/// 0 far .. 1 near. The pixel buffer must stay alive until the GPU has read it.
struct DepthMap: @unchecked Sendable {
    let pixelBuffer: CVPixelBuffer
    let cvTexture: CVMetalTexture
    let texture: MTLTexture
    let low: Float
    let high: Float
    /// Which source (clip, image, fit, output size) the input was captured from.
    let sourceID: Int
}

enum DepthModelState: Equatable, Sendable {
    case idle       // AI depth not used yet; the model isn't loaded
    case loading
    case ready
    case missing    // the app was built without the model (Tools/fetch-depth-model.sh)
    case failed(String)
}

/// Runs the monocular depth model (Depth Anything V2 Small, Core ML) on its own thread, on
/// the Neural Engine, at whatever rate it manages. The render thread never waits on it:
///
/// 1. Render thread: `tryClaimInput()`; if the model is idle, the frame's command buffer
///    writes the source into `inputTexture` (an IOSurface the model reads directly).
/// 2. GPU completion: `inputWritten(sourceID:)` wakes this thread.
/// 3. This thread: predicts into a pooled IOSurface buffer, measures its range, publishes it
///    in `latest`; the render thread picks it up with `tryGet()`.
final class DepthEstimator: @unchecked Sendable {
    static let modelName = "DepthAnythingV2SmallF16"
    static let inputWidth = 518
    static let inputHeight = 392

    /// bgra8Unorm, model input size. Written by the GPU only after `tryClaimInput()`.
    let inputTexture: MTLTexture
    let latest = TryLockBox<DepthMap?>(nil)
    let state = TryLockBox(DepthModelState.idle)

    private let inputBuffer: CVPixelBuffer
    private let outputPool: CVPixelBufferPool
    private let textureCache: CVMetalTextureCache
    /// True from the render thread's claim until the model has finished reading the input.
    private let inputBusy = TryLockBox(false)
    /// Source of the input waiting for the model.
    private let pending = TryLockBox<Int?>(nil)
    private let wake = DispatchSemaphore(value: 0)
    /// Results and summed model time since the last `takeCounts()`.
    private let counts = TryLockBox((maps: 0, latencyMs: 0.0))
    private var thread: Thread?   // render thread only

    init(device: MTLDevice) throws {
        let attrs: [String: Any] = [
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ]
        var input: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, Self.inputWidth, Self.inputHeight, kCVPixelFormatType_32BGRA,
                                  attrs as CFDictionary, &input) == kCVReturnSuccess,
              let input, let surface = CVPixelBufferGetIOSurface(input)?.takeUnretainedValue() else {
            throw GPUError.creationFailed("depth model input buffer")
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Self.inputWidth,
                                                            height: Self.inputHeight, mipmapped: false)
        desc.usage = [.shaderWrite, .shaderRead]
        desc.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: desc, iosurface: surface, plane: 0) else {
            throw GPUError.creationFailed("depth model input texture")
        }
        texture.label = "Depth model input"
        inputBuffer = input
        inputTexture = texture

        var outputAttrs = attrs
        outputAttrs[kCVPixelBufferPixelFormatTypeKey as String] = kCVPixelFormatType_OneComponent16Half
        outputAttrs[kCVPixelBufferWidthKey as String] = Self.inputWidth
        outputAttrs[kCVPixelBufferHeightKey as String] = Self.inputHeight
        var pool: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(nil, nil, outputAttrs as CFDictionary, &pool) == kCVReturnSuccess,
              let pool else { throw GPUError.creationFailed("depth output pool") }
        outputPool = pool

        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) == kCVReturnSuccess, let cache else {
            throw GPUError.creationFailed("depth texture cache")
        }
        textureCache = cache
    }

    /// Render thread: loads the model on first use (on the depth thread).
    func activate() {
        guard thread == nil else { return }
        state.set(.loading)
        let t = Thread { [weak self] in self?.run() }
        t.name = "ParticleVJ.depth"
        t.qualityOfService = .userInitiated
        thread = t
        t.start()
    }

    /// Render thread: claims the model input for this frame. False (never a wait) if the
    /// model isn't ready or is still working on the previous input.
    func tryClaimInput() -> Bool {
        guard state.tryGet() == .ready else { return false }
        return inputBusy.tryExchange(true) == false
    }

    /// From the frame's completion handler, once the GPU has written `inputTexture`.
    func inputWritten(sourceID: Int) {
        pending.set(sourceID)
        wake.signal()
    }

    /// Render thread, once per stats window: results and average model time since last call.
    func takeCounts() -> (maps: Int, latencyMs: Double)? {
        guard let c = counts.tryExchange((0, 0)) else { return nil }
        return (c.maps, c.maps > 0 ? c.latencyMs / Double(c.maps) : 0)
    }

    private func run() {
        guard let url = Bundle.main.url(forResource: Self.modelName, withExtension: "mlmodelc") else {
            state.set(.missing)
            return
        }
        let model: MLModel
        let input: MLFeatureProvider
        do {
            let config = MLModelConfiguration()
            // Neural Engine, CPU as fallback: the GPU stays free for rendering and Resolume.
            config.computeUnits = .cpuAndNeuralEngine
            model = try MLModel(contentsOf: url, configuration: config)
            input = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: inputBuffer)])
        } catch {
            state.set(.failed(error.localizedDescription))
            return
        }
        state.set(.ready)

        var range = DepthRange()
        var produced = 0
        // `PVJ_DEPTH_DUMP=/path/depth-#.png` saves the first normalized map of each source
        // (# = source number), white = near. For checking what the model sees.
        let dumpPath = ProcessInfo.processInfo.environment["PVJ_DEPTH_DUMP"]
        var dumpedSource = -1
        while true {
            guard wake.wait(timeout: .now() + .seconds(1)) == .success, let sourceID = pending.get() else { continue }
            pending.set(nil)
            autoreleasepool {
                let start = FrameClock.now()
                let options = MLPredictionOptions()
                var backing: CVPixelBuffer?
                CVPixelBufferPoolCreatePixelBuffer(nil, outputPool, &backing)
                if let backing { options.outputBackings = ["depth": backing] }
                let result = try? model.prediction(from: input, options: options)
                inputBusy.set(false)
                guard let depth = result?.featureValue(for: "depth")?.imageBufferValue,
                      let measured = Self.measureRange(depth) else { return }
                range.update(measured, sourceID: sourceID)
                if let dumpPath, sourceID != dumpedSource {
                    dumpedSource = sourceID
                    Self.writePNG(depth, low: range.low, high: range.high,
                                  to: URL(fileURLWithPath: dumpPath.replacingOccurrences(of: "#", with: "\(sourceID)")))
                }

                var cvTexture: CVMetalTexture?
                guard CVMetalTextureCacheCreateTextureFromImage(
                        nil, textureCache, depth, nil, .r16Float, CVPixelBufferGetWidth(depth),
                        CVPixelBufferGetHeight(depth), 0, &cvTexture) == kCVReturnSuccess,
                      let cvTexture, let texture = CVMetalTextureGetTexture(cvTexture) else { return }
                latest.set(DepthMap(pixelBuffer: depth, cvTexture: cvTexture, texture: texture,
                                    low: range.low, high: range.high, sourceID: sourceID))
                let ms = FrameClock.seconds(ticks: FrameClock.now() - start) * 1000
                counts.mutate { $0.maps += 1; $0.latencyMs += ms }
                produced += 1
                if produced % 64 == 0 { CVMetalTextureCacheFlush(textureCache, 0) }
            }
        }
    }

    /// 1st and 99th percentile of the raw output, from every 4th pixel in each direction.
    /// Percentiles rather than min/max so a few extreme pixels don't flatten everything else.
    static func measureRange(_ buffer: CVPixelBuffer) -> (low: Float, high: Float)? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent16Half else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        var samples: [Float] = []
        samples.reserveCapacity((width / 4 + 1) * (height / 4 + 1))
        for y in stride(from: 0, to: height, by: 4) {
            let row = (base + y * rowBytes).assumingMemoryBound(to: UInt16.self)
            for x in stride(from: 0, to: width, by: 4) {
                let v = halfToFloat(row[x])
                if v.isFinite { samples.append(v) }
            }
        }
        return percentileRange(samples)
    }

    private static func writePNG(_ buffer: CVPixelBuffer, low: Float, high: Float, to url: URL) {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        var gray = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            let row = (base + y * rowBytes).assumingMemoryBound(to: UInt16.self)
            for x in 0..<width {
                let d = (halfToFloat(row[x]) - low) / max(high - low, 1e-4)
                gray[y * width + x] = UInt8(min(max(d, 0), 1) * 255)
            }
        }
        guard let provider = CGDataProvider(data: Data(gray) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8,
                                  bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider, decode: nil,
                                  shouldInterpolate: false, intent: .defaultIntent),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }

    /// IEEE half → Float. Swift's Float16 isn't available when building for Intel Macs.
    static func halfToFloat(_ h: UInt16) -> Float {
        let sign: UInt32 = UInt32(h & 0x8000) << 16
        let exponent = Int((h >> 10) & 0x1F)
        let mantissa = UInt32(h & 0x3FF)
        switch exponent {
        case 0:   // zero / subnormal
            return Float(bitPattern: sign) + (sign != 0 ? -1 : 1) * Float(mantissa) * 0x1p-24
        case 31:  // inf / NaN
            return Float(bitPattern: sign | 0x7F80_0000 | (mantissa << 13))
        default:
            return Float(bitPattern: sign | UInt32(exponent + 112) << 23 | (mantissa << 13))
        }
    }

    static func percentileRange(_ values: [Float]) -> (low: Float, high: Float)? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let low = sorted[Int(Float(sorted.count - 1) * 0.01)]
        let high = sorted[Int(Float(sorted.count - 1) * 0.99)]
        return (low, max(high, low + 1e-3))
    }
}

/// The normalization range, eased between results of the same source so the whole cloud
/// doesn't pump in depth when the measured range wobbles; a new source takes its range at once.
struct DepthRange {
    var low: Float = 0
    var high: Float = 1
    private var sourceID: Int?

    mutating func update(_ measured: (low: Float, high: Float), sourceID: Int) {
        if self.sourceID != sourceID {
            self.sourceID = sourceID
            low = measured.low
            high = measured.high
        } else {
            low += (measured.low - low) * 0.25
            high += (measured.high - high) * 0.25
        }
    }
}
