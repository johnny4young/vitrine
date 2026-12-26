import Foundation

/// A one-shot, main-actor bridge for callback-based `NSItemProvider` loads.
///
/// Delegates continuation, cancellation, and timeout management to ``OneShotLoadWaiter``
/// while keeping typed `LoadError` and `UsageError` semantics for drop-import callers.
final class ItemProviderLoadWaiter<Value: Sendable> {
    enum LoadError: Error, Equatable {
        /// The provider did not settle within the editor's bounded drop window.
        case timedOut
    }

    typealias UsageError = OneShotLoadWaiter<Value>.UsageError
    typealias Completion = OneShotLoadWaiter<Value>.Completion

    private let inner = OneShotLoadWaiter<Value>()

    nonisolated deinit {}

    /// Starts one provider request and waits for its callback, cancellation, or timeout.
    func wait(
        timeout: Duration,
        start: (_ completion: @escaping Completion) -> Progress?
    ) async throws -> Value {
        try await inner.wait(timeout: timeout, timeoutError: { LoadError.timedOut }, start: start)
    }

    /// Supplies the first provider outcome. Later callbacks are ignored.
    func complete(_ result: Result<Value, Error>) {
        inner.complete(result)
    }
}
