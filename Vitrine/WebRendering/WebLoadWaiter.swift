import Foundation

/// A one-shot, main-actor state machine for waiting on a WebKit navigation.
///
/// Delegates continuation, cancellation, and timeout management to ``OneShotLoadWaiter``
/// so HTML and URL capture share one verified implementation with drop imports.
final class WebLoadWaiter {
    typealias UsageError = OneShotLoadWaiter<Void>.UsageError

    private let inner = OneShotLoadWaiter<Void>()

    /// Waits once for a delegate result, task cancellation, or the supplied timeout.
    func wait(timeout: Duration) async throws {
        try await inner.wait(timeout: timeout, timeoutError: { WebSnapshotError.timedOut })
    }

    /// Supplies the first navigation outcome. Later delegate callbacks are ignored.
    func complete(_ result: Result<Void, Error>) {
        inner.complete(result)
    }
}
