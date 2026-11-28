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

    private static func strings(_ key: String) -> [String] {
        if let list = values[key] as? [String] { return list }
        if let one = values[key] as? String { return [one] }
        return []
    }

    static var bundleID: String { Bundle.main.bundleIdentifier ?? "" }
    static var teamID: String? { values["com.apple.developer.team-identifier"] as? String }
    static var applicationID: String? { values["application-identifier"] as? String }
    static var appGroups: [String] { strings("com.apple.security.application-groups") }
    static var iCloudContainers: [String] { strings("com.apple.developer.icloud-container-identifiers") }
    static var iCloudServices: [String] { strings("com.apple.developer.icloud-services") }
    static var documentContainers: [String] { strings("com.apple.developer.ubiquity-container-identifiers") }
    static var keyValueStore: String? { values["com.apple.developer.ubiquity-kvstore-identifier"] as? String }
    static var pushEnvironment: String? { values["aps-environment"] as? String }
    static var isSigned: Bool { !values.isEmpty }

    /// A CloudKit container from this build's signature. Any explicit container in the signed
    /// entitlements is usable; one named for SubWallet is preferred when there are several.
    static var cloudKitContainer: String? {
        let services = iCloudServices
        guard services.contains(where: { $0 == "CloudKit" || $0 == "CloudKit-Anonymous" || $0 == "*" }) else { return nil }
        let ids = iCloudContainers.filter { !$0.contains("*") }
        return ids.first { $0 == "iCloud." + bundleID || $0.lowercased().contains("subwallet") } ?? ids.first
    }

    /// iCloud Documents container (automatic folder sync, no picking needed).
    static var documentContainer: String? {
        documentContainers.first { !$0.contains("*") }
    }

    /// iCloud key-value storage (automatic small-data sync).
    /// Any key-value store in the signature. A wildcard value ("TEAM.*") is used as-is: every
    /// device signed with the same certificate gets the same identifier, so they share one store.
    static var usableKeyValueStore: String? {
        guard let id = keyValueStore, !id.isEmpty else { return nil }
        return id
    }
    static var keyValueIsWildcard: Bool { keyValueStore?.contains("*") ?? false }

    /// Plain-text summary for the "Signing details" screen.
    static var report: String {
        func list(_ v: [String]) -> String { v.isEmpty ? "—" : v.joined(separator: ", ") }
        return [
            "Bundle ID: \(bundleID)",
            "Team ID: \(teamID ?? "—")",
            "App ID: \(applicationID ?? "—")",
            "App Groups: \(list(appGroups))",
            "iCloud containers: \(list(iCloudContainers))",
            "iCloud services: \(list(iCloudServices))",
            "iCloud Documents: \(list(documentContainers))",
            "iCloud key-value store: \(keyValueStore ?? "—")",
            "Push: \(pushEnvironment ?? "—")",
            "Signed: \(isSigned ? "yes" : "no")"
        ].joined(separator: "\n")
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
