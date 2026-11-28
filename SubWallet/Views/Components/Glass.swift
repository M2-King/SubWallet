import SwiftUI

/// Liquid Glass on iOS 26 (when built with the iOS 26 SDK), frosted material before that.
struct GlassSurface<S: Shape>: ViewModifier {
    let shape: S
    var interactive = true

    @ViewBuilder
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.glassEffect(interactive ? Glass.regular.interactive() : Glass.regular, in: shape)
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background(.regularMaterial, in: shape)
            .overlay(shape.stroke(Color.primary.opacity(0.09), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.12), radius: 12, x: 0, y: 5)
    }
}

extension View {
    func glass<S: Shape>(_ shape: S, interactive: Bool = true) -> some View {
        modifier(GlassSurface(shape: shape, interactive: interactive))
    }
}

/// Round glass button used for back / add in the wallet.
struct GlassCircleButton: View {
    let systemImage: String
    let label: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glass(Circle())
        .accessibilityLabel(Text(label))
    }
}

/// Page background colours that match the prototype.
enum Theme {
    static func walletBackground(_ scheme: ColorScheme) -> Color { scheme == .dark ? .black : .white }
    static func groupedBackground(_ scheme: ColorScheme) -> Color { scheme == .dark ? .black : Color(hex: "#F2F2F7") }
    static func cell(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(hex: "#1C1C1E") : .white }
    static func fill(_ scheme: ColorScheme) -> Color { Color(.sRGB, red: 118 / 255, green: 118 / 255, blue: 128 / 255, opacity: scheme == .dark ? 0.24 : 0.12) }
    static func faint(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(hex: "#48484A") : Color(hex: "#C7C7CC") }
    static func accent(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(hex: "#0A84FF") : Color(hex: "#0A66E0") }
    static func due(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(hex: "#FF9F0A") : Color(hex: "#FF9500") }
    static func danger(_ scheme: ColorScheme) -> Color { scheme == .dark ? Color(hex: "#FF453A") : Color(hex: "#D70015") }
}
