// Syphon test client: connects to the ParticleVJ server the way Resolume does, counts
// frames, reads back a few pixels (orientation and channel order), and, for clips made
// by Tools/make-test-video.sh, decodes each frame's number to find skips and repeats.
//
// Orientation: Syphon frames follow the OpenGL convention (first row = bottom of the
// image), which is how Resolume reads them. This probe reads them the same way, so
// "top-left" here is what Resolume shows top-left, and saved PNGs are upright as in Resolume.
//
// Build (after building the app, so Syphon.framework exists):
//   P=build/DerivedData/Build/Products/Release   # or Debug
//   xcrun swiftc -O -F $P -framework Syphon -Xlinker -rpath -Xlinker "$PWD/$P" \
//     Tools/syphon-probe.swift -o build/syphon-probe
// Run:  build/syphon-probe [seconds] [--counter] [--sizes] [--save frame.png] [--name "Server name"]
//        --sizes logs every change of frame size while connected (live resolution switches).

import CoreGraphics
import Foundation
import ImageIO
import Metal
import Syphon
import UniformTypeIdentifiers

let args = CommandLine.arguments.dropFirst()
let seconds = args.compactMap(Double.init).first ?? 5
let decodeCounter = args.contains("--counter")
let logSizes = args.contains("--sizes")
let serverName: String = {
    guard let i = CommandLine.arguments.firstIndex(of: "--name"), i + 1 < CommandLine.arguments.count else { return "ParticleVJ" }
    return CommandLine.arguments[i + 1]
}()
let probeStart = Date()
let savePath: String? = {
    guard let i = CommandLine.arguments.firstIndex(of: "--save"), i + 1 < CommandLine.arguments.count else { return nil }
    return CommandLine.arguments[i + 1]
}()

let device = MTLCreateSystemDefaultDevice()!
let queue = device.makeCommandQueue()!

var found: [String: Any]?
let findDeadline = Date().addingTimeInterval(5)
while found == nil && Date() < findDeadline {
    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
    found = SyphonServerDirectory.shared().servers(matchingName: serverName, appName: nil).first
}
guard let desc = found else { print("NO SERVER named \"\(serverName)\""); exit(1) }
print("server:", desc[SyphonServerDescriptionNameKey] ?? "?", "app:", desc[SyphonServerDescriptionAppNameKey] ?? "?")

/// Reads one image row (y = 0 is the top as Resolume shows it), 4 bytes per pixel (BGRA).
func readRow(_ tex: MTLTexture, y imageY: Int) -> [UInt8] {
    let y = tex.height - 1 - imageY
    let bytesPerRow = tex.width * 4
    let buffer = device.makeBuffer(length: bytesPerRow, options: .storageModeShared)!
    let cb = queue.makeCommandBuffer()!
    let blit = cb.makeBlitCommandEncoder()!
    blit.copy(from: tex, sourceSlice: 0, sourceLevel: 0,
              sourceOrigin: MTLOrigin(x: 0, y: y, z: 0), sourceSize: MTLSize(width: tex.width, height: 1, depth: 1),
              to: buffer, destinationOffset: 0, destinationBytesPerRow: bytesPerRow, destinationBytesPerImage: bytesPerRow)
    blit.endEncoding()
    cb.commit()
    cb.waitUntilCompleted()
    return Array(UnsafeBufferPointer(start: buffer.contents().assumingMemoryBound(to: UInt8.self), count: bytesPerRow))
}

/// Frame number from the 16 blocks across the vertical middle (bit 0 at the left).
func decode(_ tex: MTLTexture) -> Int {
    let row = readRow(tex, y: tex.height / 2)
    let block = tex.width / 16
    var n = 0
    for bit in 0..<16 {
        let x = bit * block + block / 2
        if row[x * 4 + 1] > 128 { n |= 1 << bit }   // green channel
    }
    return n
}

final class Tally {
    let lock = NSLock()
    var frames = 0
    var numbers: [Int] = []
    var lastSize: (Int, Int)?
    var framesAtSize = 0
}
let tally = Tally()

let client = SyphonMetalClient(serverDescription: desc, device: device, options: nil) { client in
    var number: Int?
    var size: (Int, Int)?
    if decodeCounter || logSizes, let tex = client.newFrameImage() {
        if decodeCounter { number = decode(tex) }
        size = (tex.width, tex.height)
    }
    tally.lock.lock()
    if logSizes, let size, tally.lastSize.map({ $0 != size }) ?? true {
        let t = Date().timeIntervalSince(probeStart)
        let before = tally.lastSize.map { " (after \(tally.framesAtSize) frames at \($0.0)x\($0.1))" } ?? ""
        print(String(format: "%6.2fs  size %dx%d", t, size.0, size.1) + before)
        tally.lastSize = size
        tally.framesAtSize = 0
    }
    tally.framesAtSize += 1
    tally.frames += 1
    if let number { tally.numbers.append(number) }
    tally.lock.unlock()
}
RunLoop.current.run(until: Date().addingTimeInterval(seconds))
let lastFrame = client.newFrameImage()
client.stop()

tally.lock.lock()
let frames = tally.frames
let numbers = tally.numbers
tally.lock.unlock()
print(String(format: "frames: %d in %.1fs = %.1f fps", frames, seconds, Double(frames) / seconds))

if decodeCounter, !numbers.isEmpty {
    var repeats = 0, skips = 0, skippedFrames = 0, wraps = 0, unique = 1
    var worstSkip = 0
    for (a, b) in zip(numbers, numbers.dropFirst()) {
        if b == a { repeats += 1 }
        else if b < a { wraps += 1; unique += 1 }
        else {
            unique += 1
            if b - a > 1 { skips += 1; skippedFrames += b - a - 1; worstSkip = max(worstSkip, b - a - 1) }
        }
    }
    print("counter: first \(numbers.first!) last \(numbers.last!) · unique \(unique) · repeats \(repeats) · skips \(skips) (\(skippedFrames) frames, worst \(worstSkip)) · loop wraps \(wraps)")
    print(String(format: "unique video frames/s: %.2f", Double(unique) / seconds))
}

/// Writes the full frame as an 8-bit sRGB PNG with alpha (the bytes Resolume receives;
/// ParticleVJ's alpha output is premultiplied).
func save(_ tex: MTLTexture, to path: String) {
    let bytesPerRow = tex.width * 4
    let shared = device.makeBuffer(length: bytesPerRow * tex.height, options: .storageModeShared)!
    let cb = queue.makeCommandBuffer()!
    let blit = cb.makeBlitCommandEncoder()!
    blit.copy(from: tex, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(),
              sourceSize: MTLSize(width: tex.width, height: tex.height, depth: 1),
              to: shared, destinationOffset: 0, destinationBytesPerRow: bytesPerRow,
              destinationBytesPerImage: bytesPerRow * tex.height)
    blit.endEncoding()
    cb.commit()
    cb.waitUntilCompleted()
    let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    guard let ctx = CGContext(data: shared.contents(), width: tex.width, height: tex.height, bitsPerComponent: 8,
                              bytesPerRow: bytesPerRow, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: info.rawValue),
          let image = ctx.makeImage(),
          let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL,
                                                     UTType.png.identifier as CFString, 1, nil) else {
        print("could not save \(path)")
        return
    }
    // Syphon rows are bottom-up; flip so the PNG is upright as Resolume shows it.
    let flipped = CGContext(data: nil, width: tex.width, height: tex.height, bitsPerComponent: 8,
                            bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: info.rawValue)!
    flipped.translateBy(x: 0, y: CGFloat(tex.height))
    flipped.scaleBy(x: 1, y: -1)
    flipped.draw(image, in: CGRect(x: 0, y: 0, width: tex.width, height: tex.height))
    CGImageDestinationAddImage(dest, flipped.makeImage()!, nil)
    print(CGImageDestinationFinalize(dest) ? "saved \(path)" : "could not save \(path)")
}

if let tex = lastFrame {
    print("size: \(tex.width)x\(tex.height)")
    if let savePath { save(tex, to: savePath) }
    let top = readRow(tex, y: 40)
    func px(_ row: [UInt8], _ x: Int) -> String { "R\(row[x*4+2]) G\(row[x*4+1]) B\(row[x*4]) A\(row[x*4+3])" }
    print("top-left (40,40):", px(top, 40), "· top-right:", px(top, tex.width - 40))
}
