import SwiftUI
import SwiftData

enum AppTab: Int, CaseIterable, Hashable {
    case wallet, stats, settings

    var title: LocalizedStringKey {
        switch self {
        case .wallet: return "Wallet"
        case .stats: return "Stats"
        case .settings: return "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .wallet: return "wallet.pass"
        case .stats: return "chart.bar"
        case .settings: return "slider.horizontal.3"
        }
    }
}

/// Opens the add / edit sheet.
struct EditorRequest: Identifiable {
    let id = UUID()
    var category: SubCategory? = nil
    var editing: UUID? = nil
    /// Opens straight into voice quick add.
    var quick = false
}

struct RootView: View {
    @Environment(RatesStore.self) private var rates
    @Environment(CloudStatus.self) private var cloud
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorScheme) private var scheme
    @Query(sort: \Subscription.createdAt) private var all: [Subscription]
    @AppStorage(Prefs.mainCurrency) private var mainCurrency = Prefs.defaultCurrency

    @State private var tab: AppTab = .wallet
    @State private var detailOpen = false
    @State private var editor: EditorRequest?
    @State private var updatePrompt: AppUpdate.Info?

    private var infos: [SubInfo] {
        all.filter { !$0.isArchived }.map { SubInfo($0, rates: rates, mainCurrency: mainCurrency) }
    }

    /// Changes whenever any record changes; drives folder sync.
    private var syncKey: String {
        all.map { "\($0.id)@\($0.updatedAt.timeIntervalSince1970)" }.joined(separator: ";")
    }

    private var reminderKey: String {
        all.map { "\($0.id)|\($0.anchorDate.timeIntervalSince1970)|\($0.cycleRaw)|\($0.remindDays)|\($0.price)|\($0.isArchived)|\($0.name)" }
            .joined(separator: ";")
    }

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 700
            ZStack(alignment: wide ? .top : .bottom) {
                Group {
                    switch tab {
                    case .wallet:
                        WalletView(subs: infos, wide: wide, detailOpen: $detailOpen,
                                   onAdd: { cat in editor = EditorRequest(category: cat) },
                                   onQuickAdd: { editor = EditorRequest(quick: true) },
                                   onEdit: { id in editor = EditorRequest(editing: id) })
                    case .stats:
                        StatsView(subs: infos, wide: wide)
                    case .settings:
                        SettingsView(all: all, subs: infos, wide: wide)
                    }
                }
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 14)), removal: .opacity))
                .id(tab)

                TabBar(tab: $tab)
                    .padding(.bottom, wide ? 0 : 2)
                    .padding(.top, wide ? 2 : 0)
                    .opacity(detailOpen ? 0 : 1)
                    .offset(y: detailOpen ? (wide ? -90 : 100) : 0)
                    .allowsHitTesting(!detailOpen)
                    .animation(.spring(response: 0.5, dampingFraction: 0.85), value: detailOpen)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(tab == .wallet ? Theme.walletBackground(scheme) : Theme.groupedBackground(scheme))
        .sheet(item: $editor) { req in
            SubscriptionEditor(request: req)
                .environment(rates)
                .environment(cloud)
        }
        .task { await rates.refresh() }
        .task {
            await AppUpdate.shared.check()
            updatePrompt = AppUpdate.shared.unannounced
        }
        .alert(Text("Update Available"), isPresented: Binding(get: { updatePrompt != nil }, set: { if !$0 { updatePrompt = nil } }),
               presenting: updatePrompt) { info in
            Button("Later", role: .cancel) { AppUpdate.shared.dismiss(info) }
            Button("View") {
                AppUpdate.shared.dismiss(info)
                withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { tab = .settings }
            }
        } message: { info in
            Text(verbatim: String(localized: "SubWallet build \(info.build) is available.") + "\n\n"
                 + info.notes.prefix(4).map { "• " + $0 }.joined(separator: "\n"))
        }
        .task(id: all.isEmpty) {
            // ask for notification permission once there is something to remind about
            guard !all.isEmpty, UserDefaults.standard.object(forKey: Prefs.notificationsOn) as? Bool ?? true else { return }
            _ = await Reminders.requestPermission()
            Reminders.reschedule(all)
        }
        .onAppear {
            Reminders.reschedule(all)
            if cloud.mode == .local { FolderSync.shared.startAutomatic(context) }
            if LocalSync.shared.isPaired { LocalSync.shared.start(context) }
        }
        .onChange(of: reminderKey) { _, _ in Reminders.reschedule(all) }
        .onChange(of: tab) { _, _ in detailOpen = false }
        .onChange(of: syncKey) { _, _ in
            if cloud.mode == .local { FolderSync.shared.scheduleSync(context) }
            LocalSync.shared.broadcast()
        }
        .task(id: phase) {
            // while open, keep checking the shared folder / store / Wi-Fi peers for the other device's changes
            guard phase == .active else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if Task.isCancelled { break }
                if FolderSync.shared.isConfigured { await FolderSync.shared.sync(context) }
                if LocalSync.shared.isPaired { LocalSync.shared.refresh(context) }
            }
        }
        .onChange(of: phase) { _, p in
            // pull the other device's changes whenever the app comes to the front
            if p == .active && cloud.mode == .local { FolderSync.shared.scheduleSync(context, delay: 0.3) }
            if p == .active && LocalSync.shared.isPaired { LocalSync.shared.start(context) }
            if p == .active {
                Task { @MainActor in
                    await AppUpdate.shared.check()
                    if updatePrompt == nil { updatePrompt = AppUpdate.shared.unannounced }
                }
            }
            if p == .background { LocalSync.shared.stop() }
        }
    }
}

/// Floating glass tab bar: bottom on iPhone, top on iPad.
struct TabBar: View {
    @Binding var tab: AppTab
    @Environment(\.colorScheme) private var scheme
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppTab.allCases, id: \.self) { t in
                Button {
                    guard tab != t else { return }
                    Haptics.tap()
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) { tab = t }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: t.symbol)
                            .font(.system(size: 19, weight: .medium))
                            .frame(height: 22)
                        Text(t.title)
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                    .frame(width: 88, height: 52)
                    .foregroundStyle(tab == t ? Theme.accent(scheme) : Color.primary)
                    .background {
                        if tab == t {
                            Capsule()
                                .fill(Color.primary.opacity(scheme == .dark ? 0.14 : 0.07))
                                .matchedGeometryEffect(id: "pill", in: ns)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == t ? .isSelected : [])
            }
        }
        .padding(5)
        .glass(Capsule())
    }
}
