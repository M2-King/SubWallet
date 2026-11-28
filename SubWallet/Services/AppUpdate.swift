import Foundation
import Observation

/// In-app update channel. Every CI build publishes `update.json` next to the unsigned IPA in the
/// rolling `latest-ipa` release; the app compares that build number with its own and, when a newer
/// build exists, downloads the IPA so it can be handed to a signing app (AllSign etc.) and installed
/// over this one. Signing stays with the user: an app can't install itself.
@Observable
final class AppUpdate {
    static let shared = AppUpdate()

    static let manifestURL = URL(string: "https://github.com/M2-King/SubWallet/releases/download/latest-ipa/update.json")!
    private static let dismissedKey = "update.dismissedBuild"

    struct Info: Decodable, Equatable {
        let build: Int
        let version: String
        let notes: [String]
        let ipa: URL
        let date: String?
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(Info)
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var lastChecked: Date?
    private(set) var downloading = false
    /// The downloaded IPA, ready to share to a signing app.
    var downloadedFile: URL?
    var downloadError: String?

    static var currentBuild: Int {
        Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
    }

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    var available: Info? {
        if case .available(let info) = state { return info }
        return nil
    }

    /// An available build the user hasn't dismissed yet (for the launch prompt).
    var unannounced: Info? {
        guard let info = available, UserDefaults.standard.integer(forKey: Self.dismissedKey) < info.build else { return nil }
        return info
    }

    func dismiss(_ info: Info) {
        UserDefaults.standard.set(info.build, forKey: Self.dismissedKey)
    }

    /// Checks GitHub at most every few hours unless forced.
    @MainActor
    func check(force: Bool = false) async {
        if case .checking = state { return }
        if !force, let last = lastChecked, Date().timeIntervalSince(last) < 4 * 3600 { return }
        state = .checking
        var r = URLRequest(url: Self.manifestURL)
        r.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        r.timeoutInterval = 20
        do {
            let (data, resp) = try await URLSession.shared.data(for: r)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else {
                state = .failed(code == 404
                    ? String(localized: "No update information has been published yet.")
                    : String(localized: "GitHub answered with error \(code)."))
                return
            }
            let info = try JSONDecoder().decode(Info.self, from: data)
            lastChecked = Date()
            state = info.build > Self.currentBuild ? .available(info) : .upToDate
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    @MainActor
    func download(_ info: Info) async {
        guard !downloading else { return }
        downloading = true
        downloadError = nil
        defer { downloading = false }
        do {
            var r = URLRequest(url: info.ipa)
            r.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            r.timeoutInterval = 180
            let (tmp, resp) = try await URLSession.shared.download(for: r)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else {
                downloadError = String(localized: "GitHub answered with error \(code).")
                return
            }
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("SubWallet-\(info.version)-build\(info.build).ipa")
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: tmp, to: dest)
            downloadedFile = dest
        } catch {
            downloadError = error.localizedDescription
        }
    }
}
