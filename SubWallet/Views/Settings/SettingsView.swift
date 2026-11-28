import SwiftUI
import SwiftData
import UIKit

/// Settings: a short overview; each group opens its own page.
struct SettingsView: View {
    let all: [Subscription]
    let subs: [SubInfo]
    let wide: Bool

    @Environment(RatesStore.self) private var rates
    @Environment(CloudStatus.self) private var cloud
    @Environment(\.colorScheme) private var scheme
    @AppStorage(Prefs.mainCurrency) private var mainCurrency = Prefs.defaultCurrency
    @AppStorage(Prefs.notificationsOn) private var notificationsOn = true
    @AppStorage(Prefs.defaultRemind) private var defaultRemind = 1
    @AppStorage(Prefs.remindMinutes) private var remindMinutes = 9 * 60
    @AppStorage(Prefs.appearance) private var appearance = "system"
    @AppStorage(Prefs.appIcon) private var appIcon = "classic"

    @State private var page: Page?

    enum Page: String, Identifiable {
        case reminders, appearance, currency, sync, data
        var id: String { rawValue }
    }

    private var update: AppUpdate { AppUpdate.shared }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Settings")
                    .font(.system(size: 34, weight: .bold))
                    .tracking(-0.4)
                    .padding(.horizontal, 20)

                hero
                    .padding(.horizontal, 16)
                    .padding(.top, 14)

                if let info = update.available {
                    SettingsHeader("Update")
                    UpdateCard(info: info)
                }

                SettingsHeader("General")
                SettingsCard {
                    SettingsLinkRow(symbol: "bell.fill", hex: "#E0352B", title: "Reminders", value: reminderSummary, first: true) {
                        open(.reminders)
                    }
                    SettingsLinkRow(symbol: "paintbrush.fill", hex: "#5856D6", title: "Appearance", value: appearanceSummary) {
                        open(.appearance)
                    }
                    SettingsLinkRow(symbol: "dollarsign.circle.fill", hex: "#248A3D", title: "Currency", value: mainCurrency) {
                        open(.currency)
                    }
                }

                SettingsHeader("Sync & Data")
                SettingsCard {
                    SettingsLinkRow(symbol: "arrow.triangle.2.circlepath", hex: "#0A84FF", title: "Sync",
                                    value: SyncSettingsPage.summary(cloud: cloud), first: true) {
                        open(.sync)
                    }
                    SettingsLinkRow(symbol: "archivebox.fill", hex: "#6E6E73", title: "Data & Backup",
                                    value: Fmt.subscriptions(all.filter { !$0.isArchived }.count)) {
                        open(.data)
                    }
                }

                SettingsHeader("About")
                SettingsCard {
                    Button {
                        Haptics.tap()
                        Task { @MainActor in await update.check(force: true) }
                    } label: {
                        SettingsRow("info.circle.fill", "#8E8E93", "Version", first: true) {
                            if case .checking = update.state { ProgressView().controlSize(.small) }
                            Text(verbatim: versionText).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                SettingsFootnote(verbatim: aboutNote)
            }
            .frame(maxWidth: wide ? 640 : .infinity, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.top, wide ? 76 : 8)
            .padding(.bottom, wide ? 40 : 110)
        }
        .background(Theme.groupedBackground(scheme))
        .task { await update.check() }
        .sheet(item: $page) { p in
            Group {
                switch p {
                case .reminders: ReminderSettingsPage(all: all, subs: subs)
                case .appearance: AppearanceSettingsPage()
                case .currency: CurrencySettingsPage()
                case .sync: SyncSettingsPage()
                case .data: DataSettingsPage(all: all)
                }
            }
            .environment(rates)
            .environment(cloud)
        }
    }

    private func open(_ p: Page) {
        Haptics.tap()
        page = p
    }

    // MARK: - Summaries

    private var reminderSummary: String {
        guard notificationsOn else { return String(localized: "Off") }
        return Fmt.remind(defaultRemind) + " · " + Fmt.time(minutes: remindMinutes)
    }

    private var appearanceSummary: String {
        switch appearance {
        case "light": return String(localized: "Light")
        case "dark": return String(localized: "Dark")
        default: return String(localized: "Auto")
        }
    }

    private var versionText: String {
        let base = "\(AppUpdate.currentVersion) (\(AppUpdate.currentBuild))"
        switch update.state {
        case .upToDate: return base + " · " + String(localized: "Up to date")
        case .available(let info): return base + " · " + String(localized: "Build \(info.build) available")
        default: return base
        }
    }

    private var aboutNote: String {
        if case .failed(let msg) = update.state {
            return String(localized: "Couldn’t check for updates: \(msg)")
        }
        return String(localized: "SubWallet checks GitHub for a newer build when it opens. Tap Version to check now.")
    }

    // MARK: - Hero

    private var hero: some View {
        let top = subs.sorted { $0.monthly > $1.monthly }.prefix(5)
        return ZStack(alignment: .topLeading) {
            CardBackground(hex: "#1F2A44")
            HStack(spacing: 12) {
                Image(AppIconChoice.from(appIcon).preview)
                    .resizable()
                    .frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 9.5, style: .continuous))
                VStack(alignment: .leading, spacing: 0) {
                    Text("SubWallet").font(.system(size: 17, weight: .semibold))
                    Text(subs.count == 1 ? String(localized: "1 active subscription") : String(localized: "\(subs.count) active subscriptions"))
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.78))
                }
            }
            .padding(.leading, 20)
            .padding(.top, 18)

            VStack(alignment: .leading, spacing: 0) {
                Spacer()
                Text("This month").font(.system(size: 13)).foregroundStyle(.white.opacity(0.78))
                Text(Fmt.money(Aggregate.totalMonthly(subs), mainCurrency))
                    .font(.system(size: 32, weight: .bold))
                    .tracking(-0.8)
                    .contentTransition(.numericText())
            }
            .padding(.leading, 20)
            .padding(.bottom, 18)

            HStack(spacing: -9) {
                ForEach(Array(top.enumerated()), id: \.element.id) { k, s in
                    ServiceIcon(serviceID: s.serviceID, name: s.name, tileHex: s.colorHex, size: 30)
                        .overlay(RoundedRectangle(cornerRadius: 30 * 0.235, style: .continuous).strokeBorder(.white.opacity(0.9), lineWidth: 2))
                        .zIndex(Double(10 - k))
                }
            }
            .environment(\.layoutDirection, .rightToLeft)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(.trailing, 18)
            .padding(.bottom, 22)
        }
        .foregroundStyle(.white)
        .frame(height: 170)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.16), radius: 14, y: 8)
    }
}

/// Alternate app icons.
enum AppIconChoice: String, CaseIterable, Identifiable {
    case classic, graphite, paper, night

    var id: String { rawValue }

    static func from(_ raw: String) -> AppIconChoice { AppIconChoice(rawValue: raw) ?? .classic }

    var title: LocalizedStringKey {
        switch self {
        case .classic: return "Classic"
        case .graphite: return "Graphite"
        case .paper: return "Paper"
        case .night: return "Night"
        }
    }

    var preview: String {
        switch self {
        case .classic: return "IconPreview-Classic"
        case .graphite: return "IconPreview-Graphite"
        case .paper: return "IconPreview-Paper"
        case .night: return "IconPreview-Night"
        }
    }

    var iconName: String? {
        switch self {
        case .classic: return nil
        case .graphite: return "AppIcon-Graphite"
        case .paper: return "AppIcon-Paper"
        case .night: return "AppIcon-Night"
        }
    }

    func apply() {
        guard UIApplication.shared.supportsAlternateIcons else { return }
        UIApplication.shared.setAlternateIconName(iconName) { _ in }
    }
}

/// Archived subscriptions: restore or delete.
struct ArchivedList: View {
    let all: [Subscription]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    var body: some View {
        let archived = all.filter(\.isArchived)
        NavigationStack {
            List {
                if archived.isEmpty {
                    Text("Nothing archived").foregroundStyle(.secondary)
                }
                ForEach(archived) { s in
                    HStack(spacing: 12) {
                        ServiceIcon(serviceID: s.serviceID, name: s.name, tileHex: s.colorHex, size: 34)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.name)
                            Text(Fmt.money(s.price, s.currency) + " " + s.cycle.per)
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Restore") {
                            Haptics.success()
                            s.isArchived = false
                            s.touch()
                            try? context.save()
                        }
                        .buttonStyle(.bordered)
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            FolderSync.recordDeletion(s.id)
                            context.delete(s)
                            try? context.save()
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
            .navigationTitle(Text("Archived"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

/// What the installed build was signed with, so sync problems can be diagnosed.
struct SigningDetails: View {
    let mode: SyncMode
    let automatic: FolderSync.AutoSync?
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    private var method: String {
        switch mode {
        case .cloudKit(let id): return "CloudKit (\(id))"
        case .local:
            switch automatic {
            case .some(.keyValue(let id)): return String(localized: "iCloud key-value storage") + " (\(id))"
            case .some(.documents(let id)): return String(localized: "iCloud Documents") + " (\(id))"
            case .none: return String(localized: "iCloud Drive folder you choose")
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Sync method", value: method)
                }
                Section {
                    item("Bundle ID", SignedEntitlements.bundleID)
                    item("Team ID", SignedEntitlements.teamID)
                    item("App Groups", SignedEntitlements.appGroups)
                    item("iCloud containers", SignedEntitlements.iCloudContainers)
                    item("iCloud services", SignedEntitlements.iCloudServices)
                    item("iCloud Documents", SignedEntitlements.documentContainers)
                    item("iCloud key-value store", SignedEntitlements.keyValueStore)
                    item("Push", SignedEntitlements.pushEnvironment)
                } header: {
                    Text("Entitlements in this signature")
                } footer: {
                    Text("Automatic iCloud sync needs one of: an iCloud container with CloudKit, an iCloud Documents container, or an iCloud key-value store. If your signing tool has an iCloud option, turn it on and sign again.")
                }
                Section {
                    Button(copied ? String(localized: "Copied") : String(localized: "Copy Details")) {
                        UIPasteboard.general.string = "Sync method: \(method)\n" + SignedEntitlements.report
                        Haptics.success()
                        copied = true
                    }
                }
            }
            .navigationTitle(Text("Signing Details"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private func item(_ key: LocalizedStringKey, _ value: String?) -> some View {
        LabeledContent(key) {
            Text(value ?? "—").foregroundStyle(.secondary).textSelection(.enabled)
        }
    }

    private func item(_ key: LocalizedStringKey, _ values: [String]) -> some View {
        LabeledContent(key) {
            Text(values.isEmpty ? "—" : values.joined(separator: "\n"))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }
}
