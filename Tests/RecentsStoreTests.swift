import AppKit
import Foundation
import Observation
import Testing

@testable import Vitrine

/// the recents store, its capped on-disk thumbnail cache, and
/// the thumbnail renderer that backs the visual gallery.
///
/// The cache tests drive a temporary directory and inject a deterministic
/// `renderThumbnail` closure so the count/byte-cap and pruning logic is exercised
/// without invoking the real (AppKit-backed) image renderer. A single separate
/// smoke test does run the real renderer to prove a capture produces decodable PNG
/// bytes.
@MainActor
@Suite("RecentsStore")
struct RecentsStoreTests {
    private func freshDefaults() -> UserDefaults {
        testDefaults()
    }

    /// A fresh, isolated cache directory under the temp dir, removed when the
    /// returned cleanup closure runs.
    private func tempCache(
        maxEntries: Int = RecentsStore.limit,
        maxTotalBytes: Int = 8 * 1024 * 1024
    ) -> (cache: RecentsThumbnailCache, cleanup: () -> Void) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("VitrineRecentsTests-\(UUID().uuidString)", isDirectory: true)
        let cache = RecentsThumbnailCache(
            directory: directory, maxEntries: maxEntries, maxTotalBytes: maxTotalBytes)
        return (cache, { try? FileManager.default.removeItem(at: directory) })
    }

    /// `count` bytes of deterministic, non-empty thumbnail stand-in data.
    private func fakeThumbnail(bytes count: Int) -> Data {
        Data(repeating: 0xAB, count: max(1, count))
    }

    private func capture(
        _ code: String,
        date: Date = Date(),
        isPinned: Bool = false
    ) -> Capture {
        Capture(
            code: code, languageID: "swift", themeID: "one-dark", date: date,
            isPinned: isPinned)
    }

    // MARK: - List behavior

    @Test func capsDedupesNewestFirst() {
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        let store = RecentsStore(
            defaults: freshDefaults(), thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })

        for index in 0..<15 {
            store.add(capture("code \(index)"))
        }
        #expect(store.captures.count == RecentsStore.limit)
        #expect(store.captures.first?.code == "code 14")

        store.add(capture("code 14"))
        #expect(store.captures.count == RecentsStore.limit)
        #expect(store.captures.filter { $0.code == "code 14" }.count == 1)
    }

    @Test func persistsToDefaults() {
        let defaults = freshDefaults()
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        RecentsStore(
            defaults: defaults, thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) }
        )
        .add(capture("hello"))

        let reloaded = RecentsStore(
            defaults: defaults, thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })
        #expect(reloaded.captures.first?.code == "hello")
    }

    @Test func legacyCapturesDecodeAsUnpinned() throws {
        struct LegacyCapture: Encodable {
            let id: UUID
            let code: String
            let languageID: String
            let themeID: String
            let date: Date
        }

        let legacy = LegacyCapture(
            id: UUID(), code: "legacy", languageID: "swift", themeID: "one-dark",
            date: Date(timeIntervalSinceReferenceDate: 42))
        let data = try JSONEncoder().encode(legacy)
        let decoded = try JSONDecoder().decode(Capture.self, from: data)

        #expect(decoded.code == "legacy")
        #expect(!decoded.isPinned)
    }

    @Test func pinningReordersAndPersists() {
        let defaults = freshDefaults()
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        let store = RecentsStore(
            defaults: defaults, thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })
        let older = capture("older", date: Date(timeIntervalSinceReferenceDate: 1))
        let newer = capture("newer", date: Date(timeIntervalSinceReferenceDate: 2))
        store.add(older)
        store.add(newer)

        #expect(store.updatePinned(id: older.id, isPinned: true))
        #expect(store.captures.map(\.id) == [older.id, newer.id])

        let reloaded = RecentsStore(
            defaults: defaults, thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })
        #expect(reloaded.captures.map(\.id) == [older.id, newer.id])
        #expect(reloaded.captures.first?.isPinned == true)
    }

    @Test func recapturingIdenticalCodePreservesItsPin() {
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        let store = RecentsStore(
            defaults: freshDefaults(), thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })
        let original = capture("same", isPinned: true)
        store.add(original)

        let refreshed = capture("same")
        store.add(refreshed)

        #expect(store.captures.count == 1)
        #expect(store.captures.first?.id == refreshed.id)
        #expect(store.captures.first?.isPinned == true)
    }

    @Test func newCaptureEvictsOldestUnpinnedBeforeAPin() {
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        let store = RecentsStore(
            defaults: freshDefaults(), thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })
        let pinned = capture(
            "pinned", date: Date(timeIntervalSinceReferenceDate: 0), isPinned: true)
        store.add(pinned)
        for index in 1..<RecentsStore.limit {
            store.add(
                capture(
                    "regular \(index)",
                    date: Date(timeIntervalSinceReferenceDate: TimeInterval(index))))
        }

        let latest = capture(
            "latest", date: Date(timeIntervalSinceReferenceDate: 100))
        store.add(latest)

        #expect(store.captures.count == RecentsStore.limit)
        #expect(store.captures.contains(where: { $0.id == pinned.id }))
        #expect(store.captures.contains(where: { $0.id == latest.id }))
        #expect(!store.captures.contains(where: { $0.code == "regular 1" }))
    }

    // MARK: - Cache lock-step with the list

    @Test func addCachesThumbnailForEachCapture() {
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        let store = RecentsStore(
            defaults: freshDefaults(), thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })

        let first = capture("let x = 1")
        store.add(first)
        #expect(store.thumbnail(for: first) != nil || cache.url(for: first.id) != nil)
        #expect(cache.count == 1)
    }

    @Test func cacheNeverExceedsCountCap() {
        // Cache count cap defaults to the recents limit, so adding far more
        // captures than the limit must still leave at most `limit` files on disk.
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        let store = RecentsStore(
            defaults: freshDefaults(), thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })

        for index in 0..<(RecentsStore.limit * 3) {
            store.add(capture("snippet \(index)"))
        }
        #expect(store.captures.count == RecentsStore.limit)
        #expect(cache.count <= RecentsStore.limit)
    }

    @Test func clearEmptiesListAndCache() {
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        let store = RecentsStore(
            defaults: freshDefaults(), thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })

        store.add(capture("a"))
        store.add(capture("b"))
        #expect(cache.count > 0)

        store.clear()
        #expect(store.captures.isEmpty)
        #expect(cache.count == 0)
    }

    @Test func clearUnpinnedPreservesFavoritesAndTheirThumbnails() {
        let defaults = freshDefaults()
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        let store = RecentsStore(
            defaults: defaults, thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })
        let pinned = capture("favorite", isPinned: true)
        let firstDisposable = capture("temporary one")
        let secondDisposable = capture("temporary two")
        store.add(pinned)
        store.add(firstDisposable)
        store.add(secondDisposable)

        #expect(store.clearUnpinned() == 2)
        #expect(store.captures.map(\.id) == [pinned.id])
        #expect(cache.url(for: pinned.id) != nil)
        #expect(cache.url(for: firstDisposable.id) == nil)
        #expect(cache.url(for: secondDisposable.id) == nil)
        #expect(store.clearUnpinned() == 0)

        let reloaded = RecentsStore(
            defaults: defaults, thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })
        #expect(reloaded.captures.map(\.id) == [pinned.id])
    }

    @Test func removeDeletesOnlyTheRequestedCaptureAndThumbnail() {
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        let store = RecentsStore(
            defaults: freshDefaults(), thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })
        let kept = capture("keep")
        let removed = capture("remove")
        store.add(kept)
        store.add(removed)

        #expect(store.remove(id: removed.id))
        #expect(store.captures.map(\.id) == [kept.id])
        #expect(cache.url(for: removed.id) == nil)
        #expect(cache.url(for: kept.id) != nil)
        #expect(!store.remove(id: removed.id))
    }

    @Test func restorePrunesOrphanThumbnails() {
        // A relaunch restores the capture list from defaults but the cache lives on
        // disk independently; a thumbnail whose capture is no longer recent must be
        // pruned at init so the cache cannot grow unbounded across launches.
        let defaults = freshDefaults()
        let (cache, cleanup) = tempCache()
        defer { cleanup() }

        let kept = capture("kept")
        let store = RecentsStore(
            defaults: defaults, thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })
        store.add(kept)

        // Write a stray thumbnail for a capture that is not in the list.
        let orphanID = UUID()
        cache.store(fakeThumbnail(bytes: 64), for: orphanID)
        #expect(cache.url(for: orphanID) != nil)

        // Re-create the store from the same defaults + cache: init should prune the
        // orphan but keep the live capture's thumbnail.
        _ = RecentsStore(
            defaults: defaults, thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })
        #expect(cache.url(for: orphanID) == nil)
        #expect(cache.url(for: kept.id) != nil)
    }

    @Test func reAddingIdenticalCodeReplacesItsThumbnailWithoutOrphaning() {
        // Re-adding identical code de-dupes the list entry but mints a *new* capture
        // id, so the previous id's thumbnail becomes an orphan. The store's lock-step
        // pruning must drop that orphan and leave exactly one cached thumbnail — under
        // the new id — for the deduped code.
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        let store = RecentsStore(
            defaults: freshDefaults(), thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })

        let original = capture("let answer = 42")
        store.add(original)
        #expect(cache.url(for: original.id) != nil)

        let readded = capture("let answer = 42")
        store.add(readded)

        // List de-duped to a single entry under the new id.
        #expect(store.captures.count == 1)
        #expect(store.captures.first?.id == readded.id)
        // Cache followed: exactly one thumbnail, the original id pruned as an orphan.
        #expect(cache.count == 1)
        #expect(cache.url(for: original.id) == nil)
        #expect(cache.url(for: readded.id) != nil)
    }

    // MARK: - Cache caps in isolation

    @Test func cacheEvictsOldestPastCountCap() {
        let (cache, cleanup) = tempCache(maxEntries: 3)
        defer { cleanup() }

        var ids: [UUID] = []
        for _ in 0..<5 {
            let id = UUID()
            ids.append(id)
            cache.store(fakeThumbnail(bytes: 128), for: id)
        }

        #expect(cache.count == 3)
        // The three most recent writes survive; the two oldest are evicted.
        #expect(cache.url(for: ids[0]) == nil)
        #expect(cache.url(for: ids[1]) == nil)
        #expect(cache.url(for: ids[4]) != nil)
    }

    @Test func cacheEvictsOldestPastByteCap() {
        // Budget for ~2 thumbnails; a third write must evict back under budget.
        let perThumbnail = 4096
        let (cache, cleanup) = tempCache(maxEntries: 100, maxTotalBytes: perThumbnail * 2 + 1)
        defer { cleanup() }

        var ids: [UUID] = []
        for _ in 0..<4 {
            let id = UUID()
            ids.append(id)
            cache.store(fakeThumbnail(bytes: perThumbnail), for: id)
        }

        #expect(cache.totalBytes <= perThumbnail * 2 + 1)
        #expect(cache.count <= 2)
        // Newest survives, oldest evicted.
        #expect(cache.url(for: ids.last!) != nil)
        #expect(cache.url(for: ids.first!) == nil)
    }

    @Test func pruneKeepsOnlyListedIDs() {
        let (cache, cleanup) = tempCache()
        defer { cleanup() }

        let keepID = UUID()
        let dropID = UUID()
        cache.store(fakeThumbnail(bytes: 64), for: keepID)
        cache.store(fakeThumbnail(bytes: 64), for: dropID)

        #expect(cache.prune(keeping: [keepID]) == RecentsThumbnailCache.Usage(count: 1, bytes: 64))
        #expect(cache.url(for: keepID) != nil)
        #expect(cache.url(for: dropID) == nil)
    }

    @Test func strayNonThumbnailFilesAreIgnoredAndNeverEvicted() {
        // The cache only counts files named by a real capture UUID, so a foreign file
        // in the directory (a non-PNG, or a PNG whose name is not a UUID) must never
        // be counted toward the caps, evicted, or pruned. Otherwise an
        // unrelated file could be silently deleted, or could shadow a real thumbnail.
        let (cache, cleanup) = tempCache(maxEntries: 1)
        defer { cleanup() }

        // Seed two strays directly in the cache directory: a non-PNG and a PNG whose
        // basename is not a UUID.
        try? FileManager.default.createDirectory(
            at: cache.directory, withIntermediateDirectories: true)
        let nonPNG = cache.directory.appendingPathComponent("notes.txt")
        let nonUUIDPNG = cache.directory.appendingPathComponent("logo.png")
        try? Data("hello".utf8).write(to: nonPNG)
        try? fakeThumbnail(bytes: 64).write(to: nonUUIDPNG)

        // A real thumbnail at the count cap (maxEntries == 1) would normally evict any
        // older entry — but the strays are not entries, so the write must not touch
        // them and the count reflects only the one real thumbnail.
        let realID = UUID()
        cache.store(fakeThumbnail(bytes: 64), for: realID)

        #expect(cache.count == 1)
        #expect(cache.url(for: realID) != nil)
        #expect(FileManager.default.fileExists(atPath: nonPNG.path))
        #expect(FileManager.default.fileExists(atPath: nonUUIDPNG.path))

        // Pruning to the empty keep-set drops the real thumbnail but still leaves the
        // foreign files untouched.
        cache.prune(keeping: [])
        #expect(cache.count == 0)
        #expect(cache.url(for: realID) == nil)
        #expect(FileManager.default.fileExists(atPath: nonPNG.path))
        #expect(FileManager.default.fileExists(atPath: nonUUIDPNG.path))
    }

    @Test func storedThumbnailDecodesAsImage() {
        // A real PNG round-trips through the cache as a decodable NSImage.
        let (cache, cleanup) = tempCache()
        defer { cleanup() }

        let swatch = NSImage(size: NSSize(width: 8, height: 8))
        swatch.lockFocus()
        NSColor.systemIndigo.drawSwatch(in: NSRect(x: 0, y: 0, width: 8, height: 8))
        swatch.unlockFocus()
        guard let tiff = swatch.tiffRepresentation,
            let rep = NSBitmapImageRep(data: tiff),
            let png = rep.representation(using: .png, properties: [:])
        else {
            Issue.record("Failed to build a PNG fixture")
            return
        }

        let id = UUID()
        cache.store(png, for: id)
        #expect(cache.image(for: id) != nil)
    }

    // MARK: - Thumbnail generation smoke

    @Test func rendererProducesDecodablePNG() {
        // The default renderer runs the app's own export pipeline; a non-trivial
        // capture should yield decodable PNG bytes. (A render miss is tolerated by
        // the store, but the happy path must produce a real image.)
        let data = RecentsThumbnail.pngData(
            for: Capture(
                code: "func greet() { print(\"hi\") }", languageID: "swift", themeID: "one-dark"))
        let image = data.flatMap(NSImage.init(data:))
        #expect(image != nil)
        if let image {
            #expect(image.size.width > 0)
            #expect(image.size.height > 0)
        }
    }

    @Test func missingRenderLeavesEntryWithoutPreview() {
        // A failed thumbnail render must not drop the capture: the entry survives in
        // the list, it simply has no cached preview.
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        let store = RecentsStore(
            defaults: freshDefaults(), thumbnails: cache, renderThumbnail: { _ in nil })

        let only = capture("no preview")
        store.add(only)
        #expect(store.captures.first?.code == "no preview")
        #expect(store.thumbnail(for: only) == nil)
        #expect(cache.count == 0)
    }

    /// A pin is a promise: when EVERY slot is pinned, a new capture must never evict
    /// a favorite — the list runs one over `limit` instead, the next unpinned capture
    /// is the one that rotates out, and a relaunch preserves the overflow. The old
    /// eviction behavior fell back to sacrificing the oldest pin.
    @Test func fullyPinnedListNeverSacrificesAPin() {
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        let defaults = freshDefaults()
        let store = RecentsStore(
            defaults: defaults, thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })

        // Fill every slot and pin them all.
        let pinned = (0..<RecentsStore.limit).map { capture("pinned \($0)") }
        for entry in pinned { store.add(entry) }
        for entry in pinned { store.updatePinned(id: entry.id, isPinned: true) }

        // A new capture keeps ALL pins; the list runs one over the cap.
        let newcomer = capture("newcomer")
        store.add(newcomer)
        #expect(store.captures.count == RecentsStore.limit + 1)
        #expect(store.captures.filter(\.isPinned).count == RecentsStore.limit)
        #expect(store.captures.contains { $0.id == newcomer.id })
        // The live thumbnails survive too — the cache cap floors at the live set.
        #expect(cache.count == RecentsStore.limit + 1)

        // The NEXT capture rotates out the previous unpinned one, not a pin.
        let second = capture("second newcomer")
        store.add(second)
        #expect(store.captures.count == RecentsStore.limit + 1)
        #expect(store.captures.filter(\.isPinned).count == RecentsStore.limit)
        #expect(!store.captures.contains { $0.id == newcomer.id })
        #expect(store.captures.contains { $0.id == second.id })
        #expect(cache.count == RecentsStore.limit + 1)

        // A relaunch preserves the pinned overflow instead of truncating the newest.
        let reloaded = RecentsStore(
            defaults: defaults, thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })
        #expect(reloaded.captures.count == RecentsStore.limit + 1)
        #expect(reloaded.captures.contains { $0.id == second.id })
        #expect(reloaded.captures.filter(\.isPinned).count == RecentsStore.limit)
    }

    // MARK: - Storage accounting

    private func archiveBytes(_ defaults: UserDefaults) -> Int {
        defaults.data(forKey: "recentCaptures")?.count ?? 0
    }

    @Test func storageCountsTheArchiveAndCachedThumbnails() {
        let defaults = freshDefaults()
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        let store = RecentsStore(
            defaults: defaults, thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })
        #expect(
            store.storage
                == RecentsStorage(
                    captureCount: 0, historyBytes: 0, thumbnailCount: 0, thumbnailBytes: 0))

        let pinned = capture("let pinned = 1")
        for entry in [pinned, capture("let a = 2"), capture("let b = 3")] { store.add(entry) }
        store.updatePinned(id: pinned.id, isPinned: true)

        let storage = store.storage
        #expect(storage.captureCount == 3)
        #expect(storage.thumbnailCount == 3)
        #expect(storage.thumbnailBytes == 3 * 64)
        #expect(storage.thumbnailBytes == cache.totalBytes)
        #expect(storage.historyBytes > 0)
        #expect(storage.historyBytes == archiveBytes(defaults))
        #expect(storage.totalBytes == storage.historyBytes + storage.thumbnailBytes)
    }

    @Test func storageFollowsRemovalAndClearing() throws {
        let defaults = freshDefaults()
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        let store = RecentsStore(
            defaults: defaults, thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 100) })
        let entries = (0..<4).map { capture("entry \($0)") }
        for entry in entries { store.add(entry) }
        store.updatePinned(id: entries[0].id, isPinned: true)

        store.remove(id: entries[1].id)
        #expect(store.storage.captureCount == 3)
        #expect(store.storage.thumbnailCount == 3)
        #expect(store.storage.thumbnailBytes == 300)
        #expect(store.storage.historyBytes == archiveBytes(defaults))

        store.clearUnpinned()
        #expect(store.storage.captureCount == 1)
        #expect(store.storage.thumbnailCount == 1)
        #expect(store.storage.thumbnailBytes == 100)
        #expect(store.storage.historyBytes == archiveBytes(defaults))

        store.clear()
        #expect(
            store.storage
                == RecentsStorage(
                    captureCount: 0, historyBytes: 0, thumbnailCount: 0, thumbnailBytes: 0))
    }

    @Test func storageIsRestoredAndOrphansAreNotCounted() {
        let defaults = freshDefaults()
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        let store = RecentsStore(
            defaults: defaults, thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })
        store.add(capture("kept"))
        cache.store(fakeThumbnail(bytes: 500), for: UUID())

        let reloaded = RecentsStore(
            defaults: defaults, thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })
        #expect(reloaded.storage == store.storage)
        #expect(reloaded.storage.thumbnailCount == 1)
        #expect(reloaded.storage.thumbnailBytes == 64)
    }

    @Test func storageChangesAreObservable() {
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        let store = RecentsStore(
            defaults: freshDefaults(), thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })
        let changed = InvalidationProbe()
        withObservationTracking {
            _ = store.storage
        } onChange: {
            changed.mark()
        }
        store.add(capture("observed"))
        #expect(changed.isMarked)
        #expect(store.storage.thumbnailCount == 1)
    }

    @Test func renderMissStillDropsTheEvictedPreview() {
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        let store = RecentsStore(
            defaults: freshDefaults(), thumbnails: cache,
            renderThumbnail: { [self] capture in
                capture.code == "no preview" ? nil : fakeThumbnail(bytes: 64)
            })
        let oldest = capture("oldest", date: Date(timeIntervalSinceNow: -60))
        store.add(oldest)
        for index in 1..<RecentsStore.limit { store.add(capture("entry \(index)")) }
        #expect(cache.url(for: oldest.id) != nil)

        store.add(capture("no preview"))
        #expect(!store.captures.contains { $0.id == oldest.id })
        #expect(cache.url(for: oldest.id) == nil)
        #expect(store.storage.thumbnailCount == RecentsStore.limit - 1)
        #expect(store.storage.thumbnailBytes == cache.totalBytes)
    }

    @Test func countCapNeverDropsAPinnedPreviewForAnOrphan() {
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        let store = RecentsStore(
            defaults: freshDefaults(), thumbnails: cache,
            renderThumbnail: { [self] _ in fakeThumbnail(bytes: 64) })
        // The pinned preview is the oldest file on disk; pinning never rewrites it.
        let pinned = capture("pinned", date: Date(timeIntervalSinceNow: -120))
        store.add(pinned)
        store.updatePinned(id: pinned.id, isPinned: true)
        for index in 1...RecentsStore.limit {
            store.add(capture("entry \(index)", date: Date(timeIntervalSinceNow: Double(index))))
        }

        #expect(store.captures.count == RecentsStore.limit)
        #expect(cache.url(for: pinned.id) != nil)
        #expect(store.storage.thumbnailCount == store.captures.count)
    }

    @Test func evictionThatFailsStillCountsTheFile() throws {
        let (cache, cleanup) = tempCache()
        defer { cleanup() }
        let older = UUID()
        let newer = UUID()
        cache.store(fakeThumbnail(bytes: 64), for: older)
        cache.store(fakeThumbnail(bytes: 64), for: newer)
        let tight = RecentsThumbnailCache(directory: cache.directory, maxTotalBytes: 100)
        let path = cache.directory.path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: path)
        defer {
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: path)
        }

        let usage = tight.store(nil, for: UUID(), keeping: [older, newer])
        #expect(usage == RecentsThumbnailCache.Usage(count: 2, bytes: 128))
        #expect(usage == tight.usage)
    }
}
