import SwiftUI
import SwiftData

/// Add (search first, then details) or edit a subscription.
struct SubscriptionEditor: View {
    let request: EditorRequest

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(RatesStore.self) private var rates
    @Environment(\.colorScheme) private var scheme
    @AppStorage(Prefs.mainCurrency) private var mainCurrency = Prefs.defaultCurrency
    @AppStorage(Prefs.defaultRemind) private var defaultRemind = 1
    @Query private var models: [Subscription]

    @State private var step: Step = .search
    @State private var query = ""
    @State private var draft = Draft()
    @State private var loaded = false
    /// The editing card's next due date and cycle as loaded, to tell whether its dates were changed.
    @State private var loadedDue: Date?
    @State private var loadedCycle: BillingCycle?
    @FocusState private var focus: Field?

    enum Step { case search, form, quick }
    enum Field { case search, name, price, payment, notes }

    struct Draft {
        var name = ""
        var serviceID = ""
        var priceText = ""
        var currency = "USD"
        var cycle: BillingCycle = .month
        /// The due date the user enters (next renewal). It is stored as a real billing date, and the
        /// start of the period and every later due date are worked out from it.
        var due = BillingCycle.month.step(Billing.today(), 1)
        /// Set once the user picks a date, so changing the cycle no longer moves it.
        var dueTouched = false
        var category: SubCategory = .ent
        var colorHex = "#1F1F21"
        var payment = ""
        var remind = 1
        var notes = ""

        var price: Double? {
            let t = priceText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
            guard let v = Double(t), v >= 0 else { return nil }
            return v
        }
        var valid: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && price != nil }
    }

    init(request: EditorRequest) {
        self.request = request
        _step = State(initialValue: request.quick && request.editing == nil ? .quick : .search)
    }

    private var editing: Subscription? {
        guard let id = request.editing else { return nil }
        return models.first { $0.id == id }
    }

    var body: some View {
        NavigationStack {
            Group {
                if step == .search {
                    searchPane
                        .transition(.asymmetric(insertion: .move(edge: .leading).combined(with: .opacity), removal: .move(edge: .leading).combined(with: .opacity)))
                } else if step == .quick {
                    QuickAddPane(models: models) { dismiss() }
                        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .trailing).combined(with: .opacity)))
                } else {
                    formPane
                        .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .move(edge: .trailing).combined(with: .opacity)))
                }
            }
            .animation(.spring(response: 0.45, dampingFraction: 0.88), value: step)
            .background(Theme.groupedBackground(scheme))
            .toolbar { toolbar }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .onAppear(perform: load)
    }

    private var title: Text {
        if editing != nil { return Text("Edit Subscription") }
        if step == .quick { return Text("Add by Voice") }
        return step == .search ? Text("Add Subscription") : Text("New Subscription")
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            if (step == .form && editing == nil) || (step == .quick && !request.quick) {
                Button {
                    step = .search
                } label: {
                    Label("Back", systemImage: "chevron.left").labelStyle(.titleAndIcon)
                }
            } else {
                Button("Cancel") { dismiss() }
            }
        }
        if step == .form {
            ToolbarItem(placement: .confirmationAction) {
                Button(editing == nil ? LocalizedStringKey("Add") : LocalizedStringKey("Save")) { save() }
                    .fontWeight(.semibold)
                    .disabled(!draft.valid)
            }
        }
    }

    // MARK: - Setup

    private func load() {
        guard !loaded else { return }
        loaded = true
        draft.currency = mainCurrency
        draft.remind = defaultRemind
        if let cat = request.category { draft.category = cat }
        if let s = editing {
            draft.name = s.name
            draft.serviceID = s.serviceID
            draft.priceText = Self.priceString(s.price)
            draft.currency = s.currency
            draft.cycle = s.cycle
            let due = Billing.next(anchor: s.anchorDate, cycle: s.cycle)
            draft.due = due
            draft.dueTouched = true
            loadedDue = due
            loadedCycle = s.cycle
            draft.category = s.category
            draft.colorHex = s.colorHex
            draft.payment = s.paymentMethod
            draft.remind = s.remindDays
            draft.notes = s.notes
            step = .form
        }
    }

    static func priceString(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.2f", v)
    }

    private func pick(_ item: ServiceItem) {
        Haptics.tap()
        draft.name = item.displayName
        draft.serviceID = item.id
        draft.colorHex = item.cardHex
        if request.category == nil { draft.category = item.category }
        step = .form
        focus = .price
    }

    private func pickCustom() {
        Haptics.tap()
        draft.name = query.trimmingCharacters(in: .whitespaces)
        draft.serviceID = ""
        step = .form
        focus = draft.name.isEmpty ? .name : .price
    }

    private func save() {
        guard draft.valid, let price = draft.price else { return }
        let name = draft.name.trimmingCharacters(in: .whitespaces)
        if let s = editing {
            s.name = name
            s.serviceID = draft.serviceID
            s.price = price
            s.currency = draft.currency
            s.cycle = draft.cycle
            // keep the original billing history unless the due date or the cycle changed
            if draft.due != loadedDue || draft.cycle != loadedCycle {
                s.anchorDate = draft.due
            }
            s.category = draft.category
            s.colorHex = draft.colorHex
            s.paymentMethod = draft.payment
            s.remindDays = draft.remind
            s.notes = draft.notes
            s.touch()
        } else {
            let s = Subscription(name: name, serviceID: draft.serviceID, price: price, currency: draft.currency,
                                 cycle: draft.cycle, anchorDate: draft.due, category: draft.category,
                                 colorHex: draft.colorHex, paymentMethod: draft.payment, remindDays: draft.remind,
                                 notes: draft.notes)
            context.insert(s)
        }
        try? context.save()
        Haptics.success()
        dismiss()
    }

    // MARK: - Search

    private var searchPane: some View {
        let catalog = ServiceCatalog.shared
        let results = catalog.search(query)
        let q = query.trimmingCharacters(in: .whitespaces)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(String(localized: "Search \(catalog.items.count) apps and platforms"), text: $query)
                        .focused($focus, equals: .search)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Clear"))
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 40)
                .background(Theme.fill(scheme), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.top, 8)

                if q.isEmpty {
                    voiceRow
                        .padding(.top, 14)
                }

                customRow(q)
                    .padding(.top, q.isEmpty ? 10 : 14)

                if q.isEmpty {
                    sectionTitle("Popular")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 16) {
                        ForEach(catalog.popular) { it in
                            Button { pick(it) } label: {
                                VStack(spacing: 6) {
                                    ServiceIcon(serviceID: it.id, name: it.displayName, size: 56)
                                    Text(shortName(it))
                                        .font(.system(size: 12))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 14)
                    .padding(.horizontal, 6)
                    .background(Theme.cell(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                    sectionTitle("All services")
                    rows(catalog.items.sorted { $0.displayName.localizedCompare($1.displayName) == .orderedAscending })
                } else if results.isEmpty {
                    Text("No match for “\(q)”. Add it as a custom subscription.")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .padding(.top, 18)
                        .padding(.horizontal, 4)
                } else {
                    sectionTitle("Results")
                    rows(Array(results.prefix(80)))
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 30)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { if editing == nil { focus = .search } }
    }

    private func sectionTitle(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .padding(.top, 22)
            .padding(.bottom, 8)
            .padding(.leading, 4)
    }

    private var voiceRow: some View {
        Button {
            Haptics.tap()
            focus = nil
            step = .quick
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "waveform")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Theme.accent(scheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Add by Voice")
                        .font(.system(size: 17))
                        .foregroundStyle(.primary)
                    Text("Say what you subscribe to; OpenClaw fills in the dates")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 54)
            .background(Theme.cell(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func customRow(_ q: String) -> some View {
        Button(action: pickCustom) {
            HStack(spacing: 12) {
                Image(systemName: "plus")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.accent(scheme))
                    .frame(width: 34, height: 34)
                    .background(Theme.fill(scheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(q.isEmpty ? String(localized: "Custom subscription") : String(localized: "Add “\(q)” as custom"))
                    .font(.system(size: 17))
                    .foregroundStyle(Theme.accent(scheme))
                    .lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 54)
            .background(Theme.cell(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func rows(_ list: [ServiceItem]) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(list.enumerated()), id: \.element.id) { i, it in
                Button { pick(it) } label: {
                    HStack(spacing: 12) {
                        ServiceIcon(serviceID: it.id, name: it.displayName, size: 34)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(it.displayName)
                                .font(.system(size: 17))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if it.otherName != it.displayName {
                                Text(it.otherName)
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        Text(it.category.name)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 54)
                    .overlay(alignment: .top) {
                        if i > 0 { Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 0.5).padding(.leading, 60) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .background(Theme.cell(scheme), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func shortName(_ it: ServiceItem) -> String {
        let zh = ServiceCatalog.isChinese
        switch it.id {
        case "youtube": return "YouTube"
        case "microsoft365": return "Office"
        case "xbox": return "Game Pass"
        case "wps": return "WPS"
        case "disneyplus": return "Disney+"
        case "si_icloud": return "iCloud+"
        case "neteasemusic": return zh ? "网易云" : "NetEase"
        case "baidunetdisk": return zh ? "百度网盘" : "Baidu"
        case "tencentvideo": return zh ? "腾讯视频" : "Tencent"
        default: return it.displayName
        }
    }

    // MARK: - Form

    private var preview: SubInfo {
        let s = Subscription(name: draft.name.isEmpty ? String(localized: "Subscription name") : draft.name,
                             serviceID: draft.serviceID, price: draft.price ?? 0, currency: draft.currency,
                             cycle: draft.cycle, anchorDate: previewAnchor, category: draft.category, colorHex: draft.colorHex,
                             paymentMethod: draft.payment, remindDays: draft.remind)
        return SubInfo(s, rates: rates, mainCurrency: mainCurrency)
    }

    /// The preview keeps the card's own history while its dates are unchanged.
    private var previewAnchor: Date {
        if let s = editing, draft.due == loadedDue, draft.cycle == loadedCycle { return s.anchorDate }
        return draft.due
    }

    private var dueBinding: Binding<Date> {
        Binding(get: { draft.due }, set: { d in
            draft.due = Calendar.current.startOfDay(for: d)
            draft.dueTouched = true
        })
    }

    private var cycleBinding: Binding<BillingCycle> {
        Binding(get: { draft.cycle }, set: { c in
            draft.cycle = c
            // an untouched default follows the cycle: one period from today
            if !draft.dueTouched { draft.due = c.step(Billing.today(), 1) }
        })
    }

    private var formPane: some View {
        Form {
            Section {
                SubscriptionCardFace(sub: preview, mainCurrency: mainCurrency, lower: 1, dim: 0)
                    .scaleEffect(0.86)
                    .frame(height: CardSize.h * 0.86)
                    .frame(maxWidth: .infinity)
                    .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
                    .animation(.spring(response: 0.4, dampingFraction: 0.85), value: draft.colorHex)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }

            Section {
                TextField("Name", text: $draft.name)
                    .focused($focus, equals: .name)
                HStack {
                    TextField("Price", text: $draft.priceText)
                        .keyboardType(.decimalPad)
                        .focused($focus, equals: .price)
                    Picker("Currency", selection: $draft.currency) {
                        ForEach(RatesStore.supported, id: \.self) { code in
                            Text("\(code) · \(Fmt.symbol(code).trimmingCharacters(in: .whitespaces))").tag(code)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
                Picker("Billing cycle", selection: cycleBinding) {
                    ForEach(BillingCycle.allCases) { c in Text(c.name).tag(c) }
                }
                DatePicker("Due date", selection: dueBinding, displayedComponents: .date)
                let anchor = previewAnchor
                let dates = Billing.upcoming(anchor: anchor, cycle: draft.cycle, count: 4)
                if let next = dates.first, Billing.calendar.startOfDay(for: draft.due) != next {
                    LabeledContent("Next charge") {
                        Text("\(Fmt.long(next)) · \(Fmt.inDays(Billing.days(from: Billing.today(), to: next)))")
                            .foregroundStyle(.secondary)
                    }
                }
                LabeledContent("Started") {
                    Text(Fmt.long(Billing.previous(anchor: anchor, cycle: draft.cycle)))
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Then") {
                    Text(dates.dropFirst().map { Fmt.short($0) }.joined(separator: " · "))
                        .foregroundStyle(.secondary)
                }
            } footer: {
                Text("Enter the next due date. SubWallet works out when this period started and keeps every later due date going automatically.")
            }

            Section("Category") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(SubCategory.allCases) { c in
                            let on = draft.category == c
                            Button {
                                Haptics.tick()
                                draft.category = c
                            } label: {
                                Label(c.name, systemImage: c.symbol)
                                    .font(.system(size: 15, weight: on ? .semibold : .regular))
                                    .padding(.horizontal, 12)
                                    .frame(height: 34)
                                    .foregroundStyle(on ? Color.white : Color.primary)
                                    .background(on ? Color(hex: c.cardHex) : Theme.fill(scheme), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
            }

            Section("Card color") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        if let it = ServiceCatalog.shared.item(draft.serviceID) {
                            swatch(it.cardHex, label: Text("Brand"))
                        }
                        ForEach(Swatch.all, id: \.hex) { sw in
                            swatch(sw.hex, label: Text(sw.name))
                        }
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 2)
                }
                .listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))
            }

            Section {
                TextField("Payment method", text: $draft.payment, prompt: Text("e.g. Visa •• 4242"))
                    .focused($focus, equals: .payment)
                Picker("Reminder", selection: $draft.remind) {
                    Text("Off").tag(-1)
                    Text("On the day").tag(0)
                    Text("1 day before").tag(1)
                    Text("3 days before").tag(3)
                    Text("7 days before").tag(7)
                }
                TextField("Notes", text: $draft.notes, axis: .vertical)
                    .focused($focus, equals: .notes)
                    .lineLimit(1...4)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func swatch(_ hex: String, label: Text) -> some View {
        let on = draft.colorHex.uppercased() == hex.uppercased()
        return Button {
            Haptics.tick()
            draft.colorHex = hex
        } label: {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: 30, height: 30)
                .overlay(Circle().strokeBorder(Color.primary.opacity(hex == Hex.paper ? 0.2 : 0), lineWidth: 0.5))
                .padding(3)
                .overlay(Circle().strokeBorder(on ? Theme.accent(scheme) : .clear, lineWidth: 2.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
