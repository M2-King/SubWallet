import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// JSON backup format (stable, human-readable).
struct BackupFile: Codable {
    var app: String = "SubWallet"
    var version: Int = 1
    var exportedAt: Date = Date()
    var subscriptions: [Item]

    struct Item: Codable {
        var id: UUID
        var name: String
        var serviceID: String
        var price: Double
        var currency: String
        var cycle: String
        var anchorDate: Date
        var category: String
        var colorHex: String
        var paymentMethod: String
        var remindDays: Int
        var isArchived: Bool
        var notes: String
        var createdAt: Date
        /// Present in sync files and newer backups.
        var updatedAt: Date?
    }

    init(subscriptions: [Subscription]) {
        self.subscriptions = subscriptions.map {
            Item(id: $0.id, name: $0.name, serviceID: $0.serviceID, price: $0.price, currency: $0.currency,
                 cycle: $0.cycleRaw, anchorDate: $0.anchorDate, category: $0.categoryRaw, colorHex: $0.colorHex,
                 paymentMethod: $0.paymentMethod, remindDays: $0.remindDays, isArchived: $0.isArchived,
                 notes: $0.notes, createdAt: $0.createdAt, updatedAt: $0.updatedAt)
        }
    }

    /// Copies every field of an item onto a model (used by restore and sync).
    static func apply(_ it: Item, to target: Subscription) {
        target.name = it.name
        target.serviceID = it.serviceID
        target.price = it.price
        target.currency = it.currency
        target.cycleRaw = it.cycle
        target.anchorDate = it.anchorDate
        target.categoryRaw = it.category
        target.colorHex = it.colorHex
        target.paymentMethod = it.paymentMethod
        target.remindDays = it.remindDays
        target.isArchived = it.isArchived
        target.notes = it.notes
        target.createdAt = it.createdAt
    }

    static func makeModel(_ it: Item) -> Subscription {
        let s = Subscription(id: it.id, name: it.name, price: it.price, currency: it.currency,
                             cycle: BillingCycle.from(it.cycle), anchorDate: it.anchorDate,
                             category: SubCategory.from(it.category), colorHex: it.colorHex)
        apply(it, to: s)
        return s
    }

    static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// Inserts or updates (matched by id) every subscription in the file. Returns the number imported.
    @MainActor
    static func restore(_ data: Data, into context: ModelContext) throws -> Int {
        let file = try decoder().decode(BackupFile.self, from: data)
        let existing = (try? context.fetch(FetchDescriptor<Subscription>())) ?? []
        var byID: [UUID: Subscription] = [:]
        for s in existing { byID[s.id] = s }
        for it in file.subscriptions {
            if let s = byID[it.id] {
                apply(it, to: s)
                s.touch()
            } else {
                let s = makeModel(it)
                s.touch()
                context.insert(s)
            }
        }
        try context.save()
        return file.subscriptions.count
    }
}

/// Wraps backup data for SwiftUI's file exporter.
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// A few realistic subscriptions so a fresh install can be explored right away.
enum SampleData {
    @MainActor
    static func insert(into context: ModelContext) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        func day(_ offset: Int) -> Date { cal.date(byAdding: .day, value: offset, to: today) ?? today }
        let cat = ServiceCatalog.shared
        func color(_ id: String, _ fallback: String) -> String { cat.item(id)?.cardHex ?? fallback }
        let zh = ServiceCatalog.isChinese
        let items: [Subscription] = [
            Subscription(name: "Netflix", serviceID: "netflix", price: 15.49, currency: "USD", cycle: .month, anchorDate: day(3),
                         category: .ent, colorHex: "#B1060F", paymentMethod: "Visa •• 4242", remindDays: 1),
            Subscription(name: "Disney+", serviceID: "disneyplus", price: 13.99, currency: "USD", cycle: .month, anchorDate: day(12),
                         category: .ent, colorHex: "#0B1A4A", paymentMethod: "Apple Pay", remindDays: 1),
            Subscription(name: "YouTube Premium", serviceID: "youtube", price: 13.99, currency: "USD", cycle: .month, anchorDate: day(21),
                         category: .ent, colorHex: "#A3221B", paymentMethod: "Mastercard •• 8812", remindDays: 0),
            Subscription(name: "Spotify", serviceID: "spotify", price: 11.99, currency: "USD", cycle: .month, anchorDate: day(8),
                         category: .music, colorHex: "#0E6B34", paymentMethod: "PayPal", remindDays: 1),
            Subscription(name: "ChatGPT Plus", serviceID: "chatgpt", price: 20, currency: "USD", cycle: .month, anchorDate: day(4),
                         category: .work, colorHex: "#1F1F21", paymentMethod: "Visa •• 4242", remindDays: 3),
            Subscription(name: "Notion", serviceID: "notion", price: 9.5, currency: "EUR", cycle: .month, anchorDate: day(15),
                         category: .work, colorHex: Hex.paper, paymentMethod: "Visa •• 4242", remindDays: 1),
            Subscription(name: "iCloud+", serviceID: "si_icloud", price: 2.99, currency: "USD", cycle: .month, anchorDate: day(17),
                         category: .cloud, colorHex: color("si_icloud", "#2D6CB5"), paymentMethod: "Apple Pay", remindDays: 0),
            Subscription(name: "Google One", serviceID: "googleone", price: 1.99, currency: "USD", cycle: .month, anchorDate: day(25),
                         category: .cloud, colorHex: "#45389E", paymentMethod: "Mastercard •• 8812", remindDays: 1),
            Subscription(name: "Strava", serviceID: "strava", price: 79.99, currency: "USD", cycle: .year, anchorDate: day(96),
                         category: .health, colorHex: "#B33A0C", paymentMethod: "Apple Pay", remindDays: 7)
        ]
        for s in items {
            // move the anchor back a few cycles so "paid so far" looks lived-in
            s.anchorDate = s.cycle.step(s.anchorDate, s.cycle == .year ? -2 : -18)
            if zh, let it = cat.item(s.serviceID) { s.name = it.zh }
            context.insert(s)
        }
        try? context.save()
    }
}
