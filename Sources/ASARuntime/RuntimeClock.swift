import Foundation
import ASACore

public struct SystemTaskClock: TaskClockPort {
    public init() {}

    public func now() async throws -> TaskInstant {
        TaskInstant(millisecondsSinceUnixEpoch: Int64(Date().timeIntervalSince1970 * 1000))
    }
}

public struct FixedTaskClock: TaskClockPort {
    public var instant: TaskInstant

    public init(_ instant: TaskInstant) {
        self.instant = instant
    }

    public func now() async throws -> TaskInstant {
        instant
    }
}
