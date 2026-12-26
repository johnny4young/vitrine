import Foundation

/// Owns cancellable waiter resources outside the generic container.
///
/// Keeping actor-isolated teardown on a small non-generic class avoids a Swift 6.3
/// `EarlyPerfInliner` crash on generic actor-isolated destructors while ensuring any
/// dropped waiter still cancels its timeout task and optional progress.
private final class OneShotLoadLifetime {
    var timeoutTask: Task<Void, Never>?
    var progress: Progress?

    isolated deinit {
        cancel()
    }

    func cancel() {
        timeoutTask?.cancel()
        timeoutTask = nil
        progress?.cancel()
        progress = nil
    }
}

/// Shared one-shot, main-actor continuation and timeout state machine used by callback
/// bridges (`ItemProviderLoadWaiter`, `WebLoadWaiter`).
final class OneShotLoadWaiter<Value: Sendable> {
    enum UsageError: Error, Equatable {
        case alreadyWaiting
        case alreadyCompleted
    }

    typealias Completion = @Sendable (Result<Value, Error>) -> Void

    private enum State {
        case idle
        case starting
        case settled(Result<Value, Error>)
        case waiting(CheckedContinuation<Value, Error>)
        case completed
    }

    private var state: State = .idle
    private let lifetime = OneShotLoadLifetime()

    nonisolated deinit {}

    func wait(
        timeout: Duration,
        timeoutError: @escaping @Sendable () -> Error,
        start: (_ completion: @escaping Completion) -> Progress? = { _ in nil }
    ) async throws -> Value {
        switch state {
        case .idle:
            state = .starting
        case .settled(let result):
            state = .completed
            return try result.get()
        case .starting, .waiting:
            throw UsageError.alreadyWaiting
        case .completed:
            throw UsageError.alreadyCompleted
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation {
                (continuation: CheckedContinuation<Value, Error>) in
                switch state {
                case .settled(let result):
                    state = .completed
                    continuation.resume(with: result)
                case .starting:
                    guard !Task.isCancelled else {
                        state = .completed
                        continuation.resume(throwing: CancellationError())
                        return
                    }

                    state = .waiting(continuation)
                    lifetime.timeoutTask = Task { @MainActor [weak self] in
                        do {
                            try await Task.sleep(for: timeout)
                        } catch {
                            return
                        }
                        self?.complete(.failure(timeoutError()))
                    }
                    lifetime.progress = start { [weak self] result in
                        Task { @MainActor [weak self] in
                            self?.complete(result)
                        }
                    }
                case .idle, .waiting, .completed:
                    continuation.resume(throwing: UsageError.alreadyCompleted)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.complete(.failure(CancellationError()))
            }
        }
    }

    func complete(_ result: Result<Value, Error>) {
        lifetime.cancel()

        switch state {
        case .idle, .starting:
            state = .settled(result)
        case .waiting(let continuation):
            state = .completed
            continuation.resume(with: result)
        case .settled, .completed:
            break
        }
    }
}
