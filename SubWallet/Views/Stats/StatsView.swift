import SwiftUI

struct StatsView: View {
    let subs: [SubInfo]
    let wide: Bool

    @Environment(\.colorScheme) private var scheme
    @AppStorage(Prefs.mainCurrency) private var mainCurrency = Prefs.defaultCurrency
    @State private var yearly = false
    @State private var ringSel: UUID?
    @State private var appeared = false
    @State private var calOffset = 0
    @State private var calSel: Date?

    private var totalM: Double { Aggregate.totalMonthly(subs) }

    static func pct(_ v: Double) -> String { "\(Int((100 * v).rounded()))%" }

    struct RingSeg: Identifiable {
        let sub: SubInfo
        let a0: Double
        let a1: Double
        var id: UUID { sub.id }
    }
    private var totalY: Double { Aggregate.totalYearly(subs) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Stats")
                    .font(.system(size: 34, weight: .bold))
                    .tracking(-0.4)
                    .padding(.horizontal, 20)

                Picker("Period", selection: $yearly) {
                    Text("Month").tag(false)
                    Text("Year").tag(true)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .onChange(of: yearly) { _, _ in Haptics.tick() }

                if subs.isEmpty {
                    Text("Add a subscription to see where your money goes.")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 80)
                } else {
                    ringCard
                        .padding(.horizontal, 16)
                        .padding(.top, 16)

                    header("Insights")
                    insights

                    calendarHeader
                    BillingCalendar(subs: subs, offset: $calOffset, selected: $calSel, mainCurrency: mainCurrency)
                        .padding(.horizontal, 16)

                    forecast
                }
            }
            .frame(maxWidth: wide ? 640 : .infinity, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.top, wide ? 76 : 8)
            .padding(.bottom, wide ? 40 : 110)
        }
        .background(Theme.groupedBackground(scheme))
        .onAppear {
            appeared = false
            withAnimation(.spring(response: 0.9, dampingFraction: 0.8).delay(0.08)) { appeared = true }
        }
    }

    private func header(_ key: LocalizedStringKey, trailing: String? = nil) -> some View {
        HStack {
            Text(key)
            Spacer()
            if let trailing { Text(trailing) }
        }
        .font(.system(size: 13))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 32)
        .padding(.top, 28)
        .padding(.bottom, 8)
    }

    // MARK: - Ring

    private var ranked: [SubInfo] { subs.sorted { $0.monthly > $1.monthly } }

    private func ringColor(_ s: SubInfo) -> Color {
        var hex = ServiceCatalog.shared.item(s.serviceID)?.brandHex ?? s.colorHex
        let l = Hex.luminance(hex)
        if scheme == .dark && l < 0.03 { hex = "#636366" }
        if scheme != .dark && l > 0.85 { hex = "#C7C7CC" }
        return Color(hex: hex)
    }

    private var ringCard: some View {
        let list = ranked
        let total = max(totalM, 0.0001)
        let D: CGFloat = wide ? 236 : 196
        let lw: CGFloat = (D * 0.085).rounded()
        let RO = D / 2 + 30
        let sel = list.first { $0.id == ringSel }
        // segment bounds (fractions of the circle)
        var acc = 0.0
        let segs: [RingSeg] = list.map { s in
            let a0 = acc
            acc += s.monthly / total
            return RingSeg(sub: s, a0: a0, a1: acc)
        }
        // orbit angles, relaxed so icons never overlap
        var angles = segs.map { ($0.a0 + $0.a1) / 2 * 360 }
        let minSep = Double(36 / RO) * 180 / .pi
        if angles.count > 1 {
            for _ in 0..<80 {
                var moved = false
                for k in 0..<angles.count {
                    let nk = (k + 1) % angles.count
                    var gap = angles[nk] - angles[k]
                    if k == angles.count - 1 { gap += 360 }
                    if gap < minSep {
                        let push = (minSep - gap) / 2 + 0.01
                        angles[k] -= push
                        angles[nk] += push
                        moved = true
                    }
                }
                if !moved { break }
            }
        }
        let boxH = 58 + D / 2 + RO + 16 + 26 + 66

        return VStack(spacing: 0) {
            ZStack {
                ForEach(segs) { seg in
                    let on = sel == nil || sel?.id == seg.sub.id
                    Circle()
                        .trim(from: seg.a0 + 0.0035, to: max(seg.a0 + 0.0036, seg.a1 - 0.0035))
                        .stroke(ringColor(seg.sub).opacity(on ? 1 : 0.24), style: StrokeStyle(lineWidth: lw, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                        .frame(width: D - lw, height: D - lw)
                        .animation(.easeOut(duration: 0.25), value: on)
                }
                VStack(spacing: 1) {
                    Text(sel?.name ?? (yearly ? String(localized: "Yearly spend") : String(localized: "Monthly spend")))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(Fmt.money(sel.map { yearly ? $0.yearly : $0.monthly } ?? (yearly ? totalY : totalM), mainCurrency))
                        .font(.system(size: 30, weight: .bold))
                        .tracking(-0.8)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .contentTransition(.numericText())
                    Text(sel.map { String(localized: "\(StatsView.pct($0.monthly / total)) of total") + " · " + $0.category.name }
                         ?? String(localized: "about \(Fmt.money(totalY / 365, mainCurrency)) a day"))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .frame(width: D - lw * 2 - 16)
                .animation(.easeOut(duration: 0.2), value: ringSel)
                .animation(.easeOut(duration: 0.2), value: yearly)

                ForEach(Array(segs.enumerated()), id: \.element.id) { k, seg in
                    let s = seg.sub
                    let r = angles[k] * .pi / 180
                    let on = sel == nil || sel?.id == s.id
                    Button {
                        Haptics.tick()
                        ringSel = ringSel == s.id ? nil : s.id
                    } label: {
                        ServiceIcon(serviceID: s.serviceID, name: s.name, tileHex: s.colorHex, size: 32)
                            .saturation(on ? 1 : 0.4)
                            .opacity(on ? 1 : 0.45)
                            .scaleEffect(sel?.id == s.id ? 1.18 : 1)
                    }
                    .buttonStyle(.plain)
                    .offset(x: RO * CGFloat(sin(r)), y: -RO * CGFloat(cos(r)))
                    .scaleEffect(appeared ? 1 : 0.3)
                    .opacity(appeared ? 1 : 0)
                    .animation(.spring(response: 0.55, dampingFraction: 0.7).delay(appeared ? 0.12 + Double(k) * 0.045 : 0), value: appeared)
                    .animation(.spring(response: 0.35, dampingFraction: 0.7), value: ringSel)
                    .accessibilityLabel(Text("\(s.name), \(Int((100 * s.monthly / total).rounded()))%"))
                }
            }
            .frame(width: D, height: D)
            .scaleEffect(appeared ? 1 : 0.82)
            .rotationEffect(.degrees(appeared ? 0 : -40))
            .opacity(appeared ? 1 : 0)
            .frame(maxWidth: .infinity)
            .frame(height: RO * 2 + 40)
            .padding(.top, 14)

            categoryBar
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 16)
        }
        .frame(minHeight: boxH - 60)
        .background(Theme.cell(scheme), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var categoryBar: some View {
        let groups = Aggregate.ranked(subs)
        let total = max(totalM, 0.0001)
        return VStack(alignment: .leading, spacing: 12) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(groups) { gp in
                        Rectangle()
                            .fill(Color(hex: gp.category.chartHex))
                            .frame(width: max(2, (geo.size.width - CGFloat(groups.count - 1) * 2) * CGFloat(gp.monthly / total)))
                    }
                }
            }
            .frame(height: 8)
            .clipShape(Capsule())
            FlowLegend(items: groups.map { ($0.category.chartHex, "\($0.category.name) \(Int((100 * $0.monthly / total).rounded()))%") })
        }
    }

    // MARK: - Insights

    private struct Insight: Identifiable {
        let id: Int
        let icon: AnyView
        let kicker: String
        let value: String
        let text: String
    }

    private var forecastBuckets: [(month: Date, total: Double, yearlyNames: [String])] {
        let cal = Calendar.current
        let start = cal.date(from: cal.dateComponents([.year, .month], from: Date())) ?? Date()
        return (0..<12).map { i in
            let m0 = cal.date(byAdding: .month, value: i, to: start) ?? start
            let m1 = cal.date(byAdding: .month, value: 1, to: m0) ?? m0
            let from = i == 0 ? Billing.today() : m0
            var total = 0.0
            var names: [String] = []
            for s in subs {
                let n = Billing.occurrences(anchor: s.anchorDate, cycle: s.cycle, from: from, to: m1).count
                total += Double(n) * s.mainPrice
                if n > 0 && s.cycle == .year && !names.contains(s.name) { names.append(s.name) }
            }
            return (m0, total, names)
        }
    }

    private var insightList: [Insight] {
        var out: [Insight] = []
        let total = max(totalM, 0.0001)
        if let top = ranked.first {
            out.append(Insight(id: 0, icon: AnyView(ServiceIcon(serviceID: top.serviceID, name: top.name, tileHex: top.colorHex, size: 36)),
                               kicker: String(localized: "Biggest share"),
                               value: StatsView.pct(top.monthly / total),
                               text: String(localized: "\(top.name) leads your spending")))
        }
        out.append(Insight(id: 1, icon: AnyView(symbolTile("clock")),
                           kicker: String(localized: "Per day"),
                           value: Fmt.money(totalY / 365, mainCurrency),
                           text: String(localized: "About \(Fmt.money(totalY / 52, mainCurrency)) a week")))
        let soon = subs.filter { $0.daysLeft <= 7 }.sorted { $0.daysLeft < $1.daysLeft }
        if let first = soon.first {
            let names = soon.map(\.name).joined(separator: ", ")
            out.append(Insight(id: 2, icon: AnyView(ServiceIcon(serviceID: first.serviceID, name: first.name, tileHex: first.colorHex, size: 36)),
                               kicker: String(localized: "Next 7 days"),
                               value: Fmt.money(soon.reduce(0) { $0 + $1.mainPrice }, mainCurrency),
                               text: (soon.count == 1 ? String(localized: "1 charge") : String(localized: "\(soon.count) charges")) + " · " + names))
        }
        let buckets = forecastBuckets
        if let peak = buckets.max(by: { $0.total < $1.total }), peak.total > 0 {
            let names = peak.yearlyNames.joined(separator: ", ")
            out.append(Insight(id: 3, icon: AnyView(symbolTile("calendar")),
                               kicker: String(localized: "Priciest month"),
                               value: peak.month.formatted(.dateTime.month(.wide)),
                               text: names.isEmpty ? String(localized: "\(Fmt.money(peak.total, mainCurrency)) in total")
                                                   : String(localized: "\(Fmt.money(peak.total, mainCurrency)) with \(names) renewing")))
        }
        return out
    }

    private func symbolTile(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Theme.accent(scheme))
            .frame(width: 36, height: 36)
            .background(Theme.accent(scheme).opacity(scheme == .dark ? 0.2 : 0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    @ViewBuilder
    private var insights: some View {
        let list = insightList
        if wide {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(list) { insightCard($0) }
            }
            .padding(.horizontal, 16)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(list) { insightCard($0).frame(width: 240) }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 2)
            }
        }
    }

    private func insightCard(_ n: Insight) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                n.icon
                Text(n.kicker).font(.system(size: 13)).foregroundStyle(.secondary)
            }
            Text(n.value)
                .font(.system(size: 26, weight: .bold))
                .tracking(-0.6)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.top, 14)
            Text(n.text)
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
                .padding(.top, 2)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.cell(scheme), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Calendar

    private var calendarHeader: some View {
        let cal = Calendar.current
        let start = cal.date(byAdding: .month, value: calOffset, to: cal.date(from: cal.dateComponents([.year, .month], from: Date())) ?? Date()) ?? Date()
        let end = cal.date(byAdding: .month, value: 1, to: start) ?? start
        var n = 0
        var sum = 0.0
        for s in subs {
            let c = Billing.occurrences(anchor: s.anchorDate, cycle: s.cycle, from: start, to: end).count
            n += c
            sum += Double(c) * s.mainPrice
        }
        let label = (n == 1 ? String(localized: "1 charge") : String(localized: "\(n) charges")) + " · " + Fmt.money(sum, mainCurrency)
        return header("Billing calendar", trailing: label)
    }

    // MARK: - Forecast

    private var forecast: some View {
        let buckets = forecastBuckets
        let maxV = max(buckets.map(\.total).max() ?? 1, 1)
        let peakIdx = buckets.firstIndex { $0.total == maxV } ?? 0
        let peak = buckets[peakIdx]
        return VStack(alignment: .leading, spacing: 0) {
            header("Next 12 months", trailing: String(localized: "Peak \(peak.month.formatted(.dateTime.month(.abbreviated))) \(Fmt.money(peak.total, mainCurrency))"))
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .bottom, spacing: 7) {
                    ForEach(Array(buckets.enumerated()), id: \.offset) { i, b in
                        VStack(spacing: 6) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(i == peakIdx ? Theme.accent(scheme) : Theme.accent(scheme).opacity(scheme == .dark ? 0.38 : 0.26))
                                .frame(height: appeared ? max(4, CGFloat(b.total / maxV) * 90) : 4)
                                .animation(.spring(response: 0.7, dampingFraction: 0.8).delay(Double(i) * 0.03), value: appeared)
                            Text(b.month.formatted(.dateTime.month(.narrow)))
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 112)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Charges per month for the next 12 months"))
                if !peak.yearlyNames.isEmpty {
                    Text("Includes the yearly renewal of \(peak.yearlyNames.joined(separator: ", "))")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .background(Theme.cell(scheme), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal, 16)
        }
    }
}

/// Wrapping legend of coloured dots.
struct FlowLegend: View {
    let items: [(String, String)]

    var body: some View {
        FlowLayout(spacing: 14, lineSpacing: 4) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                HStack(spacing: 5) {
                    Circle().fill(Color(hex: it.0)).frame(width: 7, height: 7)
                    Text(it.1)
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize()
            }
        }
    }
}

/// Minimal flow layout (left-to-right, wrapping).
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineH: CGFloat = 0
        var widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW {
                y += lineH + lineSpacing
                x = 0
                lineH = 0
            }
            x += s.width + spacing
            lineH = max(lineH, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + lineH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX {
                y += lineH + lineSpacing
                x = bounds.minX
                lineH = 0
            }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            lineH = max(lineH, s.height)
        }
    }
}

/// Month grid with the icon of what is charged each day.
struct BillingCalendar: View {
    let subs: [SubInfo]
    @Binding var offset: Int
    @Binding var selected: Date?
    let mainCurrency: String
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let cal = Calendar.current
        let monthStart = cal.date(byAdding: .month, value: offset, to: cal.date(from: cal.dateComponents([.year, .month], from: Date())) ?? Date()) ?? Date()
        let daysIn = cal.range(of: .day, in: .month, for: monthStart)?.count ?? 30
        let firstWeekday = cal.firstWeekday
        let lead = (cal.component(.weekday, from: monthStart) - firstWeekday + 7) % 7
        let cells = Int((Double(lead + daysIn) / 7).rounded(.up)) * 7
        let gridStart = cal.date(byAdding: .day, value: -lead, to: monthStart) ?? monthStart
        let gridEnd = cal.date(byAdding: .day, value: cells, to: gridStart) ?? gridStart
        let occ = occurrences(from: gridStart, to: gridEnd)
        let today = Billing.today()
        let symbols = weekdaySymbols(cal)

        VStack(spacing: 0) {
            HStack {
                Button {
                    guard offset > 0 else { return }
                    Haptics.tick()
                    withAnimation(.easeInOut(duration: 0.2)) { offset -= 1; selected = nil }
                } label: {
                    Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold)).frame(width: 36, height: 36)
                }
                .opacity(offset > 0 ? 1 : 0.3)
                .accessibilityLabel(Text("Previous month"))
                Spacer()
                Text(Fmt.monthYear(monthStart)).font(.system(size: 17, weight: .semibold))
                Spacer()
                Button {
                    guard offset < 11 else { return }
                    Haptics.tick()
                    withAnimation(.easeInOut(duration: 0.2)) { offset += 1; selected = nil }
                } label: {
                    Image(systemName: "chevron.right").font(.system(size: 16, weight: .semibold)).frame(width: 36, height: 36)
                }
                .opacity(offset < 11 ? 1 : 0.3)
                .accessibilityLabel(Text("Next month"))
            }
            .foregroundStyle(Theme.accent(scheme))
            .buttonStyle(.plain)
            .padding(.bottom, 8)

            HStack(spacing: 4) {
                ForEach(Array(symbols.enumerated()), id: \.offset) { _, sym in
                    Text(sym).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 6)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                ForEach(0..<cells, id: \.self) { i in
                    let d = cal.date(byAdding: .day, value: i, to: gridStart) ?? gridStart
                    let inMonth = cal.isDate(d, equalTo: monthStart, toGranularity: .month)
                    let list = inMonth ? (occ[d] ?? []) : []
                    let isToday = d == today
                    let isSel = selected == d
                    Button {
                        guard inMonth else { return }
                        Haptics.tick()
                        selected = isSel ? nil : d
                    } label: {
                        ZStack(alignment: .top) {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(isSel ? Theme.fill(scheme) : Color.clear)
                            if isToday {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Theme.accent(scheme), lineWidth: 1.5)
                            }
                            Text("\(cal.component(.day, from: d))")
                                .font(.system(size: 13, weight: isToday ? .bold : .medium))
                                .foregroundStyle(!inMonth ? Theme.faint(scheme) : (isToday ? Theme.accent(scheme) : Color.primary))
                                .padding(.top, 4)
                            if let first = list.first {
                                ServiceIcon(serviceID: first.serviceID, name: first.name, tileHex: first.colorHex, size: 22)
                                    .opacity(d < today ? 0.4 : 1)
                                    .padding(.top, 22)
                                if list.count > 1 {
                                    Text("+\(list.count - 1)")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(Theme.cell(scheme))
                                        .padding(.horizontal, 3)
                                        .frame(minWidth: 15, minHeight: 15)
                                        .background(Color.primary, in: Capsule())
                                        .frame(maxWidth: .infinity, alignment: .trailing)
                                        .padding(.top, 16)
                                        .padding(.trailing, 2)
                                }
                            }
                        }
                        .frame(height: 50)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(Fmt.long(d) + (list.isEmpty ? "" : ", " + list.map(\.name).joined(separator: ", "))))
                }
            }

            Divider().padding(.top, 10)

            if let sel = selected {
                let list = occ[sel] ?? []
                VStack(alignment: .leading, spacing: 0) {
                    Text(Fmt.long(sel))
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 10)
                    if list.isEmpty {
                        Text("Nothing due this day")
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                            .padding(.bottom, 6)
                    }
                    ForEach(list) { s in
                        HStack(spacing: 10) {
                            ServiceIcon(serviceID: s.serviceID, name: s.name, tileHex: s.colorHex, size: 28)
                            Text(s.name).font(.system(size: 15)).lineLimit(1)
                            Spacer()
                            Text(Fmt.money(s.price, s.currency)).font(.system(size: 15, weight: .semibold))
                        }
                        .padding(.vertical, 6)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 6)
            } else {
                Text("Tap a day to see what’s due")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 6)
                    .padding(.top, 12)
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(Theme.cell(scheme), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func occurrences(from start: Date, to end: Date) -> [Date: [SubInfo]] {
        var map: [Date: [SubInfo]] = [:]
        for s in subs {
            for d in Billing.occurrences(anchor: s.anchorDate, cycle: s.cycle, from: start, to: end) {
                map[d, default: []].append(s)
            }
        }
        return map
    }

    private func weekdaySymbols(_ cal: Calendar) -> [String] {
        let base = cal.veryShortStandaloneWeekdaySymbols
        let first = cal.firstWeekday - 1
        return Array(base[first...] + base[..<first])
    }
}
