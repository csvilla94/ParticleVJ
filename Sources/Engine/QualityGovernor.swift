import Foundation

/// One quality step (M4.4): what the governor has lowered.
struct QualityLevel: Equatable, Sendable {
    var countScale: Float = 1
    var sizeScale: Float = 1
    var trailsHalfRes = false

    /// Level 0 = full quality; each step costs less GPU time than the one before.
    static let ladder: [QualityLevel] = [
        QualityLevel(),
        QualityLevel(countScale: 0.8),
        QualityLevel(countScale: 0.64),
        QualityLevel(countScale: 0.5),
        QualityLevel(countScale: 0.4),
        QualityLevel(countScale: 0.32),
        QualityLevel(countScale: 0.25),
        QualityLevel(countScale: 0.25, sizeScale: 0.8),
        QualityLevel(countScale: 0.25, sizeScale: 0.8, trailsHalfRes: true),
    ]

    /// "Count 64 %, size 80 %, trails half resolution" (empty at full quality).
    var summary: String {
        var parts: [String] = []
        if countScale < 1 { parts.append("count \(Int((countScale * 100).rounded())) %") }
        if sizeScale < 1 { parts.append("size \(Int((sizeScale * 100).rounded())) %") }
        if trailsHalfRes { parts.append("trails half resolution") }
        return parts.joined(separator: ", ")
    }

    /// The settings this frame renders with.
    func apply(to settings: inout ParticleSettings) {
        if countScale < 1 {
            let minimum = Int(ParameterRegistry.definition(.particleCount).range.lowerBound)
            settings.requestedCount = max(minimum, Int(Float(settings.requestedCount) * countScale))
        }
        settings.size *= sizeScale
        if trailsHalfRes { settings.trailHalfRes = true }
    }
}

/// A change the governor made, for the log.
struct QualityEvent: Equatable, Sendable {
    var time: Date
    var level: Int
    var lowered: Bool
    var reason: String
}

/// Decides, once per stats window (~1 s), whether to step quality down or back up.
///
/// It watches only for missed frames: GPU times can't be trusted for this, because the GPU
/// clocks down as its load drops (in a live test, lowering Count from 2M to 500k left the
/// measured time at ~12–14 ms). So it steps down when frames drop (under 95 % of the target
/// rate) or stutter (a gap over two frame lengths) in two windows running, and steps back up
/// by trying: after `calmNeeded` windows without trouble it raises one step; if frames drop
/// within ten windows of that, the step was too eager, so it goes back down and waits twice
/// as long before trying again (up to two minutes). Pure logic: the render loop feeds it.
struct QualityGovernor: Sendable {
    private(set) var level = 0
    private(set) var events: [QualityEvent] = []
    private var stutterWindows = 0
    private var calmWindows = 0
    private(set) var calmNeeded = QualityGovernor.initialCalm
    /// Windows since the last step up (a step down soon after means it was too eager).
    private var sinceStepUp = Int.max
    /// Windows to wait after any change before judging again (the new level needs to settle).
    private var settle = 0
    static let initialCalm = 10
    static let maxCalm = 120
    static let maxEvents = 12

    var current: QualityLevel { QualityLevel.ladder[level] }

    /// Feeds one window: its frame rate, the target, and its longest frame gap. Returns true
    /// when the level changed.
    mutating func update(fps: Double, targetFPS: Double, frameMaxMs: Double, now: Date = Date()) -> Bool {
        if sinceStepUp != .max { sinceStepUp += 1 }
        if settle > 0 { settle -= 1; return false }
        let dropping = fps < targetFPS * 0.95
        let stutter = frameMaxMs > 2000 / targetFPS
        stutterWindows = stutter ? stutterWindows + 1 : 0

        if dropping || stutterWindows >= 2 {
            calmWindows = 0
            guard level < QualityLevel.ladder.count - 1 else { return false }
            if sinceStepUp <= 10 { calmNeeded = min(calmNeeded * 2, Self.maxCalm) }
            level += 1
            let reason = dropping ? String(format: "%.0f of %.0f fps", fps, targetFPS)
                                  : String(format: "stutter: %.0f ms frames", frameMaxMs)
            log(lowered: true, reason: reason, now: now)
            return true
        }
        calmWindows += 1
        if level > 0, calmWindows >= calmNeeded {
            level -= 1
            sinceStepUp = 0
            log(lowered: false, reason: "\(calmNeeded) s without dropped frames", now: now)
            return true
        }
        return false
    }

    /// Off: back to full quality and a fresh start.
    mutating func reset() {
        if level != 0 { log(lowered: false, reason: "auto quality off", now: Date(), to: 0) }
        stutterWindows = 0
        calmWindows = 0
        calmNeeded = Self.initialCalm
        settle = 0
        sinceStepUp = .max
    }

    private mutating func log(lowered: Bool, reason: String, now: Date, to newLevel: Int? = nil) {
        if let newLevel { level = newLevel }
        stutterWindows = 0
        calmWindows = 0
        settle = 2
        events.append(QualityEvent(time: now, level: level, lowered: lowered, reason: reason))
        if events.count > Self.maxEvents { events.removeFirst(events.count - Self.maxEvents) }
    }
}

/// Appends quality changes to ~/Library/Logs/ParticleVJ/quality.log (off the render thread),
/// so a show's automatic changes can be reviewed afterwards.
final class QualityLog: @unchecked Sendable {
    static let shared = QualityLog()
    private let queue = DispatchQueue(label: "ParticleVJ.qualityLog", qos: .utility)
    let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/ParticleVJ/quality.log")

    func record(_ event: QualityEvent) {
        let url = url
        queue.async {
            let formatter = ISO8601DateFormatter()
            let level = QualityLevel.ladder[event.level].summary
            let line = "\(formatter.string(from: event.time))\t\(event.lowered ? "lowered" : "raised")\t"
                + "level \(event.level)\t\(level.isEmpty ? "full quality" : level)\t\(event.reason)\n"
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(Data(line.utf8))
                try? handle.close()
            } else {
                try? Data(line.utf8).write(to: url)
            }
        }
    }
}
