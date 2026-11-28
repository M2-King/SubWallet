import Foundation
import SwiftData
import CoreData
import CloudKit
import Observation

/// Reads the entitlements the app was actually signed with (they live as an XML plist
/// inside the executable's code signature), so we only turn CloudKit on when it can work.
enum SignedEntitlements {
    static let values: [String: Any] = {
        guard let url = Bundle.main.executableURL,
              let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return [:] }
        let open = Data("<?xml".utf8)
        let close = Data("</plist>".utf8)
        var from = data.startIndex
        var found: [String: Any] = [:]
        while from < data.endIndex, let r = data.range(of: open, in: from..<data.endIndex) {
            guard let e = data.range(of: close, in: r.upperBound..<data.endIndex) else { break }
            let chunk = data.subdata(in: r.lowerBound..<e.upperBound)
            if let obj = (try? PropertyListSerialization.propertyList(from: chunk, format: nil)) as? [String: Any],
               obj.keys.contains(where: { $0 == "application-identifier" || $0.hasPrefix("com.apple.developer") }) {
                found = obj
            }
            from = e.upperBound
        }
        return found
    }()

    /// The CloudKit container this build may use, if it was signed with iCloud (CloudKit) access
    /// for SubWallet itself. Profiles from shared / third-party certificates often carry other
    /// apps' containers; those are ignored so sync falls back to the iCloud Drive folder.
    static var cloudKitContainer: String? {
        let bundle = Bundle.main.bundleIdentifier ?? ""
        guard let ids = values["com.apple.developer.icloud-container-identifiers"] as? [String],
              let first = ids.first(where: { id in
                  !id.contains("*") && (id == "iCloud." + bundle || id.lowercased().contains("subwallet"))
              }) else { return nil }
        let services = values["com.apple.developer.icloud-services"]
        let ok: Bool
        if let list = services as? [String] {
            ok = list.contains { $0 == "CloudKit" || $0 == "CloudKit-Anonymous" || $0 == "*" }
        } else {
            ok = (services as? String) == "*"
        }
        return ok ? first : nil
    }
}

/// How this install stores and syncs data.
enum SyncMode: Equatable {
    /// SwiftData mirrored to the user's private CloudKit database.
    case cloudKit(String)
    /// Local store; optional sync through a folder in iCloud Drive.
    case local
}

enum Store {
    /// Builds the model container: CloudKit when the signature allows it, otherwise local.
    static func make() -> (ModelContainer, SyncMode) {
        let schema = Schema([Subscription.self])
        if let cid = SignedEntitlements.cloudKitContainer {
            let cfg = ModelConfiguration(schema: schema, cloudKitDatabase: .private(cid))
            if let c = try? ModelContainer(for: schema, configurations: cfg) {
                return (c, .cloudKit(cid))
            }
        }
        let cfg = ModelConfiguration(schema: schema, cloudKitDatabase: .none)
        if let c = try? ModelContainer(for: schema, configurations: cfg) {
            return (c, .local)
        }
        // last resort: never fail to launch
        let mem = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return ((try? ModelContainer(for: schema, configurations: mem))!, .local)
    }
}

/// Live status of CloudKit mirroring, for Settings.
@Observable
final class CloudStatus {
    let mode: SyncMode
    private(set) var lastSync: Date?
    private(set) var lastError: String?
    private(set) var isSyncing = false
    private(set) var account: CKAccountStatus?
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(mode: SyncMode) {
        self.mode = mode
        guard case .cloudKit(let cid) = mode else { return }
        observer = NotificationCenter.default.addObserver(forName: NSPersistentCloudKitContainer.eventChangedNotification,
                                                          object: nil, queue: .main) { [weak self] note in
            guard let self,
                  let ev = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event
            else { return }
            if let end = ev.endDate {
                self.isSyncing = false
                if ev.succeeded {
                    self.lastSync = end
                    self.lastError = nil
                } else {
                    self.lastError = ev.error?.localizedDescription
                }
            } else {
                self.isSyncing = true
            }
        }
        CKContainer(identifier: cid).accountStatus { [weak self] status, _ in
            DispatchQueue.main.async { self?.account = status }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}
