import Foundation
import SwiftData

/// Voice quick add: OpenClaw, reached through the user's own sync server (`/v1/assist`),
/// turns a sentence such as "I have Soda Music, QQ Music renews around the 23rd and I started
/// YouTube yesterday" into subscriptions. The model only reads the sentence; the app works out
/// the billing dates, matches the catalog and lets the user check everything before adding.
enum AssistClient {
    enum Availability: Equatable {
        case checking
        case noServer
        case ready
        /// The server runs, but OPENCLAW_TOKEN is not set.
        case off
        /// The server predates /v1/assist.
        case outdated
        case failed(String)
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static func url(_ cfg: ServerConfig) -> URL {
        cfg.baseURL.appendingPathComponent("v1").appendingPathComponent("assist")
    }

    private static func request(_ cfg: ServerConfig, method: String, timeout: TimeInterval) -> URLRequest {
        var r = URLRequest(url: url(cfg))
        r.httpMethod = method
        r.timeoutInterval = timeout
        r.cachePolicy = .reloadIgnoringLocalCacheData
        r.setValue("Bearer " + cfg.token, forHTTPHeaderField: "Authorization")
        return r
    }

    static func availability(_ cfg: ServerConfig?) async -> Availability {
        guard let cfg else { return .noServer }
        do {
            let (data, resp) = try await URLSession.shared.data(for: request(cfg, method: "GET", timeout: 12))
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            switch code {
            case 200:
                let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
                return (obj?["enabled"] as? Bool ?? false) ? .ready : .off
            case 404: return .outdated
            case 401: return .failed(String(localized: "The server rejected the access token."))
            default: return .failed(String(localized: "The server answered with error \(code)."))
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Sends chat messages to OpenClaw through the server and returns the reply text.
    static func complete(_ messages: [[String: String]], _ cfg: ServerConfig) async throws -> String {
        var r = request(cfg, method: "POST", timeout: 150)
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["messages": messages])
        let (data, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if code == 200, let content = obj?["content"] as? String { return content }
        switch code {
        case 404: throw Failure(message: String(localized: "Update the SubWallet server to use voice quick add."))
        case 401: throw Failure(message: String(localized: "The server rejected the access token."))
        case 503: throw Failure(message: String(localized: "OpenClaw isn’t turned on for your server yet."))
        default:
            if let e = obj?["error"] as? String, !e.isEmpty { throw Failure(message: e) }
            throw Failure(message: String(localized: "The server answered with error \(code)."))
        }
    }
}

// MARK: - Prompt

enum QuickAddPrompt {
    static func day(_ d: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = Calendar.current.timeZone
        f.dateFormat = "yyyy-MM-dd (EEEE)"
        return f.string(from: d)
    }

    static func messages(for text: String, mainCurrency: String, today: Date = Billing.today()) -> [[String: String]] {
        let cal = Calendar.current
        let yesterday = cal.date(byAdding: .day, value: -1, to: today) ?? today
        let region = Locale.current.region?.identifier ?? "unknown"
        let language = ServiceCatalog.isChinese ? "Simplified Chinese" : "English"
        let system = """
        You turn what the user says about their subscriptions into JSON for the SubWallet app. \
        Reply with the JSON object only: no prose, no markdown fences. Do not use tools.

        Today is \(day(today)). Yesterday was \(day(yesterday)). Time zone: \(cal.timeZone.identifier). \
        Region: \(region). Main currency: \(mainCurrency). App language: \(language).

        Reply with exactly this shape:
        {"subscriptions":[{"name":"...","aliases":["..."],"price":12.9,"currency":"MYR","price_is_estimate":true,"cycle":"month","start_date":"YYYY-MM-DD","next_renewal":"YYYY-MM-DD","note":"..."}]}

        Rules:
        - One entry per service the user mentions, in the order mentioned.
        - name: the service's usual product name, using the paid plan's name when it has one (for example "YouTube Premium", "QQ音乐", "汽水音乐"). aliases: its other common names, in English and Chinese.
        - Dates: resolve every relative phrase against today, as YYYY-MM-DD.
          - When it ends, expires, renews or is charged next (到期, 续费, 扣费, 续订, due, renews, expires) → next_renewal. A bare day of the month ("23号", "the 23rd") means the next such day on or after today, so it can be next month.
          - When it started or was bought (开始, 开通, 订阅的, 买的, started, subscribed, signed up) → start_date. 昨天/yesterday is yesterday; 前天 is two days ago; 上周/last week is 7 days ago; 上个月 without a day is the same day last month.
          - "大概", "左右", "about", "around" still get your best single date.
          - If nothing is said about when, set both to null. Never invent a date.
        - cycle: "week", "month", "quarter" or "year". Use what the user says (年费, 包年, 每年, annual → year; 季度 → quarter; 每周 → week); otherwise the service's usual cycle, which is normally month.
        - price and currency: if the user says an amount, use it with price_is_estimate false. Otherwise give the usual price of the standard individual plan for someone in their region, in the currency that plan is billed in, with price_is_estimate true. Use null if you don't know it. currency is an ISO 4217 code.
        - note: a few words in the app language about anything you weren't sure of, otherwise "".
        - If no subscription is mentioned, reply {"subscriptions":[]}.
        """
        return [
            ["role": "system", "content": system],
            ["role": "user", "content": text],
        ]
    }
}

// MARK: - Parsing

struct QuickAddSuggestion: Equatable {
    var name: String
    var aliases: [String] = []
    var price: Double?
    var currency: String?
    var priceIsEstimate = true
    var cycle: BillingCycle?
    var startDate: Date?
    var nextRenewal: Date?
    var note = ""
}

enum QuickAddParser {
    struct NoJSON: LocalizedError {
        var errorDescription: String? {
            String(localized: "OpenClaw’s answer couldn’t be read. Try again, or say it a little differently.")
        }
    }

    static func parse(_ content: String) throws -> [QuickAddSuggestion] {
        guard let root = jsonValue(in: content) else { throw NoJSON() }
        let list: [Any]
        if let dict = root as? [String: Any] {
            list = (dict["subscriptions"] ?? dict["items"] ?? dict["data"]) as? [Any] ?? []
        } else if let arr = root as? [Any] {
            list = arr
        } else {
            throw NoJSON()
        }
        return list.compactMap { ($0 as? [String: Any]).flatMap(suggestion) }
    }

    /// Finds the JSON in a reply that may be wrapped in prose or ``` fences.
    static func jsonValue(in content: String) -> Any? {
        var candidates = [content.trimmingCharacters(in: .whitespacesAndNewlines)]
        if let fence = content.range(of: "```") {
            var inner = content[fence.upperBound...]
            if let nl = inner.firstIndex(of: "\n") { inner = inner[inner.index(after: nl)...] }
            if let end = inner.range(of: "```") { candidates.append(String(inner[..<end.lowerBound])) }
        }
        if let a = content.firstIndex(of: "{"), let b = content.lastIndex(of: "}"), a < b {
            candidates.append(String(content[a...b]))
        }
        if let a = content.firstIndex(of: "["), let b = content.lastIndex(of: "]"), a < b {
            candidates.append(String(content[a...b]))
        }
        for c in candidates {
            if let data = c.data(using: .utf8), let v = try? JSONSerialization.jsonObject(with: data) { return v }
        }
        return nil
    }

    private static func suggestion(_ d: [String: Any]) -> QuickAddSuggestion? {
        let name = (d["name"] as? String ?? d["service"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        var s = QuickAddSuggestion(name: name)
        if let a = d["aliases"] as? [Any] { s.aliases = a.compactMap { $0 as? String }.filter { !$0.isEmpty } }
        s.price = number(d["price"])
        if let c = d["currency"] as? String {
            let code = c.trimmingCharacters(in: .whitespaces).uppercased()
            s.currency = code.isEmpty ? nil : (code == "RMB" ? "CNY" : code)
        }
        s.priceIsEstimate = bool(d["price_is_estimate"]) ?? true
        if let c = d["cycle"] as? String { s.cycle = cycle(c) }
        s.startDate = date(d["start_date"])
        s.nextRenewal = date(d["next_renewal"] ?? d["renewal_date"] ?? d["expires"])
        s.note = (d["note"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s
    }

    private static func number(_ v: Any?) -> Double? {
        if let n = v as? NSNumber {
            guard CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
            return n.doubleValue >= 0 ? n.doubleValue : nil
        }
        guard let s = v as? String else { return nil }
        let cleaned = s.replacingOccurrences(of: ",", with: ".").filter { $0.isNumber || $0 == "." }
        return Double(cleaned)
    }

    private static func bool(_ v: Any?) -> Bool? {
        if let b = v as? Bool { return b }
        if let s = v as? String { return ["true", "yes", "1"].contains(s.lowercased()) }
        return nil
    }

    static func cycle(_ raw: String) -> BillingCycle? {
        let s = raw.lowercased()
        if s.contains("week") || s.contains("周") { return .week }
        if s.contains("quarter") || s.contains("季") || s.contains("3 month") { return .quarter }
        if s.contains("year") || s.contains("annual") || s.contains("年") { return .year }
        if s.contains("month") || s.contains("月") { return .month }
        return nil
    }

    static func date(_ v: Any?) -> Date? {
        guard let raw = v as? String, raw.count >= 10 else { return nil }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = Calendar.current.timeZone
        f.dateFormat = "yyyy-MM-dd"
        guard let d = f.date(from: String(raw.prefix(10))) else { return nil }
        return Calendar.current.startOfDay(for: d)
    }
}

// MARK: - Review items

/// One row of the review list, ready to add (or to update an existing card).
struct QuickAddItem: Identifiable, Equatable {
    enum DateSource: Equatable {
        /// The user said when it renews / expires.
        case renewal
        /// The user said when it started.
        case start
        /// Nothing was said; assumed to start today.
        case assumed
    }

    let id = UUID()
    var include = true
    var name: String
    var serviceID: String
    var category: SubCategory
    var colorHex: String
    var price: Double?
    var currency: String
    var priceEstimated: Bool
    var cycle: BillingCycle
    /// Start date (billing anchor); every charge is derived from it.
    var start: Date
    var dateSource: DateSource
    /// The renewal date the user stated, kept so a cycle change doesn't move it.
    var renewal: Date?
    var note: String
    /// Set when this service is already in the wallet; adding then updates that card.
    var existingID: UUID?

    var next: Date { Billing.next(anchor: start, cycle: cycle) }
    var ready: Bool { price != nil && !name.trimmingCharacters(in: .whitespaces).isEmpty }
}

enum QuickAddPlanner {
    /// Start date for a subscription the user said renews on `renewal`: the charge one cycle
    /// before it, so the next charge lands on `renewal` itself.
    static func anchor(renewal: Date, cycle: BillingCycle, today: Date = Billing.today()) -> Date {
        let cal = Calendar.current
        let r = cal.startOfDay(for: renewal)
        let previous = cal.startOfDay(for: cycle.step(r, -1))
        return previous < today ? previous : r
    }

    static func items(from suggestions: [QuickAddSuggestion], existing: [Subscription], mainCurrency: String,
                      today: Date = Billing.today()) -> [QuickAddItem] {
        let catalog = ServiceCatalog.shared
        var out: [QuickAddItem] = []
        var seen = Set<String>()
        for s in suggestions {
            let match = catalog.bestMatch(names: [s.name] + s.aliases)
            let name = match?.displayName ?? s.name
            let key = match?.id ?? ServiceCatalog.norm(name)
            guard seen.insert(key).inserted else { continue }

            let cycle = s.cycle ?? .month
            var start = today
            var source = QuickAddItem.DateSource.assumed
            if let d = s.startDate {
                start = d
                source = .start
            } else if let r = s.nextRenewal {
                start = anchor(renewal: r, cycle: cycle, today: today)
                source = .renewal
            }

            var currency = s.currency ?? mainCurrency
            var estimated = s.priceIsEstimate || s.price == nil
            if !RatesStore.supported.contains(currency) {
                currency = mainCurrency
                estimated = true
            }

            var item = QuickAddItem(name: name, serviceID: match?.id ?? "", category: match?.category ?? .other,
                                    colorHex: match?.cardHex ?? "#1F1F21", price: s.price, currency: currency,
                                    priceEstimated: estimated && s.price != nil, cycle: cycle, start: start,
                                    dateSource: source, renewal: source == .renewal ? s.nextRenewal : nil,
                                    note: s.note, existingID: nil)

            if let old = existingMatch(item, in: existing) {
                // already in the wallet: keep its plan and price unless the user said a new one
                item.existingID = old.id
                item.name = old.name
                item.colorHex = old.colorHex
                item.category = old.category
                if s.cycle == nil || source == .assumed { item.cycle = old.cycle }
                if s.price == nil || s.priceIsEstimate {
                    item.price = old.price
                    item.currency = old.currency
                    item.priceEstimated = false
                }
                if source == .assumed { item.start = old.anchorDate }
                else if source == .renewal, let r = s.nextRenewal { item.start = anchor(renewal: r, cycle: item.cycle, today: today) }
                item.include = source != .assumed
            }
            out.append(item)
        }
        return out
    }

    static func existingMatch(_ item: QuickAddItem, in existing: [Subscription]) -> Subscription? {
        let live = existing.filter { !$0.isArchived }
        if !item.serviceID.isEmpty, let hit = live.first(where: { $0.serviceID == item.serviceID }) { return hit }
        let n = ServiceCatalog.norm(item.name).replacingOccurrences(of: " ", with: "")
        return live.first { ServiceCatalog.norm($0.name).replacingOccurrences(of: " ", with: "") == n }
    }

    /// Adds new cards and updates existing ones; returns how many were changed.
    @discardableResult
    static func apply(_ items: [QuickAddItem], existing: [Subscription], context: ModelContext, remindDays: Int) -> Int {
        var changed = 0
        for it in items where it.include {
            guard let price = it.price else { continue }
            let name = it.name.trimmingCharacters(in: .whitespaces)
            if let id = it.existingID, let s = existing.first(where: { $0.id == id }) {
                s.name = name
                s.price = price
                s.currency = it.currency
                s.cycle = it.cycle
                s.anchorDate = it.start
                s.touch()
            } else {
                let s = Subscription(name: name, serviceID: it.serviceID, price: price, currency: it.currency,
                                     cycle: it.cycle, anchorDate: it.start, category: it.category,
                                     colorHex: it.colorHex, remindDays: remindDays)
                context.insert(s)
            }
            changed += 1
        }
        try? context.save()
        return changed
    }
}
