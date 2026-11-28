import SwiftUI
import SwiftData
import UIKit
import UniformTypeIdentifiers
import CloudKit

// MARK: - Reminders

struct ReminderSettingsPage: View {
    let all: [Subscription]
    let subs: [SubInfo]

    @Environment(\.colorScheme) private var scheme
    @Environment(\.openURL) private var openURL
    @AppStorage(Prefs.notificationsOn) private var notificationsOn = true
    @AppStorage(Prefs.defaultRemind) private var defaultRemind = 1
    @AppStorage(Prefs.remindMinutes) private var remindMinutes = 9 * 60
    @AppStorage(Prefs.appIcon) private var appIcon = "classic"
    @State private var permissionDenied = false

    private var previewSub: SubInfo? {
        let sorted = subs.sorted { $0.daysLeft < $1.daysLeft }
        return sorted.first { $0.daysLeft >= max(0, defaultRemind) } ?? sorted.first
    }

    var body: some View {
        SettingsPage("Reminders") {
            SettingsHeader("Preview", first: true)
            lockScreen
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 16)

            SettingsHeader("Reminders")
            SettingsCard {
                SettingsRow("bell.fill", "#E0352B", "Notifications", first: true) {
                    Toggle("", isOn: $notificationsOn).labelsHidden()
                }
                SettingsRow("calendar", "#E07A00", "Remind Me") {
                    Picker("", selection: $defaultRemind) {
                        Text("On the day").tag(0)
                        Text("1 day before").tag(1)
                        Text("3 days before").tag(3)
                        Text("7 days before").tag(7)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
                SettingsRow("clock.fill", "#E07A00", "Reminder Time") {
                    DatePicker("", selection: Binding(get: {
                        Calendar.current.date(bySettingHour: remindMinutes / 60, minute: remindMinutes % 60, second: 0, of: Date()) ?? Date()
                    }, set: { d in
                        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                        remindMinutes = (c.hour ?? 9) * 60 + (c.minute ?? 0)
                    }), displayedComponents: .hourAndMinute)
                    .labelsHidden()
                }
            }
            SettingsFootnote("New subscriptions use this reminder. You can change it for each subscription when you edit it.")
        }
        .alert(Text("Notifications are turned off"), isPresented: $permissionDenied) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Allow notifications for SubWallet in Settings to get renewal reminders.")
        }
        .onChange(of: notificationsOn) { _, on in
            if on {
                Task { @MainActor in
                    let ok = await Reminders.requestPermission()
                    if !ok { permissionDenied = true }
                    Reminders.reschedule(all)
                }
            } else {
                Reminders.reschedule(all)
            }
        }
        .onChange(of: remindMinutes) { _, _ in Reminders.reschedule(all) }
    }

    private var lockScreen: some View {
        let s = previewSub
        let fire = s.map { Reminders.fireDate(renewal: $0.next, days: defaultRemind, minutes: remindMinutes, cal: .current) } ?? Date()
        let showing = notificationsOn && defaultRemind >= 0
        return ZStack {
            LinearGradient(colors: [Color(hex: "#3A2350"), Color(hex: "#1F2A44")], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [Color(hex: "#8E2C48"), .clear], center: .topLeading, startRadius: 0, endRadius: 260)
            RadialGradient(colors: [Color(hex: "#2E5B85"), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 260)
            VStack(spacing: 0) {
                Text(fire.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                    .font(.system(size: 14, weight: .semibold))
                Text(fire.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute(.twoDigits)))
                    .font(.system(size: 58, weight: .bold, design: .rounded))
                    .tracking(-1.5)
            }
            .foregroundStyle(.white.opacity(0.92))
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, 16)

            if let s {
                HStack(spacing: 10) {
                    Image(AppIconChoice.from(appIcon).preview)
                        .resizable()
                        .frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        HStack {
                            Text(Reminders.title(name: s.name, daysBefore: max(0, defaultRemind)))
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("now").font(.system(size: 13)).foregroundStyle(.secondary)
                        }
                        Text(Reminders.body(amount: Fmt.money(s.price, s.currency), date: s.next))
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    ServiceIcon(serviceID: s.serviceID, name: s.name, tileHex: s.colorHex, size: 34)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 11)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(12)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .opacity(showing ? 1 : 0)
                .offset(y: showing ? 0 : 16)
                .scaleEffect(showing ? 1 : 0.94)
                .animation(.spring(response: 0.45, dampingFraction: 0.8), value: showing)
            }
            if !notificationsOn {
                Text("Notifications are off")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 34)
                    .transition(.opacity)
            }
        }
        .frame(height: 196)
        .clipped()
        .animation(.easeOut(duration: 0.25), value: notificationsOn)
    }
}

// MARK: - Appearance

struct AppearanceSettingsPage: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openURL) private var openURL
    @AppStorage(Prefs.appearance) private var appearance = "system"
    @AppStorage(Prefs.haptics) private var haptics = true
    @AppStorage(Prefs.appIcon) private var appIcon = "classic"

    var body: some View {
        SettingsPage("Appearance") {
            SettingsHeader("Appearance", first: true)
            SettingsCard {
                Picker("Appearance", selection: $appearance) {
                    Label("Auto", systemImage: "circle.lefthalf.filled").tag("system")
                    Label("Light", systemImage: "sun.max").tag("light")
                    Label("Dark", systemImage: "moon").tag("dark")
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .onChange(of: appearance) { _, _ in Haptics.tap() }
                SettingsRow("iphone.radiowaves.left.and.right", "#5856D6", "Haptics") {
                    Toggle("", isOn: $haptics).labelsHidden()
                }
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                } label: {
                    SettingsRow("globe", "#0A66E0", "Language") {
                        Text(Locale.current.localizedString(forIdentifier: Locale.preferredLanguages.first ?? "en") ?? "English")
                            .foregroundStyle(.secondary)
                        SettingsChevron()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            SettingsFootnote("SubWallet follows your iPhone language. You can change it in Settings.")

            SettingsHeader("App Icon")
            iconPicker
        }
    }

    private var iconPicker: some View {
        HStack(spacing: 8) {
            ForEach(AppIconChoice.allCases) { choice in
                let on = AppIconChoice.from(appIcon) == choice
                Button {
                    guard !on else { return }
                    Haptics.tap()
                    appIcon = choice.rawValue
                    choice.apply()
                } label: {
                    VStack(spacing: 8) {
                        Image(choice.preview)
                            .resizable()
                            .frame(width: 60, height: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
                            .padding(3)
                            .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(on ? Theme.accent(scheme) : .clear, lineWidth: 2.5))
                            .scaleEffect(on ? 1 : 0.94)
                            .animation(.spring(response: 0.4, dampingFraction: 0.7), value: on)
                        Text(choice.title)
                            .font(.system(size: 12, weight: on ? .semibold : .regular))
                            .foregroundStyle(on ? Theme.accent(scheme) : Color.primary)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 14)
        .padding(.horizontal, 8)
        .background(Theme.cell(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 16)
    }
}

// MARK: - Currency

struct CurrencySettingsPage: View {
    @Environment(RatesStore.self) private var rates
    @Environment(\.colorScheme) private var scheme
    @AppStorage(Prefs.mainCurrency) private var mainCurrency = Prefs.defaultCurrency
    @State private var spin = 0.0

    var body: some View {
        SettingsPage("Currency") {
            SettingsHeader("Currency", first: true)
            SettingsCard {
                SettingsRow("dollarsign.circle.fill", "#248A3D", "Main Currency", first: true) {
                    Picker("", selection: $mainCurrency) {
                        ForEach(RatesStore.supported, id: \.self) { code in
                            Text("\(code) · \(Fmt.currencyName(code))").tag(code)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
                SettingsRow("arrow.triangle.2.circlepath", "#0A66E0", "Exchange Rates") {
                    Button {
                        Haptics.tap()
                        withAnimation(.easeInOut(duration: 0.6)) { spin += 360 }
                        Task { await rates.refresh(force: true) }
                    } label: {
                        HStack(spacing: 6) {
                            Text(ratesLabel).foregroundStyle(.secondary).lineLimit(1)
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.accent(scheme))
                                .rotationEffect(.degrees(spin))
                        }
                        .font(.system(size: 15))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Refresh rates"))
                }
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(rateChips, id: \.self) { chip in
                        Text(chip)
                            .font(.system(size: 13).monospacedDigit())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Theme.fill(scheme), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                .padding(.leading, 59)
                .padding(.trailing, 16)
                .padding(.top, 4)
                .padding(.bottom, 14)
            }
            SettingsFootnote("Totals and stats are shown in the main currency, converted with live exchange rates.")
        }
    }

    private var rateChips: [String] {
        let picks = ["USD", "EUR", "GBP", "CNY", "JPY", "MYR"].filter { $0 != mainCurrency }.prefix(4)
        return picks.map { code in
            let v = rates.convert(1, from: code, to: mainCurrency)
            let s = v < 0.1 ? String(format: "%.4f", v) : String(format: "%.2f", v)
            return "1 \(code) = \(Fmt.symbol(mainCurrency).trimmingCharacters(in: .whitespaces))\(s)"
        }
    }

    private var ratesLabel: String {
        if rates.isLoading { return String(localized: "Updating…") }
        guard let u = rates.updatedAt else { return String(localized: "Offline rates") }
        return String(localized: "Updated \(u.formatted(date: .omitted, time: .shortened))")
    }
}

// MARK: - Sync

struct SyncSettingsPage: View {
    @Environment(CloudStatus.self) private var cloud
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var scheme

    @State private var enteringCode = false
    @State private var codeInput = ""
    @State private var message: String?
    @State private var showSigning = false
    @State private var showServerSetup = false
    @State private var assist: AssistClient.Availability = .checking

    private var folder: FolderSync { FolderSync.shared }
    private var local: LocalSync { LocalSync.shared }

    /// "Connected to iPhone" once another device has synced through the channel.
    static func peerStatus(_ peers: [FolderSync.Peer]) -> String {
        let recent = peers.filter { Date().timeIntervalSince($0.seen) < 60 * 86_400 }
        guard !recent.isEmpty else { return String(localized: "This device only") }
        let kinds = Array(Set(recent.map(\.kind))).sorted().joined(separator: ", ")
        return String(localized: "Connected to \(kinds)")
    }

    /// One line for the main Settings screen.
    static func summary(cloud: CloudStatus) -> String {
        let folder = FolderSync.shared
        let local = LocalSync.shared
        if case .cloudKit = cloud.mode { return "iCloud" }
        var parts: [String] = []
        if folder.server != nil { parts.append(String(localized: "Server")) }
        if local.isPaired { parts.append("Wi‑Fi") }
        if folder.automatic != nil || folder.hasFolder { parts.append("iCloud") }
        return parts.isEmpty ? String(localized: "Off") : parts.joined(separator: " · ")
    }

    var body: some View {
        SettingsPage("Sync") {
            if cloud.mode == .local {
                SettingsHeader("Your Server", first: true)
                serverGroup
                    .task(id: folder.server?.baseURL.absoluteString ?? "") {
                        assist = .checking
                        assist = await AssistClient.availability(folder.server)
                    }
                SettingsFootnote(verbatim: serverNote)

                SettingsHeader("Wi‑Fi Sync")
                wifiGroup
                SettingsFootnote(verbatim: wifiNote)

                SettingsHeader("iCloud")
                icloudGroup
                SettingsFootnote(verbatim: icloudNote)
            } else {
                SettingsHeader("iCloud", first: true)
                icloudGroup
                SettingsFootnote(verbatim: icloudNote)

                SettingsHeader("Wi‑Fi Sync")
                wifiGroup
                SettingsFootnote(verbatim: wifiNote)
            }
        }
        .alert(Text("Enter Pairing Code"), isPresented: $enteringCode) {
            TextField("XXXX-XXXX", text: $codeInput)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
            Button("Pair") {
                if local.pair(code: codeInput, context: context) {
                    Haptics.success()
                } else {
                    Haptics.warning()
                    message = String(localized: "That code doesn’t look right. It has 8 letters and digits, like ABCD-2345.")
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Type the code shown in SubWallet on your other device.")
        }
        .alert(Text(message ?? ""), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .sheet(isPresented: $showServerSetup) {
            ServerSetupView(existing: folder.server) { cfg in
                folder.setServer(cfg, context: context)
            }
        }
        .sheet(isPresented: $showSigning) {
            SigningDetails(mode: cloud.mode, automatic: folder.automatic)
        }
    }

    // MARK: own server

    private func lastSynced(_ error: String?, _ date: Date?) -> String {
        if let error { return " " + error }
        if let date { return " " + String(localized: "Last synced \(date.formatted(.relative(presentation: .named))).") }
        return ""
    }

    private var serverNote: String {
        guard folder.server != nil else {
            return String(localized: "Sync through your own cloud server, from anywhere and on any network. Run the small SubWallet sync server on it (see the server folder in the project), then connect here on each device with the same encryption key.")
        }
        return String(localized: "Syncs when SubWallet opens, after every change and every 30 seconds while it’s open. Data is end-to-end encrypted with your key.")
            + lastSynced(folder.lastError, folder.lastSync)
    }

    private var assistStatus: String {
        switch assist {
        case .checking: return "…"
        case .ready: return String(localized: "OpenClaw · On")
        case .off: return String(localized: "Not set up on the server")
        case .outdated: return String(localized: "Server needs an update")
        case .noServer, .failed: return String(localized: "Unavailable")
        }
    }

    private var serverGroup: some View {
        SettingsCard {
            SettingsRow("server.rack", "#5856D6", "Your Server", first: true) {
                if let cfg = folder.server {
                    Text((cfg.baseURL.host ?? "") + " · " + Self.peerStatus(folder.serverPeers ?? []))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("Off").foregroundStyle(.secondary)
                }
            }
            if folder.server != nil {
                SettingsRow("waveform", "#0A84FF", "Add by Voice") {
                    Text(assistStatus).foregroundStyle(.secondary).lineLimit(1)
                }
                Button { showServerSetup = true } label: {
                    SettingsRow("key.fill", "#FF9F0A", "Address, Token & Key") { SettingsChevron() }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                SettingsActionRow(symbol: "xmark.circle", hex: "#8E8E93", title: "Disconnect Server", destructive: true) {
                    Haptics.tap()
                    folder.setServer(nil, context: context)
                }
            } else {
                SettingsActionRow(symbol: "plus", hex: "#5856D6", title: "Connect Your Server…") {
                    showServerSetup = true
                }
            }
        }
    }

    // MARK: Wi-Fi

    private var wifiStatus: String {
        guard local.isPaired else { return String(localized: "Off") }
        if !local.connected.isEmpty {
            let kinds = Array(Set(local.connected.values)).sorted().joined(separator: ", ")
            return String(localized: "Connected to \(kinds)")
        }
        return local.isRunning ? String(localized: "Searching…") : String(localized: "Paused")
    }

    private var wifiNote: String {
        guard local.isPaired else {
            return String(localized: "Works with any signing. Pair your devices once: create a code on one, enter it on the other. After that they sync by themselves whenever both are open on the same Wi‑Fi.")
        }
        return String(localized: "Enter this code on your other device. Keep both on the same Wi‑Fi with SubWallet open; they find each other and sync automatically. Data between them is encrypted with this code.")
            + lastSynced(local.lastError, local.lastSync)
    }

    private var wifiGroup: some View {
        SettingsCard {
            SettingsRow("wifi", "#34C759", "Wi‑Fi Sync", first: true) {
                if local.isPaired && local.connected.isEmpty && local.isRunning {
                    ProgressView().controlSize(.small)
                }
                Text(wifiStatus).foregroundStyle(.secondary).lineLimit(1)
            }
            if let code = local.code {
                SettingsRow("key.fill", "#FF9F0A", "Pairing Code") {
                    Text(code)
                        .font(.system(size: 17, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                SettingsActionRow(symbol: "wifi.slash", hex: "#8E8E93", title: "Turn Off Wi‑Fi Sync", destructive: true) {
                    Haptics.tap()
                    local.unpair()
                }
            } else {
                SettingsActionRow(symbol: "plus", hex: "#34C759", title: "Create Pairing Code") {
                    Haptics.tap()
                    _ = local.pair(code: LocalSync.newCode(), context: context)
                }
                SettingsActionRow(symbol: "keyboard", hex: "#0A84FF", title: "Enter Pairing Code…") {
                    codeInput = ""
                    enteringCode = true
                }
            }
        }
    }

    // MARK: iCloud

    private var autoPeers: [FolderSync.Peer] {
        switch folder.automatic {
        case .some(.keyValue): return folder.keyValuePeers ?? []
        case .some(.documents): return folder.folderPeers ?? []
        case .none: return []
        }
    }

    private var cloudStatusText: String {
        switch cloud.account {
        case .some(.noAccount): return String(localized: "Sign in to iCloud")
        case .some(.restricted), .some(.temporarilyUnavailable): return String(localized: "Unavailable")
        default: break
        }
        if cloud.isSyncing { return String(localized: "Syncing…") }
        if cloud.lastError != nil { return String(localized: "Waiting to sync") }
        return String(localized: "On")
    }

    private var icloudNote: String {
        switch cloud.mode {
        case .cloudKit:
            var t = String(localized: "Subscriptions sync automatically with every iPhone and iPad signed in to the same Apple Account, including ones added on another device.")
            if let d = cloud.lastSync { t += " " + String(localized: "Last synced \(d.formatted(.relative(presentation: .named))).") }
            return t
        case .local:
            if folder.automatic != nil {
                return String(localized: "Syncs automatically through the iCloud access this build was signed with.")
                    + (folder.hasFolder ? "" : lastSynced(folder.lastError, folder.lastSync))
            }
            if folder.hasFolder {
                return String(localized: "Use the same folder on every device. SubWallet syncs when it opens and after every change.")
                    + lastSynced(folder.lastError, folder.lastSync)
            }
            return String(localized: "This build isn’t signed with iCloud access. You can still sync through a folder in iCloud Drive if your signing allows it; your own server or Wi‑Fi sync works with any signing.")
        }
    }

    private var icloudGroup: some View {
        SettingsCard {
            switch cloud.mode {
            case .cloudKit:
                SettingsRow("icloud.fill", "#0A84FF", "iCloud", first: true) {
                    if cloud.isSyncing { ProgressView().controlSize(.small) }
                    Text(cloudStatusText).foregroundStyle(.secondary)
                }
            case .local:
                SettingsRow("icloud.fill", "#0A84FF", "iCloud", first: true) {
                    Text(folder.automatic != nil ? Self.peerStatus(autoPeers) : String(localized: "Not available"))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if folder.hasFolder {
                    SettingsRow("folder.fill", "#5AC8FA", "Sync Folder") {
                        Text((folder.folderName ?? "") + " · " + Self.peerStatus(folder.folderPeers ?? []))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    SettingsActionRow(symbol: "xmark.icloud", hex: "#8E8E93", title: "Stop Using Folder", destructive: true) {
                        Haptics.tap()
                        folder.clearFolder()
                    }
                } else {
                    SettingsActionRow(symbol: "folder.badge.plus", hex: "#5AC8FA", title: "Choose iCloud Drive Folder…") {
                        FolderPicker.present { url in
                            if folder.setFolder(url) {
                                Haptics.success()
                                Task { @MainActor in
                                    await folder.sync(context)
                                    if let err = folder.lastError {
                                        message = String(localized: "The folder was chosen, but syncing failed: \(err)")
                                    }
                                }
                            } else {
                                Haptics.warning()
                                message = String(localized: "SubWallet can’t use this folder: \(folder.lastError ?? "")")
                            }
                        }
                    }
                }
                if folder.isConfigured {
                    SettingsActionRow(symbol: "arrow.triangle.2.circlepath.icloud", hex: "#248A3D", title: "Sync Now",
                                      busy: folder.isSyncing) {
                        Haptics.tap()
                        Task { @MainActor in await folder.sync(context) }
                    }
                }
            }
            Button { showSigning = true } label: {
                SettingsRow("checkmark.seal.fill", "#6E6E73", "Signing Details") { SettingsChevron() }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - Data

struct DataSettingsPage: View {
    let all: [Subscription]

    @Environment(\.modelContext) private var context
    @State private var exporting = false
    @State private var importing = false
    @State private var exportDoc = BackupDocument(data: Data())
    @State private var showArchived = false
    @State private var message: String?

    var body: some View {
        let archivedCount = all.filter(\.isArchived).count
        SettingsPage("Data & Backup") {
            SettingsHeader("Subscriptions", first: true)
            SettingsCard {
                SettingsRow("square.stack.fill", "#0A84FF", "Active", first: true) {
                    Text("\(all.count - archivedCount)").foregroundStyle(.secondary)
                }
                Button { showArchived = true } label: {
                    SettingsRow("archivebox.fill", "#6E6E73", "Archived") {
                        Text("\(archivedCount)").foregroundStyle(.secondary)
                        SettingsChevron()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                SettingsRow("tag.fill", "#8E44AD", "Categories") {
                    Text("\(SubCategory.allCases.count)").foregroundStyle(.secondary)
                }
            }

            SettingsHeader("Backup")
            SettingsCard {
                SettingsActionRow(symbol: "square.and.arrow.up", hex: "#248A3D", title: "Export Backup (JSON)", first: true) {
                    if let data = try? BackupFile.encoder().encode(BackupFile(subscriptions: all)) {
                        exportDoc = BackupDocument(data: data)
                        exporting = true
                    }
                }
                SettingsActionRow(symbol: "square.and.arrow.down", hex: "#5856D6", title: "Import Backup") {
                    importing = true
                }
            }
            SettingsFootnote("Backups are JSON files you can keep in Files or iCloud Drive.")
        }
        .fileExporter(isPresented: $exporting, document: exportDoc, contentType: .json,
                      defaultFilename: "SubWallet-\(Date().formatted(.iso8601.year().month().day()))") { result in
            if case .success = result { Haptics.success() }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            importBackup(result)
        }
        .alert(Text(message ?? ""), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .sheet(isPresented: $showArchived) {
            ArchivedList(all: all)
        }
    }

    private func importBackup(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let n = try BackupFile.restore(data, into: context)
            Haptics.success()
            message = n == 1 ? String(localized: "Imported 1 subscription.") : String(localized: "Imported \(n) subscriptions.")
        } catch {
            Haptics.warning()
            message = String(localized: "This file is not a SubWallet backup.")
        }
    }
}

// MARK: - Update

/// Shown at the top of Settings while a newer build is available.
struct UpdateCard: View {
    let info: AppUpdate.Info

    @Environment(\.colorScheme) private var scheme
    @State private var sharedFile: SharedFile?
    @State private var message: String?

    private var update: AppUpdate { AppUpdate.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsCard {
                HStack(alignment: .top, spacing: 14) {
                    SettingsIcon(symbol: "arrow.down.app.fill", hex: "#34C759")
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Build \(info.build) is available")
                            .font(.system(size: 17, weight: .semibold))
                        ForEach(Array(info.notes.prefix(6).enumerated()), id: \.offset) { _, line in
                            Text(verbatim: "• " + line)
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                SettingsActionRow(symbol: "square.and.arrow.down.fill", hex: "#0A84FF", title: "Download Build \(info.build)",
                                  busy: update.downloading) {
                    Haptics.tap()
                    Task { @MainActor in
                        await update.download(info)
                        if let file = update.downloadedFile {
                            Haptics.success()
                            sharedFile = SharedFile(url: file)
                        } else if let err = update.downloadError {
                            Haptics.warning()
                            message = err
                        }
                    }
                }
                SettingsActionRow(symbol: "link", hex: "#8E8E93", title: "Copy Download Link") {
                    UIPasteboard.general.string = info.ipa.absoluteString
                    Haptics.success()
                    message = String(localized: "Download link copied. You can paste it into your signing app’s download-from-link option.")
                }
            }
            SettingsFootnote("Open the download in your signing app (such as AllSign), sign it with the same Bundle ID and install it over this version. Your subscriptions and settings stay.")
        }
        .sheet(item: $sharedFile) { file in
            ShareSheet(items: [file.url])
        }
        .alert(Text(message ?? ""), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }
}
