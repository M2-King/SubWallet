import UIKit

/// Haptic feedback, gated by the "Haptics" switch in Settings.
enum Haptics {
    private static var enabled: Bool {
        UserDefaults.standard.object(forKey: Prefs.haptics) as? Bool ?? true
    }
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let selection = UISelectionFeedbackGenerator()
    private static let notify = UINotificationFeedbackGenerator()

    static func prepare() {
        guard enabled else { return }
        selection.prepare()
        rigid.prepare()
    }
    /// One detent while sliding through cards.
    static func tick() { if enabled { selection.selectionChanged(); selection.prepare() } }
    /// Long-press engaged.
    static func engage() { if enabled { rigid.impactOccurred(intensity: 0.85) } }
    static func tap() { if enabled { light.impactOccurred() } }
    static func open() { if enabled { medium.impactOccurred(intensity: 0.7) } }
    static func success() { if enabled { notify.notificationOccurred(.success) } }
    static func warning() { if enabled { notify.notificationOccurred(.warning) } }
}

/// UserDefaults keys for app-wide preferences.
enum Prefs {
    static let mainCurrency = "pref.mainCurrency"
    static let notificationsOn = "pref.notificationsOn"
    static let defaultRemind = "pref.defaultRemindDays"
    static let remindMinutes = "pref.remindMinutes"
    static let appearance = "pref.appearance"
    static let haptics = "pref.haptics"
    static let appIcon = "pref.appIcon"
    /// Speech recognition language for voice quick add ("" = follow the system).
    static let speechLanguage = "pref.speechLanguage"

    static var defaultCurrency: String {
        let code = Locale.current.currency?.identifier ?? "USD"
        return RatesStore.supported.contains(code) ? code : "USD"
    }
}
