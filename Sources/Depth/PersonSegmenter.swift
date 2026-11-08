import CoreVideo
import Foundation
import Metal
import Vision

/// Person cut-out (owner request, 2026-11-08): Apple Vision's person segmentation (a system
/// framework, no new dependency) on its own thread, with the same hand-off as `DepthEstimator`:
/// the render thread claims the input (never a wait), the frame's command buffer writes the
/// source into it, the completion handler wakes this thread, and the newest mask is published
/// in `latest` as a `DepthMap` (0 = background, 1 = person; low 0, high 1).
final class PersonSegmenter: @unchecked Sendable {
    /// Same frame as the depth model's input, so both maps line up with the homes.
    static let inputWidth = DepthEstimator.inputWidth
    static let inputHeight = DepthEstimator.inputHeight

    /// bgra8Unorm. Written by the GPU only after `tryClaimInput()`.
    let inputTexture: MTLTexture
    let latest = TryLockBox<DepthMap?>(nil)
    let state = TryLockBox(DepthModelState.idle)
    /// Vision quality: 0 fast, 1 balanced, 2 accurate. Set by the render thread.
    let quality = TryLockBox(1)

    private let inputBuffer: CVPixelBuffer
    private let textureCache: CVMetalTextureCache
    private let inputBusy = TryLockBox(false)
    private let pending = TryLockBox<Int?>(nil)
    private let wake = DispatchSemaphore(value: 0)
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
            throw GPUError.creationFailed("person mask input buffer")
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Self.inputWidth,
                                                            height: Self.inputHeight, mipmapped: false)
        desc.usage = [.shaderWrite, .shaderRead]
        desc.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: desc, iosurface: surface, plane: 0) else {
            throw GPUError.creationFailed("person mask input texture")
        }
        texture.label = "Person mask input"
        inputBuffer = input
        inputTexture = texture

        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) == kCVReturnSuccess, let cache else {
            throw GPUError.creationFailed("person mask texture cache")
        }
        textureCache = cache
    }

    /// Render thread: starts the Vision thread on first use.
    func activate() {
        guard thread == nil else { return }
        state.set(.ready)
        let t = Thread { [weak self] in self?.run() }
        t.name = "ParticleVJ.person"
        t.qualityOfService = .userInitiated
        thread = t
        t.start()
    }

    /// Render thread: claims the input for this frame; false if Vision is still busy.
    func tryClaimInput() -> Bool {
        guard state.tryGet() == .ready else { return false }
        return inputBusy.tryExchange(true) == false
    }

    /// From the frame's completion handler, once the GPU has written `inputTexture`.
    func inputWritten(sourceID: Int) {
        pending.set(sourceID)
        wake.signal()
    }

    /// Render thread, once per stats window: masks and average Vision time since last call.
    func takeCounts() -> (maps: Int, latencyMs: Double)? {
        guard let c = counts.tryExchange((0, 0)) else { return nil }
        return (c.maps, c.maps > 0 ? c.latencyMs / Double(c.maps) : 0)
    }

    static func qualityLevel(_ value: Int) -> VNGeneratePersonSegmentationRequest.QualityLevel {
        switch value {
        case 0: return .fast
        case 2: return .accurate
        default: return .balanced
        }
    }

    private func run() {
        let request = VNGeneratePersonSegmentationRequest()
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        var produced = 0
        while true {
            guard wake.wait(timeout: .now() + .seconds(1)) == .success, let sourceID = pending.get() else { continue }
            pending.set(nil)
            autoreleasepool {
                let start = FrameClock.now()
                request.qualityLevel = Self.qualityLevel(quality.get())
                let handler = VNImageRequestHandler(cvPixelBuffer: inputBuffer, options: [:])
                do {
                    try handler.perform([request])
                } catch {
                    inputBusy.set(false)
                    state.set(.failed(error.localizedDescription))
                    return
                }
                inputBusy.set(false)
                guard let mask = request.results?.first?.pixelBuffer else { return }
                var cvTexture: CVMetalTexture?
                guard CVMetalTextureCacheCreateTextureFromImage(
                        nil, textureCache, mask, nil, .r8Unorm, CVPixelBufferGetWidth(mask),
                        CVPixelBufferGetHeight(mask), 0, &cvTexture) == kCVReturnSuccess,
                      let cvTexture, let texture = CVMetalTextureGetTexture(cvTexture) else { return }
                latest.set(DepthMap(pixelBuffer: mask, cvTexture: cvTexture, texture: texture,
                                    low: 0, high: 1, sourceID: sourceID))
                let ms = FrameClock.seconds(ticks: FrameClock.now() - start) * 1000
                counts.mutate { $0.maps += 1; $0.latencyMs += ms }
                produced += 1
                if produced % 64 == 0 { CVMetalTextureCacheFlush(textureCache, 0) }
            }
        }
    }
}
