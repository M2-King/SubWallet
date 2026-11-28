import SwiftUI

/// Built-in categories. "Other" catches everything that does not fit.
enum SubCategory: String, CaseIterable, Codable, Identifiable {
    case ent, work, music, health, cloud, other

    var id: String { rawValue }

    var name: String {
        switch self {
        case .ent: return String(localized: "Entertainment")
        case .work: return String(localized: "Work")
        case .music: return String(localized: "Music")
        case .health: return String(localized: "Health")
        case .cloud: return String(localized: "Cloud")
        case .other: return String(localized: "Other")
        }
    }

    /// Card colour of the category card in the wallet.
    var cardHex: String {
        switch self {
        case .ent: return "#6B1E3A"
        case .work: return "#1F2A44"
        case .music: return "#43307A"
        case .health: return "#1E4D3F"
        case .cloud: return "#2E5B85"
        case .other: return "#3A3A3C"
        }
    }

    /// Brighter tone used in charts.
    var chartHex: String {
        switch self {
        case .ent: return "#E0457B"
        case .work: return "#4C7BD9"
        case .music: return "#9B5DE5"
        case .health: return "#3FA34D"
        case .cloud: return "#1597B3"
        case .other: return "#8E8E93"
        }
    }

    var symbol: String {
        switch self {
        case .ent: return "play.rectangle"
        case .work: return "briefcase"
        case .music: return "music.note"
        case .health: return "heart"
        case .cloud: return "cloud"
        case .other: return "ellipsis"
        }
    }

    static func from(_ raw: String) -> SubCategory { SubCategory(rawValue: raw) ?? .other }
}

/// How often a subscription renews.
enum BillingCycle: String, CaseIterable, Codable, Identifiable {
    case week, month, quarter, year

    var id: String { rawValue }

    var name: String {
        switch self {
        case .week: return String(localized: "Weekly")
        case .month: return String(localized: "Monthly")
        case .quarter: return String(localized: "Every 3 months")
        case .year: return String(localized: "Yearly")
        }
    }

    /// Short suffix printed after a price, e.g. "/ mo".
    var per: String {
        switch self {
        case .week: return String(localized: "/ wk")
        case .month: return String(localized: "/ mo")
        case .quarter: return String(localized: "/ 3 mo")
        case .year: return String(localized: "/ yr")
        }
    }

    var perMonth: Double {
        switch self {
        case .week: return 52.0 / 12.0
        case .month: return 1
        case .quarter: return 1.0 / 3.0
        case .year: return 1.0 / 12.0
        }
    }

    var perYear: Double {
        switch self {
        case .week: return 52
        case .month: return 12
        case .quarter: return 4
        case .year: return 1
        }
    }

    /// The k-th billing date counted from `anchor` (k may be negative).
    func step(_ anchor: Date, _ k: Int, calendar: Calendar = .current) -> Date {
        switch self {
        case .week: return calendar.date(byAdding: .day, value: 7 * k, to: anchor) ?? anchor
        case .month: return calendar.date(byAdding: .month, value: k, to: anchor) ?? anchor
        case .quarter: return calendar.date(byAdding: .month, value: 3 * k, to: anchor) ?? anchor
        case .year: return calendar.date(byAdding: .year, value: k, to: anchor) ?? anchor
        }
    }

    static func from(_ raw: String) -> BillingCycle { BillingCycle(rawValue: raw) ?? .month }
}
