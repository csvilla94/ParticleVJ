import Foundation

/// Stable identifiers for every user-facing parameter. Raw values are used in
/// presets and (later) MIDI/OSC mappings, so never rename an existing one.
enum ParamID: String, CaseIterable, Codable, Sendable {
    case testHueSpeed = "test.hueSpeed"
    case testBrightness = "test.brightness"
    case testPattern = "test.pattern"
    case outputTargetFPS = "output.targetFPS"
    case outputMode = "output.mode"
    case outputResolution = "output.resolution"
    case outputCustomWidth = "output.customWidth"
    case outputCustomHeight = "output.customHeight"
    case outputAlpha = "output.alpha"
    case videoLoop = "video.loop"
    case particleCount = "particles.count"
    case particleSize = "particles.size"
    case particleExposure = "particles.exposure"
    case particleFidelity = "particles.fidelity"
    case particleDisplacement = "particles.displacement"
    case particleMix = "particles.mix"
    case particleDelay = "particles.delay"
    case particleEdgeTrails = "particles.edgeTrails"
    case particleEdgeTrailLength = "particles.edgeTrailLength"
    case particleEdgeTrailSensitivity = "particles.edgeTrailSensitivity"
    case particleThreshold = "particles.threshold"
    case particleFill = "particles.fill"
    case particleBrightness = "particles.brightness"
    case particleContrast = "particles.contrast"
    case particleSampling = "particles.sampling"
    case particleOpacity = "particles.opacity"
    case colorPalette = "color.palette"
    case colorMapping = "color.mapping"
    case colorPreservation = "color.preservation"
    case colorCycle = "color.cycle"
    case colorCycleMinutes = "color.cycleMinutes"
    case colorCycleFade = "color.cycleFade"
    case particleSoftness = "particles.softness"
    case particleShape = "particles.shape"
    case depthAmount = "depth.amount"
    case depthNoise = "depth.noise"
    case depthNoiseScale = "depth.noiseScale"
    case depthNoiseSpeed = "depth.noiseSpeed"
    case cameraYaw = "camera.yaw"
    case cameraPitch = "camera.pitch"
    case cameraDistance = "camera.distance"
    case cameraFOV = "camera.fov"
    case outputFit = "output.fit"
    case depthSource = "depth.source"
    case depthSmoothing = "depth.smoothing"
    case audioGain = "audio.gain"
    case cameraLFODepth = "camera.lfoDepth"
    case cameraPanX = "camera.panX"
    case cameraRoll = "camera.roll"
    case particleSaturation = "particles.saturation"
    case particleEdgeColor = "particles.edgeColor"
    case particleEdgeOpacity = "particles.edgeOpacity"
    case particleEdgeHue = "particles.edgeHue"
    case particleEdgeSaturation = "particles.edgeSaturation"
    case particleEdgeBrightness = "particles.edgeBrightness"
    case bloomAmount = "bloom.amount"
    case bloomThreshold = "bloom.threshold"
    case bloomRadius = "bloom.radius"
    case filmGrain = "film.grain"
    case filmGrainSize = "film.grainSize"
    case filmScratches = "film.scratches"
    case filmSpecks = "film.specks"
    case atmosAmount = "atmos.amount"
    case atmosStyle = "atmos.style"
    case atmosSpeed = "atmos.speed"
    case atmosSize = "atmos.size"
    case flickerBlackout = "flicker.blackout"
    case flickerEnabled = "flicker.enabled"
    case flickerStyle = "flicker.style"
    case flickerAmount = "flicker.amount"
    case flickerSpeed = "flicker.speed"
    case flickerShadows = "flicker.shadows"
    case flickerWarmth = "flicker.warmth"
    case particleEdge = "particles.edge"
    case particleEdgeStrength = "particles.edgeStrength"
    case tempoMode = "tempo.mode"
    case tempoManualBPM = "tempo.manualBPM"
    case tempoMultiplier = "tempo.multiplier"
    case tempoMinBPM = "tempo.minBPM"
    case cameraLFOSync = "camera.lfoSync"
    case cameraLFODivision = "camera.lfoDivision"
    case lfo1Sync = "lfo.1.sync"
    case lfo1Division = "lfo.1.division"
    case lfo2Sync = "lfo.2.sync"
    case lfo2Division = "lfo.2.division"
    case lfo3Sync = "lfo.3.sync"
    case lfo3Division = "lfo.3.division"
    case lfo4Sync = "lfo.4.sync"
    case lfo4Division = "lfo.4.division"
    case lfo1Rate = "lfo.1.rate"
    case lfo1Shape = "lfo.1.shape"
    case lfo2Rate = "lfo.2.rate"
    case lfo2Shape = "lfo.2.shape"
    case lfo3Rate = "lfo.3.rate"
    case lfo3Shape = "lfo.3.shape"
    case lfo4Rate = "lfo.4.rate"
    case lfo4Shape = "lfo.4.shape"
    case cloudEnabled = "cloud.enabled"
    case cloudLife = "cloud.life"
    case cloudVariance = "cloud.variance"
    case cloudFade = "cloud.fade"
    case cloudTurbulence = "cloud.turbulence"
    case cloudTurbulenceSize = "cloud.turbulenceSize"
    case cloudTurbulenceSpeed = "cloud.turbulenceSpeed"
    case cameraPanY = "camera.panY"
    case cameraLFORate = "camera.lfoRate"
    case cameraLFOShape = "camera.lfoShape"
    case cameraLFOPhase = "camera.lfoPhase"
    case audioEdgeLowMid = "audio.edgeLowMid"
    case audioEdgeMidHigh = "audio.edgeMidHigh"
    case audioLowGain = "audio.low.gain"
    case audioLowThreshold = "audio.low.threshold"
    case audioLowSensitivity = "audio.low.sensitivity"
    case audioLowAttack = "audio.low.attack"
    case audioLowRelease = "audio.low.release"
    case audioLowSmoothing = "audio.low.smoothing"
    case audioMidGain = "audio.mid.gain"
    case audioMidThreshold = "audio.mid.threshold"
    case audioMidSensitivity = "audio.mid.sensitivity"
    case audioMidAttack = "audio.mid.attack"
    case audioMidRelease = "audio.mid.release"
    case audioMidSmoothing = "audio.mid.smoothing"
    case audioHighGain = "audio.high.gain"
    case audioHighThreshold = "audio.high.threshold"
    case audioHighSensitivity = "audio.high.sensitivity"
    case audioHighAttack = "audio.high.attack"
    case audioHighRelease = "audio.high.release"
    case audioHighSmoothing = "audio.high.smoothing"
    case layersEnabled = "layers.enabled"
    case layersShow = "layers.show"
    case layersFar = "layers.far"
    case layersNear = "layers.near"
    case layersSoftness = "layers.softness"
    case layersBackSize = "layers.back.size"
    case layersBackLight = "layers.back.light"
    case layersBackMotion = "layers.back.motion"
    case layersBackPush = "layers.back.push"
    case trailsAmount = "trails.amount"
    case trailsDecay = "trails.decay"
    case trailsBlur = "trails.blur"
    case trailsMode = "trails.mode"
    case trailsHalfRes = "trails.halfRes"
    case backgroundHue = "background.hue"
    case backgroundSaturation = "background.saturation"
    case backgroundBrightness = "background.brightness"
    case maskAmount = "mask.amount"
    case maskScale = "mask.scale"
    case maskSpeed = "mask.speed"
    case tiltBlur = "tilt.blur"
    case tiltPosition = "tilt.position"
    case tiltWidth = "tilt.width"
    case lightEnabled = "light.enabled"
    case lightX = "light.x"
    case lightY = "light.y"
    case lightZ = "light.z"
    case lightAngle = "light.angle"
    case lightSoftness = "light.softness"
    case lightIntensity = "light.intensity"
    case lightAmbient = "light.ambient"
    case particleCubeSpin = "particles.cubeSpin"
    case cameraTurntable = "camera.turntable"
    case morphTime = "morph.time"
    case morphSync = "morph.sync"
    case morphDivision = "morph.division"
    case governorEnabled = "governor.enabled"
    case showFreeze = "show.freeze"
    case personMode = "person.mode"
    case personAmount = "person.amount"
    case personQuality = "person.quality"
    case personSmoothing = "person.smoothing"
    case layersMidSize = "layers.mid.size"
    case layersMidLight = "layers.mid.light"
    case layersMidMotion = "layers.mid.motion"
    case layersMidPush = "layers.mid.push"
    case layersFrontSize = "layers.front.size"
    case layersFrontLight = "layers.front.light"
    case layersFrontMotion = "layers.front.motion"
    case layersFrontPush = "layers.front.push"
}

/// Values of `output.fit`.
enum OutputFit: Float {
    case fit = 0    // whole source visible, letterboxed
    case fill = 1   // source covers the frame, edges cropped
}

/// Values of `output.resolution`.
enum OutputResolution: Float, CaseIterable, Sendable {
    case hd1080 = 0
    case qhd1440 = 1
    case uhd4K = 2
    case custom = 3

    var label: String {
        switch self {
        case .hd1080: return "1080p"
        case .qhd1440: return "1440p"
        case .uhd4K: return "4K"
        case .custom: return "Custom"
        }
    }

    /// Pixel size for this setting; `custom` uses the custom width/height parameters.
    func size(customWidth: Float, customHeight: Float) -> (width: Int, height: Int) {
        switch self {
        case .hd1080: return (1920, 1080)
        case .qhd1440: return (2560, 1440)
        case .uhd4K: return (3840, 2160)
        case .custom: return (Int(customWidth), Int(customHeight))
        }
    }
}

/// Values of `output.mode`.
enum OutputMode: Float {
    case video = 0
    case particles = 1
}

extension ParamID {
    /// Section a parameter is shown under, from its id prefix.
    var group: String { String(rawValue.prefix(while: { $0 != "." })) }
}

enum ParamUnit: String, Sendable {
    case none = ""
    case hertz = "Hz"
    case fps = "fps"
    case percent = "%"
    case pixels = "px"
    case degrees = "°"
    case seconds = "s"
    case decibels = "dB"
    case milliseconds = "ms"
    case minutes = "min"
}

struct ParamChoice: Sendable, Hashable {
    let value: Float
    let label: String
}

enum ParamKind: Sendable {
    case continuous
    case integer
    case toggle
    case choice([ParamChoice])
}

struct Parameter: Identifiable, Sendable {
    let id: ParamID
    let name: String
    let range: ClosedRange<Float>
    let defaultValue: Float
    let unit: ParamUnit
    let modulatable: Bool
    let kind: ParamKind
    /// The slider moves in ratios, not steps (e.g. particle count: 50k→100k feels like 1M→2M).
    let logScale: Bool
    /// Values snap to multiples of this (nil: no snapping).
    let step: Float?

    init(_ id: ParamID, name: String, range: ClosedRange<Float>, default defaultValue: Float,
         unit: ParamUnit = .none, modulatable: Bool, kind: ParamKind = .continuous,
         logScale: Bool = false, step: Float? = nil) {
        precondition(range.contains(defaultValue), "default out of range for \(id)")
        self.id = id
        self.name = name
        self.range = range
        self.defaultValue = defaultValue
        self.unit = unit
        self.modulatable = modulatable
        self.kind = kind
        self.logScale = logScale
        self.step = step
    }

    /// Where `value` sits along the range, 0…1 (as a linear slider shows it).
    func normalized(_ value: Float) -> Float {
        let span = range.upperBound - range.lowerBound
        return span > 0 ? min(max((value - range.lowerBound) / span, 0), 1) : 0
    }

    /// Clamps to the range and snaps toggles and choices to a legal value.
    func sanitize(_ value: Float) -> Float {
        let v = value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : defaultValue
        switch kind {
        case .continuous:
            guard let step else { return v }
            return min(max((v / step).rounded() * step, range.lowerBound), range.upperBound)
        case .integer:
            return v.rounded()
        case .toggle:
            return v >= 0.5 ? 1 : 0
        case .choice(let options):
            return options.map(\.value).min(by: { abs($0 - v) < abs($1 - v) }) ?? defaultValue
        }
    }
}

extension Parameter {
    /// The full parameter set. Add new parameters here only.
    static let definitions: [Parameter] = [
        Parameter(.testHueSpeed, name: "Hue speed", range: 0...2, default: 0.1,
                  unit: .hertz, modulatable: true),
        Parameter(.testBrightness, name: "Brightness", range: 0...1, default: 0.8,
                  modulatable: true),
        Parameter(.testPattern, name: "Test pattern", range: 0...1, default: 0,
                  modulatable: false, kind: .toggle),
        // 27.5 is the owner's "cinematic" rate. It doesn't divide into a 60 fps Resolume
        // composition, so Resolume will show frames 2 or 3 times (uneven cadence).
        Parameter(.outputTargetFPS, name: "Target FPS", range: 27.5...60, default: 60,
                  unit: .fps, modulatable: false,
                  kind: .choice([ParamChoice(value: 27.5, label: "27.5"),
                                 ParamChoice(value: 30, label: "30"),
                                 ParamChoice(value: 60, label: "60")])),
        // Output size. Changing it reallocates the output textures between frames.
        Parameter(.outputResolution, name: "Resolution", range: 0...3, default: OutputResolution.uhd4K.rawValue,
                  modulatable: false,
                  kind: .choice(OutputResolution.allCases.map { ParamChoice(value: $0.rawValue, label: $0.label) })),
        Parameter(.outputCustomWidth, name: "Width", range: 320...7680, default: 1920,
                  unit: .pixels, modulatable: false, kind: .integer),
        Parameter(.outputCustomHeight, name: "Height", range: 240...4320, default: 1080,
                  unit: .pixels, modulatable: false, kind: .integer),
        // Off: opaque frame. On: particles mode uses "light as alpha" (black = transparent),
        // video mode makes the letterbox bars transparent. Premultiplied.
        Parameter(.outputAlpha, name: "Alpha", range: 0...1, default: 0,
                  modulatable: false, kind: .toggle),
        Parameter(.outputMode, name: "Output", range: 0...1, default: OutputMode.particles.rawValue,
                  modulatable: false,
                  kind: .choice([ParamChoice(value: OutputMode.particles.rawValue, label: "Particles"),
                                 ParamChoice(value: OutputMode.video.rawValue, label: "Video")])),
        Parameter(.videoLoop, name: "Loop", range: 0...1, default: 1,
                  modulatable: false, kind: .toggle),
        // Changing the count re-seeds the grid, so it isn't modulatable. Log slider, 50k–2M
        // (owner: the usable part of a linear 100k–4M slider was a sliver; above ~2M there's too
        // little GPU left for Resolume). Snaps to 10k.
        Parameter(.particleCount, name: "Count", range: 50_000...2_000_000, default: 1_000_000,
                  modulatable: false, logScale: true, step: 10_000),
        // Diameter at 1080p; scaled by output height / 1080 so a look holds at 4K.
        Parameter(.particleSize, name: "Size", range: 0.5...8, default: 2.5,
                  unit: .pixels, modulatable: true),
        Parameter(.particleExposure, name: "Exposure", range: 0...4, default: 1,
                  modulatable: true),
        // 0 = additive glow (sparse spots dark, dense spots bright), 1 = solid reconstruction.
        Parameter(.particleFill, name: "Fill", range: 0...1, default: 0.75,
                  modulatable: true),
        Parameter(.particleFidelity, name: "Fidelity", range: 0...1, default: 0.8,
                  modulatable: true),
        Parameter(.particleDisplacement, name: "Displacement", range: 0...1, default: 0,
                  modulatable: true),
        // Dry / wet (owner request, 2026-11-19): 0 = the original video, 1 = all particles.
        // Modulate it (an LFO, Low level) to fade between the picture and its particles.
        Parameter(.particleMix, name: "Particles", range: 0...1, default: 1, modulatable: true),
        // Delay (owner request, 2026-11-19): the particles show the picture from up to 4 s ago,
        // while the live picture (Particles below 1) stays current. Modulating it scrubs time.
        Parameter(.particleDelay, name: "Delay", range: 0...Float(SourceHistory.maxSeconds), default: 0, unit: .seconds,
                  modulatable: true),
        // Edge trails (owner request, 2026-11-12): moving outlines leave fading streaks.
        Parameter(.particleEdgeTrails, name: "Edge trails", range: 0...1, default: 0, modulatable: true),
        Parameter(.particleEdgeTrailLength, name: "Edge trail length", range: 0.85...0.995, default: 0.95,
                  modulatable: true),
        Parameter(.particleEdgeTrailSensitivity, name: "Edge sensitivity", range: 1...12, default: 5, modulatable: true),
        Parameter(.particleThreshold, name: "Threshold", range: 0...1, default: 0,
                  modulatable: true),
        // Width of the threshold fade: low = hard mask, high = soft mask (reference 1).
        Parameter(.particleSoftness, name: "Softness", range: 0...0.5, default: 0.08,
                  modulatable: true),
        Parameter(.particleShape, name: "Shape", range: 0...2, default: Float(SpriteShapeRound.rawValue),
                  modulatable: false,
                  kind: .choice([ParamChoice(value: Float(SpriteShapeRound.rawValue), label: "Round"),
                                 ParamChoice(value: Float(SpriteShapeSquare.rawValue), label: "Square"),
                                 ParamChoice(value: Float(SpriteShapeCube.rawValue), label: "Cube")])),
        // Cubes (M3.4): each tumbles about its own axis; turns per second.
        Parameter(.particleCubeSpin, name: "Cube spin", range: 0...2, default: 0.05, modulatable: true),
        // Saturation (reference 4): drain or boost the picture's color before palettes and edges.
        Parameter(.particleSaturation, name: "Saturation", range: 0...2, default: 1, modulatable: true),
        // Edges (TouchDesigner's Edge TOP): 0 = the picture, 1 = only its outlines.
        Parameter(.particleEdge, name: "Edges", range: 0...1, default: 0, modulatable: true),
        Parameter(.particleEdgeStrength, name: "Edge strength", range: 0.5...12, default: 4, modulatable: true),
        // Outlines laid over the whole picture (Edges instead fades the flat areas to black).
        Parameter(.particleEdgeOpacity, name: "Edge opacity", range: 0...1, default: 0, modulatable: true),
        // Outline color: the image's own, or a fixed glow (Ember: reference 4's burning edges).
        // Custom picks one color; the edge palettes (owner request, 2026-11-12: "subtle, not too
        // colorful, primarily darker") run dark → light with the brightness along the outline.
        Parameter(.particleEdgeColor, name: "Edge color", range: 0...Float(EdgeColor.allCases.count - 1),
                  default: EdgeColor.image.rawValue, modulatable: false,
                  kind: .choice(EdgeColor.allCases.map { ParamChoice(value: $0.rawValue, label: $0.label) })),
        Parameter(.particleEdgeHue, name: "Edge hue", range: 0...360, default: 20, unit: .degrees, modulatable: true),
        Parameter(.particleEdgeSaturation, name: "Edge saturation", range: 0...1, default: 0.45, modulatable: true),
        Parameter(.particleEdgeBrightness, name: "Edge brightness", range: 0...1, default: 0.45, modulatable: true),
        Parameter(.particleBrightness, name: "Brightness", range: -1...1, default: 0,
                  modulatable: true),
        Parameter(.particleContrast, name: "Contrast", range: 0...3, default: 1,
                  modulatable: true),
        // 1 = each particle takes its own cell's color; lower blurs toward broad areas.
        Parameter(.particleSampling, name: "Sampling", range: 0...1, default: 1,
                  modulatable: true),
        Parameter(.particleOpacity, name: "Opacity", range: 0...1, default: 1,
                  modulatable: true),
        // 0 = the clip's own colors; 1… = HalloweenPalettes.all[value - 1]. Picking a palette
        // applies it at once (Color preservation defaults to mostly palette).
        // Flicker (owner request, horror lighting): a failing light over the image, with shadows
        // creeping in from the edges. Off by default; Amount, Speed, Shadows, Warmth modulatable.
        Parameter(.flickerEnabled, name: "Flicker", range: 0...1, default: 0, modulatable: false, kind: .toggle),
        Parameter(.flickerStyle, name: "Style", range: 0...2, default: FlickerStyle.bulb.rawValue, modulatable: false,
                  kind: .choice(FlickerStyle.allCases.map { ParamChoice(value: $0.rawValue, label: $0.label) })),
        Parameter(.flickerAmount, name: "Amount", range: 0...1, default: 0.7, modulatable: true),
        Parameter(.flickerSpeed, name: "Speed", range: 0.25...4, default: 1, modulatable: true),
        Parameter(.flickerShadows, name: "Shadows", range: 0...1, default: 0.6, modulatable: true),
        Parameter(.flickerWarmth, name: "Warmth", range: 0...1, default: 0.5, modulatable: true),
        // Fades everything to black; works with Flicker off. Route hits to it, or ⌘B.
        Parameter(.flickerBlackout, name: "Blackout", range: 0...1, default: 0, modulatable: true),
        // Bloom (reference 4's glowing ring and strokes): bright light bleeds into a soft halo.
        Parameter(.bloomAmount, name: "Bloom", range: 0...2, default: 0, modulatable: true),
        Parameter(.bloomThreshold, name: "Threshold", range: 0...1, default: 0.6, modulatable: true),
        Parameter(.bloomRadius, name: "Radius", range: 0.5...4, default: 1.5, modulatable: true),
        // Film (reference 4's texture): grain, scratches and dust specks, all off by default.
        Parameter(.filmGrain, name: "Grain", range: 0...1, default: 0, modulatable: true),
        Parameter(.filmGrainSize, name: "Grain size", range: 1...4, default: 1.5, unit: .pixels, modulatable: true),
        Parameter(.filmScratches, name: "Scratches", range: 0...1, default: 0, modulatable: true),
        Parameter(.filmSpecks, name: "Specks", range: 0...1, default: 0, modulatable: true),
        // Atmosphere (reference 4's ash and sparks): drifts over everything, independent of the image.
        Parameter(.atmosAmount, name: "Amount", range: 0...1, default: 0, modulatable: true),
        Parameter(.atmosStyle, name: "Style", range: 0...1, default: Float(AtmosStyleAsh.rawValue), modulatable: false,
                  kind: .choice([ParamChoice(value: Float(AtmosStyleAsh.rawValue), label: "Ash"),
                                 ParamChoice(value: Float(AtmosStyleEmbers.rawValue), label: "Embers")])),
        Parameter(.atmosSpeed, name: "Speed", range: 0...3, default: 1, modulatable: true),
        Parameter(.atmosSize, name: "Size", range: 0.5...4, default: 1.5, modulatable: true),
        Parameter(.colorPalette, name: "Palette", range: 0...Float(HalloweenPalettes.all.count), default: 0,
                  modulatable: false,
                  kind: .choice([ParamChoice(value: 0, label: HalloweenPalettes.clipColorsLabel)]
                      + HalloweenPalettes.all.enumerated().map {
                          ParamChoice(value: Float($0.offset + 1), label: $0.element.name)
                      })),
        Parameter(.colorMapping, name: "Mapping", range: 0...3, default: 0, modulatable: false,
                  kind: .choice([ParamChoice(value: 0, label: "Brightness"),
                                 ParamChoice(value: 1, label: "Height"),
                                 ParamChoice(value: 2, label: "Speed"),
                                 ParamChoice(value: Float(PaletteMappingDepth.rawValue), label: "Depth")])),
        // With a palette chosen: 1 = the clip's own colors, 0 = fully palette-colored.
        Parameter(.colorPreservation, name: "Color preservation", range: 0...1, default: 0.25,
                  modulatable: true),
        // Palette cycle (owner request, 2026-10-31): step through Clip colors and every palette,
        // crossfading, starting from the Palette chosen above.
        Parameter(.colorCycle, name: "Cycle palettes", range: 0...1, default: 0, modulatable: false, kind: .toggle),
        Parameter(.colorCycleMinutes, name: "Every", range: 0.5...60, default: 10, unit: .minutes,
                  modulatable: false, step: 0.5),
        Parameter(.colorCycleFade, name: "Crossfade", range: 0...60, default: 10, unit: .seconds, modulatable: false),
        // 3D (M1.7, reference 1): Z = (brightness + noise waves) × amount, in frame heights.
        // AI (M1.8): a monocular depth model on the Neural Engine replaces brightness, so
        // subjects and background separate by real distance. Smoothing eases between results.
        Parameter(.depthSource, name: "Depth source", range: 0...1, default: Float(DepthSourceBrightness.rawValue),
                  modulatable: false,
                  kind: .choice([ParamChoice(value: Float(DepthSourceBrightness.rawValue), label: "Brightness"),
                                 ParamChoice(value: Float(DepthSourceAI.rawValue), label: "AI")])),
        Parameter(.depthAmount, name: "Depth", range: 0...1, default: 0.3, modulatable: true),
        Parameter(.depthNoise, name: "Wave amount", range: 0...1, default: 0.3, modulatable: true),
        Parameter(.depthNoiseScale, name: "Wave scale", range: 0.5...20, default: 3, modulatable: true),
        Parameter(.depthNoiseSpeed, name: "Wave speed", range: 0...3, default: 0.3, modulatable: true),
        // Living cloud (M3.1, reference 2): particles are born on the image, drift on curl-noise
        // turbulence, fade and are reborn, so the picture shimmers and breathes. Size is TD's
        // "period": small = fine fuzz, large = broad swirls. Off = the spring look.
        Parameter(.cloudEnabled, name: "Living cloud", range: 0...1, default: 0, modulatable: false, kind: .toggle),
        Parameter(.cloudLife, name: "Life", range: 0.3...10, default: 3, unit: .seconds, modulatable: true),
        Parameter(.cloudVariance, name: "Life variance", range: 0...1, default: 0.6, modulatable: true),
        Parameter(.cloudFade, name: "Fade in / out", range: 0.02...0.5, default: 0.25, modulatable: true),
        Parameter(.cloudTurbulence, name: "Turbulence", range: 0...0.3, default: 0.03, modulatable: true),
        Parameter(.cloudTurbulenceSize, name: "Turbulence size", range: 0.02...1, default: 0.12, modulatable: true),
        Parameter(.cloudTurbulenceSpeed, name: "Turbulence speed", range: 0...2, default: 0.2, modulatable: true),
        // Cone light (M3.4, reference 3): a spot light at X / Y / Z (frame heights; the frame is 1
        // tall, centered, z toward the viewer) aimed at the middle of the frame. Angle is the cone's
        // half-angle, Softness how gradually it fades to its edge, Ambient the light outside it
        // (0 = the cloud vanishes into darkness there). Cubes get Phong shading from it.
        Parameter(.lightEnabled, name: "Cone light", range: 0...1, default: 0, modulatable: false, kind: .toggle),
        Parameter(.lightIntensity, name: "Intensity", range: 0...4, default: 1.5, modulatable: true),
        Parameter(.lightAmbient, name: "Ambient", range: 0...1, default: 0.08, modulatable: true),
        Parameter(.lightAngle, name: "Cone angle", range: 5...90, default: 30, unit: .degrees, modulatable: true),
        Parameter(.lightSoftness, name: "Softness", range: 0...1, default: 0.6, modulatable: true),
        Parameter(.lightX, name: "Light X", range: -2...2, default: 0.5, modulatable: true),
        Parameter(.lightY, name: "Light Y", range: -2...2, default: 0.8, modulatable: true),
        Parameter(.lightZ, name: "Light Z", range: 0.1...4, default: 1.5, modulatable: true),
        // Post FX (M3.3, references 2 and 3). Background: a color under the particles (Brightness 0
        // = black, off). Image mask: the solid source image shows through slow noise patches
        // (Amount ≈ share of the frame). Tilt-shift: sharp band, blur growing above and below it.
        Parameter(.backgroundBrightness, name: "Brightness", range: 0...1, default: 0, modulatable: true),
        Parameter(.backgroundHue, name: "Hue", range: 0...360, default: 25, unit: .degrees, modulatable: true),
        Parameter(.backgroundSaturation, name: "Saturation", range: 0...1, default: 0.9, modulatable: true),
        Parameter(.maskAmount, name: "Amount", range: 0...1, default: 0, modulatable: true),
        Parameter(.maskScale, name: "Scale", range: 0.5...10, default: 2, modulatable: true),
        Parameter(.maskSpeed, name: "Speed", range: 0...2, default: 0.3, modulatable: true),
        Parameter(.tiltBlur, name: "Blur", range: 0...40, default: 0, unit: .pixels, modulatable: true),
        Parameter(.tiltPosition, name: "Band position", range: 0...1, default: 0.5, modulatable: true),
        Parameter(.tiltWidth, name: "Band width", range: 0...1, default: 0.3, modulatable: true),
        // Feedback trails (M3.2, reference 2): movement leaves soft streaks that fade. Decay is how
        // much of the trail is left after each 60 fps frame (0.95 ≈ 0.2 s, 0.999 ≈ 11 s to halve),
        // Blur softens it as it fades. Over: trails on top; Under: only in empty space.
        Parameter(.trailsAmount, name: "Trails", range: 0...1, default: 0, modulatable: true),
        Parameter(.trailsDecay, name: "Decay", range: 0.9...0.999, default: 0.95, modulatable: true),
        Parameter(.trailsBlur, name: "Blur", range: 0...4, default: 1, unit: .pixels, modulatable: true),
        Parameter(.trailsMode, name: "Mode", range: 0...1, default: Float(TrailModeOver.rawValue), modulatable: false,
                  kind: .choice([ParamChoice(value: Float(TrailModeOver.rawValue), label: "Over"),
                                 ParamChoice(value: Float(TrailModeUnder.rawValue), label: "Under")])),
        Parameter(.trailsHalfRes, name: "Half resolution", range: 0...1, default: 0, modulatable: false, kind: .toggle),
        // Depth layers (owner request, 2026-10-31): the AI depth map splits the picture into
        // background / middle / foreground by real distance, not brightness. Show picks which
        // parts appear; each layer has its own Size, Brightness, Motion and Push (extra depth,
        // for more parallax between layers). On = AI depth runs even if Z uses brightness.
        Parameter(.layersEnabled, name: "Depth layers", range: 0...1, default: 0, modulatable: false, kind: .toggle),
        Parameter(.layersShow, name: "Show", range: 0...Float(LayerShow.allCases.count - 1),
                  default: LayerShow.all.rawValue, modulatable: false,
                  kind: .choice(LayerShow.allCases.map { ParamChoice(value: $0.rawValue, label: $0.label) })),
        Parameter(.layersFar, name: "Background up to", range: 0...1, default: 0.33, modulatable: true),
        Parameter(.layersNear, name: "Foreground from", range: 0...1, default: 0.66, modulatable: true),
        Parameter(.layersSoftness, name: "Layer softness", range: 0.01...0.5, default: 0.1, modulatable: true),
        Parameter(.layersFrontSize, name: "Foreground size", range: 0.25...4, default: 1, modulatable: true),
        Parameter(.layersFrontLight, name: "Foreground brightness", range: 0...3, default: 1, modulatable: true),
        Parameter(.layersFrontMotion, name: "Foreground motion", range: 0...4, default: 1, modulatable: true),
        Parameter(.layersFrontPush, name: "Foreground push", range: -1...1, default: 0, modulatable: true),
        Parameter(.layersMidSize, name: "Middle size", range: 0.25...4, default: 1, modulatable: true),
        Parameter(.layersMidLight, name: "Middle brightness", range: 0...3, default: 1, modulatable: true),
        Parameter(.layersMidMotion, name: "Middle motion", range: 0...4, default: 1, modulatable: true),
        Parameter(.layersMidPush, name: "Middle push", range: -1...1, default: 0, modulatable: true),
        Parameter(.layersBackSize, name: "Background size", range: 0.25...4, default: 1, modulatable: true),
        Parameter(.layersBackLight, name: "Background brightness", range: 0...3, default: 1, modulatable: true),
        Parameter(.layersBackMotion, name: "Background motion", range: 0...4, default: 1, modulatable: true),
        Parameter(.layersBackPush, name: "Background push", range: -1...1, default: 0, modulatable: true),
        Parameter(.depthSmoothing, name: "AI smoothing", range: 0...1, default: 0.15, unit: .seconds,
                  modulatable: true),
        // Camera: all modulatable so audio can drive them. Angle defaults to 0° (owner, 2026-10-29),
        // tilted slightly so the depth still reads; yaw 0, pitch 0, distance 1 is the flat,
        // frame-filling view.
        Parameter(.cameraYaw, name: "Angle", range: -90...90, default: 0, unit: .degrees, modulatable: true),
        Parameter(.cameraPitch, name: "Tilt", range: -60...60, default: 10, unit: .degrees, modulatable: true),
        Parameter(.cameraDistance, name: "Distance", range: 0.3...3, default: 1.1, modulatable: true),
        Parameter(.cameraFOV, name: "Field of view", range: 15...100, default: 40, unit: .degrees,
                  modulatable: true),
        // Pan, in frame heights. Set by middle-dragging the preview (TouchDesigner navigation).
        Parameter(.cameraPanX, name: "Pan X", range: -2...2, default: 0, modulatable: true),
        Parameter(.cameraPanY, name: "Pan Y", range: -2...2, default: 0, modulatable: true),
        // Orbit: an Ableton-style LFO on Angle and Tilt, on by default and very subtle (±1.5°,
        // one circle every 20 s). Phase 90° = circle, 0° = diagonal line, between = ellipse.
        // Auto quality (M4.4): when frames drop, lower Count, then Size, then trails resolution;
        // try raising them back after a calm stretch. A rig setting.
        Parameter(.governorEnabled, name: "Auto quality", range: 0...1, default: 1, modulatable: false, kind: .toggle),
        // Panic key (owner request, 2026-11-08): hold the output on its current frame. A show
        // control, not part of a look (never saved in presets).
        Parameter(.showFreeze, name: "Freeze", range: 0...1, default: 0, modulatable: false, kind: .toggle),
        // Person cut-out (owner request, 2026-11-08): Apple Vision finds people in the picture.
        Parameter(.personMode, name: "Cut-out", range: 0...2, default: Float(PersonModeOff.rawValue), modulatable: false,
                  kind: .choice([ParamChoice(value: Float(PersonModeOff.rawValue), label: "Off"),
                                 ParamChoice(value: Float(PersonModeKeep.rawValue), label: "Only people"),
                                 ParamChoice(value: Float(PersonModeRemove.rawValue), label: "Remove people")])),
        Parameter(.personAmount, name: "Amount", range: 0...1, default: 1, modulatable: true),
        Parameter(.personQuality, name: "Quality", range: 0...2, default: 1, modulatable: false,
                  kind: .choice([ParamChoice(value: 0, label: "Fast"), ParamChoice(value: 1, label: "Balanced"),
                                 ParamChoice(value: 2, label: "Accurate (slow)")])),
        Parameter(.personSmoothing, name: "Smoothing", range: 0...1, default: 0.1, unit: .seconds, modulatable: false),
        // Preset morph (M4.1): loading a preset glides there over Morph time (0 = instant), or over
        // a number of beats when synced to the tempo. Not part of a preset.
        Parameter(.morphTime, name: "Morph time", range: 0...30, default: 0, unit: .seconds, modulatable: false),
        Parameter(.morphSync, name: "Sync to beat", range: 0...1, default: 0, modulatable: false, kind: .toggle),
        Parameter(.morphDivision, name: "Morph over", range: 0.25...64, default: 4, modulatable: false,
                  kind: .choice(BeatDivision.choices)),
        // Turntable (M3.4, reference 3): the camera keeps circling the frame, degrees per second.
        Parameter(.cameraTurntable, name: "Turntable", range: -90...90, default: 0, unit: .degrees, modulatable: true),
        Parameter(.cameraLFODepth, name: "Orbit depth", range: 0...20, default: 1.5, unit: .degrees,
                  modulatable: true),
        Parameter(.cameraLFORate, name: "Orbit rate", range: 0.01...2, default: 0.05, unit: .hertz,
                  modulatable: true),
        Parameter(.cameraLFOShape, name: "Orbit shape", range: 0...2, default: LFOShape.sine.rawValue,
                  modulatable: false,
                  kind: .choice(LFOShape.orbitShapes.map { ParamChoice(value: $0.rawValue, label: $0.label) })),
        // Orbit locked to the beat: one circle per division (e.g. 4 bars) instead of Orbit rate.
        Parameter(.cameraLFOSync, name: "Orbit sync", range: 0...1, default: 0, modulatable: false, kind: .toggle),
        Parameter(.cameraLFODivision, name: "Orbit every", range: 0.25...64, default: 16, modulatable: false,
                  kind: .choice(BeatDivision.choices)),
        // Spins the image around the middle of the screen (e.g. Low level → Roll).
        Parameter(.cameraRoll, name: "Roll", range: -180...180, default: 0, unit: .degrees, modulatable: true),
        Parameter(.cameraLFOPhase, name: "Orbit phase", range: 0...180, default: 90, unit: .degrees,
                  modulatable: false),
        Parameter(.outputFit, name: "Fit", range: 0...1, default: OutputFit.fit.rawValue, modulatable: false,
                  kind: .choice([ParamChoice(value: OutputFit.fit.rawValue, label: "Fit"),
                                 ParamChoice(value: OutputFit.fill.rawValue, label: "Fill")])),
        // Audio (M2.1): input gain before metering (and, from M2.2, analysis). Not a modulation
        // target: audio driving its own gain would feed back.
        Parameter(.audioGain, name: "Input gain", range: -24...24, default: 0, unit: .decibels,
                  modulatable: false),
        // Bands (M2.2): crossover points between Low / Mid / High. The outer edges are fixed at
        // 20 Hz and 16 kHz (or the input's Nyquist, if lower).
        // Tempo (owner request, 2026-10-29): detected from the audio, or set by hand / tap.
        // Detected tempos fold into [Range from, 2 × Range from); ½× / 2× fixes octave errors.
        Parameter(.tempoMode, name: "Mode", range: 0...2, default: TempoMode.auto.rawValue, modulatable: false,
                  kind: .choice([ParamChoice(value: TempoMode.auto.rawValue, label: "Detect"),
                                 ParamChoice(value: TempoMode.manual.rawValue, label: "Manual / tap"),
                                 ParamChoice(value: TempoMode.midiClock.rawValue, label: "MIDI clock")])),
        Parameter(.tempoManualBPM, name: "BPM", range: 60...200, default: 120, unit: .none, modulatable: false),
        Parameter(.tempoMultiplier, name: "Detected ×", range: 0.5...2, default: 1, modulatable: false,
                  kind: .choice([ParamChoice(value: 0.5, label: "½×"), ParamChoice(value: 1, label: "1×"),
                                 ParamChoice(value: 2, label: "2×")])),
        Parameter(.tempoMinBPM, name: "Range from", range: 60...120, default: 80, modulatable: false, kind: .integer),
        Parameter(.audioEdgeLowMid, name: "Low / Mid", range: 40...500, default: 150, unit: .hertz,
                  modulatable: false),
        Parameter(.audioEdgeMidHigh, name: "Mid / High", range: 500...8000, default: 2000, unit: .hertz,
                  modulatable: false),
    ] + AudioBand.allCases.flatMap(\.parameters) + (0..<LFOBank.count).flatMap { i in [
        // General LFOs (modulation sources). Rates up to 10 Hz; defaults differ so the four
        // aren't in lockstep. Rate is modulatable (audio can speed an LFO up).
        Parameter(LFOBank.rateID(i), name: "Rate", range: 0.01...10, default: [0.1, 0.25, 0.5, 1][i],
                  unit: .hertz, modulatable: true),
        Parameter(LFOBank.shapeID(i), name: "Shape", range: 0...4, default: LFOShape.sine.rawValue, modulatable: false,
                  kind: .choice(LFOShape.allCases.map { ParamChoice(value: $0.rawValue, label: $0.label) })),
        // Locked to the beat: one cycle per division instead of Rate.
        Parameter(LFOBank.syncID(i), name: "Sync", range: 0...1, default: 0, modulatable: false, kind: .toggle),
        Parameter(LFOBank.divisionID(i), name: "Every", range: 0.25...64, default: 4, modulatable: false,
                  kind: .choice(BeatDivision.choices)),
    ] }
}

/// The three analysis bands (M2.2).
enum AudioBand: Int, CaseIterable, Sendable {
    case low, mid, high

    var name: String {
        switch self {
        case .low: return "Low"
        case .mid: return "Mid"
        case .high: return "High"
        }
    }

    enum Setting: String, CaseIterable {
        case gain, threshold, sensitivity, attack, release, smoothing
    }

    /// e.g. `audio.low.threshold`.
    func id(_ setting: Setting) -> ParamID {
        guard let id = ParamID(rawValue: "audio.\(name.lowercased()).\(setting.rawValue)") else {
            fatalError("Missing ParamID for audio.\(name.lowercased()).\(setting.rawValue)")
        }
        return id
    }

    /// Per band: gain and threshold place the band's level; sensitivity sets how many dB above
    /// the threshold reach full scale (and how readily transients fire); attack / release shape
    /// the envelope; smoothing eases the result per frame. Not modulatable: audio driving its
    /// own analysis would feed back.
    fileprivate var parameters: [Parameter] {
        let threshold: Float = [-50, -55, -60][rawValue]
        let attack: Float = [5, 10, 5][rawValue]
        let release: Float = [200, 250, 150][rawValue]
        return [
            Parameter(id(.gain), name: "Gain", range: -24...24, default: 0, unit: .decibels, modulatable: false),
            Parameter(id(.threshold), name: "Threshold", range: -90...0, default: threshold, unit: .decibels,
                      modulatable: false),
            Parameter(id(.sensitivity), name: "Sensitivity", range: 0...1, default: 0.5, modulatable: false),
            Parameter(id(.attack), name: "Attack", range: 1...200, default: attack, unit: .milliseconds,
                      modulatable: false),
            Parameter(id(.release), name: "Release", range: 20...2000, default: release, unit: .milliseconds,
                      modulatable: false),
            Parameter(id(.smoothing), name: "Smoothing", range: 0...1, default: 0.03, unit: .seconds,
                      modulatable: false),
        ]
    }
}

/// Beat-synced cycle lengths, in beats (4 beats = 1 bar).
enum BeatDivision {
    static let choices: [ParamChoice] = [
        ParamChoice(value: 0.25, label: "1/16"), ParamChoice(value: 0.5, label: "1/8"),
        ParamChoice(value: 1, label: "1/4"), ParamChoice(value: 2, label: "1/2"),
        ParamChoice(value: 4, label: "1 bar"), ParamChoice(value: 8, label: "2 bars"),
        ParamChoice(value: 16, label: "4 bars"), ParamChoice(value: 32, label: "8 bars"),
        ParamChoice(value: 64, label: "16 bars"),   // owner request, 2026-11-19
    ]
}

/// Values of `particles.edgeColor`.
enum EdgeColor: Float, CaseIterable {
    case image = 0, white = 1, ember = 2, blood = 3, custom = 4
    case slate = 5, ink = 6, bruise = 7, moss = 8, rust = 9, bone = 10, oxblood = 11

    var label: String {
        switch self {
        case .image: return "Image"
        case .white: return "White"
        case .ember: return "Ember"
        case .blood: return "Blood"
        case .custom: return "Custom"
        case .slate: return "Slate"
        case .ink: return "Ink"
        case .bruise: return "Bruise"
        case .moss: return "Moss"
        case .rust: return "Rust"
        case .bone: return "Bone"
        case .oxblood: return "Oxblood"
        }
    }

    /// Edge palettes: three linear-RGB stops, dark → light, picked by the brightness along the
    /// outline. Low saturation and kept dark so they sit under the picture, never over it.
    var gradient: [SIMD3<Float>]? {
        switch self {
        case .slate: return [SIMD3(0.025, 0.03, 0.04), SIMD3(0.10, 0.13, 0.16), SIMD3(0.30, 0.35, 0.40)]
        case .ink: return [SIMD3(0.01, 0.015, 0.04), SIMD3(0.035, 0.07, 0.16), SIMD3(0.17, 0.24, 0.38)]
        case .bruise: return [SIMD3(0.03, 0.015, 0.04), SIMD3(0.12, 0.06, 0.14), SIMD3(0.31, 0.21, 0.34)]
        case .moss: return [SIMD3(0.015, 0.03, 0.015), SIMD3(0.07, 0.11, 0.06), SIMD3(0.24, 0.30, 0.19)]
        case .rust: return [SIMD3(0.04, 0.016, 0.009), SIMD3(0.14, 0.065, 0.032), SIMD3(0.34, 0.20, 0.12)]
        case .bone: return [SIMD3(0.035, 0.03, 0.025), SIMD3(0.14, 0.12, 0.095), SIMD3(0.37, 0.33, 0.28)]
        case .oxblood: return [SIMD3(0.035, 0.004, 0.008), SIMD3(0.12, 0.018, 0.025), SIMD3(0.28, 0.08, 0.08)]
        default: return nil
        }
    }

    /// A Custom color from hue (degrees), saturation and brightness (sRGB, as a color picker
    /// shows them), in linear RGB.
    static func custom(hue: Float, saturation: Float, brightness: Float) -> SIMD3<Float> {
        let h = (hue.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
        let c = brightness * saturation
        let x = c * (1 - abs(h.truncatingRemainder(dividingBy: 2) - 1))
        let rgb: SIMD3<Float>
        switch Int(h) {
        case 0: rgb = SIMD3(c, x, 0)
        case 1: rgb = SIMD3(x, c, 0)
        case 2: rgb = SIMD3(0, c, x)
        case 3: rgb = SIMD3(0, x, c)
        case 4: rgb = SIMD3(x, 0, c)
        default: rgb = SIMD3(c, 0, x)
        }
        let srgb = rgb + (brightness - c)
        return SIMD3(Self.linear(srgb.x), Self.linear(srgb.y), Self.linear(srgb.z))
    }

    static func linear(_ c: Float) -> Float {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    /// Linear RGB (above 1 glows, so bloom picks the outlines up); a = 0 keeps the image's color.
    var tint: SIMD4<Float> {
        switch self {
        case .image: return SIMD4(1, 1, 1, 0)
        case .white: return SIMD4(1.4, 1.4, 1.45, 1)
        case .ember: return SIMD4(1.8, 0.55, 0.12, 1)
        case .blood: return SIMD4(1.2, 0.05, 0.03, 1)
        // Custom and the palettes get their colors from ParticleSettings.
        default: return SIMD4(1, 1, 1, 1)
        }
    }
}

/// Values of `layers.show`: which depth layers appear.
enum LayerShow: Float, CaseIterable {
    case all = 0, foreground = 1, middle = 2, background = 3, foreMiddle = 4, middleBack = 5, foreBack = 6

    var label: String {
        switch self {
        case .all: return "All"
        case .foreground: return "Foreground"
        case .middle: return "Middle"
        case .background: return "Background"
        case .foreMiddle: return "Fore + middle"
        case .middleBack: return "Middle + back"
        case .foreBack: return "Fore + back"
        }
    }

    /// (background, middle, foreground, unused): 1 = shows.
    var mask: SIMD4<Float> {
        switch self {
        case .all: return SIMD4(1, 1, 1, 0)
        case .foreground: return SIMD4(0, 0, 1, 0)
        case .middle: return SIMD4(0, 1, 0, 0)
        case .background: return SIMD4(1, 0, 0, 0)
        case .foreMiddle: return SIMD4(0, 1, 1, 0)
        case .middleBack: return SIMD4(1, 1, 0, 0)
        case .foreBack: return SIMD4(1, 0, 1, 0)
        }
    }
}
