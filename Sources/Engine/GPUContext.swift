import Metal

/// The Metal device, queue, and shader library shared by every pass.
final class GPUContext {
    let device: MTLDevice
    let queue: MTLCommandQueue
    let library: MTLLibrary

    init() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw GPUError.noDevice }
        guard let queue = device.makeCommandQueue(maxCommandBufferCount: RenderLoop.framesInFlight * 2) else {
            throw GPUError.creationFailed("command queue")
        }
        queue.label = "ParticleVJ.render"
        self.device = device
        self.queue = queue
        self.library = try device.makeDefaultLibrary(bundle: .main)
    }
}

enum GPUError: Error, CustomStringConvertible {
    case noDevice
    case creationFailed(String)

    var description: String {
        switch self {
        case .noDevice: return "No Metal device available"
        case .creationFailed(let what): return "Failed to create \(what)"
        }
    }
}
