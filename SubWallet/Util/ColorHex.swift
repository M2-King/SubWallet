import SwiftUI
import UIKit

/// Hex colour helpers shared by the card faces, charts and the catalog.
enum Hex {
    static func rgb(_ hex: String) -> (Double, Double, Double) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return (0.12, 0.12, 0.13) }
        return (Double((v >> 16) & 0xFF) / 255, Double((v >> 8) & 0xFF) / 255, Double(v & 0xFF) / 255)
    }

    /// WCAG relative luminance (0...1).
    static func luminance(_ hex: String) -> Double {
        let (r, g, b) = rgb(hex)
        func lin(_ x: Double) -> Double { x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    static func string(_ r: Double, _ g: Double, _ b: Double) -> String {
        func c(_ x: Double) -> Int { max(0, min(255, Int((x * 255).rounded()))) }
        return String(format: "#%02X%02X%02X", c(r), c(g), c(b))
    }

    /// Darkens a brand colour until white text on it reaches ~4.6:1 contrast,
    /// so every card stays legible no matter which brand colour it came from.
    static func cardColor(fromBrand hex: String) -> String {
        if luminance(hex) < 0.006 { return "#1F1F21" }
        var (r, g, b) = rgb(hex)
        var k = 0
        while k < 14 && 1.05 / (luminance(string(r, g, b)) + 0.05) < 4.6 {
            r *= 0.9; g *= 0.9; b *= 0.9; k += 1
        }
        return string(r, g, b)
    }

    static let paper = "#F1EFEA"
}

extension Color {
    init(hex: String) {
        let (r, g, b) = Hex.rgb(hex)
        self.init(.sRGB, red: r, green: g, blue: b, opacity: 1)
    }
}

/// Text colours that sit on top of a card of the given colour.
struct CardInk {
    let primary: Color
    let secondary: Color
    let isLight: Bool

    init(cardHex: String) {
        let light = Hex.luminance(cardHex) > 0.6
        isLight = light
        primary = light ? Color(hex: "#1C1C1E") : .white
        secondary = light ? Color.black.opacity(0.58) : Color.white.opacity(0.8)
    }
}

/// Card swatches offered in the editor (same order as the prototype).
enum Swatch {
    static let all: [(hex: String, name: LocalizedStringKey)] = [
        ("#1F1F21", "Graphite"), ("#B1060F", "Red"), ("#C2410C", "Orange"), ("#0E6B34", "Green"),
        ("#1E4D3F", "Forest"), ("#2D6CB5", "Blue"), ("#45389E", "Violet"), (Hex.paper, "Paper")
    ]
}
