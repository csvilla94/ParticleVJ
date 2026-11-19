import Metal

/// Settings for one frame, taken from the parameter snapshot.
struct ParticleSettings {
    var requestedCount: Int
    var size: Float          // px at 1080p
    var exposure: Float
    var fidelity: Float      // 0..1
    var displacement: Float  // 0..1
    var threshold: Float     // 0..1
    var fill: Float          // 0..1
    var brightness: Float    // -1..1
    var contrast: Float      // 0..3
    var sampling: Float      // 0..1
    var opacity: Float       // 0..1
    var palette: Int         // 0 = clip colors, 1… = HalloweenPalettes.all[palette - 1]
    /// Palette cycle: the palette being faded to, and how far (0 = none).
    var paletteNext: Int
    var paletteBlend: Float = 0
    var mapping: PaletteMapping
    var colorPreservation: Float
    var alphaOutput: Bool
    var softness: Float
    var shape: SpriteShape
    var depthAmount: Float
    var depthNoise: Float
    var depthNoiseScale: Float
    var depthNoiseSpeed: Float
    var camera: ParticleCamera
    var cloudEnabled: Bool
    var edge: Float
    /// Flicker this frame (from the render loop's FlickerGenerator); level 1 + shadows 0 = off.
    var flicker = FlickerOutput()
    var flickerShadows: Float = 0
    var flickerWarmth: Float = 0
    var saturation: Float
    var edgeColor: EdgeColor
    var edgeOpacity: Float
    /// Edge color → Custom, in linear RGB.
    var edgeCustom: SIMD3<Float>
    var bloomAmount: Float
    var bloomThreshold: Float
    var bloomRadius: Float
    var grain: Float
    var grainSize: Float
    var scratches: Float
    var specks: Float
    var atmosAmount: Float
    var atmosStyle: AtmosStyle
    var atmosSpeed: Float
    var atmosSize: Float
    var blackout: Float
    var edgeStrength: Float
    var cloudLife: Float
    var cloudVariance: Float
    var cloudFade: Float
    var turbulence: Float
    var turbulenceSize: Float
    var turbulenceSpeed: Float
    var depthFromAI: Bool
    /// Depth layers; they need the AI depth map, so they're off until one is bound.
    var layersEnabled: Bool
    var personMode: PersonMode
    var personAmount: Float
    var layerShow: SIMD4<Float>
    var layerFar: Float
    var layerNear: Float
    var layerSoftness: Float
    /// (background, middle, foreground, unused).
    var layerSize: SIMD4<Float>
    var layerLight: SIMD4<Float>
    var layerMotion: SIMD4<Float>
    var layerPush: SIMD4<Float>
    var trailAmount: Float
    var edgeTrailAmount: Float
    var edgeTrailLength: Float
    var edgeTrailSensitivity: Float
    var trailDecay: Float
    var trailBlur: Float
    var trailMode: TrailMode
    var trailHalfRes: Bool
    /// Linear RGB; black = off.
    var background: SIMD3<Float>
    var maskAmount: Float
    var particleMix: Float
    var delay: Float
    var maskScale: Float
    var maskSpeed: Float
    var tiltBlur: Float      // px at 1080p
    var tiltPosition: Float
    var tiltWidth: Float
    var lightOn: Bool
    /// World space (frame heights).
    var lightPosition: SIMD3<Float>
    var lightAngle: Float     // degrees, half-angle
    var lightSoftness: Float
    var lightIntensity: Float
    var lightAmbient: Float
    var cubeSpin: Float

    init(_ snapshot: ParamSnapshot) {
        requestedCount = Int(snapshot[.particleCount])
        size = snapshot[.particleSize]
        exposure = snapshot[.particleExposure]
        fidelity = snapshot[.particleFidelity]
        displacement = snapshot[.particleDisplacement]
        threshold = snapshot[.particleThreshold]
        fill = snapshot[.particleFill]
        brightness = snapshot[.particleBrightness]
        contrast = snapshot[.particleContrast]
        sampling = snapshot[.particleSampling]
        opacity = snapshot[.particleOpacity]
        palette = Int(snapshot[.colorPalette].rounded())
        paletteNext = palette
        mapping = PaletteMapping(rawValue: UInt32(snapshot[.colorMapping].rounded()))
        colorPreservation = snapshot[.colorPreservation]
        alphaOutput = snapshot.bool(.outputAlpha)
        softness = snapshot[.particleSoftness]
        shape = SpriteShape(rawValue: UInt32(snapshot[.particleShape].rounded()))
        depthAmount = snapshot[.depthAmount]
        depthNoise = snapshot[.depthNoise]
        depthNoiseScale = snapshot[.depthNoiseScale]
        depthNoiseSpeed = snapshot[.depthNoiseSpeed]
        camera = ParticleCamera(yawDegrees: snapshot[.cameraYaw], pitchDegrees: snapshot[.cameraPitch],
                                distance: snapshot[.cameraDistance], fovDegrees: snapshot[.cameraFOV],
                                panX: snapshot[.cameraPanX], panY: snapshot[.cameraPanY],
                                rollDegrees: snapshot[.cameraRoll])
        saturation = snapshot[.particleSaturation]
        edgeColor = EdgeColor(rawValue: snapshot[.particleEdgeColor].rounded()) ?? .image
        edgeOpacity = snapshot[.particleEdgeOpacity]
        edgeCustom = EdgeColor.custom(hue: snapshot[.particleEdgeHue], saturation: snapshot[.particleEdgeSaturation],
                                      brightness: snapshot[.particleEdgeBrightness])
        bloomAmount = snapshot[.bloomAmount]
        bloomThreshold = snapshot[.bloomThreshold]
        bloomRadius = snapshot[.bloomRadius]
        grain = snapshot[.filmGrain]
        grainSize = snapshot[.filmGrainSize]
        scratches = snapshot[.filmScratches]
        specks = snapshot[.filmSpecks]
        atmosAmount = snapshot[.atmosAmount]
        atmosStyle = AtmosStyle(rawValue: UInt32(snapshot[.atmosStyle].rounded()))
        atmosSpeed = snapshot[.atmosSpeed]
        atmosSize = snapshot[.atmosSize]
        blackout = snapshot[.flickerBlackout]
        edge = snapshot[.particleEdge]
        edgeStrength = snapshot[.particleEdgeStrength]
        cloudEnabled = snapshot.bool(.cloudEnabled)
        cloudLife = snapshot[.cloudLife]
        cloudVariance = snapshot[.cloudVariance]
        cloudFade = snapshot[.cloudFade]
        turbulence = snapshot[.cloudTurbulence]
        turbulenceSize = snapshot[.cloudTurbulenceSize]
        turbulenceSpeed = snapshot[.cloudTurbulenceSpeed]
        depthFromAI = snapshot[.depthSource] == Float(DepthSourceAI.rawValue)
        layersEnabled = snapshot.bool(.layersEnabled)
        personMode = PersonMode(rawValue: UInt32(snapshot[.personMode].rounded()))
        personAmount = snapshot[.personAmount]
        layerShow = (LayerShow(rawValue: snapshot[.layersShow].rounded()) ?? .all).mask
        layerFar = snapshot[.layersFar]
        layerNear = snapshot[.layersNear]
        layerSoftness = snapshot[.layersSoftness]
        func layers(_ back: ParamID, _ mid: ParamID, _ front: ParamID) -> SIMD4<Float> {
            SIMD4(snapshot[back], snapshot[mid], snapshot[front], 0)
        }
        layerSize = layers(.layersBackSize, .layersMidSize, .layersFrontSize)
        layerLight = layers(.layersBackLight, .layersMidLight, .layersFrontLight)
        layerMotion = layers(.layersBackMotion, .layersMidMotion, .layersFrontMotion)
        layerPush = layers(.layersBackPush, .layersMidPush, .layersFrontPush)
        trailAmount = snapshot[.trailsAmount]
        edgeTrailAmount = snapshot[.particleEdgeTrails]
        edgeTrailLength = snapshot[.particleEdgeTrailLength]
        edgeTrailSensitivity = snapshot[.particleEdgeTrailSensitivity]
        trailDecay = snapshot[.trailsDecay]
        trailBlur = snapshot[.trailsBlur]
        trailMode = TrailMode(rawValue: UInt32(snapshot[.trailsMode].rounded()))
        trailHalfRes = snapshot.bool(.trailsHalfRes)
        background = Self.linearColor(hueDegrees: snapshot[.backgroundHue], saturation: snapshot[.backgroundSaturation],
                                      brightness: snapshot[.backgroundBrightness])
        maskAmount = snapshot[.maskAmount]
        particleMix = snapshot[.particleMix]
        delay = snapshot[.particleDelay]
        maskScale = snapshot[.maskScale]
        maskSpeed = snapshot[.maskSpeed]
        tiltBlur = snapshot[.tiltBlur]
        tiltPosition = snapshot[.tiltPosition]
        tiltWidth = snapshot[.tiltWidth]
        lightOn = snapshot.bool(.lightEnabled)
        lightPosition = SIMD3(snapshot[.lightX], snapshot[.lightY], snapshot[.lightZ])
        lightAngle = snapshot[.lightAngle]
        lightSoftness = snapshot[.lightSoftness]
        lightIntensity = snapshot[.lightIntensity]
        lightAmbient = snapshot[.lightAmbient]
        cubeSpin = snapshot[.particleCubeSpin]
    }

    /// HSV (as the sliders show it, perceptual) → linear RGB.
    static func linearColor(hueDegrees: Float, saturation: Float, brightness: Float) -> SIMD3<Float> {
        let h = (hueDegrees / 60).truncatingRemainder(dividingBy: 6)
        let c = brightness * saturation
        let x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let rgb: SIMD3<Float>
        switch h {
        case ..<1: rgb = SIMD3(c, x, 0)
        case ..<2: rgb = SIMD3(x, c, 0)
        case ..<3: rgb = SIMD3(0, c, x)
        case ..<4: rgb = SIMD3(0, x, c)
        case ..<5: rgb = SIMD3(x, 0, c)
        default: rgb = SIMD3(c, 0, x)
        }
        let encoded = rgb + (brightness - c)
        return SIMD3(pow(encoded.x, 2.2), pow(encoded.y, 2.2), pow(encoded.z, 2.2))
    }
}

/// GPU particles: a fixed pool in private memory, touched only by compute kernels.
/// Changing the count only changes how many are simulated and drawn (plus a re-seed of
/// the grid on the GPU); nothing is reallocated or uploaded.
final class ParticleSystem {
    /// The pool: as many as the Count slider allows (2M; 96 MB of GPU memory).
    static let maxParticles = 2_000_000

    private let particles: MTLBuffer
    private let uniformBuffers: [MTLBuffer]
    private let initPipeline: MTLComputePipelineState
    private let simulatePipeline: MTLComputePipelineState
    private let drawPipeline: MTLRenderPipelineState
    /// Cubes (M3.4) are solid: no blending, nearest wins through a depth test.
    private let cubePipeline: MTLRenderPipelineState
    private let cubeDepthState: MTLDepthStencilState
    /// Memoryless (tile memory only, no RAM) depth buffer for cubes, sized to the target.
    private var cubeDepth: MTLTexture?
    private let device: MTLDevice
    private let paletteTexture: MTLTexture
    /// Bound when there's no AI depth map so the shader never reads an unbound slot.
    private let depthPlaceholder: MTLTexture
    private let paletteCount = HalloweenPalettes.all.count

    private var seededGrid: ParticleGrid?
    private var seededRect: HomeRect?

    init(device: MTLDevice, library: MTLLibrary, hdrFormat: MTLPixelFormat, framesInFlight: Int) throws {
        precondition(MemoryLayout<Particle>.stride == 48, "Particle layout must match ShaderTypes.h (48 bytes)")
        guard let buffer = device.makeBuffer(length: Self.maxParticles * MemoryLayout<Particle>.stride,
                                             options: .storageModePrivate) else {
            throw GPUError.creationFailed("particle buffer")
        }
        buffer.label = "Particles (\(Self.maxParticles))"
        particles = buffer

        uniformBuffers = try (0..<framesInFlight).map { i in
            guard let b = device.makeBuffer(length: MemoryLayout<ParticleUniforms>.stride, options: .storageModeShared) else {
                throw GPUError.creationFailed("particle uniforms")
            }
            b.label = "ParticleUniforms[\(i)]"
            return b
        }

        func kernel(_ name: String) throws -> MTLComputePipelineState {
            guard let fn = library.makeFunction(name: name) else { throw GPUError.creationFailed("kernel \(name)") }
            return try device.makeComputePipelineState(function: fn)
        }
        paletteTexture = try PaletteTexture.make(device: device, palettes: HalloweenPalettes.all)
        let phDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r16Float, width: 1, height: 1, mipmapped: false)
        phDesc.usage = .shaderRead
        phDesc.storageMode = .private
        guard let ph = device.makeTexture(descriptor: phDesc) else { throw GPUError.creationFailed("depth placeholder") }
        ph.label = "Depth placeholder"
        depthPlaceholder = ph
        initPipeline = try kernel("initParticles")
        simulatePipeline = try kernel("simulateParticles")

        let desc = MTLRenderPipelineDescriptor()
        desc.label = "Particles"
        desc.vertexFunction = library.makeFunction(name: "particleVertex")
        desc.fragmentFunction = library.makeFunction(name: "particleFragment")
        guard desc.vertexFunction != nil, desc.fragmentFunction != nil else {
            throw GPUError.creationFailed("particle render functions")
        }
        let color = desc.colorAttachments[0]!
        color.pixelFormat = hdrFormat
        // Additive: order-independent, so no sorting.
        color.isBlendingEnabled = true
        color.rgbBlendOperation = .add
        color.alphaBlendOperation = .add
        color.sourceRGBBlendFactor = .one
        color.destinationRGBBlendFactor = .one
        color.sourceAlphaBlendFactor = .one
        color.destinationAlphaBlendFactor = .one
        drawPipeline = try device.makeRenderPipelineState(descriptor: desc)

        desc.label = "Particles (cubes)"
        color.isBlendingEnabled = false
        desc.depthAttachmentPixelFormat = .depth32Float
        cubePipeline = try device.makeRenderPipelineState(descriptor: desc)
        let depthDesc = MTLDepthStencilDescriptor()
        depthDesc.depthCompareFunction = .less
        depthDesc.isDepthWriteEnabled = true
        guard let ds = device.makeDepthStencilState(descriptor: depthDesc) else {
            throw GPUError.creationFailed("cube depth state")
        }
        cubeDepthState = ds
        self.device = device
    }

    /// Writes this frame's uniforms. Returns them so the tonemap pass can share the buffer.
    func prepare(slot: Int, settings: ParticleSettings, homeRect: HomeRect, outputSize: SIMD2<Float>,
                 time: Float, dt: Float, aiDepth: Bool = false,
                 personMask: Bool = false, sourceLodOffset: Float = 0) -> (uniforms: MTLBuffer, grid: ParticleGrid) {
        let rectPx = SIMD2(homeRect.width * outputSize.x, homeRect.height * outputSize.y)
        let grid = ParticleGrid(maxCount: min(settings.requestedCount, Self.maxParticles),
                                aspect: Double(rectPx.x / max(rectPx.y, 1)))

        var u = ParticleUniforms()
        u.homeRect = homeRect.simd
        u.outputSize = outputSize
        u.count = UInt32(grid.count)
        u.columns = UInt32(grid.columns)
        u.rows = UInt32(grid.rows)
        u.time = time
        u.dt = dt
        // Fidelity 0 → loose (k = 2) and wandering, 1 → tight (k = 400) and still;
        // slightly under-damped.
        u.stiffness = 2 + settings.fidelity * settings.fidelity * 398
        u.damping = 2 * u.stiffness.squareRoot() * 0.7
        // Wander only starts below ~0.85 so the default look keeps its even spacing
        // (any wander re-randomizes spacing and brings holes back).
        let loose = max(0, 1 - settings.fidelity / 0.85)
        u.looseness = loose * loose
        u.displacement = settings.displacement
        u.threshold = settings.threshold
        // Sampling 1 averages about one particle cell; each step down doubles the area
        // averaged, up to 32× coarser at 0.
        let cellPx = rectPx.x / Float(grid.columns)
        // A delayed picture is stored smaller (SourceHistory): fewer levels to step down.
        u.sampleLod = max(0, log2(max(cellPx, 1)) - sourceLodOffset) + (1 - settings.sampling) * 5
        u.pointSize = min(64, max(1, settings.size * outputSize.y / 1080))
        // Keep total light equal to the source: each particle's cell area over its sprite's
        // integrated weight ((1 - r²)² over a disc integrates to πR²/3; a flat square is size²).
        let cellArea = rectPx.x * rectPx.y / Float(grid.count)
        let radius = u.pointSize / 2
        // A cube's outline (a box of half-size 0.57 sprite radii, at a random tumble) averages
        // about 0.55 of the sprite's square.
        let spriteArea = settings.shape == SpriteShapeSquare ? u.pointSize * u.pointSize
            : settings.shape == SpriteShapeCube ? u.pointSize * u.pointSize * 0.55
            : Float.pi * radius * radius / 3
        u.gain = min(16, max(0.05, cellArea / spriteArea))
        u.exposure = settings.exposure
        // Solid cubes write one color per pixel (weight 1), so they read as the normalized image.
        u.fill = settings.shape == SpriteShapeCube ? 1 : settings.fill
        u.brightness = settings.brightness
        u.contrast = settings.contrast
        // "Clip colors" ignores the palette entirely, whatever Color preservation is set to.
        let row = settings.palette - 1, nextRow = settings.paletteNext - 1
        u.colorPreservation = row < 0 ? 1 : settings.colorPreservation
        u.paletteV = PaletteTexture.v(row: min(max(row, 0), paletteCount - 1), count: paletteCount)
        u.colorPreservationNext = nextRow < 0 ? 1 : settings.colorPreservation
        u.paletteVNext = PaletteTexture.v(row: min(max(nextRow, 0), paletteCount - 1), count: paletteCount)
        u.paletteBlend = settings.paletteBlend
        u.paletteMapping = settings.mapping.rawValue
        u.opacity = settings.opacity
        u.alphaOutput = settings.alphaOutput ? 1 : 0
        u.thresholdSoftness = settings.softness
        u.spriteShape = settings.shape.rawValue
        u.depthAmount = settings.depthAmount
        u.depthNoise = settings.depthNoise
        u.depthNoiseScale = settings.depthNoiseScale
        u.depthNoiseSpeed = settings.depthNoiseSpeed
        // `aiDepth`: a depth map is bound (for Z, layers, or both).
        u.depthSource = aiDepth && settings.depthFromAI ? DepthSourceAI.rawValue : DepthSourceBrightness.rawValue
        u.layersOn = aiDepth && settings.layersEnabled ? 1 : 0
        // `personMask`: a person mask is bound (until the first result, nothing is cut).
        u.personMode = personMask ? settings.personMode.rawValue : PersonModeOff.rawValue
        u.personAmount = settings.personAmount
        u.layerFar = settings.layerFar
        u.layerNear = settings.layerNear
        u.layerSoftness = settings.layerSoftness
        u.layerShow = settings.layerShow
        u.layerSize = settings.layerSize
        u.layerLight = settings.layerLight
        u.layerMotion = settings.layerMotion
        u.layerPush = settings.layerPush
        u.trailAmount = settings.trailAmount
        u.trailMode = settings.trailMode.rawValue
        u.background = SIMD4(settings.background, 0)
        u.maskAmount = settings.maskAmount
        u.particleMix = settings.particleMix
        u.maskScale = settings.maskScale
        u.maskSpeed = settings.maskSpeed
        u.tiltOn = settings.tiltBlur > 0 ? 1 : 0
        u.tiltPosition = settings.tiltPosition
        u.tiltWidth = settings.tiltWidth
        let view = settings.camera.view
        u.view = view
        u.lightOn = settings.lightOn ? 1 : 0
        let lightView = view * SIMD4(settings.lightPosition, 1)
        let targetView = view * SIMD4<Float>(0, 0, 0, 1)
        u.lightPosition = lightView
        u.lightAxis = SIMD4(simd_normalize(SIMD3(targetView.x - lightView.x, targetView.y - lightView.y,
                                                 targetView.z - lightView.z) + SIMD3(0, 0, 1e-6)), 0)
        let outer = min(max(settings.lightAngle, 1), 89) * .pi / 180
        u.lightCosOuter = cos(outer)
        u.lightCosInner = cos(outer * (1 - min(max(settings.lightSoftness, 0), 0.98)))
        u.lightIntensity = settings.lightIntensity
        u.lightAmbient = settings.lightAmbient
        u.cubeSpin = settings.cubeSpin
        // Sprite size is pointSize at the fit distance and scales with 1 / view depth.
        u.fitDistance = settings.camera.fitDistance
        u.edgeOpacity = settings.edgeOpacity
        u.edgeTrailAmount = settings.edgeTrailAmount
        u.edgeTrailGain = settings.edgeTrailSensitivity
        u.edgeTint = settings.edgeColor == .custom ? SIMD4(settings.edgeCustom, 1) : settings.edgeColor.tint
        if let stops = settings.edgeColor.gradient {
            u.edgePalette = (SIMD4(stops[0], 1), SIMD4(stops[1], 1), SIMD4(stops[2], 1))
            u.edgePaletteOn = 1
        } else {
            u.edgePaletteOn = 0
        }
        u.saturation = settings.saturation
        u.bloomAmount = settings.bloomAmount
        u.grain = settings.grain
        u.grainSize = settings.grainSize
        u.scratches = settings.scratches
        u.specks = settings.specks
        u.atmosAmount = settings.atmosAmount
        u.atmosStyle = settings.atmosStyle.rawValue
        u.atmosSpeed = settings.atmosSpeed
        u.atmosSize = settings.atmosSize
        let lines = FilmFrame.scratchLines(time: time, outputSize: outputSize, scratches: settings.scratches)
        u.scratchLine = (lines[0], lines[1], lines[2])
        let drift = FilmFrame.atmosDrift(time: time, speed: settings.atmosSpeed, embers: settings.atmosStyle == AtmosStyleEmbers)
        u.atmosDrift = (drift[0], drift[1], drift[2])
        u.blackout = settings.blackout
        u.flickerLevel = settings.flicker.level
        u.shadowCenter = settings.flicker.center
        u.shadowAmount = settings.flickerShadows
        u.flickerWarmth = settings.flickerWarmth
        u.edge = settings.edge
        u.edgeStrength = settings.edgeStrength
        u.cloudEnabled = settings.cloudEnabled ? 1 : 0
        u.cloudLife = settings.cloudLife
        u.cloudVariance = settings.cloudVariance
        u.cloudFade = settings.cloudFade
        u.turbulence = settings.turbulence
        u.turbulenceFrequency = 1 / max(settings.turbulenceSize, 0.001)
        u.turbulenceSpeed = settings.turbulenceSpeed
        u.viewProjection = settings.camera.viewProjection(aspect: outputSize.x / max(outputSize.y, 1))

        memcpy(uniformBuffers[slot].contents(), &u, MemoryLayout<ParticleUniforms>.stride)
        return (uniformBuffers[slot], grid)
    }

    /// Re-seeds (if the grid or area changed) and simulates. `source` must be an sRGB view.
    func encodeSimulation(into commandBuffer: MTLCommandBuffer, slot: Int, grid: ParticleGrid,
                          homeRect: HomeRect, source: MTLTexture, depthMap: MTLTexture? = nil,
                          personMask: MTLTexture? = nil, perf: PerfMonitor) {
        let pass = MTLComputePassDescriptor()
        perf.attach(.simulate, slot: slot, to: pass)
        guard let enc = commandBuffer.makeComputeCommandEncoder(descriptor: pass) else { return }
        enc.label = "Particles: simulate"
        enc.setBuffer(particles, offset: 0, index: Int(BufferIndexParticles.rawValue))
        enc.setBuffer(uniformBuffers[slot], offset: 0, index: Int(BufferIndexParticleUniforms.rawValue))
        let threads = MTLSize(width: grid.count, height: 1, depth: 1)

        if grid != seededGrid || homeRect != seededRect {
            enc.setComputePipelineState(initPipeline)
            enc.dispatchThreads(threads, threadsPerThreadgroup: Self.groupSize(initPipeline))
            enc.memoryBarrier(scope: .buffers)
            seededGrid = grid
            seededRect = homeRect
        }

        enc.setComputePipelineState(simulatePipeline)
        enc.setTexture(source, index: Int(TextureIndexSource.rawValue))
        enc.setTexture(paletteTexture, index: Int(TextureIndexPalette.rawValue))
        enc.setTexture(depthMap ?? depthPlaceholder, index: Int(TextureIndexDepth.rawValue))
        enc.setTexture(personMask ?? depthPlaceholder, index: Int(TextureIndexPersonMask.rawValue))
        enc.dispatchThreads(threads, threadsPerThreadgroup: Self.groupSize(simulatePipeline))
        enc.endEncoding()
    }

    /// Draws all live particles as soft points, additively, into the cleared HDR target.
    /// Cubes are drawn solid instead, nearest in front (a depth test in tile memory).
    func encodeDraw(into commandBuffer: MTLCommandBuffer, slot: Int, grid: ParticleGrid, shape: SpriteShape,
                    target: MTLTexture, depthMap: MTLTexture? = nil, perf: PerfMonitor) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        let cubes = shape == SpriteShapeCube
        if cubes {
            if cubeDepth.map({ $0.width != target.width || $0.height != target.height }) ?? true {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: target.width,
                                                                 height: target.height, mipmapped: false)
                d.usage = .renderTarget
                d.storageMode = .memoryless
                cubeDepth = device.makeTexture(descriptor: d)
                cubeDepth?.label = "Cube depth (memoryless)"
            }
            pass.depthAttachment.texture = cubeDepth
            pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.clearDepth = 1
            pass.depthAttachment.storeAction = .dontCare
        }
        perf.attach(.particles, slot: slot, to: pass)
        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        enc.label = "Particles: draw"
        if cubes, cubeDepth != nil {
            enc.setRenderPipelineState(cubePipeline)
            enc.setDepthStencilState(cubeDepthState)
        } else {
            enc.setRenderPipelineState(drawPipeline)
        }
        enc.setVertexBuffer(particles, offset: 0, index: Int(BufferIndexParticles.rawValue))
        enc.setVertexBuffer(uniformBuffers[slot], offset: 0, index: Int(BufferIndexParticleUniforms.rawValue))
        enc.setVertexTexture(depthMap ?? depthPlaceholder, index: Int(TextureIndexDepth.rawValue))
        enc.setFragmentBuffer(uniformBuffers[slot], offset: 0, index: Int(BufferIndexParticleUniforms.rawValue))
        enc.drawPrimitives(type: .point, vertexStart: 0, vertexCount: grid.count)
        enc.endEncoding()
    }

    private static func groupSize(_ pipeline: MTLComputePipelineState) -> MTLSize {
        MTLSize(width: min(256, pipeline.maxTotalThreadsPerThreadgroup), height: 1, depth: 1)
    }
}
