import SwiftUI
import SwiftData

@main
struct SubWalletApp: App {
    @State private var rates = RatesStore()
    @State private var cloud: CloudStatus
    @AppStorage(Prefs.appearance) private var appearance = "system"
    private let container: ModelContainer

    init() {
        // CloudKit when this build was signed with iCloud access, otherwise a local store
        let (c, mode) = Store.make()
        container = c
        _cloud = State(initialValue: CloudStatus(mode: mode))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(rates)
                .environment(cloud)
                .preferredColorScheme(appearance == "dark" ? .dark : (appearance == "light" ? .light : nil))
                .tint(Color("AccentColor"))
        }
        .modelContainer(container)
    }
}
