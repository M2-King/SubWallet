import SwiftUI
import SwiftData

/// Voice quick add: say (or type) what you subscribe to, OpenClaw sorts out the services,
/// prices and dates, and you check the list before anything is added.
struct QuickAddPane: View {
    let models: [Subscription]
    let onDone: () -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var scheme
    @AppStorage(Prefs.mainCurrency) private var mainCurrency = Prefs.defaultCurrency
    @AppStorage(Prefs.defaultRemind) private var defaultRemind = 1
    @AppStorage(Prefs.speechLanguage) private var speechLanguage = ""

    @State private var text = ""
    @State private var dictation = Dictation()
    @State private var phase: Phase = .input
    @State private var availability: AssistClient.Availability = .checking
    @State private var items: [QuickAddItem] = []
    @State private var error: String?
    @State private var work: Task<Void, Never>?
    @State private var editTarget: EditTarget?
    @FocusState private var textFocused: Bool

    enum Phase { case input, thinking, review }

    struct EditTarget: Identifiable { let id: UUID }

    private var server: ServerConfig? { FolderSync.shared.server }

    var body: some View {
        ZStack {
            switch phase {
            case .input:
                inputPane.transition(.opacity)
            case .thinking:
                thinkingPane.transition(.opacity)
            case .review:
                reviewPane.transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.88), value: phase)
        .task { availability = await AssistClient.availability(server) }
        .onDisappear {
            dictation.cancel()
            work?.cancel()
        }
        .sheet(item: $editTarget) { target in
            if let i = items.firstIndex(where: { $0.id == target.id }) {
                QuickAddItemEditor(item: $items[i])
            }
        }
    }

    // MARK: - Input

    private var canSubmit: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && server != nil && !dictation.isRecording
    }

    private var inputPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                statusCard

                ZStack(alignment: .topLeading) {
                    TextEditor(text: $text)
                        .focused($textFocused)
                        .scrollContentBackground(.hidden)
                        .font(.system(size: 17))
                        .frame(minHeight: 140)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                    if text.isEmpty {
                        Text("For example: “I have Soda Music, QQ Music renews around the 23rd, and I started YouTube yesterday.”")
                            .font(.system(size: 17))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 15)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }
                .background(Theme.cell(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                micButton
                    .frame(maxWidth: .infinity)

                if let e = dictation.error ?? error {
                    Text(e)
                        .font(.system(size: 14))
                        .foregroundStyle(Theme.danger(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }

                primaryButton(Text("Sort It Out"), systemImage: "sparkles", enabled: canSubmit, action: submit)

                Text("What you say is sent to your server and OpenClaw to work out the services, prices and dates. Unlike your synced data, this text isn’t end-to-end encrypted.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private var statusCard: some View {
        switch availability {
        case .checking, .ready:
            EmptyView()
        case .noServer:
            notice("server.rack", Text("Connect your server first"),
                   Text("Voice quick add asks OpenClaw through your own SubWallet server. Connect it in Settings → Your Server."))
        case .off:
            notice("bolt.horizontal.circle", Text("Turn on OpenClaw for your server"),
                   Text("Your server is connected, but it doesn’t have your OpenClaw Gateway token yet. Set OPENCLAW_TOKEN for the sync server and restart it."))
        case .outdated:
            notice("arrow.down.circle", Text("Update your SubWallet server"),
                   Text("This server doesn’t support voice quick add yet. Download the latest subwallet_sync_server.py and restart it."))
        case .failed(let msg):
            notice("exclamationmark.triangle", Text("Can’t reach your server"), Text(msg))
        }
    }

    private func notice(_ symbol: String, _ title: Text, _ body: Text) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.due(scheme))
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 4) {
                title.font(.system(size: 16, weight: .semibold))
                body.font(.system(size: 14)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Theme.cell(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var micButton: some View {
        let on = dictation.isRecording
        return VStack(spacing: 8) {
            Button(action: toggleMic) {
                ZStack {
                    Circle()
                        .fill((on ? Theme.danger(scheme) : Theme.accent(scheme)).opacity(0.18))
                        .frame(width: 84, height: 84)
                        .scaleEffect(on ? 1 + dictation.level * 0.4 : 0.82)
                        .animation(.easeOut(duration: 0.12), value: dictation.level)
                    Circle()
                        .fill(on ? Theme.danger(scheme) : Theme.accent(scheme))
                        .frame(width: 66, height: 66)
                    Image(systemName: on ? "stop.fill" : "mic.fill")
                        .font(.system(size: 25, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 92, height: 92)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(on ? Text("Stop") : Text("Talk"))
            (on ? Text("Listening… tap to stop") : Text("Tap to talk"))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            languageMenu
        }
    }

    private var languageName: String {
        if let hit = Dictation.languages.first(where: { $0.id == speechLanguage }) { return hit.name }
        return String(localized: "Follow System")
    }

    /// Which language to listen for; remembered on this device.
    private var languageMenu: some View {
        Menu {
            Picker(selection: Binding(get: { speechLanguage }, set: { id in
                if dictation.isRecording { dictation.stop() }
                speechLanguage = id
                Haptics.tick()
            })) {
                Text("Follow System").tag("")
                ForEach(Dictation.availableLanguages) { lang in
                    Text(verbatim: lang.name).tag(lang.id)
                }
            } label: {
                Text("Speech Language")
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "globe")
                Text("Speech Language")
                Text(verbatim: "· " + languageName).fontWeight(.semibold)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold))
            }
            .font(.system(size: 13))
            .foregroundStyle(Theme.accent(scheme))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Theme.fill(scheme), in: Capsule())
        }
        .padding(.top, 2)
    }

    private func toggleMic() {
        if dictation.isRecording {
            Haptics.tap()
            dictation.stop()
            return
        }
        Haptics.engage()
        textFocused = false
        error = nil
        let base = text.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            await dictation.start { spoken in
                text = base.isEmpty ? spoken : base + " " + spoken
            }
        }
    }

    private func submit() {
        guard let cfg = server else {
            availability = .noServer
            return
        }
        dictation.stop()
        textFocused = false
        error = nil
        let sentence = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let currency = mainCurrency
        let existing = models
        phase = .thinking
        work = Task {
            do {
                let reply = try await AssistClient.complete(QuickAddPrompt.messages(for: sentence, mainCurrency: currency), cfg)
                let found = try QuickAddParser.parse(reply)
                guard !Task.isCancelled else { return }
                items = QuickAddPlanner.items(from: found, existing: existing, mainCurrency: currency)
                availability = .ready
                Haptics.success()
                phase = .review
            } catch {
                guard !Task.isCancelled else { return }
                Haptics.warning()
                self.error = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                phase = .input
            }
        }
    }

    // MARK: - Thinking

    private var thinkingPane: some View {
        VStack(spacing: 16) {
            Spacer()
            ProgressView().controlSize(.large)
            Text("OpenClaw is sorting out your subscriptions…")
                .font(.system(size: 17, weight: .semibold))
                .multilineTextAlignment(.center)
            Text("“\(text.trimmingCharacters(in: .whitespacesAndNewlines))”")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(5)
            Button("Cancel") {
                work?.cancel()
                phase = .input
            }
            .padding(.top, 6)
            Spacer()
            Spacer()
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Review

    private var selectedCount: Int { items.filter(\.include).count }
    private var missingPrice: Bool { items.contains { $0.include && $0.price == nil } }

    private var reviewPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if items.isEmpty {
                    Text("No subscriptions found in that. Try naming the services, like “I have Netflix and Spotify”.")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                        .padding(.top, 20)
                        .padding(.horizontal, 4)
                } else {
                    Text("Check the dates and prices, then add them. Tap a subscription to change it.")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.top, 10)
                        .padding(.bottom, 12)
                    VStack(spacing: 0) {
                        ForEach(Array(items.indices), id: \.self) { i in
                            row(i)
                        }
                    }
                    .background(Theme.cell(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                if missingPrice {
                    Text("Add a price for each selected subscription first.")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.due(scheme))
                }
                if !items.isEmpty {
                    primaryButton(Text("Add to Wallet (\(selectedCount))"), systemImage: "plus",
                                  enabled: selectedCount > 0 && !missingPrice, action: apply)
                }
                Button {
                    phase = .input
                } label: {
                    Text("Edit What I Said")
                        .font(.system(size: 16, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 8)
            .background(.bar)
        }
    }

    private func row(_ i: Int) -> some View {
        let it = items[i]
        return HStack(spacing: 12) {
            Button {
                Haptics.tick()
                items[i].include.toggle()
            } label: {
                Image(systemName: it.include ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 23))
                    .foregroundStyle(it.include ? Theme.accent(scheme) : Color.secondary)
                    .frame(width: 30, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(it.name))
            .accessibilityAddTraits(it.include ? .isSelected : [])

            Button {
                editTarget = EditTarget(id: it.id)
            } label: {
                HStack(spacing: 12) {
                    ServiceIcon(serviceID: it.serviceID, name: it.name, size: 42)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(it.name)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        priceLine(it)
                        dateLine(it)
                        if it.existingID != nil {
                            (it.include ? Text("Already in your wallet · this updates its dates") : Text("Already in your wallet"))
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                        }
                        if !it.note.isEmpty {
                            Text(it.note)
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                        }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .padding(.vertical, 12)
        .opacity(it.include ? 1 : 0.55)
        .overlay(alignment: .top) {
            if i > 0 { Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 0.5).padding(.leading, 94) }
        }
    }

    @ViewBuilder
    private func priceLine(_ it: QuickAddItem) -> some View {
        if let p = it.price {
            HStack(spacing: 6) {
                Text("\(Fmt.money(p, it.currency)) \(it.cycle.per)")
                    .font(.system(size: 15))
                    .foregroundStyle(.primary)
                if it.priceEstimated {
                    Text("estimated")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.due(scheme))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Theme.due(scheme).opacity(0.14), in: Capsule())
                }
            }
        } else {
            Text("Add a price")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.due(scheme))
        }
    }

    private func dateLine(_ it: QuickAddItem) -> some View {
        let next = it.next
        let inDays = Fmt.inDays(Billing.days(from: Billing.today(), to: next))
        let text: String
        var warn = false
        switch it.dateSource {
        case .renewal:
            text = String(localized: "Renews \(Fmt.short(next)), \(inDays)")
        case .start:
            if Billing.calendar.startOfDay(for: it.start) > Billing.today() {
                text = String(localized: "Starts \(Fmt.short(it.start))")
            } else {
                text = String(localized: "Started \(Fmt.short(it.start)) · renews \(Fmt.short(next))")
            }
        case .assumed:
            text = String(localized: "No date mentioned · counted from today")
            warn = true
        }
        return Text(text)
            .font(.system(size: 14))
            .foregroundStyle(warn ? Theme.due(scheme) : Color.secondary)
            .lineLimit(2)
    }

    private func apply() {
        let n = QuickAddPlanner.apply(items, existing: models, context: context, remindDays: defaultRemind)
        guard n > 0 else { return }
        Haptics.success()
        onDone()
    }

    // MARK: - Shared

    private func primaryButton(_ title: Text, systemImage: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label { title } icon: { Image(systemName: systemImage) }
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(Theme.accent(scheme).opacity(enabled ? 1 : 0.4), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

/// Changes one quick-add row before it is added.
struct QuickAddItemEditor: View {
    @Binding var item: QuickAddItem
    @Environment(\.dismiss) private var dismiss
    @State private var priceText = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $item.name)
                    HStack {
                        TextField("Price", text: $priceText)
                            .keyboardType(.decimalPad)
                        Picker("Currency", selection: $item.currency) {
                            ForEach(RatesStore.supported, id: \.self) { code in
                                Text("\(code) · \(Fmt.symbol(code).trimmingCharacters(in: .whitespaces))").tag(code)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .fixedSize()
                    }
                    Picker("Billing cycle", selection: $item.cycle) {
                        ForEach(BillingCycle.allCases) { c in Text(c.name).tag(c) }
                    }
                    DatePicker("Due date", selection: due, displayedComponents: .date)
                    LabeledContent("Started") {
                        Text(Fmt.long(Billing.previous(anchor: item.start, cycle: item.cycle)))
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Then") {
                        Text(Billing.upcoming(anchor: item.start, cycle: item.cycle, count: 3).dropFirst()
                            .map { Fmt.short($0) }.joined(separator: " · "))
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    if item.priceEstimated {
                        Text("The price is OpenClaw’s estimate of the usual price. Change it if you pay a different amount.")
                    }
                }
            }
            .navigationTitle(Text(item.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
            .onAppear {
                priceText = item.price.map(SubscriptionEditor.priceString) ?? ""
            }
            .onChange(of: priceText) { _, t in
                let v = Double(t.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces))
                guard v != item.price else { return }
                item.price = v.flatMap { $0 >= 0 ? $0 : nil }
                item.priceEstimated = false
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// Picking a due date makes it the billing anchor, so later dates follow from it.
    private var due: Binding<Date> {
        Binding(get: { item.next }, set: { d in
            let day = Calendar.current.startOfDay(for: d)
            item.start = day
            item.dateSource = .renewal
            item.renewal = day
        })
    }
}
