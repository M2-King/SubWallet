import SwiftUI
import SwiftData

@main
struct SubWalletApp: App {
    @State private var rates = RatesStore()
    @AppStorage(Prefs.appearance) private var appearance = "system"

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(rates)
                .preferredColorScheme(appearance == "dark" ? .dark : (appearance == "light" ? .light : nil))
                .tint(Color("AccentColor"))
        }
        .modelContainer(for: Subscription.self)
    }
}
