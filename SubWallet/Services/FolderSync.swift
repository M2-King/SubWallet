import Foundation
import UIKit
import SwiftData
import Observation

/// Sync for builds without a CloudKit container. Every device reads and writes one JSON
/// document through the best channel the signature allows:
/// iCloud key-value storage or the app's iCloud Documents container (both automatic),
/// otherwise a folder the user picks in iCloud Drive. Records merge by id (newest
/// `updatedAt` wins) and deletions travel as tombstones, so iPhone and iPad converge.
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
    /// Other devices seen through the key-value store / the folder (nil = not checked yet).
    private(set) var keyValuePeers: [Peer]?
    private(set) var folderPeers: [Peer]?

    /// Automatic channel chosen from the signature, if any.
    enum AutoSync: Equatable {
        case keyValue(String)
        case documents(String)
    }
    private(set) var automatic: AutoSync?

    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var documentsURL: URL?
    @ObservationIgnored private var kvObserver: NSObjectProtocol?
    @ObservationIgnored private var started = false
    private static let kvKey = "subwallet.sync.v1"

    private let bookmarkKey = "sync.folder.bookmark"
    private let nameKey = "sync.folder.name"
    private let lastKey = "sync.folder.last"
    private static let tombKey = "sync.tombstones"

    var isConfigured: Bool { automatic != nil || folderName != nil || server != nil }
    /// Self-hosted server channel (nil when not set up).
    private(set) var server: ServerConfig? = ServerConfig.load()
    private(set) var serverPeers: [Peer]?
    @ObservationIgnored private var serverETag: String?

    @MainActor
    func setServer(_ cfg: ServerConfig?, context: ModelContext) {
        if let cfg { cfg.save() } else { ServerConfig.clear() }
        server = cfg
        serverPeers = nil
        serverETag = nil
        if cfg != nil { Task { @MainActor in await self.sync(context) } }
    }
    var hasFolder: Bool { folderName != nil }

    // MARK: - Automatic channels

    /// Picks iCloud key-value storage or the iCloud Documents container when the signature has them.
    @MainActor
    func startAutomatic(_ context: ModelContext) {
        guard !started else { return }
        started = true
        if let kv = SignedEntitlements.usableKeyValueStore, NSUbiquitousKeyValueStore.default.synchronize() {
            automatic = .keyValue(kv)
            kvObserver = NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                                                object: NSUbiquitousKeyValueStore.default, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.scheduleSync(context, delay: 0.2) }
            }
            NSUbiquitousKeyValueStore.default.synchronize()
            scheduleSync(context, delay: 0.3)
            return
        }
        if let id = SignedEntitlements.documentContainer {
            Task.detached(priority: .utility) { [weak self] in
                // may block while iCloud sets the container up, so stay off the main thread
                let url = FileManager.default.url(forUbiquityContainerIdentifier: id)?.appendingPathComponent("Documents", isDirectory: true)
                if let url { try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
                await MainActor.run {
                    guard let self, let url else { return }
                    self.documentsURL = url
                    self.automatic = .documents(id)
                    self.scheduleSync(context, delay: 0.2)
                }
            }
        }
    }

    private init() {
        let d = UserDefaults.standard
        if d.data(forKey: bookmarkKey) != nil { folderName = d.string(forKey: nameKey) ?? "iCloud Drive" }
        lastSync = d.object(forKey: lastKey) as? Date
    }

    // MARK: - Folder

    /// Remembers a folder picked in the document picker (security-scoped). Returns false on failure.
    @discardableResult
    func setFolder(_ url: URL) -> Bool {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
            let d = UserDefaults.standard
            d.set(data, forKey: bookmarkKey)
            d.set(url.lastPathComponent, forKey: nameKey)
            folderName = url.lastPathComponent
            lastError = nil
            return true
        } catch {
            lastError = error.localizedDescription
            return false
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
        /// Every device that has synced through this channel (proves the channel really connects).
        var devices: [Peer]? = nil
    }

    struct Peer: Codable {
        var id: String
        var kind: String
        var seen: Date
    }

    /// This install's id, shared through `devices`.
    static let deviceID: String = {
        let key = "sync.deviceID"
        if let v = UserDefaults.standard.string(forKey: key) { return v }
        let v = UUID().uuidString
        UserDefaults.standard.set(v, forKey: key)
        return v
    }()

    static var deviceKind: String {
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        #else
        return "Device"
        #endif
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

    private enum Transport {
        case keyValue
        case file(URL)
        case server(ServerConfig)
    }

    private static func readKeyValue() -> ReadResult {
        let kvs = NSUbiquitousKeyValueStore.default
        kvs.synchronize()
        guard let data = kvs.data(forKey: kvKey) else { return .missing }
        do { return .ok(try BackupFile.decoder().decode(SyncFile.self, from: data)) } catch { return .unreadable(error.localizedDescription) }
    }

    private static func writeKeyValue(_ file: SyncFile) -> String? {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        guard let data = try? e.encode(file) else { return "encode" }
        guard data.count < 1_000_000 else { return String(localized: "Too many subscriptions for iCloud key-value sync.") }
        let kvs = NSUbiquitousKeyValueStore.default
        kvs.set(data, forKey: kvKey)
        kvs.synchronize()
        return nil
    }

    /// Syncs over every configured channel (automatic iCloud channel and/or the chosen folder).
    /// Merging is idempotent, so using several channels at once is safe.
    @MainActor
    func sync(_ context: ModelContext) async {
        guard !isSyncing else { return }
        var channels: [(Transport, URL?)] = []
        if case .some(.keyValue) = automatic { channels.append((.keyValue, nil)) }
        if case .some(.documents) = automatic, let docs = documentsURL {
            channels.append((.file(docs.appendingPathComponent(FolderSync.fileName)), nil))
        }
        if let folder = resolveFolder() {
            channels.append((.file(folder.appendingPathComponent(FolderSync.fileName)), folder))
        }
        if let cfg = server { channels.append((.server(cfg), nil)) }
        guard !channels.isEmpty else { return }
        isSyncing = true
        defer { isSyncing = false }
        var added = 0
        var firstError: String?
        for (transport, scopedFolder) in channels {
            let scoped = scopedFolder?.startAccessingSecurityScopedResource() ?? false
            let r = await syncOne(transport, context)
            if scoped { scopedFolder?.stopAccessingSecurityScopedResource() }
            switch r {
            case .success(let n): added += n
            case .failure(let msg): if firstError == nil { firstError = msg }
            }
        }
        lastAdded = added
        lastError = firstError
        if firstError == nil || channels.count > 1 {
            lastSync = Date()
            UserDefaults.standard.set(lastSync, forKey: lastKey)
        }
    }

    private enum ChannelResult {
        case success(Int)
        case failure(String)
    }

    @MainActor
    private func syncOne(_ transport: Transport, _ context: ModelContext, retry: Bool = true) async -> ChannelResult {
        let readResult: ReadResult
        switch transport {
        case .keyValue:
            readResult = FolderSync.readKeyValue()
        case .file(let url):
            readResult = await Task.detached(priority: .utility) { FolderSync.read(url) }.value
        case .server(let cfg):
            switch await ServerClient.read(cfg) {
            case .missing:
                serverETag = nil
                readResult = .missing
            case .ok(let f, let etag):
                serverETag = etag
                readResult = .ok(f)
            case .failed(let msg):
                readResult = .unreadable(msg)
            }
        }
        var remote: SyncFile?
        switch readResult {
        case .missing:
            remote = nil
        case .ok(let f):
            remote = f
        case .unreadable(let msg):
            // never overwrite something we could not read (it may still be downloading)
            return .failure(msg)
        }

        let m = FolderSync.merge(remote, into: context)
        let added = m.added

        // device presence: refresh our own entry at most once an hour so devices never ping-pong
        var peers = remote?.devices ?? []
        let now = Date()
        var presenceChanged = false
        if let i = peers.firstIndex(where: { $0.id == FolderSync.deviceID }) {
            if now.timeIntervalSince(peers[i].seen) > 3600 {
                peers[i].seen = now
                presenceChanged = true
            }
        } else {
            peers.append(Peer(id: FolderSync.deviceID, kind: FolderSync.deviceKind, seen: now))
            presenceChanged = true
        }
        let others = peers.filter { $0.id != FolderSync.deviceID }
        switch transport {
        case .keyValue: keyValuePeers = others
        case .file: folderPeers = others
        case .server: serverPeers = others
        }

        // write back only when something differs from what is stored
        let items = m.items
        let deleted = m.deleted
        if presenceChanged || FolderSync.signature(items, deleted) != remote.map({ FolderSync.signature($0.subscriptions, $0.deleted) }) {
            let out = SyncFile(updatedAt: Date(), subscriptions: items, deleted: deleted, devices: peers)
            let err: String?
            switch transport {
            case .keyValue:
                err = FolderSync.writeKeyValue(out)
            case .file(let url):
                err = await Task.detached(priority: .utility, operation: { FolderSync.write(out, to: url) }).value
            case .server(let cfg):
                switch await ServerClient.write(out, cfg, etag: serverETag) {
                case .ok:
                    err = nil
                case .conflict:
                    // another device wrote in between: merge its version and try once more
                    if retry { return await syncOne(transport, context, retry: false) }
                    err = nil
                case .failed(let msg):
                    err = msg
                }
            }
            if let err { return .failure(err) }
        }
        return .success(added)
    }

    /// Merges another device's state into the local store (newest edit wins, tombstones delete)
    /// and returns the merged state to share back. Used by every sync channel.
    @MainActor
    static func merge(_ remote: SyncFile?, into context: ModelContext) -> (added: Int, items: [BackupFile.Item], deleted: [Tombstone]) {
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
        let merged = byID.values.sorted { $0.createdAt < $1.createdAt }
        let items = BackupFile(subscriptions: merged).subscriptions
        let deleted = tombs.map { Tombstone(id: $0.key, at: $0.value) }.sorted { $0.at < $1.at }
        return (added, items, deleted)
    }

    static func signatureOf(_ items: [BackupFile.Item], _ deleted: [Tombstone]) -> String {
        signature(items, deleted)
    }

    private static func signature(_ items: [BackupFile.Item], _ deleted: [Tombstone]) -> String {
        let a = items.map { "\($0.id.uuidString)@\(Int(($0.updatedAt ?? $0.createdAt).timeIntervalSince1970))" }.sorted().joined(separator: ",")
        let b = deleted.map { "\($0.id.uuidString)@\(Int($0.at.timeIntervalSince1970))" }.sorted().joined(separator: ",")
        return a + "|" + b
    }
}
