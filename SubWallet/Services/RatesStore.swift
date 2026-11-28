import Foundation
import Observation

/// Live exchange rates from open.er-api.com (base USD), cached on device.
/// Works offline with the last cached rates, or with built-in approximations on first launch.
@Observable
final class RatesStore {
    /// Units of each currency per 1 USD.
    private(set) var rates: [String: Double]
    private(set) var updatedAt: Date?
    private(set) var isLoading = false
    private(set) var lastError: String?

    private let cacheKey = "rates.cache.v1"
    private let cacheDateKey = "rates.cache.date.v1"

    static let supported: [String] = [
        "USD", "EUR", "GBP", "CNY", "JPY", "HKD", "TWD", "KRW", "SGD", "MYR", "AUD", "CAD", "CHF", "INR",
        "THB", "IDR", "PHP", "VND", "NZD", "SEK", "NOK", "DKK", "PLN", "BRL", "MXN", "TRY", "AED", "SAR", "ZAR", "RUB"
    ]

    /// Rough fallback values (per 1 USD) used until the first successful download.
    private static let builtIn: [String: Double] = [
        "USD": 1, "EUR": 0.86, "GBP": 0.75, "CNY": 7.1, "JPY": 152, "HKD": 7.78, "TWD": 31, "KRW": 1400,
        "SGD": 1.3, "MYR": 4.2, "AUD": 1.53, "CAD": 1.39, "CHF": 0.8, "INR": 88, "THB": 32.5, "IDR": 16500,
        "PHP": 58, "VND": 26000, "NZD": 1.75, "SEK": 9.5, "NOK": 10.1, "DKK": 6.4, "PLN": 3.65, "BRL": 5.4,
        "MXN": 18.4, "TRY": 42, "AED": 3.67, "SAR": 3.75, "ZAR": 17.5, "RUB": 80
    ]

    init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: cacheKey), let cached = try? JSONDecoder().decode([String: Double].self, from: data), !cached.isEmpty {
            rates = cached
            updatedAt = d.object(forKey: cacheDateKey) as? Date
        } else {
            rates = RatesStore.builtIn
            updatedAt = nil
        }
    }

    func rate(_ code: String) -> Double { rates[code] ?? RatesStore.builtIn[code] ?? 1 }

    /// Converts between any two supported currencies.
    func convert(_ amount: Double, from: String, to: String) -> Double {
        if from == to { return amount }
        let usd = amount / max(rate(from), 0.000_000_1)
        return usd * rate(to)
    }

    /// Refreshes if the cache is older than 12 hours (or always when forced).
    @MainActor
    func refresh(force: Bool = false) async {
        if isLoading { return }
        if !force, let u = updatedAt, Date().timeIntervalSince(u) < 12 * 3600 { return }
        isLoading = true
        defer { isLoading = false }
        do {
            guard let url = URL(string: "https://open.er-api.com/v6/latest/USD") else { return }
            var req = URLRequest(url: url)
            req.timeoutInterval = 15
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let decoded = try JSONDecoder().decode(ERResponse.self, from: data)
            guard decoded.result == "success", !decoded.rates.isEmpty else { throw URLError(.cannotParseResponse) }
            rates = decoded.rates
            updatedAt = Date()
            lastError = nil
            let d = UserDefaults.standard
            d.set(try? JSONEncoder().encode(decoded.rates), forKey: cacheKey)
            d.set(updatedAt, forKey: cacheDateKey)
        } catch {
            lastError = error.localizedDescription
        }
    }

    private struct ERResponse: Decodable {
        let result: String
        let rates: [String: Double]
    }
}
