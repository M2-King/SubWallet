import Foundation

/// Subscriptions of one category, with totals in the main currency.
struct CategoryGroup: Identifiable, Hashable {
    let category: SubCategory
    let subs: [SubInfo]
    let monthly: Double
    let yearly: Double
    var id: String { category.rawValue }
}

enum Aggregate {
    /// Non-empty categories, most expensive first; subscriptions inside sorted by next charge.
    static func ranked(_ subs: [SubInfo]) -> [CategoryGroup] {
        SubCategory.allCases.compactMap { c -> CategoryGroup? in
            let list = subs.filter { $0.category == c }.sorted { a, b in
                a.daysLeft != b.daysLeft ? a.daysLeft < b.daysLeft : a.name < b.name
            }
            guard !list.isEmpty else { return nil }
            return CategoryGroup(category: c, subs: list,
                                 monthly: list.reduce(0) { $0 + $1.monthly },
                                 yearly: list.reduce(0) { $0 + $1.yearly })
        }
        .sorted { $0.monthly > $1.monthly }
    }

    /// Places the first element in the middle and alternates outwards (a balanced fan).
    static func centerOut<T>(_ ranked: [T]) -> [T] {
        let n = ranked.count
        guard n > 1 else { return ranked }
        var slots = [T?](repeating: nil, count: n)
        let center = (n - 1) / 2
        var r = 0
        var k = 0
        while r < n && k < 2 * n + 2 {
            let off = k == 0 ? 0 : (k % 2 == 1 ? -((k + 1) / 2) : (k + 1) / 2)
            let pos = center + off
            if pos >= 0 && pos < n && slots[pos] == nil {
                slots[pos] = ranked[r]
                r += 1
            }
            k += 1
        }
        return slots.compactMap { $0 }
    }

    static func totalMonthly(_ subs: [SubInfo]) -> Double { subs.reduce(0) { $0 + $1.monthly } }
    static func totalYearly(_ subs: [SubInfo]) -> Double { subs.reduce(0) { $0 + $1.yearly } }
}
