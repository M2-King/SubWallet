import Foundation
import SwiftData
import Observation

/// Sync for builds without iCloud entitlements: every device reads and writes one JSON file
/// in a folder the user picks in iCloud Drive. Records merge by id (newest `updatedAt` wins)
/// and deletions travel as tombstones, so iPhone and iPad converge on the same list.
@Observable
final class FolderSync {
    static let shared = FolderSync()
    static let fileName = "SubWallet Sync.json"

    private(set) var folderName: String?
    private(set) var lastSync: Date?
    private(set) var lastError: String?
    private(set) var isSyncing = false
    /// Records added from the folder in the last sync (for the status line).
    private(set) var lastAdded = 0

    @ObservationIgnored private var pending: Task<Void, Never>?

    private let bookmarkKey = "sync.folder.bookmark"
    private let nameKey = "sync.folder.name"
    private let lastKey = "sync.folder.last"
    private static let tombKey = "sync.tombstones"

    var isConfigured: Bool { folderName != nil }

    private init() {
        let d = UserDefaults.standard
        if d.data(forKey: bookmarkKey) != nil { folderName = d.string(forKey: nameKey) ?? "iCloud Drive" }
        lastSync = d.object(forKey: lastKey) as? Date
    }

    // MARK: - Folder

    /// Remembers a folder picked in the document picker (security-scoped).
    func setFolder(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            let d = UserDefaults.standard
            d.set(data, forKey: bookmarkKey)
            d.set(url.lastPathComponent, forKey: nameKey)
            folderName = url.lastPathComponent
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }

    func clearFolder() {
        let d = UserDefaults.standard
        d.removeObject(forKey: bookmarkKey)
        d.removeObject(forKey: nameKey)
        d.removeObject(forKey: lastKey)
        folderName = nil
        lastSync = nil
        lastError = nil
    }

    private func resolveFolder() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            lastError = String(localized: "The sync folder can’t be found. Choose it again.")
            return nil
        }
        if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: bookmarkKey)
        }
        return url
    }

    // MARK: - Tombstones

    static func recordDeletion(_ id: UUID) {
        var t = loadTombstones()
        t[id] = Date()
        saveTombstones(t)
    }

    private static func loadTombstones() -> [UUID: Date] {
        let raw = UserDefaults.standard.dictionary(forKey: tombKey) as? [String: Double] ?? [:]
        var out: [UUID: Date] = [:]
        for (k, v) in raw { if let id = UUID(uuidString: k) { out[id] = Date(timeIntervalSince1970: v) } }
        return out
    }

    private static func saveTombstones(_ t: [UUID: Date]) {
        var raw: [String: Double] = [:]
        for (k, v) in t { raw[k.uuidString] = v.timeIntervalSince1970 }
        UserDefaults.standard.set(raw, forKey: tombKey)
    }

    // MARK: - File format

    struct SyncFile: Codable {
        var app = "SubWallet"
        var version = 1
        var updatedAt = Date()
        var subscriptions: [BackupFile.Item]
        var deleted: [Tombstone]
    }

    struct Tombstone: Codable {
        var id: UUID
        var at: Date
    }

    private enum ReadResult {
        case missing
        case ok(SyncFile)
        case unreadable(String)
    }

    private static func read(_ url: URL) -> ReadResult {
        let fm = FileManager.default
        try? fm.startDownloadingUbiquitousItem(at: url)
        var result: ReadResult = .missing
        var coordError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordError) { u in
            guard fm.fileExists(atPath: u.path) else { result = .missing; return }
            do {
                let data = try Data(contentsOf: u)
                result = .ok(try BackupFile.decoder().decode(SyncFile.self, from: data))
            } catch {
                result = .unreadable(error.localizedDescription)
            }
        }
        if let coordError { return .unreadable(coordError.localizedDescription) }
        return result
    }

    private static func write(_ file: SyncFile, to url: URL) -> String? {
        guard let data = try? BackupFile.encoder().encode(file) else { return "encode" }
        var failure: String?
        var coordError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { u in
            do { try data.write(to: u, options: .atomic) } catch { failure = error.localizedDescription }
        }
        return coordError?.localizedDescription ?? failure
    }

    // MARK: - Sync

    /// Coalesces bursts of local edits into one sync a moment later.
    @MainActor
    func scheduleSync(_ context: ModelContext, delay: Double = 1.5) {
        guard isConfigured else { return }
        pending?.cancel()
        pending = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            if Task.isCancelled { return }
            await self?.sync(context)
        }
    }

    @MainActor
    func sync(_ context: ModelContext) async {
        guard !isSyncing, let folder = resolveFolder() else { return }
        isSyncing = true
        defer { isSyncing = false }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let fileURL = folder.appendingPathComponent(FolderSync.fileName)

        let readResult = await Task.detached(priority: .utility) { FolderSync.read(fileURL) }.value
        var remote: SyncFile?
        switch readResult {
        case .missing:
            remote = nil
        case .ok(let f):
            remote = f
        case .unreadable(let msg):
            // never overwrite a file we could not read (it may still be downloading)
            lastError = msg
            return
        }

        // merge
        let local = (try? context.fetch(FetchDescriptor<Subscription>())) ?? []
        var byID: [UUID: Subscription] = [:]
        for s in local { byID[s.id] = s }
        var tombs = FolderSync.loadTombstones()
        for t in remote?.deleted ?? [] where t.at > (tombs[t.id] ?? .distantPast) { tombs[t.id] = t.at }

        var added = 0
        for item in remote?.subscriptions ?? [] {
            let stamp = item.updatedAt ?? item.createdAt
            if let t = tombs[item.id], t >= stamp { continue }
            if let s = byID[item.id] {
                if stamp > s.updatedAt {
                    BackupFile.apply(item, to: s)
                    s.updatedAt = stamp
                }
            } else {
                let s = BackupFile.makeModel(item)
                s.updatedAt = stamp
                context.insert(s)
                byID[item.id] = s
                added += 1
            }
        }
        for (id, t) in tombs {
            if let s = byID[id], s.updatedAt <= t {
                context.delete(s)
                byID[id] = nil
            }
        }
        try? context.save()
        FolderSync.saveTombstones(tombs)

        // write back only when something differs from what is on disk
        let merged = byID.values.sorted { $0.createdAt < $1.createdAt }
        let items = BackupFile(subscriptions: merged).subscriptions
        let deleted = tombs.map { Tombstone(id: $0.key, at: $0.value) }.sorted { $0.at < $1.at }
        if FolderSync.signature(items, deleted) != remote.map({ FolderSync.signature($0.subscriptions, $0.deleted) }) {
            let out = SyncFile(updatedAt: Date(), subscriptions: items, deleted: deleted)
            if let err = await Task.detached(priority: .utility, operation: { FolderSync.write(out, to: fileURL) }).value {
                lastError = err
                return
            }
        }
        lastAdded = added
        lastError = nil
        lastSync = Date()
        UserDefaults.standard.set(lastSync, forKey: lastKey)
    }

    private static func signature(_ items: [BackupFile.Item], _ deleted: [Tombstone]) -> String {
        let a = items.map { "\($0.id.uuidString)@\(Int(($0.updatedAt ?? $0.createdAt).timeIntervalSince1970))" }.sorted().joined(separator: ",")
        let b = deleted.map { "\($0.id.uuidString)@\(Int($0.at.timeIntervalSince1970))" }.sorted().joined(separator: ",")
        return a + "|" + b
    }
}
