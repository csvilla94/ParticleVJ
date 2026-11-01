import AVFoundation
import Foundation

/// YouTube's video-only streams arrive as DASH fragmented MP4 (brand "dash"). AVFoundation
/// reads their length as twice the real one, so a clip played to its real end and then sat
/// on a frozen frame for as long again ("isn't downloading the whole video", owner,
/// 2026-10-31). Rewriting the samples into a plain MP4 (no re-encode) fixes the length.
enum ClipRepair {
    enum Failure: Error, LocalizedError {
        case noVideo, cantRead(String), cantWrite(String)
        var errorDescription: String? {
            switch self {
            case .noVideo: return "No video track."
            case .cantRead(let why): return "Couldn't read the file: \(why)"
            case .cantWrite(let why): return "Couldn't write the fixed file: \(why)"
            }
        }
    }

    /// True for a fragmented DASH MP4 (the `ftyp` box's major brand is "dash").
    static func needsRepair(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 12), head.count == 12 else { return false }
        return head[4..<8].elementsEqual("ftyp".utf8) && head[8..<12].elementsEqual("dash".utf8)
    }

    /// Copies every video sample into a plain MP4 next to the file, then swaps it in.
    static func repair(_ url: URL) async throws {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw Failure.noVideo }
        let formats = try await track.load(.formatDescriptions)
        let transform = try await track.load(.preferredTransform)

        let temp = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.deletingPathExtension().lastPathComponent).repair.mp4")
        try? FileManager.default.removeItem(at: temp)

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)   // passthrough
        output.alwaysCopiesSampleData = false
        reader.add(output)
        let writer = try AVAssetWriter(outputURL: temp, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: formats.first)
        input.transform = transform
        input.expectsMediaDataInRealTime = false
        writer.add(input)

        guard reader.startReading() else { throw Failure.cantRead(reader.error?.localizedDescription ?? "unknown") }
        guard writer.startWriting() else { throw Failure.cantWrite(writer.error?.localizedDescription ?? "unknown") }
        writer.startSession(atSourceTime: .zero)

        // AVFoundation hands over empty marker buffers (no samples) at the stream's edges; the
        // one at the end claims a time twice the clip's length, which is where the doubled length
        // comes from. They're skipped, and the new file ends one frame after the last frame.
        var lastPTS = CMTime.invalid
        var frame = CMTime.positiveInfinity
        let queue = DispatchQueue(label: "ParticleVJ.clipRepair")
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: queue) {
                while input.isReadyForMoreMediaData {
                    guard let sample = output.copyNextSampleBuffer() else {
                        input.markAsFinished()
                        done.resume()
                        return
                    }
                    guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
                    let pts = sample.presentationTimeStamp
                    if lastPTS.isValid, pts > lastPTS { frame = min(frame, pts - lastPTS) }
                    if !lastPTS.isValid || pts > lastPTS { lastPTS = pts }
                    if !input.append(sample) {
                        reader.cancelReading()
                        input.markAsFinished()
                        done.resume()
                        return
                    }
                }
            }
        }
        if lastPTS.isValid {
            writer.endSession(atSourceTime: lastPTS + (frame.isNumeric ? frame : CMTime(value: 1, timescale: 30)))
        }
        await writer.finishWriting()
        if reader.status == .failed { throw Failure.cantRead(reader.error?.localizedDescription ?? "unknown") }
        guard writer.status == .completed else {
            try? FileManager.default.removeItem(at: temp)
            throw Failure.cantWrite(writer.error?.localizedDescription ?? "unknown")
        }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
    }
}
