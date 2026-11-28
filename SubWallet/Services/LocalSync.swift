import Foundation
import Network
import CryptoKit
import SwiftData
import Observation

/// Wi‑Fi sync between the user's own devices, independent of signing and iCloud.
/// Devices paired with the same code find each other over Bonjour on the local network,
/// exchange their full state (encrypted with a key derived from the code) and merge it
/// with the same rules as the other channels. Strangers on the network are ignored.
@Observable
final class LocalSync {
    static let shared = LocalSync()
    static let serviceType = "_subwallet._tcp"
    private static let codeKey = "localsync.code"
    private static let lastKey = "localsync.last"

    private(set) var code: String?
    private(set) var isRunning = false
    /// Devices currently connected (device id → "iPhone" / "iPad").
    private(set) var connected: [String: String] = [:]
    private(set) var lastSync: Date?
    private(set) var lastError: String?

    @ObservationIgnored private var key: SymmetricKey?
    @ObservationIgnored private var tag = ""
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var links: [ObjectIdentifier: Link] = [:]
    @ObservationIgnored private var lastResults: Set<NWBrowser.Result> = []
    @ObservationIgnored private var context: ModelContext?
    @ObservationIgnored private var pendingBroadcast: Task<Void, Never>?
    @ObservationIgnored private let queue = DispatchQueue(label: "app.subwallet.localsync")

    private final class Link {
        let connection: NWConnection
        var peerID: String?
        var ready = false
        init(_ c: NWConnection) { connection = c }
    }

    private struct Envelope: Codable {
        var from: String
        var kind: String
        var file: FolderSync.SyncFile
    }

    private init() {
        code = UserDefaults.standard.string(forKey: LocalSync.codeKey)
        lastSync = UserDefaults.standard.object(forKey: LocalSync.lastKey) as? Date
        if let code { deriveKey(code) }
    }

    var isPaired: Bool { code != nil }

    // MARK: - Pairing

    /// 8 characters from an alphabet without look-alikes (0/O, 1/I/L).
    static func newCode() -> String {
        let alphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
        var out = ""
        for i in 0..<8 {
            if i == 4 { out += "-" }
            out.append(alphabet[Int.random(in: 0..<alphabet.count)])
        }
        return out
    }

    static func normalize(_ raw: String) -> String? {
        let allowed = Set("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
        let chars = raw.uppercased().filter { allowed.contains($0) }
        guard chars.count == 8 else { return nil }
        return String(chars.prefix(4)) + "-" + String(chars.suffix(4))
    }

    @MainActor
    func pair(code raw: String, context: ModelContext) -> Bool {
        guard let c = LocalSync.normalize(raw) else { return false }
        stop()
        code = c
        UserDefaults.standard.set(c, forKey: LocalSync.codeKey)
        deriveKey(c)
        start(context)
        return true
    }

    @MainActor
    func unpair() {
        stop()
        code = nil
        key = nil
        UserDefaults.standard.removeObject(forKey: LocalSync.codeKey)
    }

    private func deriveKey(_ code: String) {
        let k = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(code.utf8)),
                                       salt: Data("SubWallet.LocalSync.v1".utf8),
                                       info: Data("sync".utf8), outputByteCount: 32)
        key = k
        let digest = SHA256.hash(data: k.withUnsafeBytes { Data($0) } + Data("tag".utf8))
        tag = digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Lifecycle

    @MainActor
    func start(_ context: ModelContext) {
        self.context = context
        guard key != nil, !isRunning else { return }
        do {
            let l = try NWListener(using: .tcp)
            l.service = NWListener.Service(name: "SubWallet-" + String(FolderSync.deviceID.prefix(6)),
                                           type: LocalSync.serviceType,
                                           txtRecord: NWTXTRecord(["t": tag, "d": FolderSync.deviceID]))
            l.newConnectionHandler = { [weak self] conn in self?.adopt(conn) }
            l.stateUpdateHandler = { [weak self] state in
                if case .failed(let err) = state {
                    DispatchQueue.main.async { self?.lastError = err.localizedDescription }
                }
            }
            l.start(queue: queue)
            listener = l
        } catch {
            lastError = error.localizedDescription
            return
        }
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: LocalSync.serviceType, domain: nil), using: .tcp)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            self?.lastResults = results
            self?.connectToPeers(results)
        }
        b.stateUpdateHandler = { [weak self] state in
            if case .failed(let err) = state {
                DispatchQueue.main.async { self?.lastError = err.localizedDescription }
            }
        }
        b.start(queue: queue)
        browser = b
        isRunning = true
        lastError = nil
    }

    @MainActor
    func stop() {
        listener?.cancel()
        browser?.cancel()
        listener = nil
        browser = nil
        queue.async { [weak self] in
            guard let self else { return }
            self.links.values.forEach { $0.connection.cancel() }
            self.links = [:]
        }
        connected = [:]
        isRunning = false
    }

    /// Retries peers that are visible but not connected (called periodically).
    @MainActor
    func refresh(_ context: ModelContext) {
        if !isRunning { start(context); return }
        queue.async { [weak self] in
            guard let self else { return }
            self.connectToPeers(self.lastResults)
        }
    }

    // MARK: - Connections (on `queue`)

    private func connectToPeers(_ results: Set<NWBrowser.Result>) {
        for r in results {
            guard case .bonjour(let txt) = r.metadata,
                  txt["t"] == tag,
                  let peer = txt["d"], peer != FolderSync.deviceID,
                  FolderSync.deviceID < peer   // only one side dials
            else { continue }
            if links.values.contains(where: { $0.peerID == peer }) { continue }
            let conn = NWConnection(to: r.endpoint, using: .tcp)
            let link = adopt(conn)
            link.peerID = peer
        }
    }

    @discardableResult
    private func adopt(_ conn: NWConnection) -> Link {
        let link = Link(conn)
        let id = ObjectIdentifier(link)
        links[id] = link
        conn.stateUpdateHandler = { [weak self, weak link] state in
            guard let self, let link else { return }
            switch state {
            case .ready:
                link.ready = true
                self.receive(link)
                Task { @MainActor in self.sendState(to: link) }
            case .failed, .cancelled:
                self.drop(link)
            default:
                break
            }
        }
        conn.start(queue: queue)
        return link
    }

    private func drop(_ link: Link) {
        link.connection.cancel()
        links[ObjectIdentifier(link)] = nil
        if let peer = link.peerID {
            DispatchQueue.main.async { [weak self] in self?.connected[peer] = nil }
        }
    }

    private func receive(_ link: Link) {
        link.connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] header, _, _, error in
            guard let self else { return }
            guard error == nil, let header, header.count == 4 else { self.drop(link); return }
            let length = header.reduce(0) { ($0 << 8) | Int($1) }
            guard length > 0, length < 8_000_000 else { self.drop(link); return }
            link.connection.receive(minimumIncompleteLength: length, maximumLength: length) { body, _, _, error in
                guard error == nil, let body, body.count == length else { self.drop(link); return }
                self.handle(body, from: link)
                self.receive(link)
            }
        }
    }

    private func handle(_ sealed: Data, from link: Link) {
        guard let key,
              let box = try? ChaChaPoly.SealedBox(combined: sealed),
              let plain = try? ChaChaPoly.open(box, using: key),
              let env = try? BackupFile.decoder().decode(Envelope.self, from: plain)
        else {
            // wrong code or not SubWallet: ignore this peer
            drop(link)
            return
        }
        link.peerID = env.from
        Task { @MainActor [weak self] in
            guard let self, let context = self.context else { return }
            let m = FolderSync.merge(env.file, into: context)
            self.connected[env.from] = env.kind
            self.lastSync = Date()
            self.lastError = nil
            UserDefaults.standard.set(self.lastSync, forKey: LocalSync.lastKey)
            // if we hold something the peer lacked, our next broadcast (triggered by the
            // store change, or this one) brings it level
            if FolderSync.signatureOf(m.items, m.deleted) != FolderSync.signatureOf(env.file.subscriptions, env.file.deleted) {
                self.sendState(to: link)
            }
        }
    }

    // MARK: - Sending (main actor builds the state, the queue sends it)

    @MainActor
    private func currentEnvelope() -> Data? {
        guard let context, let key else { return nil }
        let m = FolderSync.merge(nil, into: context)
        let env = Envelope(from: FolderSync.deviceID, kind: FolderSync.deviceKind,
                           file: FolderSync.SyncFile(updatedAt: Date(), subscriptions: m.items, deleted: m.deleted))
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        guard let plain = try? e.encode(env), let sealed = try? ChaChaPoly.seal(plain, using: key).combined else { return nil }
        return sealed
    }

    @MainActor
    private func sendState(to link: Link) {
        guard let payload = currentEnvelope() else { return }
        queue.async { [weak self] in self?.send(payload, on: link) }
    }

    private func send(_ payload: Data, on link: Link) {
        guard link.ready else { return }
        var n = UInt32(payload.count).bigEndian
        let header = withUnsafeBytes(of: &n) { Data($0) }
        link.connection.send(content: header + payload, completion: .contentProcessed { _ in })
    }

    /// Shares local edits with every connected device (coalesced).
    @MainActor
    func broadcast() {
        guard isRunning else { return }
        pendingBroadcast?.cancel()
        pendingBroadcast = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard let self, !Task.isCancelled, let payload = self.currentEnvelope() else { return }
            self.queue.async {
                for link in self.links.values where link.ready { self.send(payload, on: link) }
            }
        }
    }
}
