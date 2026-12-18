import Foundation

public enum RunSchedule {
    static let interval: TimeInterval = 3600

    /// A last run in the future means the clock moved back, so it is due too.
    public static func isDue(lastRunAt: Date?, now: Date) -> Bool {
        guard let lastRunAt else { return true }
        // Whole milliseconds: Double dates an hour apart differ from 3600 by rounding noise.
        let elapsed = KsefTime.millis(now) - KsefTime.millis(lastRunAt)
        return elapsed < 0 || elapsed >= Int64(interval) * 1000
    }

    /// The later of the snapshot's `updatedAt` (any status) and the end of this process's last run.
    public static func lastRunAt(snapshot: URL, lastRunEnd: Date?) -> Date? {
        let written = readSnapshotStatus(snapshot)?.updatedAt
        guard let written, let lastRunEnd else { return written ?? lastRunEnd }
        return max(written, lastRunEnd)
    }
}

/// Set once by the app when a quit is requested; read by the run at invoice and query boundaries.
public final class StopSignal: @unchecked Sendable {
    private let lock = NSLock()
    private var requested = false

    public init() {}

    public func request() { lock.withLock { requested = true } }

    public var isRequested: Bool { lock.withLock { requested } }
}

/// Main actor because the menu reads `isRunning` synchronously.
@MainActor
public final class RunGate {
    public private(set) var isRunning = false
    /// When the running body started; nil when idle.
    public private(set) var startedAt: Date?
    public let stopSignal = StopSignal()

    public init() {}

    /// False when another body is running or a stop was requested; `body` is then not called.
    public func runIfIdle(_ body: () async -> Void) async -> Bool {
        guard !isRunning, !stopSignal.isRequested else { return false }
        isRunning = true
        startedAt = Date()
        defer {
            isRunning = false
            startedAt = nil
        }
        await body()
        return true
    }
}
