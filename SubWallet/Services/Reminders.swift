import Foundation
import UserNotifications

/// Schedules one local notification per active subscription for its next renewal.
enum Reminders {
    static let prefix = "renewal."

    static func requestPermission() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        default:
            return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        }
    }

    /// Title for the reminder, also used by the live preview in Settings.
    static func title(name: String, daysBefore: Int) -> String {
        switch daysBefore {
        case ..<1: return String(localized: "\(name) renews today")
        case 1: return String(localized: "\(name) renews tomorrow")
        default: return String(localized: "\(name) renews in \(daysBefore) days")
        }
    }

    static func body(amount: String, date: Date) -> String {
        String(localized: "\(amount) will be charged on \(Fmt.short(date)).")
    }

    private struct Item {
        let id: UUID
        let name: String
        let price: Double
        let currency: String
        let anchor: Date
        let cycle: BillingCycle
        let remindDays: Int
    }

    /// Replaces every pending renewal reminder with a fresh set.
    static func reschedule(_ subs: [Subscription]) {
        let d = UserDefaults.standard
        let enabled = d.object(forKey: Prefs.notificationsOn) as? Bool ?? true
        let minutes = d.object(forKey: Prefs.remindMinutes) as? Int ?? 9 * 60
        // copy plain values out of the models before leaving the main thread
        let items = subs.filter { !$0.isArchived && $0.remindDays >= 0 }.map {
            Item(id: $0.id, name: $0.name, price: $0.price, currency: $0.currency,
                 anchor: $0.anchorDate, cycle: $0.cycle, remindDays: $0.remindDays)
        }
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            let old = pending.map(\.identifier).filter { $0.hasPrefix(Reminders.prefix) }
            center.removePendingNotificationRequests(withIdentifiers: old)
            guard enabled else { return }
            let cal = Calendar.current
            let now = Date()
            for s in items {
                var renewal = Billing.next(anchor: s.anchor, cycle: s.cycle)
                var fire = Reminders.fireDate(renewal: renewal, days: s.remindDays, minutes: minutes, cal: cal)
                if fire <= now {
                    renewal = cal.startOfDay(for: s.cycle.step(renewal, 1))
                    fire = Reminders.fireDate(renewal: renewal, days: s.remindDays, minutes: minutes, cal: cal)
                }
                let content = UNMutableNotificationContent()
                content.title = Reminders.title(name: s.name, daysBefore: s.remindDays)
                content.body = Reminders.body(amount: Fmt.money(s.price, s.currency), date: renewal)
                content.sound = .default
                content.threadIdentifier = "renewals"
                let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                center.add(UNNotificationRequest(identifier: Reminders.prefix + s.id.uuidString, content: content, trigger: trigger))
            }
        }
    }

    static func fireDate(renewal: Date, days: Int, minutes: Int, cal: Calendar) -> Date {
        let day = cal.date(byAdding: .day, value: -max(0, days), to: cal.startOfDay(for: renewal)) ?? renewal
        return cal.date(byAdding: .minute, value: minutes, to: day) ?? day
    }
}
