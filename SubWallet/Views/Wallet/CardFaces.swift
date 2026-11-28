import SwiftUI

/// Base size of every card before the fan scales it.
enum CardSize {
    static let w: CGFloat = 358
    static let h: CGFloat = 226
    static let radius: CGFloat = 16
}

/// The glossy card background shared by category and subscription cards.
struct CardBackground: View {
    let hex: String

    var body: some View {
        ZStack {
            Color(hex: hex)
            LinearGradient(stops: [.init(color: .white.opacity(0.16), location: 0), .init(color: .white.opacity(0), location: 0.48)],
                           startPoint: .top, endPoint: .bottom)
            LinearGradient(stops: [.init(color: .black.opacity(0.12), location: 0), .init(color: .black.opacity(0), location: 0.42)],
                           startPoint: .bottom, endPoint: .top)
        }
    }
}

/// Category card: name, the logos of its subscriptions, monthly total and next charge.
struct CategoryCardFace: View {
    let group: CategoryGroup
    let mainCurrency: String
    /// Opacity of the lower half (hidden on cards at the back of the fan).
    let lower: Double
    let dim: Double
    let lifted: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let logos = group.subs.sorted { $0.monthly > $1.monthly }
        let extra = max(0, logos.count - 3)
        let next = group.subs.first
        ZStack(alignment: .topLeading) {
            CardBackground(hex: group.category.cardHex)

            HStack(alignment: .top, spacing: 14) {
                Text(group.category.name)
                    .font(.system(size: 25, weight: .semibold))
                    .tracking(-0.4)
                    .lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: -6) {
                    ForEach(Array(logos.prefix(3).enumerated()), id: \.element.id) { idx, s in
                        ServiceIcon(serviceID: s.serviceID, name: s.name, tileHex: s.colorHex, size: 38, onCard: true)
                            .overlay(RoundedRectangle(cornerRadius: 38 * 0.235, style: .continuous).strokeBorder(.white.opacity(0.92), lineWidth: 2))
                            .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
                            .zIndex(Double(10 - idx))
                    }
                    if extra > 0 {
                        Text("+\(extra)")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(minWidth: 38, minHeight: 38)
                            .background(.white.opacity(0.22), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.92), lineWidth: 2))
                    }
                }
                .environment(\.layoutDirection, .rightToLeft)
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)

            VStack {
                Spacer()
                HStack(alignment: .bottom, spacing: 14) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(Fmt.subscriptions(group.subs.count))
                            .font(.system(size: 15))
                            .foregroundStyle(.white.opacity(0.8))
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(Fmt.money(group.monthly, mainCurrency))
                                .font(.system(size: 30, weight: .semibold))
                                .tracking(-0.6)
                            Text("/ mo")
                                .font(.system(size: 17))
                                .foregroundStyle(.white.opacity(0.8))
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 7) {
                        if group.subs.contains(where: { $0.isDue }) {
                            Circle().fill(Theme.due(scheme)).frame(width: 8, height: 8)
                                .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 1.5))
                        }
                        if let next {
                            Text("Next \(Fmt.short(next.next))")
                                .font(.system(size: 15))
                                .foregroundStyle(.white.opacity(0.8))
                                .lineLimit(1)
                        }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 20)
                .opacity(lower)
            }

            Color.black.opacity(dim).allowsHitTesting(false)
        }
        .foregroundStyle(.white)
        .frame(width: CardSize.w, height: CardSize.h)
        .clipShape(RoundedRectangle(cornerRadius: CardSize.radius, style: .continuous))
        .environment(\.layoutDirection, .leftToRight)
    }
}

/// Subscription card: logo, price, name, next charge and payment method.
struct SubscriptionCardFace: View {
    let sub: SubInfo
    let mainCurrency: String
    let lower: Double
    let dim: Double
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let ink = CardInk(cardHex: sub.colorHex)
        ZStack(alignment: .topLeading) {
            CardBackground(hex: sub.colorHex)

            ServiceIcon(serviceID: sub.serviceID, name: sub.name, tileHex: sub.colorHex, size: 46, onCard: true)
                .shadow(color: .black.opacity(0.3), radius: 5, y: 3)
                .padding(.leading, 20)
                .padding(.top, 18)

            VStack(alignment: .trailing, spacing: 0) {
                Text(Fmt.money(sub.price, sub.currency))
                    .font(.system(size: 24, weight: .semibold))
                    .tracking(-0.4)
                Text(perLabel)
                    .font(.system(size: 15))
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 22)
            .padding(.top, 20)

            Text(sub.name)
                .font(.system(size: 27, weight: .bold))
                .tracking(-0.6)
                .lineLimit(1)
                .padding(.horizontal, 22)
                .padding(.top, 84)

            VStack {
                Spacer()
                HStack(alignment: .lastTextBaseline, spacing: 14) {
                    HStack(spacing: 7) {
                        if sub.isDue {
                            Circle().fill(Theme.due(scheme)).frame(width: 9, height: 9)
                                .overlay(Circle().stroke(ink.isLight ? Color.black.opacity(0.08) : .white.opacity(0.9), lineWidth: 1.5))
                        }
                        Text(Fmt.short(sub.next))
                            .font(.system(size: 17, weight: .medium))
                        Text(Fmt.inDays(sub.daysLeft))
                            .font(.system(size: 17))
                            .foregroundStyle(ink.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(sub.paymentMethod)
                        .font(.system(size: 15))
                        .foregroundStyle(ink.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 20)
                .opacity(lower)
            }

            Color.black.opacity(dim).allowsHitTesting(false)
        }
        .foregroundStyle(ink.primary)
        .frame(width: CardSize.w, height: CardSize.h)
        .clipShape(RoundedRectangle(cornerRadius: CardSize.radius, style: .continuous))
    }

    private var perLabel: String {
        if sub.currency != mainCurrency {
            return sub.cycle.per + " · ≈ " + Fmt.money(sub.mainPrice, mainCurrency)
        }
        return sub.cycle.per
    }
}

/// Card shadow, kept on a plain shape so it stays cheap to render.
struct CardShadow: View {
    let lifted: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        RoundedRectangle(cornerRadius: CardSize.radius, style: .continuous)
            .fill(scheme == .dark ? Color(hex: "#1C1C1E") : .white)
            .shadow(color: .black.opacity(scheme == .dark ? (lifted ? 0.7 : 0.55) : (lifted ? 0.22 : 0.15)),
                    radius: lifted ? 14 : 9, x: 0, y: lifted ? 14 : 8)
            .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.1), radius: lifted ? 2.5 : 1, x: 0, y: lifted ? 2 : 1)
    }
}
