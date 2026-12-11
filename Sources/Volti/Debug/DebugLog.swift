import Foundation

/// In-app ring buffer exposed through the debug remote control. A no-op in release builds.
enum DebugLog {
    static func write(_ message: @autoclosure () -> String) {
        #if VOLTI_REMOTE
        DebugLogBuffer.shared.append(message())
        #endif
    }

    static func recent(_ count: Int) -> [String] {
        #if VOLTI_REMOTE
        DebugLogBuffer.shared.recent(count)
        #else
        []
        #endif
    }
}

#if VOLTI_REMOTE
private final class DebugLogBuffer: @unchecked Sendable {
    static let shared = DebugLogBuffer()
    private static let capacity = 500

    private let lock = NSLock()
    private var lines: [String] = []
    private let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withTime, .withColonSeparatorInTime, .withFractionalSeconds]
        return formatter
    }()

    func append(_ message: String) {
        lock.lock()
        defer { lock.unlock() }
        lines.append("\(formatter.string(from: Date())) \(message)")
        if lines.count > Self.capacity { lines.removeFirst(lines.count - Self.capacity) }
    }

    func recent(_ count: Int) -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return Array(lines.suffix(max(0, count)))
    }
}
#endif
