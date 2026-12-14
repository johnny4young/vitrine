import Foundation
import Testing
import VitrineDomain
import VitrineRendering

@testable import Vitrine

@MainActor
@Suite("Living snapshot sessions")
struct LivingSnapshotSessionTests {
    private actor TestDisk {
        enum Failure: Error { case unavailable }

        var revision: Int
        var text: String
        var isReadable: Bool
        var shouldFailNextRead = false
        var failedAttempts = 0
        var replacementAfterRead: (revision: Int, text: String)?

        init(revision: Int = 1, text: String, isReadable: Bool = true) {
            self.revision = revision
            self.text = text
            self.isReadable = isReadable
        }

        func currentText() -> String { text }

        func update(
            revision: Int? = nil,
            text: String? = nil,
            isReadable: Bool? = nil
        ) {
            if let revision { self.revision = revision }
            if let text { self.text = text }
            if let isReadable { self.isReadable = isReadable }
        }

        func failNextRead() {
            shouldFailNextRead = true
        }

        func replaceAfterNextRead(revision: Int, text: String) {
            replacementAfterRead = (revision, text)
        }

        func failedAttemptCount() -> Int { failedAttempts }

        func fileStamp() -> LivingSnapshotSession.FileStamp {
            LivingSnapshotSession.FileStamp(
                byteCount: revision,
                modificationDate: Date(timeIntervalSince1970: TimeInterval(revision)),
                resourceIdentifier: "revision-\(revision)",
                fileNumber: UInt64(revision),
                volumeNumber: 1)
        }

        func loadedFile(for url: URL) throws -> FileInputLoader.LoadedFile {
            guard isReadable else { throw Failure.unavailable }
            if shouldFailNextRead {
                failedAttempts += 1
                shouldFailNextRead = false
                throw Failure.unavailable
            }
            let loaded = FileInputLoader.LoadedFile(
                text: text,
                language: .swift,
                filename: url.lastPathComponent,
                sourceURL: url)
            if let replacement = replacementAfterRead {
                revision = replacement.revision
                text = replacement.text
                replacementAfterRead = nil
            }
            return loaded
        }
    }

    /// A cancellation-insensitive filesystem double. Production cancellation cannot force a
    /// blocking POSIX read to return, so these continuations prove the generation guard rejects
    /// late bytes or errors even after the owning task has been cancelled.
    private actor ControlledReads {
        private var requestCounts: [URL: Int] = [:]
        private var requestWaiters:
            [URL: [(count: Int, waiter: CheckedContinuation<Void, Never>)]] =
                [:]
        private var loadContinuations:
            [URL: CheckedContinuation<FileInputLoader.LoadedFile, any Error>] = [:]

        func load(_ url: URL) async throws -> FileInputLoader.LoadedFile {
            let count = requestCounts[url, default: 0] + 1
            requestCounts[url] = count
            let waiters = requestWaiters[url] ?? []
            requestWaiters[url] = waiters.filter { $0.count > count }
            for entry in waiters where entry.count <= count {
                entry.waiter.resume()
            }
            return try await withCheckedThrowingContinuation { continuation in
                loadContinuations[url] = continuation
            }
        }

        func waitUntilRequested(_ url: URL, times: Int = 1) async {
            guard requestCounts[url, default: 0] < times else { return }
            await withCheckedContinuation { continuation in
                requestWaiters[url, default: []].append((times, continuation))
            }
        }

        func resume(_ url: URL, text: String) {
            guard let continuation = loadContinuations.removeValue(forKey: url) else {
                Issue.record("No suspended read exists for \(url.lastPathComponent)")
                return
            }
            continuation.resume(
                returning: FileInputLoader.LoadedFile(
                    text: text,
                    language: .swift,
                    filename: url.lastPathComponent,
                    sourceURL: url))
        }

        func fail(_ url: URL) {
            guard let continuation = loadContinuations.removeValue(forKey: url) else {
                Issue.record("No suspended read exists for \(url.lastPathComponent)")
                return
            }
            continuation.resume(throwing: FileInputLoader.LoadError.unreadable)
        }
    }

    /// A real file in its own temporary directory; callers remove that directory.
    private func makeLiveFile(_ text: String, modifiedAt date: Date? = nil) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VitrineLivingSnapshot-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        let source = directory.appendingPathComponent("Live.swift")
        try Data(text.utf8).write(to: source)
        if let date {
            try FileManager.default.setAttributes(
                [.modificationDate: date], ofItemAtPath: source.path)
        }
        return source
    }

    /// Overwrites the file through its existing inode, then stamps a distinct modification date.
    private func saveInPlace(_ text: String, to source: URL, modifiedAt date: Date) throws {
        let handle = try FileHandle(forWritingTo: source)
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: source.path)
    }

    private func settings() -> AppSettings {
        AppSettings(
            defaults: testDefaults())
    }

    nonisolated private func loaded(
        _ text: String, url: URL
    ) -> FileInputLoader.LoadedFile {
        FileInputLoader.LoadedFile(
            text: text,
            language: .swift,
            filename: url.lastPathComponent,
            sourceURL: url)
    }

    nonisolated private func stamp(_ revision: Int) -> LivingSnapshotSession.FileStamp {
        LivingSnapshotSession.FileStamp(
            byteCount: revision,
            modificationDate: Date(timeIntervalSince1970: TimeInterval(revision)),
            resourceIdentifier: "revision-\(revision)",
            fileNumber: UInt64(revision),
            volumeNumber: 1)
    }

    private func wait(_ task: Task<Bool, Never>?) async -> Bool {
        guard let task else { return false }
        return await task.value
    }

    @Test func explicitSessionRetainsAndReleasesAccessWithoutPersistingAPath() async throws {
        let settings = settings()
        let source = URL(fileURLWithPath: "/tmp/Example.swift")
        var starts: [URL] = []
        var stops: [URL] = []
        let session = LivingSnapshotSession(
            settings: settings,
            client: .init(
                startAccess: {
                    starts.append($0)
                    return true
                },
                stopAccess: { stops.append($0) },
                stamp: { _ in stamp(1) },
                load: { _ in loaded("let value = 1", url: source) }),
            pollingInterval: .seconds(3_600))

        settings.documentCode = "let value = 1"
        _ = await wait(session.start(with: loaded("let value = 1", url: source)))

        #expect(session.status == .watching)
        #expect(session.displayName == "Example.swift")
        #expect(starts == [source])

        session.stop()

        #expect(session.status == .inactive)
        #expect(session.displayName.isEmpty)
        #expect(stops == [source])
    }

    @Test func cleanEditorRefreshesAutomatically() async throws {
        let settings = settings()
        let source = URL(fileURLWithPath: "/tmp/Live.swift")
        let disk = TestDisk(text: "let value = 1")
        let session = LivingSnapshotSession(
            settings: settings,
            client: .init(
                startAccess: { _ in false },
                stopAccess: { _ in },
                stamp: { _ in await disk.fileStamp() },
                load: { _ in try await disk.loadedFile(for: source) }),
            pollingInterval: .seconds(3_600))
        defer { session.stop() }
        settings.documentCode = await disk.currentText()
        _ = await wait(session.start(with: loaded(await disk.currentText(), url: source)))

        let generation = settings.documentGeneration
        await disk.update(revision: 2, text: "let value = 2")
        _ = await wait(session.checkForChanges())

        #expect(settings.documentCode == "let value = 2")
        #expect(settings.documentGeneration == generation + 1)
        #expect(session.status == .watching)
    }

    @Test func aRefreshReportsTheGenerationItReplaced() async throws {
        let settings = settings()
        let source = URL(fileURLWithPath: "/tmp/Live.swift")
        let disk = TestDisk(text: "let value = 1")
        let session = LivingSnapshotSession(
            settings: settings,
            client: .init(
                startAccess: { _ in false },
                stopAccess: { _ in },
                stamp: { _ in await disk.fileStamp() },
                load: { _ in try await disk.loadedFile(for: source) }),
            pollingInterval: .seconds(3_600))
        defer { session.stop() }
        var replaced: [Int] = []
        var refreshedTexts: [String?] = []
        session.onRefresh = { [unowned session] in
            replaced.append($0)
            refreshedTexts.append(session.refreshedFile?.text)
        }
        settings.documentCode = await disk.currentText()
        _ = await wait(session.start(with: loaded(await disk.currentText(), url: source)))
        #expect(replaced.isEmpty)

        let generation = settings.documentGeneration
        await disk.update(revision: 2, text: "let value = 2")
        _ = await wait(session.checkForChanges())

        #expect(replaced == [generation])
        #expect(refreshedTexts == ["let value = 2"], "The callback can read the new file")
    }

    @Test func dirtyEditorRequiresAnExplicitReload() async throws {
        let settings = settings()
        let source = URL(fileURLWithPath: "/tmp/Live.swift")
        let disk = TestDisk(text: "let value = 1")
        let session = LivingSnapshotSession(
            settings: settings,
            client: .init(
                startAccess: { _ in false },
                stopAccess: { _ in },
                stamp: { _ in await disk.fileStamp() },
                load: { _ in try await disk.loadedFile(for: source) }),
            pollingInterval: .seconds(3_600))
        defer { session.stop() }
        settings.documentCode = await disk.currentText()
        _ = await wait(session.start(with: loaded(await disk.currentText(), url: source)))

        settings.documentCode = "let localDraft = true"
        await disk.update(revision: 2, text: "let value = 2")
        _ = await wait(session.checkForChanges())

        #expect(settings.documentCode == "let localDraft = true")
        #expect(session.status == .changeAvailable)

        _ = await wait(session.reloadFromDisk())

        #expect(settings.documentCode == "let value = 2")
        #expect(session.status == .watching)
    }

    @Test func reloadRetriesAnAtomicReplacementAfterItsContentRead() async throws {
        let settings = settings()
        let source = URL(fileURLWithPath: "/tmp/Live.swift")
        let disk = TestDisk(text: "one")
        let session = LivingSnapshotSession(
            settings: settings,
            client: .init(
                startAccess: { _ in false },
                stopAccess: { _ in },
                stamp: { _ in await disk.fileStamp() },
                load: { _ in try await disk.loadedFile(for: source) }),
            pollingInterval: .seconds(3_600))
        defer { session.stop() }
        settings.documentCode = "one"
        _ = await wait(session.start(with: loaded("one", url: source)))

        await disk.update(revision: 2, text: "two")
        await disk.replaceAfterNextRead(revision: 3, text: "three")
        #expect(await wait(session.reloadFromDisk()))
        #expect(settings.documentCode == "two")

        #expect(await wait(session.checkForChanges()))
        #expect(settings.documentCode == "three")
        #expect(session.status == .watching)
        #expect(!(await wait(session.checkForChanges())))
    }

    @Test func reloadRacePreservesEditsMadeBeforeTheRetry() async throws {
        let settings = settings()
        let source = URL(fileURLWithPath: "/tmp/Live.swift")
        let disk = TestDisk(text: "one")
        let session = LivingSnapshotSession(
            settings: settings,
            client: .init(
                startAccess: { _ in false },
                stopAccess: { _ in },
                stamp: { _ in await disk.fileStamp() },
                load: { _ in try await disk.loadedFile(for: source) }),
            pollingInterval: .seconds(3_600))
        defer { session.stop() }
        settings.documentCode = "one"
        _ = await wait(session.start(with: loaded("one", url: source)))

        await disk.replaceAfterNextRead(revision: 2, text: "two")
        _ = await wait(session.reloadFromDisk())
        settings.documentCode = "local draft"
        settings.config.highlightedLineRanges = [1...1]
        _ = await wait(session.checkForChanges())

        #expect(settings.documentCode == "local draft")
        #expect(settings.config.highlightedLineRanges == [1...1])
        #expect(session.status == .changeAvailable)
    }

    @Test func keepingLocalEditsDismissesOnlyTheCurrentNotice() async throws {
        let settings = settings()
        let source = URL(fileURLWithPath: "/tmp/Live.swift")
        let disk = TestDisk(text: "one")
        let session = LivingSnapshotSession(
            settings: settings,
            client: .init(
                startAccess: { _ in false },
                stopAccess: { _ in },
                stamp: { _ in await disk.fileStamp() },
                load: { _ in try await disk.loadedFile(for: source) }),
            pollingInterval: .seconds(3_600))
        defer { session.stop() }
        settings.documentCode = await disk.currentText()
        _ = await wait(session.start(with: loaded(await disk.currentText(), url: source)))
        settings.documentCode = "local"

        await disk.update(revision: 2, text: "two")
        _ = await wait(session.checkForChanges())
        session.keepEditing()

        #expect(settings.documentCode == "local")
        #expect(session.status == .watching)

        await disk.update(revision: 3, text: "three")
        _ = await wait(session.checkForChanges())

        #expect(settings.documentCode == "local")
        #expect(session.status == .changeAvailable)
    }

    @Test func transientReadFailureRetriesTheSameFingerprint() async throws {
        let settings = settings()
        let source = URL(fileURLWithPath: "/tmp/Live.swift")
        let disk = TestDisk(text: "one")
        let session = LivingSnapshotSession(
            settings: settings,
            client: .init(
                startAccess: { _ in false },
                stopAccess: { _ in },
                stamp: { _ in await disk.fileStamp() },
                load: { _ in try await disk.loadedFile(for: source) }),
            pollingInterval: .seconds(3_600))
        defer { session.stop() }
        settings.documentCode = "one"
        _ = await wait(session.start(with: loaded("one", url: source)))

        await disk.update(revision: 2, text: "two")
        await disk.failNextRead()
        _ = await wait(session.checkForChanges())
        #expect(session.status == .unavailable)
        #expect(settings.documentCode == "one")

        _ = await wait(session.checkForChanges())
        #expect(await disk.failedAttemptCount() == 1)
        #expect(session.status == .watching)
        #expect(settings.documentCode == "two")
    }

    @Test func startReconcilesAChangeMadeDuringReplacementConfirmation() async throws {
        let settings = settings()
        let source = URL(fileURLWithPath: "/tmp/Live.swift")
        settings.documentCode = "one"
        let session = LivingSnapshotSession(
            settings: settings,
            client: .init(
                startAccess: { _ in false },
                stopAccess: { _ in },
                stamp: { _ in stamp(2) },
                load: { _ in loaded("two", url: source) }),
            pollingInterval: .seconds(3_600))
        defer { session.stop() }

        _ = await wait(session.start(with: loaded("one", url: source)))

        #expect(settings.documentCode == "two")
        #expect(session.status == .watching)
    }

    @Test func unavailableStatusRequiresARealContentReadToRecover() async throws {
        let settings = settings()
        let source = URL(fileURLWithPath: "/tmp/Live.swift")
        let disk = TestDisk(text: "one", isReadable: false)
        let session = LivingSnapshotSession(
            settings: settings,
            client: .init(
                startAccess: { _ in false },
                stopAccess: { _ in },
                stamp: { _ in stamp(1) },
                load: { _ in try await disk.loadedFile(for: source) }),
            pollingInterval: .seconds(3_600))
        defer { session.stop() }
        settings.documentCode = "one"
        _ = await wait(session.start(with: loaded("one", url: source)))

        _ = await wait(session.reloadFromDisk())
        #expect(session.status == .unavailable)

        _ = await wait(session.checkForChanges())
        #expect(session.status == .unavailable)

        await disk.update(isReadable: true)
        _ = await wait(session.checkForChanges())
        #expect(session.status == .watching)
    }

    @Test func unchangedContentDoesNotClobberLocalPresentationState() async throws {
        let settings = settings()
        let source = URL(fileURLWithPath: "/tmp/Live.swift")
        let disk = TestDisk(text: "same")
        let session = LivingSnapshotSession(
            settings: settings,
            client: .init(
                startAccess: { _ in false },
                stopAccess: { _ in },
                stamp: { _ in await disk.fileStamp() },
                load: { _ in loaded("same", url: source) }),
            pollingInterval: .seconds(3_600))
        defer { session.stop() }
        settings.documentCode = "same"
        _ = await wait(session.start(with: loaded("same", url: source)))
        settings.config.highlightedLineRanges = [1...1]

        await disk.update(revision: 2)
        _ = await wait(session.checkForChanges())

        #expect(settings.config.highlightedLineRanges == [1...1])
        #expect(session.status == .watching)
    }

    @Test func changedFileNeverSilentlyDropsRedactions() async throws {
        let settings = settings()
        let source = URL(fileURLWithPath: "/tmp/Live.swift")
        let disk = TestDisk(text: "token = 1")
        let session = LivingSnapshotSession(
            settings: settings,
            client: .init(
                startAccess: { _ in false },
                stopAccess: { _ in },
                stamp: { _ in await disk.fileStamp() },
                load: { _ in try await disk.loadedFile(for: source) }),
            pollingInterval: .seconds(3_600))
        defer { session.stop() }
        settings.documentCode = "token = 1"
        _ = await wait(session.start(with: loaded("token = 1", url: source)))
        settings.config.redactedLineRanges = [1...1]

        await disk.update(revision: 2, text: "token = 2")
        _ = await wait(session.checkForChanges())

        #expect(settings.config.redactedLineRanges == [1...1])
        #expect(settings.documentCode == "token = 1")
        #expect(session.status == .changeAvailable)
    }

    @Test func explicitReloadOfUnchangedContentPreservesContentMarks() async throws {
        let settings = settings()
        let source = URL(fileURLWithPath: "/tmp/Live.swift")
        let session = LivingSnapshotSession(
            settings: settings,
            client: .init(
                startAccess: { _ in false },
                stopAccess: { _ in },
                stamp: { _ in stamp(1) },
                load: { _ in loaded("same", url: source) }),
            pollingInterval: .seconds(3_600))
        defer { session.stop() }
        settings.documentCode = "same"
        _ = await wait(session.start(with: loaded("same", url: source)))
        settings.config.highlightedLineRanges = [1...1]

        #expect(await wait(session.reloadFromDisk()))

        #expect(settings.config.highlightedLineRanges == [1...1])
        #expect(session.status == .watching)
    }

    @Test func aLateReadFromThePreviousFileCannotOverwriteTheNewGeneration() async throws {
        let settings = settings()
        let firstURL = URL(fileURLWithPath: "/tmp/First.swift")
        let secondURL = URL(fileURLWithPath: "/tmp/Second.swift")
        let reads = ControlledReads()
        let session = LivingSnapshotSession(
            settings: settings,
            client: .init(
                startAccess: { _ in false },
                stopAccess: { _ in },
                stamp: { _ in stamp(1) },
                load: { try await reads.load($0) }),
            pollingInterval: .seconds(3_600))
        defer { session.stop() }

        settings.documentCode = "first initial"
        let firstTask = session.start(with: loaded("first initial", url: firstURL))
        await reads.waitUntilRequested(firstURL)

        settings.documentCode = "second initial"
        let secondTask = session.start(with: loaded("second initial", url: secondURL))
        await reads.waitUntilRequested(secondURL)
        await reads.resume(secondURL, text: "second newest")
        #expect(await wait(secondTask))

        await reads.resume(firstURL, text: "first stale")
        #expect(!(await wait(firstTask)))
        #expect(settings.documentCode == "second newest")
        #expect(session.displayName == "Second.swift")
        #expect(session.status == .watching)
    }

    @Test func aPollCannotCancelAnExplicitReload() async throws {
        let settings = settings()
        let source = URL(fileURLWithPath: "/tmp/Live.swift")
        let reads = ControlledReads()
        let session = LivingSnapshotSession(
            settings: settings,
            client: .init(
                startAccess: { _ in false },
                stopAccess: { _ in },
                stamp: { _ in stamp(1) },
                load: { try await reads.load($0) }),
            pollingInterval: .seconds(3_600))
        defer { session.stop() }
        settings.documentCode = "initial"
        let initial = session.start(with: loaded("initial", url: source))
        await reads.waitUntilRequested(source)
        await reads.resume(source, text: "initial")
        _ = await wait(initial)

        settings.documentCode = "local draft"
        let reload = session.reloadFromDisk()
        await reads.waitUntilRequested(source, times: 2)
        let poll = session.checkForChanges()
        await reads.resume(source, text: "disk version")

        #expect(await wait(reload))
        #expect(await wait(poll))
        #expect(settings.documentCode == "disk version")
        #expect(session.status == .watching)
    }

    @Test func stoppingTheSessionRejectsAReadThatFinishesAfterWindowClose() async throws {
        let settings = settings()
        let source = URL(fileURLWithPath: "/tmp/Closing.swift")
        let reads = ControlledReads()
        var stoppedURLs: [URL] = []
        let session = LivingSnapshotSession(
            settings: settings,
            client: .init(
                startAccess: { _ in true },
                stopAccess: { stoppedURLs.append($0) },
                stamp: { _ in stamp(1) },
                load: { try await reads.load($0) }),
            pollingInterval: .seconds(3_600))

        settings.documentCode = "window content"
        let task = session.start(with: loaded("window content", url: source))
        await reads.waitUntilRequested(source)
        session.stop()

        await reads.resume(source, text: "late disk content")
        #expect(!(await wait(task)))
        #expect(settings.documentCode == "window content")
        #expect(session.status == .inactive)
        #expect(session.displayName.isEmpty)
        #expect(stoppedURLs == [source])
    }

    @Test func aNewPickerRequestInvalidatesAnOlderOpeningRead() async throws {
        let settings = settings()
        let firstURL = URL(fileURLWithPath: "/tmp/OldSelection.swift")
        let secondURL = URL(fileURLWithPath: "/tmp/NewSelection.swift")
        let reads = ControlledReads()
        let session = LivingSnapshotSession(
            settings: settings,
            client: .init(
                startAccess: { _ in false },
                stopAccess: { _ in },
                stamp: { _ in stamp(1) },
                load: { try await reads.load($0) }),
            pollingInterval: .seconds(3_600))
        defer { session.stop() }

        let firstTask = Task {
            try await session.loadForOpening(from: firstURL)
        }
        await reads.waitUntilRequested(firstURL)
        let secondTask = Task {
            try await session.loadForOpening(from: secondURL)
        }
        await reads.waitUntilRequested(secondURL)

        await reads.resume(secondURL, text: "new selection")
        let secondLoaded = try await secondTask.value
        #expect(secondLoaded.text == "new selection")

        await reads.resume(firstURL, text: "stale selection")
        await #expect(throws: CancellationError.self) {
            try await firstTask.value
        }
    }

    @Test(arguments: [false, true])
    func invalidatedOpeningReadDiscardsItsLateFailure(opensAnotherFile: Bool) async throws {
        let settings = settings()
        let firstURL = URL(fileURLWithPath: "/tmp/OldSelection.swift")
        let secondURL = URL(fileURLWithPath: "/tmp/NewSelection.swift")
        let reads = ControlledReads()
        let session = LivingSnapshotSession(
            settings: settings,
            client: .init(
                startAccess: { _ in false },
                stopAccess: { _ in },
                stamp: { _ in stamp(1) },
                load: { try await reads.load($0) }),
            pollingInterval: .seconds(3_600))
        defer { session.stop() }

        let firstTask = Task {
            try await session.loadForOpening(from: firstURL)
        }
        await reads.waitUntilRequested(firstURL)
        if opensAnotherFile {
            let secondTask = Task {
                try await session.loadForOpening(from: secondURL)
            }
            await reads.waitUntilRequested(secondURL)
            await reads.resume(secondURL, text: "new selection")
            #expect(try await secondTask.value.text == "new selection")
        } else {
            session.stop()
        }

        await reads.fail(firstURL)
        await #expect(throws: CancellationError.self) {
            try await firstTask.value
        }
    }

    @Test func cancelledOpeningRequestDiscardsItsCurrentFailure() async throws {
        let source = URL(fileURLWithPath: "/tmp/Cancelled.swift")
        let reads = ControlledReads()
        let session = LivingSnapshotSession(
            settings: settings(),
            client: .init(
                startAccess: { _ in false },
                stopAccess: { _ in },
                stamp: { _ in stamp(1) },
                load: { try await reads.load($0) }),
            pollingInterval: .seconds(3_600))
        defer { session.stop() }

        let task = Task {
            try await session.loadForOpening(from: source)
        }
        await reads.waitUntilRequested(source)
        task.cancel()
        await reads.fail(source)

        await #expect(throws: CancellationError.self) {
            try await task.value
        }
    }

    @Test func currentOpeningReadPreservesItsFailure() async throws {
        let source = URL(fileURLWithPath: "/tmp/Unavailable.swift")
        let reads = ControlledReads()
        let session = LivingSnapshotSession(
            settings: settings(),
            client: .init(
                startAccess: { _ in false },
                stopAccess: { _ in },
                stamp: { _ in stamp(1) },
                load: { try await reads.load($0) }),
            pollingInterval: .seconds(3_600))
        defer { session.stop() }

        let task = Task {
            try await session.loadForOpening(from: source)
        }
        await reads.waitUntilRequested(source)
        await reads.fail(source)

        await #expect(throws: FileInputLoader.LoadError.unreadable) {
            try await task.value
        }
    }

    @Test func sameSizeAtomicReplacementIsDetectedEndToEnd() async throws {
        let source = try makeLiveFile("one")
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }

        let settings = settings()
        let initial = try FileInputLoader.load(from: source)
        settings.documentCode = initial.text
        let session = LivingSnapshotSession(
            settings: settings,
            pollingInterval: .seconds(3_600))
        defer { session.stop() }
        _ = await wait(session.start(with: initial))

        // Atomic writes replace the original inode. The text deliberately keeps the
        // same byte count so resource identity, not file size, proves the change.
        try Data("two".utf8).write(to: source, options: .atomic)
        _ = await wait(session.checkForChanges())

        #expect(settings.documentCode == "two")
        #expect(session.status == .watching)
    }

    @Test func fileStampRefreshesMetadataAfterAnInPlaceSave() throws {
        let source = try makeLiveFile("one", modifiedAt: Date(timeIntervalSince1970: 1_000))
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }
        let initial = try LivingSnapshotSession.FileStamp.read(from: source)

        let updatedDate = Date(timeIntervalSince1970: 2_000)
        try saveInPlace("two", to: source, modifiedAt: updatedDate)
        let updated = try LivingSnapshotSession.FileStamp.read(from: source)

        #expect(updated.fileNumber == initial.fileNumber)
        #expect(updated.byteCount == initial.byteCount)
        #expect(updated.modificationDate == updatedDate)
        #expect(updated != initial)
    }

    @Test func sameSizeInPlaceSaveIsDetectedEndToEnd() async throws {
        let source = try makeLiveFile("one", modifiedAt: Date(timeIntervalSince1970: 1_000))
        defer { try? FileManager.default.removeItem(at: source.deletingLastPathComponent()) }

        let settings = settings()
        let initial = try FileInputLoader.load(from: source)
        settings.documentCode = initial.text
        let session = LivingSnapshotSession(
            settings: settings,
            pollingInterval: .seconds(3_600))
        defer { session.stop() }
        _ = await wait(session.start(with: initial))

        // Keep the original inode and byte count: only fresh modification metadata
        // distinguishes this save from the version already loaded into the editor.
        try saveInPlace("two", to: source, modifiedAt: Date(timeIntervalSince1970: 2_000))
        #expect(await wait(session.checkForChanges()))

        #expect(settings.documentCode == "two")
        #expect(session.status == .watching)
        #expect(!(await wait(session.checkForChanges())))
    }
}
