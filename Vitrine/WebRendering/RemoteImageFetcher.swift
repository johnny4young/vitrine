#if VITRINE_DIRECT_DOWNLOAD
    import Foundation
    import VitrineDomain
    @_spi(DirectDownload) import VitrineRendering

    /// A bounded, SSRF-checked fetch of one remote image.
    ///
    /// Lives in the direct-download app target rather than `VitrineRendering` so the shared
    /// rendering library, the CLI, and the Mac App Store binary stay completely free of
    /// `URLSession` networking.
    nonisolated enum RemoteImageFetcher {
        nonisolated static let maxRemoteImageBytes = BackgroundImageStore.maxImportBytes
        nonisolated private static let remoteImageRequestTimeout: TimeInterval = 20

        /// Loads a remote background image without ever accumulating more than `maxBytes`
        /// in memory.
        nonisolated static func loadBoundedRemoteImage(
            from url: URL,
            maxBytes: Int = maxRemoteImageBytes
        ) async throws -> (Data, URLResponse) {
            try await loadBoundedRemoteImage(
                from: url,
                maxBytes: maxBytes,
                configuration: remoteImageSessionConfiguration())
        }

        /// Chunk loader accepting an explicit session configuration so tests can inject a
        /// local `URLProtocol` without live networking.
        nonisolated static func loadBoundedRemoteImage(
            from url: URL,
            maxBytes: Int,
            configuration: URLSessionConfiguration
        ) async throws -> (Data, URLResponse) {
            var request = URLRequest(url: url)
            request.timeoutInterval = remoteImageRequestTimeout

            let delegate = BoundedRemoteImageSessionDelegate(maxBytes: maxBytes)
            let delegateQueue = OperationQueue()
            delegateQueue.name = "com.johnny4young.vitrine.remote-image"
            delegateQueue.maxConcurrentOperationCount = 1
            delegateQueue.qualityOfService = .utility
            let session = URLSession(
                configuration: configuration,
                delegate: delegate,
                delegateQueue: delegateQueue)
            defer { session.invalidateAndCancel() }
            return try await delegate.load(request, in: session)
        }

        /// Whether a URL is safe to request for a remote background image. Mirrors URL
        /// capture's scheme and private-host policy across initial request, redirects, and
        /// final response.
        nonisolated static func isAllowedRemoteImageDownloadURL(_ url: URL) -> Bool {
            guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                let host = url.host, !host.isEmpty
            else {
                return false
            }
            return !PrivateHostPolicy.isPrivateLocalhost(host: host)
        }

        nonisolated private static func remoteImageSessionConfiguration()
            -> URLSessionConfiguration
        {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            configuration.timeoutIntervalForRequest = remoteImageRequestTimeout
            configuration.timeoutIntervalForResource = remoteImageRequestTimeout
            return configuration
        }
    }

    nonisolated extension BackgroundImageStore {
        /// Downloads a user-supplied image URL directly from that host, validates bytes and
        /// dimensions, and stores it through the same content-addressed container as local files.
        func importImage(
            downloadedFrom url: URL,
            using load: @Sendable (URL) async throws -> (Data, URLResponse) = { url in
                try await RemoteImageFetcher.loadBoundedRemoteImage(from: url)
            }
        ) async throws -> ImageReference {
            guard RemoteImageFetcher.isAllowedRemoteImageDownloadURL(url) else {
                throw ImportError.downloadFailed
            }

            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await load(url)
            } catch is CancellationError {
                throw CancellationError()
            } catch let importError as ImportError {
                try Task.checkCancellation()
                throw importError
            } catch {
                try Task.checkCancellation()
                throw ImportError.downloadFailed
            }

            if !RemoteImageFetcher.isAllowedRemoteImageDownloadURL(response.url ?? url) {
                throw ImportError.downloadFailed
            }
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw ImportError.downloadFailed
            }
            return try await persistImageConcurrently(
                data,
                preferredExtension: sanitizedExtension(for: url, mimeType: response.mimeType))
        }
    }

    /// Owns one bounded remote-image data task, cancelling immediately when incoming chunks
    /// would cross the configured byte cap.
    nonisolated private final class BoundedRemoteImageSessionDelegate: NSObject,
        URLSessionDataDelegate, @unchecked Sendable
    {
        private typealias Output = (Data, URLResponse)

        private struct State {
            var collector: BoundedDataCollector
            var response: URLResponse?
            var continuation: CheckedContinuation<Output, Error>?
            var task: URLSessionDataTask?
            var isFinished = false
        }

        private let lock = NSLock()
        private var state: State

        init(maxBytes: Int) {
            state = State(collector: BoundedDataCollector(limit: maxBytes))
        }

        func load(
            _ request: URLRequest, in session: URLSession
        ) async throws -> (Data, URLResponse) {
            try Task.checkCancellation()
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation {
                    (continuation: CheckedContinuation<Output, Error>) in
                    let task = session.dataTask(with: request)
                    let shouldCancel = withLockedState { state in
                        guard !state.isFinished, !Task.isCancelled else {
                            state.isFinished = true
                            return true
                        }
                        state.continuation = continuation
                        state.task = task
                        return false
                    }

                    guard !shouldCancel else {
                        task.cancel()
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    task.resume()
                }
            } onCancel: {
                self.cancel()
            }
        }

        private func cancel() {
            let completion = withLockedState {
                state -> (
                    CheckedContinuation<Output, Error>?, URLSessionDataTask?
                ) in
                guard !state.isFinished else { return (nil, nil) }
                state.isFinished = true
                defer {
                    state.continuation = nil
                    state.task = nil
                }
                return (state.continuation, state.task)
            }
            completion.1?.cancel()
            completion.0?.resume(throwing: CancellationError())
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
        ) {
            let expectedLength = response.expectedContentLength
            var continuation: CheckedContinuation<Output, Error>?
            let disposition = withLockedState { state -> URLSession.ResponseDisposition in
                guard !state.isFinished else { return .cancel }
                if expectedLength > Int64(state.collector.limit) {
                    state.isFinished = true
                    continuation = state.continuation
                    state.continuation = nil
                    state.task = nil
                    return .cancel
                }
                state.response = response
                return .allow
            }

            completionHandler(disposition)
            if let continuation {
                dataTask.cancel()
                continuation.resume(
                    throwing: BackgroundImageStore.ImportError.tooLarge)
            }
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive data: Data
        ) {
            var continuation: CheckedContinuation<Output, Error>?
            let exceededLimit = withLockedState { state -> Bool in
                guard !state.isFinished else { return false }
                do {
                    try state.collector.append(data)
                    return false
                } catch {
                    state.isFinished = true
                    continuation = state.continuation
                    state.continuation = nil
                    state.task = nil
                    return true
                }
            }

            guard exceededLimit else { return }
            dataTask.cancel()
            continuation?.resume(
                throwing: BackgroundImageStore.ImportError.tooLarge)
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            didCompleteWithError error: Error?
        ) {
            let completion = withLockedState {
                state -> (
                    CheckedContinuation<Output, Error>?, Result<Output, Error>?
                ) in
                guard !state.isFinished else { return (nil, nil) }
                state.isFinished = true
                let continuation = state.continuation
                state.continuation = nil
                state.task = nil

                if let error {
                    return (continuation, .failure(error))
                }
                guard let response = state.response ?? task.response else {
                    return (
                        continuation,
                        .failure(BackgroundImageStore.ImportError.downloadFailed)
                    )
                }
                return (continuation, .success((state.collector.data, response)))
            }
            guard let continuation = completion.0, let result = completion.1 else { return }
            continuation.resume(with: result)
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            guard let redirectedURL = request.url,
                RemoteImageFetcher.isAllowedRemoteImageDownloadURL(redirectedURL)
            else {
                completionHandler(nil)
                return
            }
            completionHandler(request)
        }

        private func withLockedState<Result>(_ body: (inout State) -> Result) -> Result {
            lock.lock()
            defer { lock.unlock() }
            return body(&state)
        }
    }
#endif
