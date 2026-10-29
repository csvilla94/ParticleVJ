import Darwin

/// Absolute-deadline frame pacing for the render thread, independent of the window
/// and the display link. Sleeping to a deadline (not a fixed interval) avoids drift.
struct FrameClock {
    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    static func now() -> UInt64 { mach_absolute_time() }

    static func ticks(seconds: Double) -> UInt64 {
        UInt64(seconds * 1e9 * Double(timebase.denom) / Double(timebase.numer))
    }

    static func seconds(ticks: UInt64) -> Double {
        Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1e9
    }

    let startTime: UInt64
    private var nextDeadline: UInt64

    init() {
        startTime = FrameClock.now()
        nextDeadline = startTime
    }

    var elapsed: Double { FrameClock.seconds(ticks: FrameClock.now() - startTime) }

    /// The scheduled time of the current frame, in seconds on the `CACurrentMediaTime`
    /// clock (both are mach host time). Unlike "now", it doesn't carry wake-up jitter.
    var scheduledFrameTime: Double { FrameClock.seconds(ticks: nextDeadline) }

    /// Sleeps until the next frame boundary at `fps`. If we fell more than a frame
    /// behind, re-anchor instead of bursting to catch up.
    mutating func waitForNextFrame(fps: Double) {
        let interval = FrameClock.ticks(seconds: 1.0 / fps)
        nextDeadline &+= interval
        let now = FrameClock.now()
        if nextDeadline <= now {
            if now - nextDeadline > interval { nextDeadline = now }
            return
        }
        mach_wait_until(nextDeadline)
    }
}
