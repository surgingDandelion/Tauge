import Foundation

/// Drain both streams even after reaching the byte budget. Keep a prefix and
/// suffix per stream so stderr is still visible after a large stdout burst.
final class CommandCapture: @unchecked Sendable {
    private struct Stream {
        var head = Data()
        var tail = Data()
        var count = 0

        mutating func append(_ bytes: Data, limit: Int) {
            count += bytes.count
            let prefix = bytes.prefix((limit + 1) / 2 - head.count)
            head.append(prefix)
            let rest = bytes.dropFirst(prefix.count)
            guard !rest.isEmpty else { return }
            let keep = limit / 2
            if rest.count >= keep {
                tail = Data(rest.suffix(keep))
            } else {
                tail.removeFirst(max(0, tail.count + rest.count - keep))
                tail.append(rest)
            }
        }

        func result(_ budget: Int) -> Data {
            if count <= budget { return head + tail }
            let start = (budget + 1) / 2
            let end = budget / 2
            if tail.count >= end { return head.prefix(start) + tail.suffix(end) }
            return head.prefix(start) + head.suffix(end - tail.count) + tail
        }
    }

    private let lock = NSLock()
    private let limit: Int
    private var out = Stream()
    private var err = Stream()
    private var status: Int?

    init(limit: Int) { self.limit = min(max(1, limit), Int.max - 1) }

    func append(_ bytes: Data, stderr: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        if stderr { err.append(bytes, limit: limit) }
        else { out.append(bytes, limit: limit) }
    }

    func exited(_ code: Int) {
        lock.lock()
        status = code
        lock.unlock()
    }

    func result(timedOut: Bool) -> SystemSSHResult {
        lock.lock()
        defer { lock.unlock() }
        let reserved = min(err.count, limit / 2)
        let stdout = out.result(limit - reserved)
        let stderr = err.result(limit - stdout.count)
        return SystemSSHResult(stdout: stdout, stderr: stderr,
                               exitCode: status.flatMap(Int32.init(exactly:)) ?? -1,
                               timedOut: timedOut, totalBytes: out.count + err.count)
    }
}
