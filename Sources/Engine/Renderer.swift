import CoreVideo
import Metal
import QuartzCore

/// A decoded video frame wrapped as a Metal texture without copying. The CVMetalTexture
/// must stay alive until the GPU has finished reading it.
struct VideoFrame {
    let pixelBuffer: CVPixelBuffer
    let cvTexture: CVMetalTexture
    let texture: MTLTexture
}

/// Encodes one frame: produce the output texture once, then let the preview and
/// Syphon consume it. Nothing is rendered twice.
///
/// Particles mode: source (video or test signal) → source texture → mips → simulate →
/// draw into HDR → tonemap into the output. Video mode: source straight into the output.
final class Renderer {
    static let outputPixelFormat: MTLPixelFormat = .bgra8Unorm
    static let hdrPixelFormat: MTLPixelFormat = .rgba16Float

    /// What one frame encoded, for stats and timing.
    struct FrameResult {
        var passes: Set<GPUPass>
        var particleCount: Int
        /// The particles used the AI depth map this frame.
        var usedAIDepth = false
        /// The particles were cut by the person mask this frame.
        var usedPersonMask = false
    }

    let gpu: GPUContext
    /// Size-dependent textures. Replaced by `resize` on the render thread only; frames
    /// already on the GPU keep the old ones alive (command buffers retain their resources).
    private(set) var targets: OutputTargets
    /// The texture Syphon and the preview consume. Render thread only.
    var outputTexture: MTLTexture { targets.output }
    private let sourcePipeline: MTLRenderPipelineState
    private let previewPipeline: MTLRenderPipelineState
    private let uniformBuffers: [MTLBuffer]
    private let textureCache: CVMetalTextureCache
    /// Bound when there's no video so the shader never reads an unbound slot.
    private let placeholderTexture: MTLTexture
    private let particles: ParticleSystem
    private let tonemap: TonemapPass
    private let depth: DepthPass
    private let person: DepthPass
    private let bloom: BloomPass
    private let trails: TrailsPass
    private let edgeTrails: TrailsPass
    private let history: SourceHistory
    private let postPrep: PostPrepPass
    /// What the source texture (and its mips) currently hold, so an unchanged picture isn't
    /// redrawn: a 30 fps clip at 60 fps output repeats every other frame, a still never changes.
    /// The video texture is held strongly so identity can't be confused with a reused address.
    private var sourceState: (video: MTLTexture, target: MTLTexture, fill: UInt32, pattern: UInt32)?

    init(gpu: GPUContext, outputWidth: Int, outputHeight: Int, framesInFlight: Int) throws {
        self.gpu = gpu
        let device = gpu.device

        targets = try OutputTargets(device: device, width: outputWidth, height: outputHeight)

        particles = try ParticleSystem(device: device, library: gpu.library, hdrFormat: Self.hdrPixelFormat,
                                       framesInFlight: framesInFlight)
        tonemap = try TonemapPass(device: device, library: gpu.library, outputFormat: Self.outputPixelFormat)
        depth = try DepthPass(device: device, library: gpu.library)
        person = try DepthPass(device: device, library: gpu.library, pass: .person, label: "Person mask")
        bloom = try BloomPass(device: device, library: gpu.library)
        trails = try TrailsPass(device: device, library: gpu.library)
        history = SourceHistory(device: device)
        edgeTrails = try TrailsPass(device: device, library: gpu.library, kernel: "edgeTrailsUpdate",
                                    pass: .edgeTrails, label: "Edge trails")
        postPrep = try PostPrepPass(device: device, library: gpu.library)

        sourcePipeline = try Self.makePipeline(device: device, library: gpu.library, label: "Source",
                                               vertex: "fullscreenVertex", fragment: "sourceFragment")
        previewPipeline = try Self.makePipeline(device: device, library: gpu.library, label: "Preview",
                                                vertex: "previewVertex", fragment: "previewFragment")

        uniformBuffers = try (0..<framesInFlight).map { i in
            guard let b = device.makeBuffer(length: MemoryLayout<FrameUniforms>.stride, options: .storageModeShared) else {
                throw GPUError.creationFailed("uniform buffer")
            }
            b.label = "FrameUniforms[\(i)]"
            return b
        }

        var cache: CVMetalTextureCache?
        guard CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) == kCVReturnSuccess, let cache else {
            throw GPUError.creationFailed("video texture cache")
        }
        textureCache = cache

        let phDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        phDesc.usage = .shaderRead
        phDesc.storageMode = .private
        guard let ph = device.makeTexture(descriptor: phDesc) else { throw GPUError.creationFailed("placeholder texture") }
        ph.label = "Video placeholder"
        placeholderTexture = ph
    }

    /// Wraps a decoded IOSurface-backed BGRA buffer as a Metal texture (zero copy).
    func makeVideoFrame(_ pixelBuffer: CVPixelBuffer) -> VideoFrame? {
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        var cvTexture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            nil, textureCache, pixelBuffer, nil, .bgra8Unorm, width, height, 0, &cvTexture)
        guard status == kCVReturnSuccess, let cvTexture, let texture = CVMetalTextureGetTexture(cvTexture) else {
            return nil
        }
        return VideoFrame(pixelBuffer: pixelBuffer, cvTexture: cvTexture, texture: texture)
    }

    /// Releases cache entries no longer referenced. Call about once a second.
    func flushTextureCache() { CVMetalTextureCacheFlush(textureCache, 0) }

    private static func makePipeline(device: MTLDevice, library: MTLLibrary, label: String,
                                     vertex: String, fragment: String) throws -> MTLRenderPipelineState {
        let desc = MTLRenderPipelineDescriptor()
        desc.label = label
        desc.vertexFunction = library.makeFunction(name: vertex)
        desc.fragmentFunction = library.makeFunction(name: fragment)
        guard desc.vertexFunction != nil, desc.fragmentFunction != nil else {
            throw GPUError.creationFailed("shader functions \(vertex)/\(fragment)")
        }
        desc.colorAttachments[0].pixelFormat = outputPixelFormat
        return try device.makeRenderPipelineState(descriptor: desc)
    }

    /// Encodes the whole frame into `outputTexture`. The only per-frame CPU→GPU writes are
    /// the two small uniform structs for this slot.
    func encodeFrame(into commandBuffer: MTLCommandBuffer, slot: Int, uniforms: FrameUniforms,
                     video: MTLTexture?, mode: OutputMode, particleSettings: ParticleSettings,
                     dt: Float, perf: PerfMonitor, depthRequest: DepthFrameRequest? = nil,
                     personRequest: DepthFrameRequest? = nil) -> FrameResult {
        var u = uniforms
        memcpy(uniformBuffers[slot].contents(), &u, MemoryLayout<FrameUniforms>.stride)

        let t = targets
        guard mode == .particles else {
            sourceState = nil   // Video mode doesn't keep the source texture up to date
            trails.skip()
            edgeTrails.skip()
            encodeSource(into: commandBuffer, slot: slot, target: t.output, video: video, perf: perf)
            return FrameResult(passes: [.source], particleCount: 0)
        }

        // The test signal animates every frame; a video only changes on a new frame, or when
        // the fit, test pattern or output size changes.
        var passes: Set<GPUPass> = [.simulate, .particles, .tonemap]
        let unchanged = video != nil && sourceState.map {
            $0.video === video && $0.target === t.source && $0.fill == u.fillMode && $0.pattern == u.testPattern
        } ?? false
        if !unchanged {
            encodeSource(into: commandBuffer, slot: slot, target: t.source, video: video, perf: perf)

            let mipPass = MTLBlitPassDescriptor()
            perf.attach(.mips, slot: slot, to: mipPass)
            if let blit = commandBuffer.makeBlitCommandEncoder(descriptor: mipPass) {
                blit.label = "Source mips"
                blit.generateMipmaps(for: t.sourceLinear)
                blit.endEncoding()
            }
            passes.formUnion([.source, .mips])
            sourceState = video.map { ($0, t.source, u.fillMode, u.testPattern) }
        }

        // Delay: the particles take their picture from a moment ago (the dry picture stays live).
        var particleSource = t.sourceLinear
        var sourceLodOffset: Float = 0
        if let past = history.update(into: commandBuffer, source: t.source, delay: particleSettings.delay,
                                     time: Double(u.time)) {
            particleSource = past.texture
            sourceLodOffset = Float(past.level)
        }

        let outputSize = SIMD2(Float(t.output.width), Float(t.output.height))
        // Fill crops the source to the frame, so homes cover the whole frame.
        let homeRect = u.hasVideo != 0 && u.fillMode == 0
            ? HomeRect.aspectFit(source: SIMD2(Float(u.videoSize.x), Float(u.videoSize.y)), output: outputSize)
            : .full
        var depthMap: MTLTexture?
        if let depthRequest, depthRequest.capture != nil || depthRequest.map != nil {
            depthMap = depth.encode(into: commandBuffer, slot: slot, request: depthRequest, source: t.source,
                                    homeRect: homeRect, perf: perf)
            passes.insert(.depth)
        }
        var personMask: MTLTexture?
        if let personRequest, personRequest.capture != nil || personRequest.map != nil {
            personMask = person.encode(into: commandBuffer, slot: slot, request: personRequest, source: t.source,
                                       homeRect: homeRect, perf: perf)
            passes.insert(.person)
        }
        let (particleUniforms, grid) = particles.prepare(slot: slot, settings: particleSettings, homeRect: homeRect,
                                                         outputSize: outputSize, time: u.time, dt: dt,
                                                         aiDepth: depthMap != nil, personMask: personMask != nil,
                                                         sourceLodOffset: sourceLodOffset)
        particles.encodeSimulation(into: commandBuffer, slot: slot, grid: grid, homeRect: homeRect,
                                   source: particleSource, depthMap: depthMap, personMask: personMask, perf: perf)
        particles.encodeDraw(into: commandBuffer, slot: slot, grid: grid, shape: particleSettings.shape, target: t.hdr, depthMap: depthMap, perf: perf)
        if particleSettings.tiltBlur > 0 || particleSettings.maskAmount > 0 {
            postPrep.encode(into: commandBuffer, slot: slot, hdr: t.hdr, uniforms: particleUniforms,
                            settings: particleSettings, perf: perf)
            passes.insert(.post)
        }
        if particleSettings.bloomAmount > 0 {
            bloom.encode(into: commandBuffer, slot: slot, hdr: t.hdr, targets: t, uniforms: particleUniforms,
                         threshold: particleSettings.bloomThreshold, radius: particleSettings.bloomRadius, perf: perf)
            passes.insert(.bloom)
        }
        var trailTexture: MTLTexture?
        if particleSettings.trailAmount > 0 {
            trailTexture = trails.encode(into: commandBuffer, slot: slot, hdr: t.hdr, uniforms: particleUniforms,
                                         decay: particleSettings.trailDecay, blur: particleSettings.trailBlur,
                                         halfRes: particleSettings.trailHalfRes, dt: dt, perf: perf)
            if trailTexture != nil { passes.insert(.trails) }
        } else {
            trails.skip()
        }
        var edgeTrailTexture: MTLTexture?
        if particleSettings.edgeTrailAmount > 0 {
            edgeTrailTexture = edgeTrails.encode(into: commandBuffer, slot: slot, hdr: t.hdr, uniforms: particleUniforms,
                                                 decay: particleSettings.edgeTrailLength, blur: 1, halfRes: true,
                                                 dt: dt, perf: perf)
            if edgeTrailTexture != nil { passes.insert(.edgeTrails) }
        } else {
            edgeTrails.skip()
        }
        tonemap.encode(into: commandBuffer, slot: slot, hdr: t.hdr, bloom: t.bloomA, trails: trailTexture ?? t.bloomA,
                       image: t.sourceLinear, tilt: postPrep.tiltTexture ?? t.bloomA,
                       maskNoise: postPrep.maskTexture ?? t.bloomA, edgeTrail: edgeTrailTexture ?? t.bloomA, output: t.output, uniforms: particleUniforms, perf: perf)
        return FrameResult(passes: passes, particleCount: grid.count, usedAIDepth: depthMap != nil,
                           usedPersonMask: personMask != nil)
    }

    /// Video (aspect-fit) or the test signal, plus the optional test pattern, into `target`.
    private func encodeSource(into commandBuffer: MTLCommandBuffer, slot: Int, target: MTLTexture,
                              video: MTLTexture?, perf: PerfMonitor) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        perf.attach(.source, slot: slot, to: pass)

        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        enc.label = "Source"
        enc.setRenderPipelineState(sourcePipeline)
        enc.setFragmentBuffer(uniformBuffers[slot], offset: 0, index: Int(BufferIndexFrameUniforms.rawValue))
        enc.setFragmentTexture(video ?? placeholderTexture, index: Int(TextureIndexVideo.rawValue))
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }

    /// Reallocates the size-dependent textures. Render thread only, between frames.
    func resize(width: Int, height: Int) throws {
        guard width != targets.output.width || height != targets.output.height else { return }
        targets = try OutputTargets(device: gpu.device, width: width, height: height)
    }

    /// A new clip: trails start over instead of smearing the old one into it. Render thread only.
    func resetTrails() { trails.reset(); edgeTrails.reset(); history.reset() }

    /// Draws a finished output frame into the preview drawable, aspect-fit. Called from the
    /// preview thread with the exact texture that frame was rendered into.
    func encodePreview(into commandBuffer: MTLCommandBuffer, drawable: CAMetalDrawable, source: MTLTexture,
                       slot: Int, perf: PerfMonitor?) {
        let target = drawable.texture
        let outAspect = Float(source.width) / Float(source.height)
        let viewAspect = Float(target.width) / Float(max(target.height, 1))
        var p = PreviewUniforms()
        p.scale = viewAspect > outAspect
            ? SIMD2<Float>(outAspect / viewAspect, 1)
            : SIMD2<Float>(1, viewAspect / outAspect)

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        perf?.attach(.preview, slot: slot, to: pass)

        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        enc.label = "Preview"
        enc.setRenderPipelineState(previewPipeline)
        enc.setVertexBytes(&p, length: MemoryLayout<PreviewUniforms>.stride, index: Int(BufferIndexPreviewUniforms.rawValue))
        enc.setFragmentTexture(source, index: Int(TextureIndexSource.rawValue))
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }
}

/// The textures whose size follows the output resolution.
struct OutputTargets {
    /// bgra8Unorm, sRGB-encoded: what Syphon publishes and the preview shows.
    let output: MTLTexture
    /// Output-sized, mipmapped copy of the source that particles sample. Written as
    /// bgra8Unorm (sRGB-encoded bytes), read through an sRGB view so samples and mips are
    /// in linear light.
    let source: MTLTexture
    let sourceLinear: MTLTexture
    /// Linear HDR accumulation target for additive particles.
    let hdr: MTLTexture
    /// Quarter-resolution bloom (glow) and its blur scratch.
    let bloomA: MTLTexture
    let bloomB: MTLTexture

    init(device: MTLDevice, width: Int, height: Int) throws {
        func make(_ format: MTLPixelFormat, mipmapped: Bool, usage: MTLTextureUsage, label: String) throws -> MTLTexture {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height,
                                                                mipmapped: mipmapped)
            desc.usage = usage
            desc.storageMode = .private
            guard let tex = device.makeTexture(descriptor: desc) else { throw GPUError.creationFailed(label) }
            tex.label = "\(label) \(width)x\(height)"
            return tex
        }
        output = try make(Renderer.outputPixelFormat, mipmapped: false, usage: [.renderTarget, .shaderRead], label: "Output")
        source = try make(Renderer.outputPixelFormat, mipmapped: true,
                          usage: [.renderTarget, .shaderRead, .pixelFormatView], label: "Source (mipmapped)")
        guard let view = source.makeTextureView(pixelFormat: .bgra8Unorm_srgb) else {
            throw GPUError.creationFailed("source linear view")
        }
        view.label = "Source (linear view)"
        sourceLinear = view
        hdr = try make(Renderer.hdrPixelFormat, mipmapped: false, usage: [.renderTarget, .shaderRead],
                       label: "HDR accumulation")
        func makeBloom(_ label: String) throws -> MTLTexture {
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: max(1, width / 4),
                                                                height: max(1, height / 4), mipmapped: false)
            desc.usage = [.shaderRead, .shaderWrite]
            desc.storageMode = .private
            guard let tex = device.makeTexture(descriptor: desc) else { throw GPUError.creationFailed(label) }
            tex.label = label
            return tex
        }
        bloomA = try makeBloom("Bloom A")
        bloomB = try makeBloom("Bloom B")
    }
}
