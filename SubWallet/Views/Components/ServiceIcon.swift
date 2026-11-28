import SwiftUI

/// The official app icon for a catalog service, or a lettered tile for custom subscriptions.
struct ServiceIcon: View {
    let serviceID: String
    let name: String
    /// Background of the lettered fallback tile.
    var tileHex: String = "#3A3A3C"
    var size: CGFloat
    /// Set when the icon sits on a coloured card (fallback tile becomes translucent).
    var onCard: Bool = false

    var body: some View {
        let r = size * 0.235
        let shape = RoundedRectangle(cornerRadius: r, style: .continuous)
        Group {
            if let item = ServiceCatalog.shared.item(serviceID), let img = ServiceCatalog.shared.icon(item) {
                Image(uiImage: img)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
            } else {
                let ink = CardInk(cardHex: tileHex)
                ZStack {
                    if onCard {
                        (ink.isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.2))
                    } else {
                        Color(hex: tileHex)
                    }
                    Text(String((name.trimmingCharacters(in: .whitespaces).first ?? "?")).uppercased())
                        .font(.system(size: size * 0.44, weight: .bold, design: .rounded))
                        .foregroundStyle(ink.primary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(onCard ? 0 : 0.1), lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}
