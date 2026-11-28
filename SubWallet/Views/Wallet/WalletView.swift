import SwiftUI
import SwiftData

/// Gesture bookkeeping that must not trigger re-renders.
final class TouchTracker {
    var down = false
    var cancelled = false
    var lastX: CGFloat = 0
    var longPress: Task<Void, Never>?
}

struct WalletView: View {
    let subs: [SubInfo]
    let wide: Bool
    @Binding var detailOpen: Bool
    let onAdd: (SubCategory?) -> Void
    let onQuickAdd: () -> Void
    let onEdit: (UUID) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openURL) private var openURL
    @AppStorage(Prefs.mainCurrency) private var mainCurrency = Prefs.defaultCurrency
    @Query private var models: [Subscription]

    @State private var route: SubCategory?
    @State private var selected: UUID?
    @State private var gFocus = -1
    @State private var sFocus = 0
    @State private var entered = false
    @State private var fanning = false
    @State private var scrub = FanScrub()
    @State private var touch = TouchTracker()
    @State private var settleTask: Task<Void, Never>?
    @State private var confirmDelete = false

    var body: some View {
        GeometryReader { proxy in
            let ins = proxy.safeAreaInsets
            let g = WalletGeometry(size: CGSize(width: proxy.size.width + ins.leading + ins.trailing,
                                                height: proxy.size.height + ins.top + ins.bottom),
                                   insets: ins, wide: wide)
            let m = WalletModel(subs: subs, route: route, gFocus: gFocus < 0 ? WalletModel.mid(Aggregate.ranked(subs).count) : gFocus,
                                sFocus: sFocus, selected: selected)
            ZStack(alignment: .topLeading) {
                Theme.walletBackground(scheme)

                globalHeader(m, g)
                categoryHeader(m, g)

                FanLayer(model: m, geo: g, scrub: scrub, entered: entered, fanning: fanning, mainCurrency: mainCurrency)

                touchArea(m, g)

                captions(m, g)

                if m.gN == 0 {
                    emptyState(g)
                }

                detailPanel(m, g)

                navButtons(m, g)
            }
            .frame(width: g.W, height: g.H, alignment: .topLeading)
            .ignoresSafeArea()
            .onChange(of: m.route) { _, newValue in
                // the category emptied (archive / delete): fall back to the overview
                if route != nil && newValue == nil { go(nil, gFocus: max(0, gFocus), sFocus: 0) }
            }
        }
        .onAppear(perform: enter)
        .onDisappear {
            if scrub.active { scrub.cancel() }
        }
        .confirmationDialog(Text("Delete this subscription?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Subscription", role: .destructive) { deleteSelected() }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: - Flow

    private func enter() {
        entered = false
        fanning = false
        settleTask?.cancel()
        settleTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 360_000_000)
            if Task.isCancelled { return }
            fanning = true
            entered = true
            try? await Task.sleep(nanoseconds: 950_000_000)
            if Task.isCancelled { return }
            fanning = false
        }
    }

    private func go(_ newRoute: SubCategory?, gFocus g: Int, sFocus s: Int) {
        settleTask?.cancel()
        route = newRoute
        gFocus = g
        sFocus = s
        selected = nil
        detailOpen = false
        fanning = true
        settleTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 950_000_000)
            if Task.isCancelled { return }
            fanning = false
        }
    }

    private func open(_ i: Int, _ m: WalletModel) {
        if !m.inCat {
            guard i >= 0 && i < m.gN else { return }
            Haptics.open()
            go(m.groups[i].category, gFocus: i, sFocus: WalletModel.mid(m.groups[i].subs.count))
        } else {
            guard i >= 0 && i < m.sN else { return }
            Haptics.open()
            sFocus = i
            selected = m.list[i].id
            detailOpen = true
        }
    }

    private func deselect(_ m: WalletModel) {
        Haptics.tap()
        if let s = m.selIdx { sFocus = s }
        selected = nil
        detailOpen = false
    }

    private func backToAll(_ m: WalletModel) {
        Haptics.tap()
        go(nil, gFocus: max(0, m.ciIdx), sFocus: 0)
    }

    private func model(for id: UUID?) -> Subscription? {
        guard let id else { return nil }
        return models.first { $0.id == id }
    }

    private func archiveSelected() {
        guard let s = model(for: selected) else { return }
        Haptics.success()
        s.isArchived = true
        s.touch()
        try? context.save()
        selected = nil
        detailOpen = false
        sFocus = 0
    }

    private func deleteSelected() {
        guard let s = model(for: selected) else { return }
        Haptics.warning()
        FolderSync.recordDeletion(s.id)
        context.delete(s)
        try? context.save()
        selected = nil
        detailOpen = false
        sFocus = 0
    }

    // MARK: - Touch (tap to open, hold or drag to scrub, release to open)

    private func touchArea(_ m: WalletModel, _ g: WalletGeometry) -> some View {
        let r = g.touchRect
        let fm = FanMath(g: g)
        let n = m.inCat ? m.sN : m.gN
        return Color.clear
            .contentShape(Rectangle())
            .frame(width: r.width, height: r.height)
            .position(x: r.midX, y: r.midY)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { v in
                        let x = v.location.x + r.minX
                        if !touch.down {
                            touch.down = true
                            touch.cancelled = !(entered && n > 0 && m.selIdx == nil)
                            touch.lastX = x
                            guard !touch.cancelled else { return }
                            Haptics.prepare()
                            touch.longPress?.cancel()
                            touch.longPress = Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 240_000_000)
                                if Task.isCancelled { return }
                                if touch.down && !touch.cancelled && !scrub.active {
                                    beginScrub(at: touch.lastX, m, fm)
                                }
                            }
                            return
                        }
                        touch.lastX = x
                        if scrub.active {
                            scrub.setTarget(fm.focus(atX: x, n: n))
                            return
                        }
                        if touch.cancelled { return }
                        let dx = abs(v.translation.width)
                        let dy = abs(v.translation.height)
                        if dx > 8 && dx > dy * 1.2 {
                            touch.longPress?.cancel()
                            beginScrub(at: x, m, fm)
                        } else if dy > 12 {
                            touch.longPress?.cancel()
                            touch.cancelled = true
                        }
                    }
                    .onEnded { v in
                        touch.longPress?.cancel()
                        let wasCancelled = touch.cancelled
                        touch.down = false
                        if scrub.active {
                            let i = scrub.end()
                            open(i, m)
                            return
                        }
                        let moved = hypot(v.translation.width, v.translation.height)
                        if !wasCancelled && moved < 10 {
                            open(fm.index(atX: v.location.x + r.minX, n: n), m)
                        }
                    }
            )
            .accessibilityHidden(true)
    }

    private func beginScrub(at x: CGFloat, _ m: WalletModel, _ fm: FanMath) {
        let inCat = m.inCat
        let n = inCat ? m.sN : m.gN
        guard n > 0 else { return }
        scrub.onIndexChange = { i in
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) {
                if inCat { sFocus = i } else { gFocus = i }
            }
            Haptics.tick()
        }
        scrub.begin(subFan: inCat, from: inCat ? m.sFocus : m.gFocus, count: n, target: fm.focus(atX: x, n: n))
        Haptics.engage()
    }

    // MARK: - Headers

    private func fade(_ visible: Bool, delay: Double = 0.2) -> Animation {
        visible ? .easeOut(duration: 0.36).delay(fanning ? delay : 0) : .easeIn(duration: 0.18)
    }

    @ViewBuilder
    private func globalHeader(_ m: WalletModel, _ g: WalletGeometry) -> some View {
        let visible = !m.inCat && entered
        let total = Aggregate.totalMonthly(subs)
        let yearly = Aggregate.totalYearly(subs)
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                Text("SubWallet")
                    .font(.system(size: 34, weight: .bold))
                    .tracking(-0.4)
                Text("This month")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
                Text(Fmt.money(total, mainCurrency))
                    .font(.system(size: 40, weight: .bold))
                    .tracking(-1)
                    .contentTransition(.numericText())
                Text("\(Fmt.subscriptions(subs.count)) · \(Fmt.money(yearly, mainCurrency)) a year")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }
            .padding(.leading, wide ? 40 : 20)
            .padding(.top, g.insets.top + (wide ? 70 : 46))

            if wide {
                padStats(g)
            }
        }
        .frame(width: g.W, alignment: .topLeading)
        .opacity(visible ? 1 : 0)
        .offset(y: visible ? 0 : (m.inCat ? -14 : 8))
        .animation(fade(visible), value: visible)
        .allowsHitTesting(visible)
    }

    private func padStats(_ g: WalletGeometry) -> some View {
        let in7 = subs.filter { $0.daysLeft <= 7 }
        let priciest = subs.max { $0.monthly < $1.monthly }
        let items: [(LocalizedStringKey, String, String)] = [
            ("Next 7 days", Fmt.money(in7.reduce(0) { $0 + $1.mainPrice }, mainCurrency), in7.count == 1 ? String(localized: "1 charge") : String(localized: "\(in7.count) charges")),
            ("Per year", Fmt.money(Aggregate.totalYearly(subs), mainCurrency), Fmt.subscriptions(subs.count)),
            ("Most expensive", priciest.map { Fmt.money($0.monthly, mainCurrency) } ?? "—", priciest.map { "\($0.name) " + String(localized: "/ mo") } ?? "")
        ]
        return HStack(alignment: .top, spacing: 44) {
            ForEach(0..<items.count, id: \.self) { k in
                VStack(alignment: .trailing, spacing: 2) {
                    Text(items[k].0).font(.system(size: 13)).foregroundStyle(.secondary)
                    Text(items[k].1).font(.system(size: 24, weight: .semibold)).tracking(-0.4)
                    Text(items[k].2).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .frame(width: g.W - 80, alignment: .trailing)
        .padding(.leading, 40)
        .padding(.top, g.insets.top + 96)
    }

    @ViewBuilder
    private func categoryHeader(_ m: WalletModel, _ g: WalletGeometry) -> some View {
        let visible = m.inCat && entered && m.selIdx == nil
        if let ci = m.ciIdx >= 0 ? m.ciIdx : nil, ci < m.groups.count {
            let group = m.groups[ci]
            let headW = wide ? min(600, g.W - 80) : g.W - 40
            VStack(alignment: .leading, spacing: 0) {
                Text(group.category.name)
                    .font(.system(size: 34, weight: .bold))
                    .tracking(-0.4)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Fmt.money(group.monthly, mainCurrency))
                        .font(.system(size: 28, weight: .bold))
                        .tracking(-0.6)
                    Text("/ mo").font(.system(size: 17)).foregroundStyle(.secondary)
                }
                .padding(.top, 2)
                Text("\(Fmt.money(group.yearly, mainCurrency)) a year · \(Fmt.subscriptions(group.subs.count))")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                Timeline30(subs: group.subs, focus: m.sFocus, width: headW, mainCurrency: mainCurrency) { i in
                    Haptics.tick()
                    withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) { sFocus = i }
                }
                .padding(.top, 22)
            }
            .frame(width: headW, alignment: .leading)
            .padding(.leading, wide ? 40 : 20)
            .padding(.top, g.insets.top + (wide ? 70 : 46))
            .opacity(visible ? 1 : 0)
            .offset(y: visible ? 0 : (m.selIdx != nil ? -16 : 14))
            .animation(fade(visible, delay: 0.22), value: visible)
            .allowsHitTesting(visible)
        }
    }

    // MARK: - Captions under the fan

    @ViewBuilder
    private func captions(_ m: WalletModel, _ g: WalletGeometry) -> some View {
        let gVisible = !m.inCat && entered && m.gN > 0
        let sVisible = m.inCat && entered && m.selIdx == nil && m.sN > 0
        let capW: CGFloat = wide ? 600 : g.W - 48
        if m.gN > 0 {
            let grp = m.groups[min(m.gFocus, m.gN - 1)]
            caption(title: grp.category.name,
                    line: "\(Fmt.subscriptions(grp.subs.count)) · \(Fmt.money(grp.monthly, mainCurrency)) \(String(localized: "/ mo"))",
                    due: false,
                    hint: wide ? nil : String(localized: "Touch and hold, slide, release to open"))
                .frame(width: capW)
                .position(x: g.FX, y: g.captionTop + 40)
                .opacity(gVisible ? 1 : 0)
                .offset(y: gVisible ? 0 : 10)
                .animation(fade(gVisible), value: gVisible)
                .allowsHitTesting(false)
        }
        if m.inCat && m.sN > 0 {
            let s = m.list[min(m.sFocus, m.sN - 1)]
            caption(title: s.name,
                    line: "\(Fmt.money(s.price, s.currency)) \(s.cycle.per) · \(Fmt.short(s.next)) · \(Fmt.inDays(s.daysLeft))",
                    due: s.isDue,
                    hint: String(localized: "Touch and hold, slide, release to open"))
                .frame(width: capW)
                .position(x: g.FX, y: g.captionTop + 40)
                .opacity(sVisible ? 1 : 0)
                .offset(y: sVisible ? 0 : 10)
                .animation(fade(sVisible, delay: 0.22), value: sVisible)
                .allowsHitTesting(false)
        }
    }

    private func caption(title: String, line: String, due: Bool, hint: String?) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.system(size: 20, weight: .semibold))
                .tracking(-0.2)
                .lineLimit(1)
            HStack(spacing: 7) {
                if due { Circle().fill(Theme.due(scheme)).frame(width: 8, height: 8) }
                Text(line).lineLimit(1).minimumScaleFactor(0.8)
            }
            .font(.system(size: 15))
            .foregroundStyle(.secondary)
            if let hint {
                Text(hint)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .padding(.top, 10)
            }
        }
        .multilineTextAlignment(.center)
    }

    // MARK: - Navigation buttons

    @ViewBuilder
    private func navButtons(_ m: WalletModel, _ g: WalletGeometry) -> some View {
        let fanVisible = entered && m.selIdx == nil
        let navX: CGFloat = wide ? 32 : 16
        let top = g.insets.top + (wide ? 2 : 4)
        // back
        let showBack = m.inCat && fanVisible
        GlassCircleButton(systemImage: "chevron.left", label: "Back") { backToAll(m) }
            .scaleEffect(showBack ? 1 : 0.6)
            .opacity(showBack ? 1 : 0)
            .animation(showBack ? .spring(response: 0.5, dampingFraction: 0.8).delay(0.14) : .easeIn(duration: 0.18), value: showBack)
            .allowsHitTesting(showBack)
            .position(x: g.insets.leading + navX + 22, y: top + 22)
        // add
        GlassCircleButton(systemImage: "plus", label: "Add subscription") { Haptics.tap(); onAdd(m.route) }
            .scaleEffect(fanVisible ? 1 : 0.6)
            .opacity(fanVisible ? 1 : 0)
            .animation(fanVisible ? .spring(response: 0.5, dampingFraction: 0.8).delay(0.14) : .easeIn(duration: 0.18), value: fanVisible)
            .allowsHitTesting(fanVisible)
            .position(x: g.W - g.insets.trailing - navX - 22, y: top + 22)
        // voice quick add
        GlassCircleButton(systemImage: "waveform", label: "Add by Voice") { Haptics.tap(); onQuickAdd() }
            .scaleEffect(fanVisible ? 1 : 0.6)
            .opacity(fanVisible ? 1 : 0)
            .animation(fanVisible ? .spring(response: 0.5, dampingFraction: 0.8).delay(0.18) : .easeIn(duration: 0.18), value: fanVisible)
            .allowsHitTesting(fanVisible)
            .position(x: g.W - g.insets.trailing - navX - 22 - 54, y: top + 22)
        // done
        let showDone = m.selIdx != nil
        Button { deselect(m) } label: {
            Text("Done")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .frame(height: 40)
                .background(Theme.accent(scheme), in: Capsule())
                .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .scaleEffect(showDone ? 1 : 0.6, anchor: .trailing)
        .opacity(showDone ? 1 : 0)
        .animation(showDone ? .spring(response: 0.5, dampingFraction: 0.8).delay(0.14) : .easeIn(duration: 0.18), value: showDone)
        .allowsHitTesting(showDone)
        .frame(width: 140, height: 44, alignment: .trailing)
        .position(x: g.W - g.insets.trailing - navX - 70, y: top + 22)
    }

    // MARK: - Empty state

    private func emptyState(_ g: WalletGeometry) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "wallet.pass")
                .font(.system(size: 44, weight: .regular))
                .foregroundStyle(.secondary)
            Text("No subscriptions yet")
                .font(.system(size: 22, weight: .semibold))
            Text("Add the services you pay for and SubWallet keeps track of every renewal.")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
            Button {
                Haptics.tap()
                onAdd(nil)
            } label: {
                Text("Add Subscription")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 26)
                    .frame(height: 50)
                    .background(Theme.accent(scheme), in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
            Button {
                Haptics.tap()
                onQuickAdd()
            } label: {
                Label("Add by Voice", systemImage: "waveform")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.accent(scheme))
                    .padding(.horizontal, 22)
                    .frame(height: 46)
                    .background(Theme.fill(scheme), in: Capsule())
            }
            .buttonStyle(.plain)
            Button("Try with sample data") {
                Haptics.tap()
                SampleData.insert(into: context)
                gFocus = -1
                enter()
            }
            .font(.system(size: 15, weight: .medium))
        }
        .frame(width: min(g.W - 40, 420))
        .position(x: g.FX, y: g.FY + 20)
    }

    // MARK: - Detail

    @ViewBuilder
    private func detailPanel(_ m: WalletModel, _ g: WalletGeometry) -> some View {
        let shown = m.selIdx.map { m.list[$0] }
        let visible = shown != nil
        if let s = shown ?? m.list.first {
            let side = g.sideDetail
            let width: CGFloat = side ? min(520, g.W * 0.44) : min(g.W - 32, 560)
            let left: CGFloat = side ? g.W * 0.508 : (g.W - width) / 2
            let top: CGFloat = side ? g.insets.top + 110 : g.openPose.cy + CardSize.h * g.openPose.sc / 2 + 18
            ScrollView(.vertical, showsIndicators: false) {
                DetailContent(sub: s, mainCurrency: mainCurrency,
                              onEdit: { onEdit(s.id) },
                              onManage: {
                                  if let url = URL(string: "https://apps.apple.com/account/subscriptions") { openURL(url) }
                              },
                              onArchive: archiveSelected,
                              onDelete: { confirmDelete = true })
                    .padding(.bottom, side ? 40 : 110)
            }
            .frame(width: width, height: max(200, g.H - top))
            .offset(x: left, y: top)
            .opacity(visible ? 1 : 0)
            .offset(x: visible || !side ? 0 : 56, y: visible || side ? 0 : 30)
            .animation(visible ? .spring(response: 0.5, dampingFraction: 0.86).delay(0.12) : .easeIn(duration: 0.18), value: visible)
            .allowsHitTesting(visible)
        }
        // tapping the open card closes it
        if visible {
            Color.clear
                .contentShape(Rectangle())
                .frame(width: CardSize.w * g.openPose.sc, height: CardSize.h * g.openPose.sc)
                .position(x: g.openPose.cx, y: g.openPose.cy)
                .onTapGesture { deselect(m) }
            Color.clear
                .contentShape(Rectangle())
                .frame(width: g.W, height: 70)
                .position(x: g.FX, y: g.H - 35)
                .onTapGesture { deselect(m) }
        }
    }
}

/// "Next 30 days" strip in the category header.
struct Timeline30: View {
    let subs: [SubInfo]
    let focus: Int
    let width: CGFloat
    let mainCurrency: String
    let onPick: (Int) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let due = subs.enumerated().filter { $0.element.daysLeft <= 30 }
        let total = due.reduce(0) { $0 + $1.element.mainPrice }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Next 30 days")
                Spacer()
                Text("\(Fmt.money(total, mainCurrency)) total")
            }
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            ZStack(alignment: .topLeading) {
                Rectangle()
                    .fill(Color.primary.opacity(0.12))
                    .frame(width: width, height: 1)
                    .offset(y: 15)
                let labelled = labels(due.map { $0.element.daysLeft })
                ForEach(Array(due.enumerated()), id: \.element.element.id) { k, pair in
                    let i = pair.offset
                    let s = pair.element
                    let x = CGFloat(min(30, s.daysLeft)) / 30 * width
                    let on = i == focus
                    let dot = s.colorHex == Hex.paper ? "#BDB8AC" : s.colorHex
                    Button { onPick(i) } label: {
                        Circle()
                            .fill(Color(hex: dot))
                            .frame(width: on ? 14 : 10, height: on ? 14 : 10)
                            .overlay(Circle().stroke(Theme.walletBackground(scheme), lineWidth: 2))
                            .background(Circle().fill(Color(hex: dot).opacity(on ? 0.25 : 0)).frame(width: 26, height: 26))
                            .frame(width: 32, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .position(x: x, y: 15)
                    .animation(.spring(response: 0.4, dampingFraction: 0.7), value: on)
                    .accessibilityLabel(Text("\(s.name), \(Fmt.long(s.next))"))
                    if labelled[k] {
                        Text(Fmt.short(s.next))
                            .font(.system(size: 11, weight: on ? .semibold : .regular))
                            .foregroundStyle(on ? Color.primary : Color.secondary)
                            .fixedSize()
                            .position(x: min(width - 28, max(28, x)), y: 40)
                    }
                }
            }
            .frame(width: width, height: 50, alignment: .topLeading)
            .padding(.top, 4)
            if due.isEmpty {
                Text("No charges in the next 30 days")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func labels(_ days: [Int]) -> [Bool] {
        var last: CGFloat = -99
        return days.map { d in
            let x = CGFloat(min(30, d)) / 30 * width
            if x - last >= 46 { last = x; return true }
            return false
        }
    }
}

/// Rows and actions shown for an opened subscription.
struct DetailContent: View {
    let sub: SubInfo
    let mainCurrency: String
    let onEdit: () -> Void
    let onManage: () -> Void
    let onArchive: () -> Void
    let onDelete: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 0) {
                row("Due date", Fmt.long(sub.next), first: true)
                row("Started", Fmt.long(sub.previous))
                row("Then", Billing.upcoming(anchor: sub.anchorDate, cycle: sub.cycle, count: 3)
                    .dropFirst().map { Fmt.short($0) }.joined(separator: " · "))
                row("Amount", amount)
                HStack(spacing: 12) {
                    Text("This cycle")
                    Spacer()
                    ProgressView(value: sub.progress)
                        .frame(width: 84)
                        .tint(Theme.accent(scheme))
                    Text("Day \(sub.elapsed) of \(sub.cycleLength)")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .modifier(RowStyle(first: false))
                row("Payment", sub.paymentMethod.isEmpty ? "—" : sub.paymentMethod)
                row("Reminder", Fmt.remind(sub.remindDays))
                row("Paid so far", sub.chargesSoFar > 0 ? Fmt.money(Double(sub.chargesSoFar) * sub.price, sub.currency) : "—")
                if !sub.notes.isEmpty {
                    row("Notes", sub.notes)
                }
            }
            .background(scheme == .dark ? Color(hex: "#1C1C1E") : Color(hex: "#F2F2F7"))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            VStack(spacing: 0) {
                action("Edit Subscription", systemImage: "pencil", color: Theme.accent(scheme), first: true, perform: onEdit)
                action("Manage Subscription", systemImage: "arrow.up.right", color: Theme.accent(scheme), first: false, perform: onManage)
                action("Archive", systemImage: "archivebox", color: Theme.accent(scheme), first: false, perform: onArchive)
                action("Delete Subscription", systemImage: "trash", color: Theme.danger(scheme), first: false, perform: onDelete)
            }
            .background(scheme == .dark ? Color(hex: "#1C1C1E") : Color(hex: "#F2F2F7"))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .font(.system(size: 17))
    }

    private var amount: String {
        var s = Fmt.money(sub.price, sub.currency) + " " + sub.cycle.per
        if sub.currency != mainCurrency { s += " (≈ " + Fmt.money(sub.mainPrice, mainCurrency) + ")" }
        return s
    }

    private func row(_ label: LocalizedStringKey, _ value: String, first: Bool = false) -> some View {
        HStack(spacing: 12) {
            Text(label)
            Spacer(minLength: 8)
            Text(value)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
        .modifier(RowStyle(first: first))
    }

    private func action(_ title: LocalizedStringKey, systemImage: String, color: Color, first: Bool, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack {
                Text(title)
                Spacer()
                Image(systemName: systemImage).font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(color)
            .contentShape(Rectangle())
            .modifier(RowStyle(first: first))
        }
        .buttonStyle(.plain)
    }
}

struct RowStyle: ViewModifier {
    let first: Bool
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .overlay(alignment: .top) {
                if !first {
                    Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 0.5).padding(.leading, 16)
                }
            }
    }
}
