import AppKit
import Foundation
import OSLog
import Observation
import VitrineDomain
import VitrineRendering

/// Persists the last `limit` captures and their preview thumbnails: pinned first,
/// newest-first within each group, capped, and de-duplicated
/// by code. `UserDefaults` is injectable so it can be unit-tested.
///
/// ## Visual recents
///
/// Beyond the text list, the store keeps a small rendered PNG thumbnail for each
/// capture so the gallery can show users what a snapshot looked like — people
/// recognize an image far faster than a truncated first line of code. Thumbnails
/// are generated locally with the same renderer the app exports with, cached in a
/// private app-container directory with capped storage, and **never uploaded or
/// shared** — they are a local recognition aid only. The cache is kept in lock-step
/// with the capture list: adding a capture renders and stores its thumbnail and
/// prunes any orphans, and clearing recents clears the cache.
@Observable
final class RecentsStore {
    /// The shared store, constructed by the composition root (``AppEnvironment``) and
    /// reached here as a thin forwarder so existing call sites are unchanged.
    static var shared: RecentsStore { AppEnvironment.shared.recents }
    static let limit = 10

    private(set) var captures: [Capture]

    private let defaults: UserDefaults
    private let key = "recentCaptures"
    private static let enabledKey = "captureHistoryEnabled"
    private static let privacyVersionKey = "captureHistoryPrivacyVersion"
    private var retentionGeneration = 0

    /// Disabling history does not delete existing records or cached previews.
    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            retentionGeneration += 1
        }
    }
    private(set) var needsRecovery = false
    private(set) var hasLegacyHistory = false

    enum RetentionResult: Equatable { case saved, omitted, requiresConsent }
    typealias ConsentResolver = (CaptureRetentionPolicy.Decision) -> CaptureRetentionPolicy.Consent

    /// The local thumbnail cache backing the visual gallery.
    let thumbnails: RecentsThumbnailCache

    /// Bytes of the persisted capture archive, refreshed whenever it is written.
    private var historyBytes = 0
    /// Cached thumbnail files, refreshed from the cache's own scans after each change.
    private var thumbnailUsage = RecentsThumbnailCache.Usage(count: 0, bytes: 0)

    /// What Recents keeps on this Mac, built from values each mutation already
    /// refreshes, so views can read it on every pass without touching the disk.
    var storage: RecentsStorage {
        RecentsStorage(
            captureCount: captures.count, historyBytes: historyBytes,
            thumbnailCount: thumbnailUsage.count, thumbnailBytes: thumbnailUsage.bytes)
    }

    /// In-memory cache of decoded thumbnails, keyed by capture id. The
    /// gallery reads `thumbnail(for:)` straight from its `body`, which SwiftUI re-evaluates
    /// on every capture change *and* on window resize (the adaptive grid reflows); without
    /// this, each pass re-read and re-decoded up to `limit` PNGs from disk on the main
    /// actor. `@ObservationIgnored` keeps it a pure cache — populating it during `body`
    /// never triggers observation. Kept in lock-step with `captures` (pruned on `add`,
    /// emptied on `clear`).
    @ObservationIgnored private var decodedThumbnails: [UUID: NSImage] = [:]

    /// The capture's theme, resolved through the app's theme store.
    func theme(for capture: Capture) -> Theme { capture.theme(resolvedBy: themeLookup) }

    /// The capture's content over `base`, with its theme resolved.
    func document(for capture: Capture, over base: SnapshotConfig) -> SnapshotConfig {
        capture.applying(to: base, themes: themeLookup)
    }

    /// Renders a capture to thumbnail PNG bytes. Injectable so unit tests can drive
    /// the caching/pruning logic deterministically without invoking the real
    /// (main-actor, AppKit-backed) image renderer; the default reuses the app's
    /// export pipeline so a thumbnail looks exactly like the snapshot it previews.
    private let renderThumbnail: @MainActor (Capture) -> Data?

    /// Resolves capture theme ids, including custom themes, for every reader of history.
    let themeLookup: ThemeLookup

    init(
        defaults: UserDefaults = .standard,
        thumbnails: RecentsThumbnailCache = .container,
        themeLookup: @escaping ThemeLookup = Theme.theme(withID:),
        renderThumbnail: (@MainActor (Capture) -> Data?)? = nil
    ) {
        self.defaults = defaults
        self.thumbnails = thumbnails
        self.themeLookup = themeLookup
        self.renderThumbnail =
            renderThumbnail ?? { RecentsThumbnail.pngData(for: $0, themes: themeLookup) }
        if let preference = defaults.object(forKey: Self.enabledKey) {
            isEnabled = preference as? Bool ?? false
        } else {
            isEnabled = true
        }
        if let data = defaults.data(forKey: key) {
            let archive = HistoryArchiveRecovery.decode(data)
            captures = Self.ordered(archive.captures)
            needsRecovery = archive.needsRecovery
            // A damaged archive keeps its original bytes on disk until recovery.
            historyBytes = Self.archiveBytes(
                data, isEmpty: archive.captures.isEmpty && !needsRecovery)
            hasLegacyHistory =
                defaults.integer(forKey: Self.privacyVersionKey) < 1
                && (archive.needsRecovery || !archive.captures.isEmpty)
            // Retain pins and at least one unpinned capture, matching insertion.
            while captures.count > Self.limit {
                let unpinned = captures.indices.filter { !captures[$0].isPinned }
                guard unpinned.count > 1, let oldest = unpinned.last else { break }
                captures.remove(at: oldest)
            }
        } else {
            captures = []
            // A value of the wrong storage type is damage too, not an empty history.
            let damaged = defaults.object(forKey: key)
            needsRecovery = damaged != nil
            hasLegacyHistory = needsRecovery
            // Approximates the stored size of a wrong-typed value kept until purge.
            historyBytes =
                damaged.flatMap {
                    try? PropertyListSerialization.data(
                        fromPropertyList: $0, format: .binary, options: 0)
                }?.count ?? 0
        }
        // A relaunch restores the capture list from defaults but the cache lives on
        // disk independently; drop any thumbnail whose capture is no longer recent
        // so the cache cannot grow unbounded across launches.
        if needsRecovery {
            thumbnailUsage = thumbnails.usage
        } else {
            thumbnailUsage = thumbnails.prune(keeping: Set(captures.map(\.id)))
        }
    }

    /// Records only the approved text. No record, thumbnail or pending-original file
    /// is created before the synchronous, per-capture consent decision completes.
    @discardableResult
    func record(_ config: SnapshotConfig, consent: ConsentResolver? = nil) -> RetentionResult {
        retain(config, consent: consent) { text in
            Capture(code: text, languageID: config.language.rawValue, themeID: config.theme.id)
        }
    }

    @discardableResult
    func add(_ capture: Capture, consent: ConsentResolver? = nil) -> RetentionResult {
        let config = SnapshotConfig(code: capture.code, language: capture.language)
        return retain(config, consent: consent) { text in
            var retained = capture
            retained.code = text
            return retained
        }
    }

    private func retain(
        _ config: SnapshotConfig, consent: ConsentResolver?, makeCapture: (String) -> Capture
    ) -> RetentionResult {
        retentionGeneration += 1
        let generation = retentionGeneration
        guard isEnabled, !needsRecovery else { return .omitted }
        let text: String
        switch CaptureRetentionPolicy.decide(config) {
        case .omit: return .omitted
        case .safe(let safe): text = safe
        case .requiresConsent(let original, let sanitized):
            guard let consent else { return .requiresConsent }
            switch consent(.requiresConsent(original: original, sanitized: sanitized)) {
            case .doNotSave: return .omitted
            case .saveSanitized: text = sanitized
            case .keepOriginal: text = original
            }
        }
        // Consent may run a modal UI. Disabling/clearing history or another capture
        // during that interaction invalidates the older request rather than reviving it.
        guard generation == retentionGeneration, isEnabled, !needsRecovery else { return .omitted }
        insert(makeCapture(text))
        return .saved
    }

    /// Explicitly replaces a damaged archive with its valid entries. Until this
    /// decision, all mutations except a complete purge leave original bytes intact.
    func recoverAvailableCaptures() {
        guard needsRecovery, !captures.isEmpty else { return }
        needsRecovery = false
        persist()
        pruneThumbnails()
    }

    func acknowledgeLegacyHistory() {
        hasLegacyHistory = false
        defaults.set(1, forKey: Self.privacyVersionKey)
    }

    /// Inserts `capture`, removing any existing entry with identical code, orders
    /// pins first, caps the list at `limit`, renders its thumbnail into the cache,
    /// and prunes thumbnails for any capture that fell off the list.
    private func insert(_ capture: Capture) {
        var capture = capture
        if captures.first(where: { $0.code == capture.code })?.isPinned == true {
            capture.isPinned = true
        }
        captures.removeAll { $0.code == capture.code }
        // Insert at the FRONT: the array's own order is then always newest-added
        // first, which is what `ordered` falls back to when dates tie — an appended
        // newcomer with a tied date would lose the tie to older entries.
        captures.insert(capture, at: 0)
        captures = Self.ordered(captures)
        while captures.count > Self.limit {
            // Evict the oldest UNPINNED capture (never the one just added). A pin is a
            // promise — "Pinned captures stay in Recents" — so when every other slot is
            // pinned there is no candidate and the list legitimately runs one over
            // `limit` instead of silently sacrificing a favorite.
            guard
                let evictionIndex = captures.indices.reversed().first(where: {
                    captures[$0].id != capture.id && !captures[$0].isPinned
                })
            else { break }
            captures.remove(at: evictionIndex)
        }
        persist()
        // The thumbnail is rendered synchronously so the gallery shows it the moment a
        // capture lands (the UX and test contract). It is small (320×200 @ 1×), and the
        // path avoids a redundant full-bitmap color copy.
        // `store(…keeping:)` reconciles the cache (caps + orphan drop) in a single
        // directory scan rather than the store-then-prune double scan.
        let keep = Set(captures.map(\.id))
        cacheThumbnail(for: capture, keeping: keep)
        // Keep the in-memory cache bounded to the live captures.
        decodedThumbnails = decodedThumbnails.filter { keep.contains($0.key) }
    }

    func clear() {
        retentionGeneration += 1
        needsRecovery = false
        acknowledgeLegacyHistory()
        captures.removeAll()
        decodedThumbnails.removeAll()
        persist()
        pruneThumbnails()
    }

    /// Removes every unpinned capture while preserving favorites and their cached
    /// previews. Returns the number removed so callers can distinguish a no-op
    /// without comparing store snapshots.
    @discardableResult
    func clearUnpinned() -> Int {
        guard !needsRecovery else { return 0 }
        retentionGeneration += 1
        let originalCount = captures.count
        captures.removeAll { !$0.isPinned }
        let removedCount = originalCount - captures.count
        guard removedCount > 0 else { return 0 }

        let keep = Set(captures.map(\.id))
        decodedThumbnails = decodedThumbnails.filter { keep.contains($0.key) }
        persist()
        pruneThumbnails()
        return removedCount
    }

    /// Removes one recent capture and its cached thumbnail. Returns `false` for an
    /// unknown id so repeated or stale UI actions are harmless and do not rewrite
    /// the persisted list unnecessarily.
    @discardableResult
    func remove(id: Capture.ID) -> Bool {
        guard !needsRecovery else { return false }
        retentionGeneration += 1
        guard captures.contains(where: { $0.id == id }) else { return false }
        captures.removeAll { $0.id == id }
        decodedThumbnails[id] = nil
        persist()
        pruneThumbnails()
        return true
    }

    /// Pins or unpins one capture, reordering the persisted history immediately.
    /// Unknown ids are harmless so stale menus cannot mutate another capture.
    @discardableResult
    func updatePinned(id: Capture.ID, isPinned: Bool) -> Bool {
        guard !needsRecovery else { return false }
        guard let index = captures.firstIndex(where: { $0.id == id }) else { return false }
        guard captures[index].isPinned != isPinned else { return true }
        captures[index].isPinned = isPinned
        captures = Self.ordered(captures)
        persist()
        return true
    }

    /// The cached preview thumbnail for a capture, or `nil` when none is cached yet
    /// (e.g. a capture restored from an older build that predates ). Callers
    /// fall back to a placeholder so the gallery still lists the entry.
    func thumbnail(for capture: Capture) -> NSImage? {
        if let cached = decodedThumbnails[capture.id] { return cached }
        guard let image = thumbnails.image(for: capture.id) else { return nil }
        decodedThumbnails[capture.id] = image
        return image
    }

    /// Renders `capture` to a thumbnail and stores it, tolerating a render miss: a
    /// failed thumbnail just leaves the entry without a preview rather than dropping
    /// the capture. A miss still prunes the preview of a capture that fell off the list.
    /// Never logs the code itself.
    private func cacheThumbnail(for capture: Capture, keeping keep: Set<UUID>) {
        let data = renderThumbnail(capture)
        if data == nil { Log.render.error("Recents thumbnail render produced no image") }
        thumbnailUsage = thumbnails.store(data, for: capture.id, keeping: keep)
    }

    /// Drops previews of captures no longer listed and records what the cache holds.
    private func pruneThumbnails() {
        thumbnailUsage = thumbnails.prune(keeping: Set(captures.map(\.id)))
    }

    private func persist() {
        guard !needsRecovery else { return }
        if let data = try? JSONEncoder().encode(captures) {
            defaults.set(data, forKey: key)
            historyBytes = Self.archiveBytes(data, isEmpty: captures.isEmpty)
            if !hasLegacyHistory { defaults.set(1, forKey: Self.privacyVersionKey) }
        }
    }

    /// An empty list is stored as `[]`; it counts as nothing kept.
    private static func archiveBytes(_ data: Data, isEmpty: Bool) -> Int {
        isEmpty ? 0 : data.count
    }

    /// Pinned captures lead the list; each group remains newest-first. Ties on the
    /// date fall back to the array's own order — a STABLE sort — not a UUID
    /// comparison: captures added in the same instant carry equal dates (a coarse
    /// clock tick on the CI runner grouped the demo seed's three), and a random-UUID
    /// tie-break ordered them differently from run to run. `add` inserts at the
    /// front, so the array is always newest-added first and stability preserves
    /// insertion recency; stability also makes this idempotent, which matters because
    /// `add`/`updatePinned` re-run it over an already-ordered array.
    private static func ordered(_ captures: [Capture]) -> [Capture] {
        captures.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.isPinned != rhs.element.isPinned { return lhs.element.isPinned }
                if lhs.element.date != rhs.element.date {
                    return lhs.element.date > rhs.element.date
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }
}

// MARK: - Thumbnail rendering

/// Renders a `Capture` to a small preview PNG using the app's own export pipeline,
/// so a gallery thumbnail is a faithful (if tiny) version of the real snapshot.
///
/// The render runs entirely on-device through `ExportManager`/`SnapshotCanvas`; it
/// pins a fixed logical size so every thumbnail has predictable, bounded
/// dimensions (and therefore a bounded byte size). No network, screen recording,
/// or accessibility permission is involved, and nothing leaves the machine.
enum RecentsThumbnail {
    /// The logical size every thumbnail is rendered at. Small enough to keep the
    /// cache tiny, large enough to recognize the theme, language, and code shape.
    static let size = CGSize(width: 320, height: 200)

    /// PNG bytes for `capture`'s preview, or `nil` if the render fails.
    static func pngData(
        for capture: Capture, themes: ThemeLookup = Theme.theme(withID:)
    ) -> Data? {
        let config = capture.applying(to: SnapshotConfig(), themes: themes)
        // Thumbnails are recognition aids, not exports: render at 1× into the fixed
        // frame so the cached file stays small and uniform.
        guard
            let cgImage = ExportManager.renderCGImage(
                config, scale: 1, fixedSize: size, budget: .preview)
        else {
            return nil
        }
        return ExportManager.pngData(from: cgImage)
    }
}

// MARK: - Thumbnail cache

/// Stores capture preview thumbnails inside the app container with capped storage.
///
/// Vitrine never uploads a thumbnail and never asks for a broad file entitlement:
/// thumbnails are PNGs the app renders itself and writes into a private directory
/// under Application Support, named by the capture's UUID. The cache is bounded two
/// ways so it can never grow without limit:
///
/// - **Count cap** — at most `maxEntries` files are kept; the oldest files (by
///   modification date) are evicted first.
/// - **Byte cap** — the total on-disk size is kept under `maxTotalBytes`, again
///   evicting oldest-first.
///
/// `prune(keeping:)` additionally drops any file whose capture is no longer in the
/// recents list, so the cache tracks the (already capped) capture history. The base
/// directory is injectable so the store/eviction behavior is unit-testable without
/// touching the real container.
struct RecentsThumbnailCache {
    /// The directory holding the cached thumbnail PNGs. Created on demand.
    let directory: URL

    /// The maximum number of thumbnails kept on disk. Defaults to the recents
    /// `limit` so the cache and the capture list stay the same size.
    let maxEntries: Int

    /// The maximum total bytes the cache may occupy on disk. A small budget, since
    /// each thumbnail is a tiny fixed-size PNG.
    let maxTotalBytes: Int

    init(
        directory: URL,
        maxEntries: Int = RecentsStore.limit,
        maxTotalBytes: Int = 8 * 1024 * 1024
    ) {
        self.directory = directory
        self.maxEntries = maxEntries
        self.maxTotalBytes = maxTotalBytes
    }

    /// The cache rooted at the app's Application Support container — the path used
    /// in the running app. Falls back to a temporary directory if Application
    /// Support is somehow unavailable, so the cache is always usable.
    static var container: RecentsThumbnailCache {
        let base =
            (try? FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask,
                appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return RecentsThumbnailCache(
            directory: base.appendingPathComponent("Recents/Thumbnails", isDirectory: true))
    }

    /// Writes thumbnail `data` for `id`, then enforces the count and byte caps. A
    /// write failure is non-fatal — the capture simply has no cached preview.
    func store(_ data: Data, for id: UUID) {
        guard write(data, for: id) else { return }
        enforceCaps()
    }

    /// Writes thumbnail `data` for `id`, then reconciles the cache (orphan drop + caps)
    /// against the live capture ids in a **single** directory scan, for the hot `add`
    /// path that would otherwise scan twice — store-then-prune. A missing render or a
    /// failed write still reconciles, so a capture that fell off the list never leaves
    /// its preview behind. Returns what the cache holds afterwards.
    @discardableResult
    func store(_ data: Data?, for id: UUID, keeping keep: Set<UUID>) -> Usage {
        if let data { write(data, for: id) }
        return reconcile(keeping: keep)
    }

    /// Writes thumbnail bytes for `id`, creating the directory. Returns whether the write
    /// succeeded; a failure is non-fatal (the entry just renders without a preview).
    @discardableResult
    private func write(_ data: Data, for id: UUID) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL(for: id), options: .atomic)
            return true
        } catch {
            Log.render.error("Recents thumbnail write failed; entry will have no preview")
            return false
        }
    }

    /// Resolves the on-disk URL for `id`'s thumbnail, or `nil` when none is cached.
    func url(for id: UUID) -> URL? {
        let candidate = fileURL(for: id)
        guard FileManager.default.fileExists(atPath: candidate.path) else { return nil }
        return candidate
    }

    /// Loads `id`'s cached thumbnail as an image, or `nil` if absent/undecodable.
    /// `NSImage(contentsOf:)` already yields `nil` for a missing file, so no separate
    /// `fileExists` stat is needed.
    func image(for id: UUID) -> NSImage? {
        NSImage(contentsOf: fileURL(for: id))
    }

    /// How many thumbnails the cache holds and the bytes they occupy on disk.
    struct Usage: Equatable {
        var count: Int
        var bytes: Int
    }

    /// What the cache holds now, from one directory scan.
    var usage: Usage { Usage(cachedFiles()) }

    /// Number of thumbnails currently cached. Exposed for tests and diagnostics.
    var count: Int { usage.count }

    /// Total bytes the cache currently occupies on disk. Exposed for tests.
    var totalBytes: Int { usage.bytes }

    /// Removes every cached thumbnail whose id is **not** in `keep`, so the cache
    /// follows the capture list as entries fall off the end. Returns what remains.
    @discardableResult
    func prune(keeping keep: Set<UUID>) -> Usage {
        Usage(dropOrphans(cachedFiles(), keeping: keep))
    }

    /// Deletes every cached thumbnail.
    func clear() { prune(keeping: []) }

    // MARK: - Internals

    private func fileURL(for id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).png", isDirectory: false)
    }

    /// A cached thumbnail file with the metadata eviction needs.
    fileprivate struct CachedFile {
        let url: URL
        let id: UUID
        let size: Int
        let modified: Date
    }

    /// Enumerates the cache directory's thumbnail files, newest first. A missing
    /// directory (nothing cached yet) yields an empty list rather than throwing.
    private func cachedFiles() -> [CachedFile] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard
            let urls = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles])
        else { return [] }
        return
            urls
            .filter { $0.pathExtension == "png" }
            .compactMap { url -> CachedFile? in
                // Only count files whose name is a real capture UUID, so a stray
                // file can never be mistaken for a thumbnail.
                guard let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent)
                else { return nil }
                let values = try? url.resourceValues(forKeys: Set(keys))
                return CachedFile(
                    url: url,
                    id: id,
                    size: values?.fileSize ?? 0,
                    modified: values?.contentModificationDate ?? .distantPast)
            }
            .sorted { $0.modified > $1.modified }
    }

    /// Evicts oldest-first until the cache is within both the count and byte caps.
    private func enforceCaps() {
        _ = evictToCaps(cachedFiles())
    }

    /// Drops thumbnails whose id is not in `keep`, then enforces the caps — all from a
    /// single directory scan, so the hot `add` path reconciles in one pass. Orphans go
    /// first so the count cap never evicts a live (pinned) preview in their place.
    private func reconcile(keeping keep: Set<UUID>) -> Usage {
        // The count cap floors at the live capture set: with every slot pinned the
        // store legitimately runs past `limit`, and a fixed cap would evict a live
        // (pinned) capture's thumbnail by age.
        Usage(
            evictToCaps(
                dropOrphans(cachedFiles(), keeping: keep),
                countCap: max(maxEntries, keep.count)))
    }

    /// Deletes each file whose id is not in `keep` and returns what remains on disk.
    private func dropOrphans(_ files: [CachedFile], keeping keep: Set<UUID>) -> [CachedFile] {
        files.filter { keep.contains($0.id) || !delete($0) }
    }

    /// Deletes `file`; `false` when it is still on disk, so it keeps counting.
    private func delete(_ file: CachedFile) -> Bool {
        (try? FileManager.default.removeItem(at: file.url)) != nil
            || !FileManager.default.fileExists(atPath: file.url.path)
    }

    /// Evicts oldest-first from `files` (newest first) until within both the count and
    /// byte caps, and returns what remains on disk. Shared by `enforceCaps` and
    /// `reconcile` so the eviction policy lives in one place.
    @discardableResult
    private func evictToCaps(_ files: [CachedFile], countCap: Int? = nil) -> [CachedFile] {
        // Count cap: drop everything past the newest `cap`.
        let cap = countCap ?? maxEntries
        var files = Array(files.prefix(cap)) + files.dropFirst(cap).filter { !delete($0) }

        // Byte cap: while over budget, evict from the oldest (last) entry.
        var total = files.reduce(0) { $0 + $1.size }
        var index = files.count - 1
        while total > maxTotalBytes, index >= 0 {
            if delete(files[index]) {
                total -= files[index].size
                files.remove(at: index)
            }
            index -= 1
        }
        return files
    }
}

extension RecentsThumbnailCache.Usage {
    fileprivate init(_ files: [RecentsThumbnailCache.CachedFile]) {
        self.init(count: files.count, bytes: files.reduce(0) { $0 + $1.size })
    }
}

// MARK: - Storage accounting

/// What Recents keeps on this Mac: the capture list and its cached previews.
struct RecentsStorage: Equatable {
    var captureCount: Int
    /// Bytes of the persisted capture archive.
    var historyBytes: Int
    var thumbnailCount: Int
    /// Bytes of the cached preview PNGs.
    var thumbnailBytes: Int

    var totalBytes: Int { historyBytes + thumbnailBytes }
}
