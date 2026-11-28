import Foundation
import CryptoKit
import Security

/// Secrets live in the Keychain, not in UserDefaults.
enum Keychain {
    private static let service = "app.subwallet.sync"

    static func get(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func set(_ value: String?, for account: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        guard let value else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// Settings for syncing through the user's own server (see /server in the repo).
struct ServerConfig: Equatable {
    var baseURL: URL
    var token: String
    /// Human-readable encryption key shared by all of the user's devices.
    var key: String

    private static let urlKey = "server.url"

    static func load() -> ServerConfig? {
        guard let s = UserDefaults.standard.string(forKey: urlKey), let url = URL(string: s),
              let token = Keychain.get("server.token"), let key = Keychain.get("server.key") else { return nil }
        return ServerConfig(baseURL: url, token: token, key: key)
    }

    func save() {
        UserDefaults.standard.set(baseURL.absoluteString, forKey: ServerConfig.urlKey)
        Keychain.set(token, for: "server.token")
        Keychain.set(key, for: "server.key")
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: urlKey)
        Keychain.set(nil, for: "server.token")
        Keychain.set(nil, for: "server.key")
    }

    /// Accepts "1.2.3.4:8787", "http://host:8787/", "https://sync.example.com".
    static func normalizeURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") { s = "http://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        guard let url = URL(string: s), url.host != nil else { return nil }
        return url
    }

    // MARK: encryption key

    private static let alphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")

    /// "SW-XXXXX-XXXXX-XXXXX-XXXXX-XXXXX" (~124 bits).
    static func newKey() -> String {
        var groups: [String] = []
        for _ in 0..<5 {
            groups.append(String((0..<5).map { _ in alphabet[Int.random(in: 0..<alphabet.count)] }))
        }
        return "SW-" + groups.joined(separator: "-")
    }

    static func normalizeKey(_ raw: String) -> String? {
        let allowed = Set(alphabet)
        var chars = raw.uppercased().filter { allowed.contains($0) }
        if chars.hasPrefix("SW") && chars.count == 27 { chars.removeFirst(2) }
        guard chars.count == 25 else { return nil }
        let arr = Array(chars)
        return "SW-" + stride(from: 0, to: 25, by: 5).map { String(arr[$0..<$0 + 5]) }.joined(separator: "-")
    }

    var symmetricKey: SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(key.utf8)),
                               salt: Data("SubWallet.Server.v1".utf8), info: Data("enc".utf8), outputByteCount: 32)
    }

    /// Where this key's data lives on the server (reveals nothing about the key).
    var vault: String {
        SHA256.hash(data: Data((key + "|vault").utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    var blobURL: URL { baseURL.appendingPathComponent("v1").appendingPathComponent("blob").appendingPathComponent(vault) }
}

/// HTTP + encryption for the server channel.
enum ServerClient {
    enum ReadOutcome {
        case missing
        case ok(FolderSync.SyncFile, etag: String?)
        case failed(String)
    }

    enum WriteOutcome {
        case ok
        case conflict
        case failed(String)
    }

    private static func request(_ url: URL, _ cfg: ServerConfig, method: String) -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.timeoutInterval = 15
        r.cachePolicy = .reloadIgnoringLocalCacheData
        r.setValue("Bearer " + cfg.token, forHTTPHeaderField: "Authorization")
        return r
    }

    private static func describe(_ code: Int) -> String {
        switch code {
        case 401: return String(localized: "The server rejected the access token.")
        case 404: return String(localized: "This address doesn’t look like a SubWallet sync server.")
        case 413: return String(localized: "The server refused the upload (too large).")
        default: return String(localized: "The server answered with error \(code).")
        }
    }

    /// Checks the address, the token and (if data exists) the encryption key.
    static func test(_ cfg: ServerConfig) async -> String? {
        switch await read(cfg) {
        case .missing, .ok: return nil
        case .failed(let msg): return msg
        }
    }

    static func read(_ cfg: ServerConfig) async -> ReadOutcome {
        do {
            let (data, resp) = try await URLSession.shared.data(for: request(cfg.blobURL, cfg, method: "GET"))
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 404 {
                // tell "no data yet" apart from a wrong address
                let health = cfg.baseURL.appendingPathComponent("v1").appendingPathComponent("health")
                if let pair = try? await URLSession.shared.data(for: request(health, cfg, method: "GET")),
                   (pair.1 as? HTTPURLResponse)?.statusCode == 200, String(data: pair.0, encoding: .utf8) == "ok" {
                    return .missing
                }
                return .failed(describe(404))
            }
            guard code == 200 else { return .failed(describe(code)) }
            let etag = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag")
            guard let box = try? ChaChaPoly.SealedBox(combined: data),
                  let plain = try? ChaChaPoly.open(box, using: cfg.symmetricKey) else {
                return .failed(String(localized: "The encryption key doesn’t match the data on the server. Use the same key on every device."))
            }
            let file = try BackupFile.decoder().decode(FolderSync.SyncFile.self, from: plain)
            return .ok(file, etag: etag)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    static func write(_ file: FolderSync.SyncFile, _ cfg: ServerConfig, etag: String?) async -> WriteOutcome {
        do {
            let e = JSONEncoder()
            e.dateEncodingStrategy = .iso8601
            let sealed = try ChaChaPoly.seal(try e.encode(file), using: cfg.symmetricKey).combined
            var r = request(cfg.blobURL, cfg, method: "PUT")
            r.httpBody = sealed
            r.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
            if let etag { r.setValue(etag, forHTTPHeaderField: "If-Match") } else { r.setValue("*", forHTTPHeaderField: "If-None-Match") }
            let (_, resp) = try await URLSession.shared.data(for: r)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200 || code == 201 { return .ok }
            if code == 412 { return .conflict }
            return .failed(describe(code))
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
