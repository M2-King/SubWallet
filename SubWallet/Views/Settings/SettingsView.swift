import SwiftUI
import SwiftData
import UIKit
import UniformTypeIdentifiers
import CloudKit

struct SettingsView: View {
    let all: [Subscription]
    let subs: [SubInfo]
    let wide: Bool

    @Environment(RatesStore.self) private var rates
    @Environment(CloudStatus.self) private var cloud
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openURL) private var openURL
    @AppStorage(Prefs.mainCurrency) private var mainCurrency = Prefs.defaultCurrency
    @AppStorage(Prefs.notificationsOn) private var notificationsOn = true
    @AppStorage(Prefs.defaultRemind) private var defaultRemind = 1
    @AppStorage(Prefs.remindMinutes) private var remindMinutes = 9 * 60
    @AppStorage(Prefs.appearance) private var appearance = "system"
    @AppStorage(Prefs.haptics) private var haptics = true
    @AppStorage(Prefs.appIcon) private var appIcon = "classic"

    @State private var spin = 0.0
    @State private var exporting = false
    @State private var importing = false
    @State private var importKind: ImportKind = .backup

    enum ImportKind { case backup, folder }

    private var folder: FolderSync { FolderSync.shared }
    private var local: LocalSync { LocalSync.shared }
    private var update: AppUpdate { AppUpdate.shared }
    @State private var sharedFile: SharedFile?
    @State private var enteringCode = false
    @State private var codeInput = ""
    @State private var exportDoc = BackupDocument(data: Data())
    @State private var message: String?
    @State private var showArchived = false
    @State private var showSigning = false
    @State private var showServerSetup = false
    @State private var assist: AssistClient.Availability = .checking
    @State private var permissionDenied = false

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

                if update.available != nil {
                    section("Update")
                    updateGroup
                    noteText(updateNote)
                }

                section("Reminders")
                reminders

                section("App Icon")
                iconPicker

                section("Appearance")
                appearanceGroup
                note("SubWallet follows your iPhone language. You can change it in Settings.")

                section("Currency")
                currencyGroup

                section("iCloud Sync")
                syncGroup
                noteText(syncNote)

                if cloud.mode == .local {
                    section("Your Server")
                    serverGroup
                        .task(id: folder.server?.baseURL.absoluteString ?? "") {
                            assist = .checking
                            assist = await AssistClient.availability(folder.server)
                        }
                    noteText(serverNote)
                }

                section("Wi‑Fi Sync")
                wifiGroup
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
                noteText(wifiNote)

                if update.available == nil {
                    section("Update")
                    updateGroup
                    noteText(updateNote)
                }

                section("Data")
                dataGroup
                note("Backups are JSON files you can keep in Files or iCloud Drive.")

                Text(verbatim: "SubWallet \(AppUpdate.currentVersion) (\(AppUpdate.currentBuild))")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 30)
            }
            .frame(maxWidth: wide ? 640 : .infinity, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.top, wide ? 76 : 8)
            .padding(.bottom, wide ? 40 : 110)
        }
        .background(Theme.groupedBackground(scheme))
        .fileExporter(isPresented: $exporting, document: exportDoc, contentType: .json,
                      defaultFilename: "SubWallet-\(Date().formatted(.iso8601.year().month().day()))") { result in
            if case .success = result { Haptics.success() }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: importKind == .folder ? [.folder] : [.json]) { result in
            switch importKind {
            case .backup:
                importBackup(result)
            case .folder:
                if case .success(let url) = result, folder.setFolder(url) {
                    Haptics.success()
                    // pull every subscription already in iCloud right away
                    Task { @MainActor in await folder.sync(context) }
                }
            }
        }
        .alert(Text(message ?? ""), isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .alert(Text("Notifications are turned off"), isPresented: $permissionDenied) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Allow notifications for SubWallet in Settings to get renewal reminders.")
        }
        .sheet(isPresented: $showArchived) {
            ArchivedList(all: all)
        }
        .sheet(isPresented: $showServerSetup) {
            ServerSetupView(existing: folder.server) { cfg in
                folder.setServer(cfg, context: context)
            }
        }
        .sheet(item: $sharedFile) { file in
            ShareSheet(items: [file.url])
        }
        .task { await update.check() }
        .sheet(isPresented: $showSigning) {
            SigningDetails(mode: cloud.mode, automatic: folder.automatic)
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

    // MARK: - Building blocks

    private func section(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 32)
            .padding(.top, 28)
            .padding(.bottom, 8)
    }

    private func noteText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 32)
            .padding(.top, 7)
    }

    private func note(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 32)
            .padding(.top, 7)
    }

    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .background(Theme.cell(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 16)
    }

    private func iconSquare(_ symbol: String, _ hex: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 29, height: 29)
            .background(Color(hex: hex), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    private func row<Trailing: View>(_ symbol: String, _ hex: String, _ title: LocalizedStringKey, first: Bool = false,
                                     @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 14) {
            iconSquare(symbol, hex)
            HStack(spacing: 8) {
                Text(title).lineLimit(1)
                Spacer(minLength: 8)
                trailing()
            }
            .frame(minHeight: 44)
            .overlay(alignment: .top) {
                if !first { Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 0.5) }
            }
            .padding(.trailing, 16)
        }
        .padding(.leading, 16)
        .font(.system(size: 17))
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

            Label("On this device", systemImage: "lock.fill")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(.white.opacity(0.14), in: Capsule())
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 16)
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
        .frame(height: 190)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.16), radius: 14, y: 8)
    }

    // MARK: - Reminders

    private var previewSub: SubInfo? {
        let sorted = subs.sorted { $0.daysLeft < $1.daysLeft }
        return sorted.first { $0.daysLeft >= max(0, defaultRemind) } ?? sorted.first
    }

    private var reminders: some View {
        let s = previewSub
        let fire = s.map { Reminders.fireDate(renewal: $0.next, days: defaultRemind, minutes: remindMinutes, cal: .current) } ?? Date()
        return VStack(spacing: 0) {
            ZStack {
                LinearGradient(colors: [Color(hex: "#3A2350"), Color(hex: "#1F2A44")], startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [Color(hex: "#8E2C48"), .clear], center: .topLeading, startRadius: 0, endRadius: 260)
                RadialGradient(colors: [Color(hex: "#2E5B85"), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 260)
                VStack(spacing: 0) {
                    Text(fire.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                        .font(.system(size: 14, weight: .semibold))
                    Text(lockTime(fire))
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
                    .opacity(notificationsOn && defaultRemind >= 0 ? 1 : 0)
                    .offset(y: notificationsOn && defaultRemind >= 0 ? 0 : 16)
                    .scaleEffect(notificationsOn && defaultRemind >= 0 ? 1 : 0.94)
                    .animation(.spring(response: 0.45, dampingFraction: 0.8), value: notificationsOn)
                    .animation(.spring(response: 0.45, dampingFraction: 0.8), value: defaultRemind)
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

            row("bell.fill", "#E0352B", "Notifications", first: true) {
                Toggle("", isOn: $notificationsOn).labelsHidden()
            }
            row("calendar", "#E07A00", "Remind Me") {
                Picker("", selection: $defaultRemind) {
                    Text("On the day").tag(0)
                    Text("1 day before").tag(1)
                    Text("3 days before").tag(3)
                    Text("7 days before").tag(7)
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
            row("clock.fill", "#E07A00", "Reminder Time") {
                DatePicker("", selection: Binding(get: {
                    Calendar.current.date(bySettingHour: remindMinutes / 60, minute: remindMinutes % 60, second: 0, of: Date()) ?? Date()
                }, set: { d in
                    let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                    remindMinutes = (c.hour ?? 9) * 60 + (c.minute ?? 0)
                }), displayedComponents: .hourAndMinute)
                .labelsHidden()
            }
        }
        .background(Theme.cell(scheme))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 16)
    }

    private func lockTime(_ d: Date) -> String {
        // lock screen shows the time without the AM/PM marker
        d.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute(.twoDigits))
    }

    // MARK: - App icon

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

    // MARK: - Appearance

    private var appearanceGroup: some View {
        group {
            Picker("Appearance", selection: $appearance) {
                Label("Auto", systemImage: "circle.lefthalf.filled").tag("system")
                Label("Light", systemImage: "sun.max").tag("light")
                Label("Dark", systemImage: "moon").tag("dark")
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .onChange(of: appearance) { _, _ in Haptics.tap() }
            row("iphone.radiowaves.left.and.right", "#5856D6", "Haptics") {
                Toggle("", isOn: $haptics).labelsHidden()
            }
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            } label: {
                row("globe", "#0A66E0", "Language") {
                    Text(Locale.current.localizedString(forIdentifier: Locale.preferredLanguages.first ?? "en") ?? "English")
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Currency

    private var rateChips: [String] {
        let picks = ["USD", "EUR", "GBP", "CNY", "JPY", "MYR"].filter { $0 != mainCurrency }.prefix(4)
        return picks.map { code in
            let v = rates.convert(1, from: code, to: mainCurrency)
            let s = v < 0.1 ? String(format: "%.4f", v) : String(format: "%.2f", v)
            return "1 \(code) = \(Fmt.symbol(mainCurrency).trimmingCharacters(in: .whitespaces))\(s)"
        }
    }

    private var currencyGroup: some View {
        group {
            row("dollarsign.circle.fill", "#248A3D", "Main Currency", first: true) {
                Picker("", selection: $mainCurrency) {
                    ForEach(RatesStore.supported, id: \.self) { code in
                        Text("\(code) · \(Fmt.currencyName(code))").tag(code)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
            row("arrow.triangle.2.circlepath", "#0A66E0", "Exchange Rates") {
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
    }

    private var ratesLabel: String {
        if rates.isLoading { return String(localized: "Updating…") }
        guard let u = rates.updatedAt else { return String(localized: "Offline rates") }
        return String(localized: "Updated \(u.formatted(date: .omitted, time: .shortened))")
    }

    // MARK: - iCloud sync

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

    private var syncNote: String {
        switch cloud.mode {
        case .cloudKit:
            var t = String(localized: "Subscriptions sync automatically with every iPhone and iPad signed in to the same Apple Account, including ones added on another device.")
            if let d = cloud.lastSync { t += " " + String(localized: "Last synced \(d.formatted(.relative(presentation: .named))).") }
            return t
        case .local:
            if let auto = folder.automatic {
                var t: String
                switch auto {
                case .keyValue:
                    t = String(localized: "Syncing automatically through iCloud key-value storage, which this build was signed with. Every iPhone and iPad on the same Apple Account gets the same subscriptions.")
                    if SignedEntitlements.keyValueIsWildcard && (folder.keyValuePeers ?? []).isEmpty {
                        t += " " + String(localized: "“This device only” means no other device has shown up through this storage yet. Your certificate grants it in a shared form, which may not sync between devices; if your other device has been open for a while and this doesn’t change, choose the same iCloud Drive folder on both devices.")
                    }
                case .documents:
                    t = String(localized: "Syncing automatically through this app’s iCloud Documents container, which this build was signed with. Every iPhone and iPad on the same Apple Account gets the same subscriptions.")
                }
                if let err = folder.lastError {
                    t += " " + err
                } else if let d = folder.lastSync {
                    t += " " + String(localized: "Last synced \(d.formatted(.relative(presentation: .named))).")
                }
                return t
            }
            if !folder.isConfigured {
                return String(localized: "This build isn’t signed with iCloud access, so SubWallet syncs through a folder in iCloud Drive. Choose the same folder on your iPhone and iPad; everything already in it is added automatically.")
            }
            var t = String(localized: "Use the same folder on every device. SubWallet syncs when it opens and after every change.")
            if let err = folder.lastError {
                t += " " + err
            } else if let d = folder.lastSync {
                t += " " + String(localized: "Last synced \(d.formatted(.relative(presentation: .named))).")
                if folder.lastAdded > 0 {
                    t += " " + (folder.lastAdded == 1 ? String(localized: "Added 1 subscription from iCloud.") : String(localized: "Added \(folder.lastAdded) subscriptions from iCloud."))
                }
            }
            return t
        }
    }

    private var autoPeers: [FolderSync.Peer] {
        switch folder.automatic {
        case .some(.keyValue): return folder.keyValuePeers ?? []
        case .some(.documents): return folder.folderPeers ?? []
        case .none: return []
        }
    }

    /// "Connected to iPhone" once another device has synced through the channel.
    private func peerStatus(_ peers: [FolderSync.Peer]) -> String {
        let recent = peers.filter { Date().timeIntervalSince($0.seen) < 60 * 86_400 }
        guard !recent.isEmpty else { return String(localized: "This device only") }
        let kinds = Array(Set(recent.map(\.kind))).sorted().joined(separator: ", ")
        return String(localized: "Connected to \(kinds)")
    }

    private var syncGroup: some View {
        group {
            switch cloud.mode {
            case .cloudKit:
                row("icloud.fill", "#0A84FF", "iCloud", first: true) {
                    if cloud.isSyncing { ProgressView().controlSize(.small) }
                    Text(cloudStatusText).foregroundStyle(.secondary)
                }
            case .local:
                if folder.automatic != nil {
                    row("icloud.fill", "#0A84FF", "iCloud", first: true) {
                        Text(peerStatus(autoPeers))
                            .foregroundStyle(.secondary)
                    }
                }
                row("folder.fill", "#5AC8FA", "Sync Folder", first: folder.automatic == nil) {
                    Text(folder.hasFolder ? (folder.folderName ?? "") + " · " + peerStatus(folder.folderPeers ?? [])
                                          : (folder.automatic != nil && !autoPeers.isEmpty ? String(localized: "Optional")
                                             : (folder.automatic != nil ? String(localized: "Recommended") : String(localized: "Not set"))))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if folder.hasFolder {
                    Button {
                        Haptics.tap()
                        folder.clearFolder()
                    } label: {
                        row("xmark.icloud", "#8E8E93", "Stop Using Folder") { EmptyView() }
                            .foregroundStyle(Theme.danger(scheme))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Button {
                        FolderPicker.present { url in
                            if folder.setFolder(url) {
                                Haptics.success()
                                // pull every subscription already in iCloud right away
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
                    } label: {
                        row("plus", "#248A3D", "Choose iCloud Drive Folder…") { EmptyView() }
                            .foregroundStyle(Theme.accent(scheme))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if folder.isConfigured {
                    Button {
                        Haptics.tap()
                        Task { @MainActor in await folder.sync(context) }
                    } label: {
                        row("arrow.triangle.2.circlepath.icloud", "#248A3D", "Sync Now") {
                            if folder.isSyncing { ProgressView().controlSize(.small) }
                        }
                        .foregroundStyle(Theme.accent(scheme))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(folder.isSyncing)
                }
            }
            Button { showSigning = true } label: {
                row("checkmark.seal.fill", "#6E6E73", "Signing Details") {
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Own server

    private var serverNote: String {
        guard folder.server != nil else {
            return String(localized: "Sync through your own cloud server, from anywhere and on any network. Run the small SubWallet sync server on it (see the server folder in the project), then connect here on each device with the same encryption key.")
        }
        var t = String(localized: "Syncs when SubWallet opens, after every change and every 30 seconds while it’s open. Data is end-to-end encrypted with your key.")
        if let err = folder.lastError {
            t += " " + err
        } else if let d = folder.lastSync {
            t += " " + String(localized: "Last synced \(d.formatted(.relative(presentation: .named))).")
        }
        return t
    }

    private var serverGroup: some View {
        group {
            row("server.rack", "#5856D6", "Your Server", first: true) {
                if let cfg = folder.server {
                    Text((cfg.baseURL.host ?? "") + " · " + peerStatus(folder.serverPeers ?? []))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("Off").foregroundStyle(.secondary)
                }
            }
            if folder.server != nil {
                row("waveform", "#0A84FF", "Add by Voice") {
                    Text(assistStatus)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Button { showServerSetup = true } label: {
                    row("key.fill", "#FF9F0A", "Address, Token & Key") {
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button {
                    Haptics.tap()
                    folder.setServer(nil, context: context)
                } label: {
                    row("xmark.circle", "#8E8E93", "Disconnect Server") { EmptyView() }
                        .foregroundStyle(Theme.danger(scheme))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Button { showServerSetup = true } label: {
                    row("plus", "#5856D6", "Connect Your Server…") { EmptyView() }
                        .foregroundStyle(Theme.accent(scheme))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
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

    // MARK: - Update

    private var updateNote: String {
        if let info = update.available {
            return String(localized: "Build \(info.build) is ready. Download it, open it in your signing app (such as AllSign), sign it with the same Bundle ID and install it over this version. Your subscriptions and settings stay.")
        }
        switch update.state {
        case .failed(let msg):
            return String(localized: "Couldn’t check for updates: \(msg)")
        default:
            return String(localized: "SubWallet checks GitHub for a newer build when it opens.")
        }
    }

    private var updateStatus: String {
        switch update.state {
        case .upToDate: return String(localized: "Up to date")
        case .failed: return String(localized: "Couldn’t check")
        default: return ""
        }
    }

    private var updateGroup: some View {
        group {
            row("arrow.down.app.fill", "#34C759", "Version", first: true) {
                Text(verbatim: "\(AppUpdate.currentVersion) (\(AppUpdate.currentBuild))")
                    .foregroundStyle(.secondary)
            }
            if let info = update.available {
                VStack(alignment: .leading, spacing: 4) {
                    Text("What’s new in build \(info.build)")
                        .font(.system(size: 15, weight: .semibold))
                    ForEach(Array(info.notes.prefix(8).enumerated()), id: \.offset) { _, line in
                        Text(verbatim: "• " + line)
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 59)
                .padding(.trailing, 16)
                .padding(.vertical, 10)
                .overlay(alignment: .top) {
                    Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 0.5).padding(.leading, 59)
                }
                Button {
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
                } label: {
                    row("square.and.arrow.down.fill", "#0A84FF", "Download Build \(info.build)") {
                        if update.downloading { ProgressView() }
                    }
                    .foregroundStyle(Theme.accent(scheme))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(update.downloading)
                Button {
                    UIPasteboard.general.string = info.ipa.absoluteString
                    Haptics.success()
                    message = String(localized: "Download link copied. You can paste it into your signing app’s download-from-link option.")
                } label: {
                    row("link", "#8E8E93", "Copy Download Link") { EmptyView() }
                        .foregroundStyle(Theme.accent(scheme))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    Haptics.tap()
                    Task { @MainActor in await update.check(force: true) }
                } label: {
                    row("arrow.clockwise", "#0A84FF", "Check for Updates") {
                        if case .checking = update.state {
                            ProgressView()
                        } else {
                            Text(updateStatus).foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Wi-Fi sync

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
        var t = String(localized: "Enter this code on your other device. Keep both on the same Wi‑Fi with SubWallet open; they find each other and sync automatically. Data between them is encrypted with this code.")
        if let err = local.lastError {
            t += " " + err
        } else if let d = local.lastSync {
            t += " " + String(localized: "Last synced \(d.formatted(.relative(presentation: .named))).")
        }
        return t
    }

    private var wifiGroup: some View {
        group {
            row("wifi", "#34C759", "Wi‑Fi Sync", first: true) {
                if local.isPaired && local.connected.isEmpty && local.isRunning {
                    ProgressView().controlSize(.small)
                }
                Text(wifiStatus).foregroundStyle(.secondary).lineLimit(1)
            }
            if let code = local.code {
                row("key.fill", "#FF9F0A", "Pairing Code") {
                    Text(code)
                        .font(.system(size: 17, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Button {
                    Haptics.tap()
                    local.unpair()
                } label: {
                    row("wifi.slash", "#8E8E93", "Turn Off Wi‑Fi Sync") { EmptyView() }
                        .foregroundStyle(Theme.danger(scheme))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    Haptics.tap()
                    _ = local.pair(code: LocalSync.newCode(), context: context)
                } label: {
                    row("plus", "#34C759", "Create Pairing Code") { EmptyView() }
                        .foregroundStyle(Theme.accent(scheme))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button {
                    codeInput = ""
                    enteringCode = true
                } label: {
                    row("keyboard", "#0A84FF", "Enter Pairing Code…") { EmptyView() }
                        .foregroundStyle(Theme.accent(scheme))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Data

    private var dataGroup: some View {
        let archivedCount = all.filter(\.isArchived).count
        return group {
            row("tag.fill", "#8E44AD", "Categories", first: true) {
                Text("\(SubCategory.allCases.count)").foregroundStyle(.secondary)
            }
            Button { showArchived = true } label: {
                row("archivebox.fill", "#6E6E73", "Archived") {
                    Text("\(archivedCount)").foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                if let data = try? BackupFile.encoder().encode(BackupFile(subscriptions: all)) {
                    exportDoc = BackupDocument(data: data)
                    exporting = true
                }
            } label: {
                row("square.and.arrow.up", "#248A3D", "Export Backup (JSON)") { EmptyView() }
                    .foregroundStyle(Theme.accent(scheme))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { importKind = .backup; importing = true } label: {
                row("square.and.arrow.down", "#5856D6", "Import Backup") { EmptyView() }
                    .foregroundStyle(Theme.accent(scheme))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func importBackup(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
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
        case .failure:
            break
        }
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
