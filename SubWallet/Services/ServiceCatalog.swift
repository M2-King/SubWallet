import UIKit
import SwiftUI

/// One searchable service (461 bundled), with its official icon in the sprite sheet.
struct ServiceItem: Identifiable, Hashable {
    let id: String
    let en: String
    let zh: String
    let category: SubCategory
    let alias: String
    let brandHex: String
    let index: Int

    var displayName: String { ServiceCatalog.isChinese ? zh : en }
    var otherName: String { ServiceCatalog.isChinese ? en : zh }
    /// Card colour derived from the brand colour (legible with white text).
    var cardHex: String { Hex.cardColor(fromBrand: brandHex) }
}

/// Loads the bundled catalog (services.json) and the per-service icons (svc_<id>.webp).
final class ServiceCatalog {
    static let shared = ServiceCatalog()

    static var isChinese: Bool {
        (Locale.preferredLanguages.first ?? "en").hasPrefix("zh")
    }

    let items: [ServiceItem]
    private let byID: [String: ServiceItem]
    private let cache = NSCache<NSNumber, UIImage>()

    private init() {
        struct Raw: Decodable {
            let cols: Int
            let rows: Int
            let cell: Int
            let items: [[String]]
        }
        var list: [ServiceItem] = []
        if let url = Bundle.main.url(forResource: "services", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let raw = try? JSONDecoder().decode(Raw.self, from: data) {
            for (i, r) in raw.items.enumerated() where r.count >= 6 {
                list.append(ServiceItem(id: r[0], en: r[1], zh: r[2], category: SubCategory.from(r[3]),
                                        alias: r[4], brandHex: "#" + r[5], index: i))
            }
        }
        items = list
        var map: [String: ServiceItem] = [:]
        for it in list { map[it.id] = it }
        byID = map
        cache.countLimit = 400
    }

    func item(_ id: String) -> ServiceItem? { id.isEmpty ? nil : byID[id] }

    /// Official icon (180 px, shown at up to 60 pt), loaded on demand and cached.
    func icon(_ item: ServiceItem) -> UIImage? {
        let key = NSNumber(value: item.index)
        if let hit = cache.object(forKey: key) { return hit }
        guard let url = Bundle.main.url(forResource: "svc_" + item.id, withExtension: "webp"),
              let data = try? Data(contentsOf: url),
              let img = UIImage(data: data, scale: 3) else { return nil }
        let ready = img.preparingForDisplay() ?? img
        cache.setObject(ready, forKey: key)
        return ready
    }

    /// Locale-specific picks shown before the user types.
    var popular: [ServiceItem] {
        let ids = ServiceCatalog.isChinese
            ? ["iqiyi", "tencentvideo", "youku", "bilibili", "qqmusic", "neteasemusic", "baidunetdisk", "wps", "chatgpt", "claude", "doubao", "keep"]
            : ["chatgpt", "claude", "netflix", "spotify", "youtube", "disneyplus", "appletv", "notion", "microsoft365", "xbox", "duolingo", "si_icloud"]
        return ids.compactMap { byID[$0] }
    }

    /// Matches English and Chinese names, pinyin and aliases; best matches first.
    func search(_ query: String) -> [ServiceItem] {
        scored(query).map { $0.1 }
    }

    /// The catalog entry a name (from voice quick add) most likely means, or nil when nothing
    /// matches confidently. "YouTube" means YouTube Premium (id "youtube"), not YouTube Kids.
    func bestMatch(names: [String]) -> ServiceItem? {
        var parts: [String] = []
        for n in names {
            parts.append(n)
            parts += n.components(separatedBy: CharacterSet(charactersIn: "/|()（）,，、")).map { $0.trimmingCharacters(in: .whitespaces) }
        }
        var best: (Int, ServiceItem)?
        for p in parts where !p.isEmpty {
            let compact = ServiceCatalog.norm(p).replacingOccurrences(of: " ", with: "")
            if let hit = byID[compact] { return hit }
            if let top = scored(p).first, top.0 >= 60, top.0 > (best?.0 ?? 0) { best = top }
        }
        return best?.1
    }

    private func scored(_ query: String) -> [(Int, ServiceItem)] {
        let q = ServiceCatalog.norm(query)
        guard !q.isEmpty else { return [] }
        var scored: [(Int, ServiceItem)] = []
        let qc = q.replacingOccurrences(of: " ", with: "")
        for it in items {
            let en = ServiceCatalog.norm(it.en)
            let zh = ServiceCatalog.norm(it.zh)
            let enc = en.replacingOccurrences(of: " ", with: "")
            let zhc = zh.replacingOccurrences(of: " ", with: "")
            let alias = ServiceCatalog.norm(it.alias)
            var s = 0
            if en == q || zh == q || enc == qc || zhc == qc { s = 100 }
            else if en.hasPrefix(q) || zh.hasPrefix(q) || enc.hasPrefix(qc) || zhc.hasPrefix(qc) { s = 80 }
            else if alias.split(separator: " ").contains(where: { $0.hasPrefix(qc) }) { s = 60 }
            else if enc.contains(qc) || zhc.contains(qc) { s = 40 }
            else if alias.replacingOccurrences(of: " ", with: "").contains(qc) { s = 20 }
            if s > 0 { scored.append((s, it)) }
        }
        return scored.sorted { a, b in a.0 != b.0 ? a.0 > b.0 : a.1.displayName.count < b.1.displayName.count }
    }

    static func norm(_ s: String) -> String {
        let lower = s.lowercased().replacingOccurrences(of: "+", with: "plus")
        var out = ""
        for ch in lower.unicodeScalars {
            if CharacterSet.alphanumerics.contains(ch) || ch == " " { out.unicodeScalars.append(ch) }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }
}
