import Darwin
import Foundation

/// Optional once-per-second CSV of render stats and memory, for soak runs. Enabled with the
/// `PVJ_STATS_LOG=/path/file.csv` environment variable. File I/O and the memory query run on
/// a background queue; the render thread only enqueues a line.
final class StatsLog {
    static func fromEnvironment() -> StatsLog? {
        guard let path = ProcessInfo.processInfo.environment["PVJ_STATS_LOG"], !path.isEmpty else { return nil }
        return StatsLog(url: URL(fileURLWithPath: path))
    }

    private let queue = DispatchQueue(label: "ParticleVJ.statsLog", qos: .utility)
    private let handle: FileHandle?
    private let start = Date()

    private init(url: URL) {
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
        write("t_s,fps,frame_max_ms,gpu_work_ms,gpu_work_max_ms,gpu_span_ms,cpu_ms,cpu_max_ms,"
              + "video_fps,dropped,particles,width,height,footprint_mb,depth_pass_ms,depth_maps_s,depth_model_ms,"
              + "depth_in_use,audio_rms_db,audio_peak_db,"
              + "low_level,mid_level,high_level,low_db,mid_db,high_db,low_hits_s,mid_hits_s,high_hits_s,"
              + "source_ms,mips_ms,sim_ms,draw_ms,tonemap_ms,preview_ms,bloom_ms,trails_ms,post_ms,"
              + "person_pass_ms,person_masks_s,person_vision_ms,tempo_bpm,beat_position,edge_trails_ms,screen_output\n")
    }

    /// Render thread: called once per stats window. Never blocks.
    func record(_ s: FrameStats, particles: Int, width: Int, height: Int, dropped: Int) {
        queue.async { [self] in
            let t = Date().timeIntervalSince(start)
            write(String(format: "%.1f,%.2f,%.2f,%.3f,%.3f,%.2f,%.3f,%.3f,%.2f,%d,%d,%d,%d,%.1f,%.3f,%.1f,%.2f,%d,%.1f,%.1f,%.3f,%.3f,%.3f,%.1f,%.1f,%.1f,%.1f,%.1f,%.1f",
                         t, s.fps, s.frameMaxMs, s.gpu.workMs, s.gpu.workMaxMs, s.gpu.spanMs,
                         s.cpuMs, s.cpuMaxMs, s.videoFPS, dropped, particles, width, height,
                         Self.footprintMB(), s.gpu.passMs[GPUPass.depth.rawValue], s.depthMapsPerSecond,
                         s.depthLatencyMs, s.depthInUse ? 1 : 0,
                         AudioLevels.decibels(s.audio.rms), AudioLevels.decibels(s.audio.peak),
                         s.bands.level.x, s.bands.level.y, s.bands.level.z,
                         s.bands.decibels.x, s.bands.decibels.y, s.bands.decibels.z,
                         s.bandHitsPerSecond.x, s.bandHitsPerSecond.y, s.bandHitsPerSecond.z)
                  + String(format: ",%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%.1f,%.2f,%.2f,%.3f,%.3f,%d\n",
                           s.gpu.passMs[GPUPass.source.rawValue], s.gpu.passMs[GPUPass.mips.rawValue],
                           s.gpu.passMs[GPUPass.simulate.rawValue], s.gpu.passMs[GPUPass.particles.rawValue],
                           s.gpu.passMs[GPUPass.tonemap.rawValue], s.gpu.passMs[GPUPass.preview.rawValue],
                           s.gpu.passMs[GPUPass.bloom.rawValue], s.gpu.passMs[GPUPass.trails.rawValue],
                           s.gpu.passMs[GPUPass.post.rawValue], s.gpu.passMs[GPUPass.person.rawValue],
                           s.personMapsPerSecond, s.personLatencyMs, s.tempo.bpm, s.tempo.beatPosition,
                           s.gpu.passMs[GPUPass.edgeTrails.rawValue], s.screenOutputPresenting ? 1 : 0))
        }
    }

    private func write(_ line: String) {
        handle?.write(Data(line.utf8))
    }

    /// Physical memory footprint (what Activity Monitor shows as Memory), in MB.
    private static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }
}
