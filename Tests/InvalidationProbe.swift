import Foundation

/// Records that an observation `onChange` fired, from whichever thread it runs on.
nonisolated final class InvalidationProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    func mark() { lock.withLock { value = true } }
    var isMarked: Bool { lock.withLock { value } }
}
