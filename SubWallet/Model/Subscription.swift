import Foundation
import SwiftData

/// A subscription as stored on device (SwiftData).
@Model
final class Subscription {
    var id: UUID = UUID()
    var name: String = ""
    /// Catalog id of the service this came from ("" for a custom one).
    var serviceID: String = ""
    var price: Double = 0
    var currency: String = "USD"
    var cycleRaw: String = BillingCycle.month.rawValue
    /// Any real billing date; every other date is derived by stepping the cycle from here.
    var anchorDate: Date = Date()
    var categoryRaw: String = SubCategory.other.rawValue
    var colorHex: String = "#1F1F21"
    var paymentMethod: String = ""
    /// Days before renewal to remind; -1 means no reminder.
    var remindDays: Int = 1
    var isArchived: Bool = false
    var notes: String = ""
    var createdAt: Date = Date()
    /// Last local edit; used to merge with other devices (newest wins).
    var updatedAt: Date = Date()

    init(id: UUID = UUID(), name: String, serviceID: String = "", price: Double, currency: String,
         cycle: BillingCycle, anchorDate: Date, category: SubCategory, colorHex: String,
         paymentMethod: String = "", remindDays: Int = 1, isArchived: Bool = false, notes: String = "",
         createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.serviceID = serviceID
        self.price = price
        self.currency = currency
        self.cycleRaw = cycle.rawValue
        self.anchorDate = anchorDate
        self.categoryRaw = category.rawValue
        self.colorHex = colorHex
        self.paymentMethod = paymentMethod
        self.remindDays = remindDays
        self.isArchived = isArchived
        self.notes = notes
        self.createdAt = createdAt
    }

    /// Marks the record as changed so sync knows this copy is the newest.
    func touch() { updatedAt = Date() }

    var cycle: BillingCycle {
        get { BillingCycle.from(cycleRaw) }
        set { cycleRaw = newValue.rawValue }
    }

    var category: SubCategory {
        get { SubCategory.from(categoryRaw) }
        set { categoryRaw = newValue.rawValue }
    }
}

/// Billing maths on plain values, shared by every screen.
enum Billing {
    static var calendar: Calendar { Calendar.current }

    static func today() -> Date { calendar.startOfDay(for: Date()) }

    /// Index k such that step(anchor, k) is the first billing date on or after `day`.
    static func nextIndex(anchor: Date, cycle: BillingCycle, onOrAfter day: Date) -> Int {
        let a = calendar.startOfDay(for: anchor)
        let d = calendar.startOfDay(for: day)
        // rough jump, then walk to the exact index
        let approxDays = d.timeIntervalSince(a) / 86_400
        let periodDays = 365.25 / cycle.perYear
        var k = Int((approxDays / periodDays).rounded(.down)) - 1
        while calendar.startOfDay(for: cycle.step(a, k)) < d { k += 1 }
        while k > Int.min / 2, calendar.startOfDay(for: cycle.step(a, k - 1)) >= d { k -= 1 }
        return k
    }

    static func next(anchor: Date, cycle: BillingCycle, from day: Date = today()) -> Date {
        let a = calendar.startOfDay(for: anchor)
        return calendar.startOfDay(for: cycle.step(a, nextIndex(anchor: a, cycle: cycle, onOrAfter: day)))
    }

    /// The billing date before the next one: when the current period started. Counted from the
    /// anchor (not back from the next date) so the 29th–31st never drift in short months.
    static func previous(anchor: Date, cycle: BillingCycle, from day: Date = today()) -> Date {
        let a = calendar.startOfDay(for: anchor)
        return calendar.startOfDay(for: cycle.step(a, nextIndex(anchor: a, cycle: cycle, onOrAfter: day) - 1))
    }

    /// The next `count` billing dates, starting with the next one.
    static func upcoming(anchor: Date, cycle: BillingCycle, count: Int, from day: Date = today()) -> [Date] {
        let a = calendar.startOfDay(for: anchor)
        let k = nextIndex(anchor: a, cycle: cycle, onOrAfter: day)
        return (0..<max(0, count)).map { calendar.startOfDay(for: cycle.step(a, k + $0)) }
    }

    /// All billing dates in [start, end).
    static func occurrences(anchor: Date, cycle: BillingCycle, from start: Date, to end: Date) -> [Date] {
        let a = calendar.startOfDay(for: anchor)
        var k = nextIndex(anchor: a, cycle: cycle, onOrAfter: start)
        var out: [Date] = []
        var guardCount = 0
        while guardCount < 400 {
            let d = calendar.startOfDay(for: cycle.step(a, k))
            if d >= end { break }
            out.append(d)
            k += 1
            guardCount += 1
        }
        return out
    }

    static func days(from a: Date, to b: Date) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: a), to: calendar.startOfDay(for: b)).day ?? 0
    }
}

/// An immutable, display-ready view of one subscription for the current day,
/// with amounts already converted to the user's main currency.
struct SubInfo: Identifiable, Hashable {
    let id: UUID
    let name: String
    let serviceID: String
    let price: Double
    let currency: String
    let cycle: BillingCycle
    let category: SubCategory
    let colorHex: String
    let paymentMethod: String
    let remindDays: Int
    let notes: String
    let anchorDate: Date
    let next: Date
    let previous: Date
    let daysLeft: Int
    let cycleLength: Int
    let elapsed: Int
    /// Price converted to the main currency.
    let mainPrice: Double
    let monthly: Double
    let yearly: Double
    let chargesSoFar: Int

    var isDue: Bool { daysLeft <= 3 }
    var progress: Double { cycleLength > 0 ? min(1, Double(elapsed) / Double(cycleLength)) : 0 }

    init(_ s: Subscription, rates: RatesStore, mainCurrency: String, today: Date = Billing.today()) {
        id = s.id
        name = s.name
        serviceID = s.serviceID
        price = s.price
        currency = s.currency
        cycle = s.cycle
        category = s.category
        colorHex = s.colorHex
        paymentMethod = s.paymentMethod
        remindDays = s.remindDays
        notes = s.notes
        anchorDate = s.anchorDate
        let n = Billing.next(anchor: s.anchorDate, cycle: s.cycle, from: today)
        next = n
        let p = Billing.previous(anchor: s.anchorDate, cycle: s.cycle, from: today)
        previous = p
        cycleLength = max(1, Billing.days(from: p, to: n))
        daysLeft = max(0, Billing.days(from: today, to: n))
        elapsed = max(0, cycleLength - daysLeft)
        mainPrice = rates.convert(s.price, from: s.currency, to: mainCurrency)
        monthly = mainPrice * s.cycle.perMonth
        yearly = mainPrice * s.cycle.perYear
        let anchorDay = Billing.calendar.startOfDay(for: s.anchorDate)
        if anchorDay > today {
            chargesSoFar = 0
        } else {
            // occurrence 0 is the anchor itself, so the index of the first one after today is the count so far
            let tomorrow = Billing.calendar.date(byAdding: .day, value: 1, to: today) ?? today
            chargesSoFar = max(0, Billing.nextIndex(anchor: anchorDay, cycle: s.cycle, onOrAfter: tomorrow))
        }
    }

    static func == (l: SubInfo, r: SubInfo) -> Bool { l.id == r.id && l.next == r.next && l.price == r.price && l.name == r.name && l.colorHex == r.colorHex && l.category == r.category && l.mainPrice == r.mainPrice }
    func hash(into h: inout Hasher) { h.combine(id) }
}
