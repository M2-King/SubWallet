import Foundation

/// Locale-aware money and date formatting.
enum Fmt {
    private static var cache: [String: NumberFormatter] = [:]

    static func money(_ value: Double, _ code: String) -> String {
        let key = code + "|" + Locale.current.identifier
        let f: NumberFormatter
        if let c = cache[key] {
            f = c
        } else {
            f = NumberFormatter()
            f.numberStyle = .currency
            f.currencyCode = code
            f.locale = Locale.current
            // Show "$" instead of "US$" etc. when the symbol is unambiguous enough for a personal app.
            f.currencySymbol = symbol(code)
            let noDecimals = ["JPY", "KRW", "VND", "IDR"].contains(code)
            f.minimumFractionDigits = noDecimals ? 0 : 2
            f.maximumFractionDigits = noDecimals ? 0 : 2
            cache[key] = f
        }
        return f.string(from: NSNumber(value: value)) ?? String(format: "%.2f %@", value, code)
    }

    static func symbol(_ code: String) -> String {
        switch code {
        case "USD": return "$"
        case "EUR": return "€"
        case "GBP": return "£"
        case "CNY": return "¥"
        case "JPY": return "¥"
        case "KRW": return "₩"
        case "INR": return "₹"
        case "HKD": return "HK$"
        case "TWD": return "NT$"
        case "SGD": return "S$"
        case "MYR": return "RM"
        case "AUD": return "A$"
        case "CAD": return "C$"
        case "NZD": return "NZ$"
        case "THB": return "฿"
        case "PHP": return "₱"
        case "VND": return "₫"
        case "TRY": return "₺"
        case "RUB": return "₽"
        case "BRL": return "R$"
        case "MXN": return "MX$"
        default: return code + " "
        }
    }

    static func currencyName(_ code: String) -> String {
        Locale.current.localizedString(forCurrencyCode: code) ?? code
    }

    /// "Nov 30" / "11月30日" (adds the year when it is not this year).
    static func short(_ d: Date) -> String {
        let sameYear = Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year)
        return sameYear ? d.formatted(.dateTime.month(.abbreviated).day())
                        : d.formatted(.dateTime.year().month(.abbreviated).day())
    }

    /// "Mon, Nov 30" / "11月30日 周一".
    static func long(_ d: Date) -> String {
        let sameYear = Calendar.current.isDate(d, equalTo: Date(), toGranularity: .year)
        return sameYear ? d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                        : d.formatted(.dateTime.weekday(.abbreviated).year().month(.abbreviated).day())
    }

    static func monthYear(_ d: Date) -> String { d.formatted(.dateTime.year().month(.wide)) }
    static func monthShort(_ d: Date) -> String { d.formatted(.dateTime.month(.abbreviated)) }
    static func monthLetter(_ d: Date) -> String { d.formatted(.dateTime.month(.narrow)) }

    static func inDays(_ n: Int) -> String {
        if n <= 0 { return String(localized: "today") }
        if n == 1 { return String(localized: "tomorrow") }
        return String(localized: "in \(n) days")
    }

    static func subscriptions(_ n: Int) -> String {
        n == 1 ? String(localized: "1 subscription") : String(localized: "\(n) subscriptions")
    }

    static func remind(_ days: Int) -> String {
        if days < 0 { return String(localized: "Off") }
        if days == 0 { return String(localized: "On the day") }
        if days == 1 { return String(localized: "1 day before") }
        return String(localized: "\(days) days before")
    }

    static func time(minutes: Int) -> String {
        var c = DateComponents()
        c.hour = minutes / 60
        c.minute = minutes % 60
        let d = Calendar.current.date(from: c) ?? Date()
        return d.formatted(date: .omitted, time: .shortened)
    }
}
